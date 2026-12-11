import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../utils/text_normalizer.dart';

class LexicalDefinitionItem {
  const LexicalDefinitionItem({
    required this.definition,
    this.example,
  });

  final String definition;
  final String? example;
}

class LexicalMeaning {
  const LexicalMeaning({
    required this.partOfSpeech,
    required this.definitions,
    this.synonyms = const [],
    this.antonyms = const [],
  });

  final String partOfSpeech;
  final List<LexicalDefinitionItem> definitions;
  final List<String> synonyms;
  final List<String> antonyms;
}

class AlternativePronunciation {
  const AlternativePronunciation({
    required this.label,
    required this.url,
    this.ipa,
  });

  final String label;
  final String url;
  final String? ipa;
}

/// Metadata fetched from free open lexical APIs (Free Dictionary API,
/// Wiktionary REST API, and Tatoeba Open Corpus API).
class LexicalInsights {
  const LexicalInsights({
    this.ipa,
    this.partOfSpeech,
    this.genderOrArticle,
    this.humanAudioUrl,
    this.alternativePronunciations = const [],
    this.meanings = const [],
    this.synonyms = const [],
    this.antonyms = const [],
    this.tatoebaExamples = const [],
  });

  final String? ipa;
  final String? partOfSpeech;
  final String? genderOrArticle;
  final String? humanAudioUrl;
  final List<AlternativePronunciation> alternativePronunciations;
  final List<LexicalMeaning> meanings;
  final List<String> synonyms;
  final List<String> antonyms;
  final List<({String sentence, String? arabic})> tatoebaExamples;

  bool get hasAnyData =>
      (ipa != null && ipa!.isNotEmpty) ||
      (partOfSpeech != null && partOfSpeech!.isNotEmpty) ||
      (genderOrArticle != null && genderOrArticle!.isNotEmpty) ||
      (humanAudioUrl != null && humanAudioUrl!.isNotEmpty) ||
      alternativePronunciations.isNotEmpty ||
      meanings.isNotEmpty ||
      synonyms.isNotEmpty ||
      antonyms.isNotEmpty ||
      tatoebaExamples.isNotEmpty;

  /// Picks the clearest primary definition for definition challenges.
  ({String definition, String? partOfSpeech})? get primaryDefinition {
    for (final m in meanings) {
      for (final d in m.definitions) {
        if (d.definition.trim().isNotEmpty) {
          return (
            definition: d.definition.trim(),
            partOfSpeech: m.partOfSpeech.isNotEmpty ? m.partOfSpeech : null,
          );
        }
      }
    }
    return null;
  }

  /// Collects all unique example sentences from Tatoeba and dictionary
  /// definitions so contextual exercises can rotate through unseen sentences.
  List<String> get allExampleSentences {
    final seen = <String>{};
    final out = <String>[];
    void addSentence(String? raw) {
      final cleaned = raw?.trim() ?? '';
      if (cleaned.length < 12) return;
      final key = cleaned.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
      if (seen.add(key)) {
        out.add(cleaned);
      }
    }

    for (final t in tatoebaExamples) {
      addSentence(t.sentence);
    }
    for (final m in meanings) {
      for (final d in m.definitions) {
        addSentence(d.example);
      }
    }
    return out;
  }
}

/// Integrates 100% free, zero-key open linguistic APIs:
/// 1. **Free Dictionary API (`api.dictionaryapi.dev`)**: Multiple meanings,
///    per-meaning examples, synonyms, antonyms, IPA phonetics, and multiple
///    studio `.mp3` human audio accents (US/UK/AU).
/// 2. **Wiktionary REST API (`en.wiktionary.org/api/rest_v1`)**:
///    Real native speaker `.ogg`/`.mp3` recordings and definitions for English,
///    French, and German.
/// 3. **Tatoeba Open Corpus (`tatoeba.org/en/api_v0/search`)**: Verified
///    bilingual example sentences (`en/fr/de -> ar`).
class LexicalEnrichmentService {
  LexicalEnrichmentService._();

  static final LexicalEnrichmentService instance = LexicalEnrichmentService._();

  static const Map<String, String> _requestHeaders = {
    'User-Agent': 'LexiLearn/1.0 (Android)',
  };

  final Map<String, LexicalInsights> _cache = {};
  final Map<String, String?> _audioCache = {};

  /// Resolves a direct human native-speaker audio URL (`.mp3` or `.ogg`) for a
  /// single word or short 2-word term, or `null` if unavailable.
  Future<String?> resolveHumanAudioUrl(String word, String language) async {
    final cleaned = TextNormalizer.cleanWord(word);
    if (cleaned.isEmpty || cleaned.split(RegExp(r'\s+')).length > 2) {
      return null;
    }
    final cacheKey = '$language:${cleaned.toLowerCase()}';
    if (_audioCache.containsKey(cacheKey)) {
      return _audioCache[cacheKey];
    }
    final cachedInsights = _cache[cacheKey];
    if (cachedInsights != null) {
      _audioCache[cacheKey] = cachedInsights.humanAudioUrl;
      return cachedInsights.humanAudioUrl;
    }

    final headWord = _stripLeadingArticle(cleaned);
    if (headWord.isEmpty || headWord.contains(' ')) {
      _audioCache[cacheKey] = null;
      return null;
    }

    String? audioUrl;
    const quickTimeout = Duration(milliseconds: 2200);
    if (language == 'en') {
      final dictData = await _queryFreeDictionaryApi(
        headWord,
        timeout: quickTimeout,
      );
      audioUrl = dictData.audioUrl;
    }
    if (audioUrl == null) {
      final wiktAudio = await _queryWiktionaryAudioList(
        headWord,
        language,
        timeout: quickTimeout,
      );
      if (wiktAudio.isNotEmpty) {
        audioUrl = wiktAudio.first.url;
      }
    }

    _audioCache[cacheKey] = audioUrl;
    return audioUrl;
  }

  /// Fetches IPA phonetics, part of speech, grammatical article/gender hint,
  /// multiple meanings + examples, synonyms, antonyms, alternative human
  /// pronunciations, and Tatoeba bilingual corpus examples.
  Future<LexicalInsights> fetchInsights(String word, String language) async {
    final cleaned = TextNormalizer.cleanWord(word);
    final cacheKey = '$language:${cleaned.toLowerCase()}';
    final existing = _cache[cacheKey];
    if (existing != null) return existing;

    final detectedArticle = _extractLeadingArticleOrGender(cleaned, language);
    final headWord = _stripLeadingArticle(cleaned);

    String? ipa;
    String? pos;
    String? audioUrl;
    List<AlternativePronunciation> altAudio = [];
    List<LexicalMeaning> meanings = [];
    final allSynonyms = <String>[];
    final allAntonyms = <String>[];

    final tatoebaFuture = _queryTatoebaExamples(headWord, language);
    final wiktAudioFuture = !headWord.contains(' ')
        ? _queryWiktionaryAudioList(headWord, language)
        : Future.value(const <AlternativePronunciation>[]);
    final dictFuture = (language == 'en' && !headWord.contains(' '))
        ? _queryFreeDictionaryApi(headWord)
        : Future.value(null);

    final dictData = await dictFuture;
    if (dictData != null) {
      ipa = dictData.ipa;
      pos = dictData.partOfSpeech;
      audioUrl = dictData.audioUrl;
      altAudio = List.of(dictData.altAudio);
      meanings = List.of(dictData.meanings);
      allSynonyms.addAll(dictData.synonyms);
      allAntonyms.addAll(dictData.antonyms);
    }

    final wiktDefFuture = (!headWord.contains(' ') && meanings.isEmpty)
        ? _queryWiktionaryDefinitions(headWord, language)
        : Future.value(const <LexicalMeaning>[]);

    final wiktAudio = await wiktAudioFuture;
    final wiktMeanings = await wiktDefFuture;

    if (!headWord.contains(' ')) {
      if (audioUrl == null && wiktAudio.isNotEmpty) {
        audioUrl = wiktAudio.first.url;
      }
      if (altAudio.isEmpty && wiktAudio.isNotEmpty) {
        altAudio = List.of(wiktAudio);
      } else if (wiktAudio.isNotEmpty) {
        final seenUrls = altAudio.map((a) => a.url).toSet();
        for (final wa in wiktAudio) {
          if (seenUrls.add(wa.url)) {
            altAudio.add(wa);
          }
        }
      }

      if (meanings.isEmpty && wiktMeanings.isNotEmpty) {
        meanings = wiktMeanings;
        pos ??= wiktMeanings.first.partOfSpeech;
      }
    }

    final tatoeba = await tatoebaFuture;

    final insights = LexicalInsights(
      ipa: ipa,
      partOfSpeech: pos,
      genderOrArticle: detectedArticle,
      humanAudioUrl: audioUrl,
      alternativePronunciations: altAudio.take(4).toList(),
      meanings: meanings.take(4).toList(),
      synonyms: _dedupeKeepOrder(allSynonyms).take(8).toList(),
      antonyms: _dedupeKeepOrder(allAntonyms).take(6).toList(),
      tatoebaExamples: tatoeba,
    );

    _cache[cacheKey] = insights;
    _audioCache[cacheKey] = audioUrl;
    return insights;
  }

  List<String> _dedupeKeepOrder(List<String> items) {
    final seen = <String>{};
    final out = <String>[];
    for (final raw in items) {
      final cleaned = raw.trim();
      if (cleaned.isEmpty) continue;
      if (seen.add(cleaned.toLowerCase())) {
        out.add(cleaned);
      }
    }
    return out;
  }

  String? _extractLeadingArticleOrGender(String word, String language) {
    final lower = word.toLowerCase().trim();
    if (language == 'de') {
      if (lower.startsWith('der ')) return 'der (masc.)';
      if (lower.startsWith('die ')) return 'die (fem.)';
      if (lower.startsWith('das ')) return 'das (neut.)';
      if (RegExp(r'(ung|heit|keit|schaft|ion|tät|ik)$').hasMatch(lower)) {
        return 'die (fem.)';
      }
      if (RegExp(r'(chen|lein|ment|tum)$').hasMatch(lower)) {
        return 'das (neut.)';
      }
    } else if (language == 'fr') {
      if (lower.startsWith('le ') || lower.startsWith('un ')) {
        return 'le / un (masc.)';
      }
      if (lower.startsWith('la ') || lower.startsWith('une ')) {
        return 'la / une (fém.)';
      }
      if (RegExp(r'(tion|sion|té|ure|ade|ance|ence)$').hasMatch(lower)) {
        return 'la (fém.)';
      }
      if (RegExp(r'(age|ment|isme|eau)$').hasMatch(lower)) {
        return 'le (masc.)';
      }
    }
    return null;
  }

  String _stripLeadingArticle(String word) {
    return word
        .replaceFirst(
          RegExp(
            r"^(?:the|a|an|le|la|les|un|une|des|du|l'|d'|der|die|das|ein|eine)\s+",
            caseSensitive: false,
          ),
          '',
        )
        .trim();
  }

  String _labelFromAudioUrl(String url, int index) {
    final lower = url.toLowerCase();
    if (lower.contains('-us.')) return 'US';
    if (lower.contains('-uk.') || lower.contains('-gb.')) return 'UK';
    if (lower.contains('-au.')) return 'AU';
    if (lower.contains('-ca.')) return 'CA';
    if (lower.contains('fr-paris')) return 'Paris';
    if (lower.contains('fr-')) return 'FR ${index + 1}';
    if (lower.contains('de-at')) return 'AT';
    if (lower.contains('de-ch')) return 'CH';
    if (lower.contains('de-')) return 'DE ${index + 1}';
    return 'Audio ${index + 1}';
  }

  Future<
      ({
        String? ipa,
        String? partOfSpeech,
        String? audioUrl,
        List<AlternativePronunciation> altAudio,
        List<LexicalMeaning> meanings,
        List<String> synonyms,
        List<String> antonyms,
      })> _queryFreeDictionaryApi(
    String word, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    try {
      final uri = Uri.https(
        'api.dictionaryapi.dev',
        '/api/v2/entries/en/${Uri.encodeComponent(word.toLowerCase())}',
      );
      final resp =
          await http.get(uri, headers: _requestHeaders).timeout(timeout);
      if (resp.statusCode != 200) {
        return (
          ipa: null,
          partOfSpeech: null,
          audioUrl: null,
          altAudio: const <AlternativePronunciation>[],
          meanings: const <LexicalMeaning>[],
          synonyms: const <String>[],
          antonyms: const <String>[],
        );
      }
      final decoded = jsonDecode(resp.body);
      if (decoded is! List || decoded.isEmpty) {
        return (
          ipa: null,
          partOfSpeech: null,
          audioUrl: null,
          altAudio: const <AlternativePronunciation>[],
          meanings: const <LexicalMeaning>[],
          synonyms: const <String>[],
          antonyms: const <String>[],
        );
      }

      String? ipa;
      String? primaryAudio;
      final altAudio = <AlternativePronunciation>[];
      final seenAudioUrls = <String>{};
      final meanings = <LexicalMeaning>[];
      final allSynonyms = <String>[];
      final allAntonyms = <String>[];

      for (final entryRaw in decoded.whereType<Map>()) {
        final topPhonetic = (entryRaw['phonetic'] as String?)?.trim();
        if ((ipa == null || ipa.isEmpty) &&
            topPhonetic != null &&
            topPhonetic.isNotEmpty) {
          ipa = topPhonetic;
        }

        final phonetics = entryRaw['phonetics'];
        if (phonetics is List) {
          for (final p in phonetics.whereType<Map>()) {
            final text = (p['text'] as String?)?.trim();
            final audio = (p['audio'] as String?)?.trim();
            if ((ipa == null || ipa.isEmpty) &&
                text != null &&
                text.isNotEmpty) {
              ipa = text;
            }
            if (audio != null &&
                audio.startsWith('https://') &&
                seenAudioUrls.add(audio)) {
              altAudio.add(
                AlternativePronunciation(
                  label: _labelFromAudioUrl(audio, altAudio.length),
                  url: audio,
                  ipa: (text != null && text.isNotEmpty) ? text : null,
                ),
              );
              if (primaryAudio == null || audio.contains('-us.mp3')) {
                primaryAudio = audio;
              }
            }
          }
        }

        final rawMeanings = entryRaw['meanings'];
        if (rawMeanings is List) {
          for (final m in rawMeanings.whereType<Map>()) {
            final pos = (m['partOfSpeech'] as String?)?.trim() ?? '';
            final mSyn = <String>[];
            final mAnt = <String>[];
            if (m['synonyms'] is List) {
              for (final s in m['synonyms'] as List) {
                mSyn.add(s.toString());
              }
            }
            if (m['antonyms'] is List) {
              for (final a in m['antonyms'] as List) {
                mAnt.add(a.toString());
              }
            }

            final defItems = <LexicalDefinitionItem>[];
            final rawDefs = m['definitions'];
            if (rawDefs is List) {
              for (final d in rawDefs.whereType<Map>()) {
                final defText = (d['definition'] as String?)?.trim() ?? '';
                if (defText.isEmpty) continue;
                final exText = (d['example'] as String?)?.trim();
                defItems.add(
                  LexicalDefinitionItem(
                    definition: defText,
                    example: (exText != null && exText.isNotEmpty)
                        ? exText
                        : null,
                  ),
                );
                if (d['synonyms'] is List) {
                  for (final s in d['synonyms'] as List) {
                    mSyn.add(s.toString());
                  }
                }
                if (d['antonyms'] is List) {
                  for (final a in d['antonyms'] as List) {
                    mAnt.add(a.toString());
                  }
                }
                if (defItems.length >= 3) break;
              }
            }

            allSynonyms.addAll(mSyn);
            allAntonyms.addAll(mAnt);
            if (defItems.isNotEmpty) {
              meanings.add(
                LexicalMeaning(
                  partOfSpeech: pos,
                  definitions: defItems,
                  synonyms: _dedupeKeepOrder(mSyn),
                  antonyms: _dedupeKeepOrder(mAnt),
                ),
              );
            }
          }
        }
      }

      return (
        ipa: ipa,
        partOfSpeech: meanings.isNotEmpty ? meanings.first.partOfSpeech : null,
        audioUrl: primaryAudio ?? (altAudio.isNotEmpty ? altAudio.first.url : null),
        altAudio: altAudio,
        meanings: meanings,
        synonyms: allSynonyms,
        antonyms: allAntonyms,
      );
    } catch (_) {
      return (
        ipa: null,
        partOfSpeech: null,
        audioUrl: null,
        altAudio: const <AlternativePronunciation>[],
        meanings: const <LexicalMeaning>[],
        synonyms: const <String>[],
        antonyms: const <String>[],
      );
    }
  }

  Future<List<AlternativePronunciation>> _queryWiktionaryAudioList(
    String word,
    String language, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    try {
      final uri = Uri.https(
        'en.wiktionary.org',
        '/api/rest_v1/page/media-list/${Uri.encodeComponent(word)}',
      );
      final resp =
          await http.get(uri, headers: _requestHeaders).timeout(timeout);
      if (resp.statusCode != 200) return const [];
      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final items = decoded['items'];
      if (items is! List) return const [];

      final langPrefix = switch (language) {
        'fr' => 'fr-',
        'de' => 'de-',
        _ => 'en-',
      };

      final matching = <AlternativePronunciation>[];
      final fallback = <AlternativePronunciation>[];

      for (final item in items.whereType<Map>()) {
        if (item['type'] != 'audio') continue;
        final title = (item['title'] ?? '').toString().toLowerCase();
        final original = item['original'];
        String? src;
        if (original is Map && original['source'] is String) {
          src = original['source'] as String;
        }
        if (src == null || src.isEmpty) continue;
        if (src.startsWith('//')) src = 'https:$src';

        if (title.contains(langPrefix)) {
          matching.add(
            AlternativePronunciation(
              label: _labelFromAudioUrl(title, matching.length),
              url: src,
            ),
          );
        } else {
          fallback.add(
            AlternativePronunciation(
              label: _labelFromAudioUrl(title, fallback.length),
              url: src,
            ),
          );
        }
      }
      return matching.isNotEmpty ? matching : fallback;
    } catch (_) {
      return const [];
    }
  }

  String _stripHtml(String input) {
    return input
        .replaceAll(RegExp(r'<[^>]*>'), ' ')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  Future<List<LexicalMeaning>> _queryWiktionaryDefinitions(
    String word,
    String language,
  ) async {
    try {
      final uri = Uri.https(
        'en.wiktionary.org',
        '/api/rest_v1/page/definition/${Uri.encodeComponent(word)}',
      );
      final resp = await http
          .get(uri, headers: _requestHeaders)
          .timeout(const Duration(seconds: 3));
      if (resp.statusCode != 200) return const [];
      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final sections = decoded[language];
      if (sections is! List || sections.isEmpty) return const [];

      final meanings = <LexicalMeaning>[];
      for (final sec in sections.whereType<Map>()) {
        final pos = (sec['partOfSpeech'] as String?)?.trim() ?? '';
        final defsRaw = sec['definitions'];
        if (defsRaw is! List) continue;
        final defItems = <LexicalDefinitionItem>[];
        for (final d in defsRaw.whereType<Map>()) {
          final defText = _stripHtml((d['definition'] as String?) ?? '');
          if (defText.isEmpty) continue;
          String? exampleText;
          final parsedExamples = d['parsedExamples'];
          if (parsedExamples is List && parsedExamples.isNotEmpty) {
            final firstEx = parsedExamples.first;
            if (firstEx is Map) {
              final cleanedEx = _stripHtml((firstEx['example'] as String?) ?? '');
              if (cleanedEx.isNotEmpty) exampleText = cleanedEx;
            }
          }
          defItems.add(
            LexicalDefinitionItem(
              definition: defText,
              example: exampleText,
            ),
          );
          if (defItems.length >= 3) break;
        }
        if (defItems.isNotEmpty) {
          meanings.add(
            LexicalMeaning(
              partOfSpeech: pos,
              definitions: defItems,
            ),
          );
        }
      }
      return meanings;
    } catch (_) {
      return const [];
    }
  }

  Future<List<({String sentence, String? arabic})>> _queryTatoebaExamples(
    String word,
    String language,
  ) async {
    if (word.split(RegExp(r'\s+')).length > 3) return const [];
    final iso3 = switch (language) {
      'fr' => 'fra',
      'de' => 'deu',
      _ => 'eng',
    };
    try {
      final uri = Uri.https(
        'tatoeba.org',
        '/en/api_v0/search',
        {
          'from': iso3,
          'to': 'ara',
          'query': word,
        },
      );
      final resp = await http
          .get(uri, headers: _requestHeaders)
          .timeout(const Duration(seconds: 3));
      if (resp.statusCode != 200) return const [];
      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final results = decoded['results'];
      if (results is! List) return const [];

      final out = <({String sentence, String? arabic})>[];
      for (final r in results.whereType<Map>()) {
        final text = (r['text'] as String?)?.trim() ?? '';
        if (text.isEmpty || text.length > 140) continue;
        String? arabic;
        final translations = r['translations'];
        if (translations is List) {
          for (final group in translations) {
            if (group is List) {
              for (final tr in group.whereType<Map>()) {
                if (tr['lang'] == 'ara') {
                  final candidate = (tr['text'] as String?)?.trim();
                  if (candidate != null && candidate.isNotEmpty) {
                    arabic = candidate;
                    break;
                  }
                }
              }
            }
            if (arabic != null) break;
          }
        }
        out.add((sentence: text, arabic: arabic));
        if (out.length >= 6) break;
      }
      return out;
    } catch (_) {
      return const [];
    }
  }
}
