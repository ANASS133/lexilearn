import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_tts/flutter_tts.dart';

import '../constants/languages.dart';
import 'lexical_enrichment_service.dart';

class TtsResult {
  const TtsResult({
    required this.success,
    this.message,
    this.usedSlow = false,
    this.usedHumanAudio = false,
  });
  final bool success;
  final String? message;
  final bool usedSlow;
  final bool usedHumanAudio;
}

/// High-clarity text-to-speech service using neural/enhanced platform voices
/// via `flutter_tts`.
///
/// - Automatically prefers Google TTS engine on Android and neural/network/
///   enhanced voices (`*-network`, `*-wavenet`, `natural`, `neural`, `enhanced`)
///   over robotic legacy voices.
/// - Normalizes speech rate across Android/iOS (`0.52` ≈ natural clear speech)
///   and Web (`0.92` ≈ natural clear speech).
/// - Supports a `slow: true` mode so tapping the speaker twice in a row plays
///   a slower, articulated pronunciation (`0.38`) for difficult words.
class TtsService {
  TtsService() {
    _tts.setCompletionHandler(() {
      _isSpeaking = false;
    });
    _tts.setCancelHandler(() {
      _isSpeaking = false;
    });
    _tts.setErrorHandler((_) {
      _isSpeaking = false;
    });
  }

  final FlutterTts _tts = FlutterTts();
  static const MethodChannel _nativeChannel = MethodChannel('lexilearn/native');
  bool _isSpeaking = false;
  bool _engineConfigured = false;
  double _speechRate = 0.52;
  String? _lastSpokenText;
  DateTime? _lastSpokenAt;
  bool _lastWasSlow = false;
  final Map<String, Map<String, String>> _bestVoiceCache = {};

  bool get isSpeaking => _isSpeaking;

  Future<void> setSpeechRate(double rate) async {
    _speechRate = rate.clamp(0.25, 1.0);
  }

  Future<void> stop() async {
    try {
      await _tts.stop();
      if (!kIsWeb) {
        await _nativeChannel.invokeMethod('stopAudio');
      }
    } catch (_) {
      // Ignore stop errors on unsupported platforms.
    } finally {
      _isSpeaking = false;
    }
  }

  /// Plays a specific remote human pronunciation audio URL (used for US/UK/Alt
  /// pronunciation selector pills).
  Future<bool> playAudioUrl(String url) async {
    if (kIsWeb || url.trim().isEmpty) return false;
    try {
      if (_isSpeaking) {
        await _tts.stop();
      }
      final played = await _nativeChannel.invokeMethod<bool>(
        'playAudioUrl',
        {'url': url.trim()},
      );
      return played == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _ensureEngineConfigured() async {
    if (_engineConfigured) return;
    _engineConfigured = true;
    if (!kIsWeb) {
      try {
        final engines = await _tts.getEngines;
        if (engines is List) {
          final googleEngine = engines
              .map((e) => e.toString())
              .firstWhere(
                (e) => e.toLowerCase().contains('google'),
                orElse: () => '',
              );
          if (googleEngine.isNotEmpty) {
            await _tts.setEngine(googleEngine);
            // Allow Android TTS binder (notably Samsung One UI) to reconnect.
            await Future<void>.delayed(const Duration(milliseconds: 120));
          }
        }
      } catch (_) {}
      try {
        await _tts.awaitSpeakCompletion(true);
      } catch (_) {}
    }
  }

  /// Selects the highest-quality installed voice for [lang] (preferring
  /// neural, network, wavenet, natural, or enhanced voices).
  Future<void> _selectBestVoice(LexiLanguage lang) async {
    final cached = _bestVoiceCache[lang.code];
    if (cached != null) {
      try {
        await _tts.setVoice(cached);
        return;
      } catch (_) {}
    }

    try {
      final rawVoices = await _tts.getVoices;
      if (rawVoices is! List || rawVoices.isEmpty) return;

      final prefix = lang.code.toLowerCase();
      final preferredLocale = lang.ttsLocale.toLowerCase();
      Map<String, String>? bestVoice;
      int bestScore = -999;

      for (final item in rawVoices) {
        if (item is! Map) continue;
        final name = (item['name'] ?? '').toString();
        final locale = (item['locale'] ?? '').toString();
        if (name.isEmpty || locale.isEmpty) continue;

        final lowerLocale = locale.toLowerCase().replaceAll('_', '-');
        if (!lowerLocale.startsWith(prefix)) continue;

        final lowerName = name.toLowerCase();
        int score = 0;

        if (lowerLocale == preferredLocale) score += 20;
        if (lowerName.contains('natural') || lowerName.contains('neural')) {
          score += 50;
        }
        if (lowerName.contains('wavenet') || lowerName.contains('studio')) {
          score += 45;
        }
        if (lowerName.contains('network') || lowerName.contains('online')) {
          score += 35;
        }
        if (lowerName.contains('enhanced') || lowerName.contains('premium')) {
          score += 30;
        }
        if (lowerName.contains('google') || lowerName.contains('microsoft')) {
          score += 15;
        }
        if (lowerName.contains('compact') || lowerName.contains('espeak')) {
          score -= 40;
        }

        if (score > bestScore) {
          bestScore = score;
          bestVoice = {'name': name, 'locale': locale};
        }
      }

      if (bestVoice != null) {
        _bestVoiceCache[lang.code] = bestVoice;
        await _tts.setVoice(bestVoice);
      }
    } catch (_) {}
  }

  /// Speaks [text] in [languageCode].
  ///
  /// If the user taps pronounce on the exact same word within 4 seconds, it
  /// automatically alternates between normal clear speed and slow articulated
  /// speed (`slow` toggle) so tricky syllables are easy to hear.
  Future<TtsResult> speak(
    String text,
    String languageCode, {
    bool? slow,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      return const TtsResult(
        success: false,
        message: 'Nothing to pronounce.',
      );
    }

    final now = DateTime.now();
    final isRepeatTap = _lastSpokenText == trimmed &&
        _lastSpokenAt != null &&
        now.difference(_lastSpokenAt!).inSeconds < 4;
    final useSlow = slow ?? (isRepeatTap && !_lastWasSlow);

    _lastSpokenText = trimmed;
    _lastSpokenAt = now;
    _lastWasSlow = useSlow;

    final lang = SupportedLanguages.byCode(languageCode);
    try {
      // 1. Try real human native audio (Free Dictionary API / Wiktionary) on
      //    normal speed for single words before falling back to Neural TTS.
      if (!useSlow && !kIsWeb && !trimmed.contains(' ')) {
        final audioUrl = await LexicalEnrichmentService.instance
            .resolveHumanAudioUrl(trimmed, lang.code);
        if (audioUrl != null && audioUrl.isNotEmpty) {
          try {
            if (_isSpeaking) {
              await _tts.stop();
            }
            final played = await _nativeChannel.invokeMethod<bool>(
              'playAudioUrl',
              {'url': audioUrl},
            );
            if (played == true) {
              return const TtsResult(
                success: true,
                usedSlow: false,
                usedHumanAudio: true,
              );
            }
          } catch (_) {}
        }
      }

      await _ensureEngineConfigured();
      if (_isSpeaking) {
        await _tts.stop();
      }

      // On Web, speechSynthesis rate 1.0 is normal; on Android/iOS flutter_tts,
      // 0.5 is normal (1.0 is 2x speed). Normalize automatically:
      final double effectiveRate;
      if (kIsWeb) {
        effectiveRate = useSlow ? 0.72 : 0.92;
      } else {
        final baseNative =
            (_speechRate <= 0.46) ? 0.52 : _speechRate.clamp(0.45, 0.65);
        effectiveRate = useSlow ? 0.38 : baseNative;
      }

      await _tts.setVolume(1.0);
      await _tts.setPitch(1.0);
      await _tts.setSpeechRate(effectiveRate);

      final isAvailable = await _tts.isLanguageAvailable(lang.ttsLocale);
      if (isAvailable == false) {
        final shortAvailable = await _tts.isLanguageAvailable(lang.code);
        if (shortAvailable == false) {
          return TtsResult(
            success: false,
            message:
                'No ${lang.name} voice is installed on this device. Install ${lang.name} in Android Settings → Text-to-speech output.',
          );
        }
        await _tts.setLanguage(lang.code);
      } else {
        await _tts.setLanguage(lang.ttsLocale);
      }

      await _selectBestVoice(lang);

      _isSpeaking = true;
      await _tts.speak(trimmed);
      return TtsResult(success: true, usedSlow: useSlow);
    } catch (_) {
      _isSpeaking = false;
      return TtsResult(
        success: false,
        message:
            'Pronunciation is unavailable for ${lang.name} on this device.',
      );
    }
  }

  void dispose() {
    _tts.stop();
  }
}
