import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode, kIsWeb;
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;

import 'supabase_sync_service.dart';

/// Detailed result from calling Gemini with a structured JSON response schema.
class GeminiJsonResult {
  const GeminiJsonResult.success(this.data) : errorMessage = null;
  const GeminiJsonResult.failure(this.errorMessage) : data = null;

  final Map<String, dynamic>? data;
  final String? errorMessage;

  bool get isSuccess => data != null;
}

/// Detailed result from calling the Google Gemini API directly.
class GeminiTranslationResult {
  const GeminiTranslationResult.success({
    required EnrichedWordResult this.data,
    required this.model,
    required this.statusCode,
  })  : errorMessage = null,
        errorCategory = null;

  const GeminiTranslationResult.failure({
    required this.errorCategory,
    required this.errorMessage,
    this.model,
    this.statusCode,
  }) : data = null;

  final EnrichedWordResult? data;
  final String? model;
  final int? statusCode;
  final String? errorMessage;
  final String? errorCategory;

  bool get isSuccess => data != null;
}

/// Calls Google Gemini API directly across both native and Flutter Web.
///
/// Reads `GEMINI_API_KEY` and `GEMINI_MODEL` from `--dart-define-from-file=.env`
/// first, falling back to the bundled `.env` asset so `flutter run -d edge`
/// works without requiring extra CLI flags.
class GeminiTranslationService {
  static const String _compileTimeApiKey =
      String.fromEnvironment('GEMINI_API_KEY');
  static const String _compileTimeModel = String.fromEnvironment(
    'GEMINI_MODEL',
    defaultValue: 'gemini-3.5-flash-lite',
  );

  static const String _defaultModel = 'gemini-3.5-flash-lite';
  static const String _fallbackModel = 'gemini-3.8-flash';

  static ({String apiKey, String model, String source})? _cachedConfig;

  static const String _systemInstruction =
      'You are a multilingual vocabulary assistant for LexiLearn. '
      'Analyze the supplied word or short phrase. '
      'Detect whether its language is English (en), French (fr), or German (de). '
      'Translate it accurately into Modern Standard Arabic (ar). '
      'Generate one short, natural, grammatically correct example sentence '
      'in the detected source language, and translate that example sentence '
      'into Arabic. Return only valid JSON matching the schema.';

  static const Map<String, dynamic> _responseSchema = {
    'type': 'OBJECT',
    'properties': {
      'word': {'type': 'STRING'},
      'language': {
        'type': 'STRING',
        'enum': ['en', 'fr', 'de'],
      },
      'translation': {'type': 'STRING'},
      'translation_language': {
        'type': 'STRING',
        'enum': ['ar'],
      },
      'example': {'type': 'STRING'},
      'example_ar': {'type': 'STRING'},
      'confidence': {
        'type': 'STRING',
        'enum': ['high', 'medium', 'low'],
      },
    },
    'required': [
      'word',
      'language',
      'translation',
      'translation_language',
      'example',
      'example_ar',
      'confidence',
    ],
  };

  Future<EnrichedWordResult?> translateWord(
    String word, {
    String? context,
    String? languageHint,
  }) async {
    final result = await translateWordDetailed(
      word,
      context: context,
      languageHint: languageHint,
    );
    return result.data;
  }

  Future<GeminiTranslationResult> translateWordDetailed(
    String word, {
    String? context,
    String? languageHint,
  }) async {
    final cleaned = word.trim();
    if (cleaned.isEmpty || cleaned.length > 200) {
      return const GeminiTranslationResult.failure(
        errorCategory: 'invalid_input',
        errorMessage: 'Word must be between 1 and 200 characters.',
      );
    }

    final config = await _resolveConfig();
    if (config.apiKey.isEmpty || config.apiKey == 'YOUR_GEMINI_API_KEY') {
      final msg = config.apiKey == 'YOUR_GEMINI_API_KEY'
          ? 'GEMINI_API_KEY in mobile/.env is still the placeholder.'
          : 'GEMINI_API_KEY is missing from environment configuration.';
      _log('Aborted: config missing (${config.source}) — $msg');
      return GeminiTranslationResult.failure(
        errorCategory: 'config_missing',
        errorMessage: msg,
        model: config.model,
      );
    }

    final primaryModel = config.model.trim().isEmpty
        ? _defaultModel
        : config.model.trim();

    _log(
      'Initiating request (web=$kIsWeb, source=${config.source}, model=$primaryModel, wordLen=${cleaned.length})',
    );

    var outcome = await _callModel(
      apiKey: config.apiKey,
      model: primaryModel,
      word: cleaned,
      context: context,
      languageHint: languageHint,
    );

    if (!outcome.isSuccess &&
        outcome.statusCode == 404 &&
        primaryModel != _fallbackModel) {
      _log('Model $primaryModel returned 404; retrying with $_fallbackModel');
      outcome = await _callModel(
        apiKey: config.apiKey,
        model: _fallbackModel,
        word: cleaned,
        context: context,
        languageHint: languageHint,
      );
    }

    return outcome;
  }

  /// Generates a brand-new, natural example sentence in [language] containing
  /// [word] verbatim, avoiding any sentence already in [avoidSentences].
  /// Used by `04 · Unseen Sentence Completion` when corpus examples are empty.
  Future<String?> generateUnseenSentence({
    required String word,
    required String language,
    List<String> avoidSentences = const [],
  }) async {
    final cleanedWord = word.trim();
    if (cleanedWord.isEmpty || cleanedWord.length > 100) return null;

    final langName = switch (language) {
      'fr' => 'French',
      'de' => 'German',
      _ => 'English',
    };

    final avoidBlock = avoidSentences
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .take(4)
        .map((s) => '- "$s"')
        .join('\n');

    final prompt = StringBuffer()
      ..writeln(
        'Write one fresh, natural, realistic sentence in $langName (8 to 20 words) '
        'that uses the exact word or phrase "$cleanedWord" in a clear context '
        'so an advanced learner can infer the missing word from context alone.',
      )
      ..writeln('Include "$cleanedWord" verbatim (exact form) inside the sentence.')
      ..writeln('Do NOT include translations or explanations.');
    if (avoidBlock.isNotEmpty) {
      prompt.writeln('Do NOT repeat or closely paraphrase these existing sentences:\n$avoidBlock');
    }

    const schema = {
      'type': 'OBJECT',
      'properties': {
        'sentence': {'type': 'STRING'},
      },
      'required': ['sentence'],
    };

    final result = await callStructuredJson(
      systemInstruction:
          'You create fresh contextual fill-in-the-blank sentences for LexiLearn. '
          'Return only valid JSON matching the schema.',
      userPrompt: prompt.toString(),
      responseSchema: schema,
      temperature: 0.7,
    );
    final sentence = (result.data?['sentence'] as String?)?.trim() ?? '';
    return sentence.length >= 12 ? sentence : null;
  }

  /// Generates a concise target-language definition for [word] without using
  /// [word] itself. Used as a fallback for `03 · Definition Challenge` when
  /// open dictionary APIs have no entry (e.g., short phrases or inflected forms).
  Future<({String definition, String? partOfSpeech})?> generateMonolingualDefinition({
    required String word,
    required String language,
  }) async {
    final cleanedWord = word.trim();
    if (cleanedWord.isEmpty || cleanedWord.length > 120) return null;

    final langName = switch (language) {
      'fr' => 'French',
      'de' => 'German',
      _ => 'English',
    };

    const schema = {
      'type': 'OBJECT',
      'properties': {
        'definition': {'type': 'STRING'},
        'part_of_speech': {'type': 'STRING'},
      },
      'required': ['definition', 'part_of_speech'],
    };

    final result = await callStructuredJson(
      systemInstruction:
          'You are a monolingual dictionary editor for LexiLearn. '
          'Write clear, concise dictionary definitions strictly in the target language '
          'with zero Arabic and NEVER include the target word or its root inside the definition. '
          'Return only valid JSON matching the schema.',
      userPrompt:
          'Target language: $langName\n'
          'Word or phrase: "$cleanedWord"\n'
          'Provide one unambiguous dictionary definition in $langName (max 22 words) and its part of speech.',
      responseSchema: schema,
      temperature: 0.25,
    );
    final def = (result.data?['definition'] as String?)?.trim() ?? '';
    if (def.length < 8) return null;
    final pos = (result.data?['part_of_speech'] as String?)?.trim();
    return (
      definition: def,
      partOfSpeech: (pos != null && pos.isNotEmpty) ? pos : null,
    );
  }

  /// Calls Gemini with an arbitrary structured JSON [responseSchema], handling
  /// `.env` resolution, 404 model fallback, timeouts, and sanitized error messages.
  Future<GeminiJsonResult> callStructuredJson({
    required String systemInstruction,
    required String userPrompt,
    required Map<String, dynamic> responseSchema,
    double temperature = 0.3,
    Duration timeout = const Duration(seconds: 22),
  }) async {
    final config = await _resolveConfig();
    if (config.apiKey.isEmpty || config.apiKey == 'YOUR_GEMINI_API_KEY') {
      return const GeminiJsonResult.failure(
        'GEMINI_API_KEY is missing or still set to the placeholder in mobile/.env.',
      );
    }

    final primaryModel = config.model.trim().isEmpty
        ? _defaultModel
        : config.model.trim();

    Future<({Map<String, dynamic>? data, int? status, String? error})> run(
      String model,
    ) async {
      final uri = Uri.https(
        'generativelanguage.googleapis.com',
        '/v1beta/models/$model:generateContent',
        {'key': config.apiKey},
      );
      try {
        final response = await http
            .post(
              uri,
              headers: const {'Content-Type': 'application/json'},
              body: jsonEncode({
                'systemInstruction': {
                  'parts': [
                    {'text': systemInstruction},
                  ],
                },
                'contents': [
                  {
                    'role': 'user',
                    'parts': [
                      {'text': userPrompt},
                    ],
                  },
                ],
                'generationConfig': {
                  'temperature': temperature,
                  'responseMimeType': 'application/json',
                  'responseSchema': responseSchema,
                },
              }),
            )
            .timeout(timeout);

        if (response.statusCode < 200 || response.statusCode >= 300) {
          final detail = _extractApiError(response.body, config.apiKey);
          final mapped = _mapHttpError(response.statusCode, model, detail);
          return (
            data: null,
            status: response.statusCode,
            error: mapped.errorMessage,
          );
        }

        final payload = jsonDecode(response.body) as Map<String, dynamic>;
        final candidates = payload['candidates'] as List<dynamic>?;
        final first = candidates?.isNotEmpty == true
            ? candidates!.first as Map<String, dynamic>
            : null;
        final content = first?['content'] as Map<String, dynamic>?;
        final parts = content?['parts'] as List<dynamic>?;
        var rawText = '';
        if (parts != null) {
          for (final part in parts.whereType<Map>()) {
            if (part['thought'] == true) continue;
            final candidateText = (part['text'] as String? ?? '').trim();
            if (candidateText.isNotEmpty) {
              rawText = candidateText;
              break;
            }
          }
        }
        if (rawText.isEmpty) {
          return (
            data: null,
            status: response.statusCode,
            error: 'Gemini returned an empty response.',
          );
        }
        final decoded = Map<String, dynamic>.from(jsonDecode(rawText) as Map);
        return (data: decoded, status: response.statusCode, error: null);
      } on TimeoutException {
        return (
          data: null,
          status: null,
          error: 'Gemini request timed out. Please try again.',
        );
      } catch (e) {
        final sanitized = _sanitize(e.toString(), config.apiKey);
        return (
          data: null,
          status: null,
          error: 'Could not reach Gemini API: $sanitized',
        );
      }
    }

    var res = await run(primaryModel);
    if (res.data == null && res.status == 404 && primaryModel != _fallbackModel) {
      res = await run(_fallbackModel);
    }
    if (res.data != null) {
      return GeminiJsonResult.success(res.data!);
    }
    return GeminiJsonResult.failure(
      res.error ?? 'Gemini request failed. Check your connection and try again.',
    );
  }

  Future<({String apiKey, String model, String source})> _resolveConfig() async {
    final cached = _cachedConfig;
    if (cached != null) return cached;

    final compileKey = _compileTimeApiKey.trim();
    final compileModel = _compileTimeModel.trim();
    if (compileKey.isNotEmpty && compileKey != 'YOUR_GEMINI_API_KEY') {
      final cfg = (
        apiKey: compileKey,
        model: compileModel.isEmpty ? _defaultModel : compileModel,
        source: 'dart-define',
      );
      _cachedConfig = cfg;
      return cfg;
    }

    try {
      final rawEnv = await rootBundle.loadString('.env');
      final parsed = _parseEnv(rawEnv);
      final assetKey = (parsed['GEMINI_API_KEY'] ?? '').trim();
      final assetModel = (parsed['GEMINI_MODEL'] ?? '').trim();
      if (assetKey.isNotEmpty && assetKey != 'YOUR_GEMINI_API_KEY') {
        final cfg = (
          apiKey: assetKey,
          model: assetModel.isNotEmpty ? assetModel : _defaultModel,
          source: 'env-asset',
        );
        _cachedConfig = cfg;
        return cfg;
      }
      return (
        apiKey: assetKey.isNotEmpty ? assetKey : compileKey,
        model: assetModel.isNotEmpty
            ? assetModel
            : (compileModel.isNotEmpty ? compileModel : _defaultModel),
        source: 'env-asset',
      );
    } catch (_) {
      return (
        apiKey: compileKey,
        model: compileModel.isNotEmpty ? compileModel : _defaultModel,
        source: 'dart-define',
      );
    }
  }

  Map<String, String> _parseEnv(String raw) {
    final out = <String, String>{};
    for (final line in raw.split(RegExp(r'\r?\n'))) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
      final eq = trimmed.indexOf('=');
      if (eq <= 0) continue;
      final key = trimmed.substring(0, eq).trim();
      var val = trimmed.substring(eq + 1).trim();
      if ((val.startsWith('"') && val.endsWith('"') && val.length >= 2) ||
          (val.startsWith("'") && val.endsWith("'") && val.length >= 2)) {
        val = val.substring(1, val.length - 1);
      }
      out[key] = val;
    }
    return out;
  }

  Future<GeminiTranslationResult> _callModel({
    required String apiKey,
    required String model,
    required String word,
    String? context,
    String? languageHint,
  }) async {
    final promptParts = <String>['Word or phrase: "$word"'];
    if (context != null && context.trim().isNotEmpty) {
      promptParts.add('Surrounding sentence context: "${context.trim()}"');
    }
    if (languageHint != null && ['en', 'fr', 'de'].contains(languageHint)) {
      promptParts.add(
        'Optional language hint (verify independently): $languageHint',
      );
    }

    final uri = Uri.https(
      'generativelanguage.googleapis.com',
      '/v1beta/models/$model:generateContent',
      {'key': apiKey},
    );

    final http.Response response;
    try {
      response = await http
          .post(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'systemInstruction': {
                'parts': [
                  {'text': _systemInstruction},
                ],
              },
              'contents': [
                {
                  'role': 'user',
                  'parts': [
                    {'text': promptParts.join('\n')},
                  ],
                },
              ],
              'generationConfig': {
                'temperature': 0.2,
                'responseMimeType': 'application/json',
                'responseSchema': _responseSchema,
              },
            }),
          )
          .timeout(const Duration(seconds: 14));
    } on TimeoutException {
      _log('Request timed out (model=$model)');
      return GeminiTranslationResult.failure(
        errorCategory: 'timeout',
        errorMessage: 'Gemini request timed out.',
        model: model,
      );
    } on http.ClientException catch (e) {
      final sanitized = _sanitize(e.message, apiKey);
      _log('HTTP client failure (web=$kIsWeb, model=$model): $sanitized');
      return GeminiTranslationResult.failure(
        errorCategory: 'network_error',
        errorMessage: kIsWeb
            ? 'Network or browser CORS error reaching Gemini API.'
            : 'Network error reaching Gemini API.',
        model: model,
      );
    } catch (e) {
      final sanitized = _sanitize(e.toString(), apiKey);
      _log('Unexpected request failure (model=$model): $sanitized');
      return GeminiTranslationResult.failure(
        errorCategory: 'network_error',
        errorMessage: 'Could not reach Gemini API: $sanitized',
        model: model,
      );
    }

    _log('Response received (model=$model, status=${response.statusCode})');

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final apiDetail = _extractApiError(response.body, apiKey);
      final mapped = _mapHttpError(response.statusCode, model, apiDetail);
      _log(
        'API error (model=$model, status=${response.statusCode}, category=${mapped.errorCategory}): ${mapped.errorMessage}',
      );
      return mapped;
    }

    try {
      final payload = jsonDecode(response.body) as Map<String, dynamic>;
      final candidates = payload['candidates'] as List<dynamic>?;
      final first = candidates?.isNotEmpty == true
          ? candidates!.first as Map<String, dynamic>
          : null;
      final content = first?['content'] as Map<String, dynamic>?;
      final parts = content?['parts'] as List<dynamic>?;
      var rawText = '';
      if (parts != null) {
        for (final part in parts.whereType<Map>()) {
          if (part['thought'] == true) continue;
          final candidateText = (part['text'] as String? ?? '').trim();
          if (candidateText.isNotEmpty) {
            rawText = candidateText;
            break;
          }
        }
      }
      if (rawText.isEmpty) {
        _log('Parse failed (model=$model): empty candidate text');
        return GeminiTranslationResult.failure(
          errorCategory: 'parse_error',
          errorMessage: 'Gemini returned an empty response.',
          model: model,
          statusCode: response.statusCode,
        );
      }

      final data = Map<String, dynamic>.from(jsonDecode(rawText) as Map);
      final language = (data['language'] as String? ?? '').toLowerCase();
      final translation = (data['translation'] as String? ?? '').trim();
      if (!['en', 'fr', 'de'].contains(language) ||
          translation.isEmpty ||
          translation.toLowerCase() == word.toLowerCase()) {
        _log(
          'Parse failed (model=$model): invalid language="$language" or empty translation',
        );
        return GeminiTranslationResult.failure(
          errorCategory: 'parse_error',
          errorMessage: 'Gemini returned an invalid Arabic translation.',
          model: model,
          statusCode: response.statusCode,
        );
      }

      final confidence = (data['confidence'] as String? ?? 'medium');
      _log(
        'Parse ok (model=$model, status=${response.statusCode}, lang=$language, confidence=$confidence)',
      );

      return GeminiTranslationResult.success(
        data: EnrichedWordResult(
          word: word,
          language: language,
          translation: translation,
          example: (data['example'] as String? ?? '').trim(),
          exampleAr: (data['example_ar'] as String? ?? '').trim(),
          confidence: confidence,
        ),
        model: model,
        statusCode: response.statusCode,
      );
    } catch (e) {
      final sanitized = _sanitize(e.toString(), apiKey);
      _log('JSON parse error (model=$model): $sanitized');
      return GeminiTranslationResult.failure(
        errorCategory: 'parse_error',
        errorMessage: 'Could not parse Gemini JSON response.',
        model: model,
        statusCode: response.statusCode,
      );
    }
  }

  String _extractApiError(String body, String apiKey) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['error'] is Map) {
        final msg = (decoded['error'] as Map)['message']?.toString() ?? '';
        return _sanitize(msg.trim(), apiKey);
      }
    } catch (_) {}
    return '';
  }

  GeminiTranslationResult _mapHttpError(
    int status,
    String model,
    String detail,
  ) {
    final suffix = detail.isNotEmpty ? ': $detail' : '';
    switch (status) {
      case 400:
        return GeminiTranslationResult.failure(
          errorCategory: 'bad_request',
          errorMessage: 'Gemini request rejected (HTTP 400)$suffix',
          model: model,
          statusCode: status,
        );
      case 401:
      case 403:
        return GeminiTranslationResult.failure(
          errorCategory: 'auth_error',
          errorMessage: 'Gemini API key rejected (HTTP $status)$suffix',
          model: model,
          statusCode: status,
        );
      case 404:
        return GeminiTranslationResult.failure(
          errorCategory: 'model_not_found',
          errorMessage: 'Gemini model "$model" unavailable (HTTP 404)$suffix',
          model: model,
          statusCode: status,
        );
      case 429:
        return GeminiTranslationResult.failure(
          errorCategory: 'rate_limit',
          errorMessage: 'Gemini rate limit or quota exceeded (HTTP 429).',
          model: model,
          statusCode: status,
        );
      default:
        return GeminiTranslationResult.failure(
          errorCategory: 'http_error',
          errorMessage: 'Gemini API error (HTTP $status)$suffix',
          model: model,
          statusCode: status,
        );
    }
  }

  String _sanitize(String input, String apiKey) {
    var out = input;
    if (apiKey.isNotEmpty) {
      out = out.replaceAll(apiKey, '[REDACTED]');
      out = out.replaceAll(Uri.encodeQueryComponent(apiKey), '[REDACTED]');
    }
    return out.replaceAll(RegExp(r'key=[^&\s]+'), 'key=[REDACTED]');
  }

  void _log(String message) {
    if (kDebugMode) {
      debugPrint('[Gemini] $message');
    }
  }
}
