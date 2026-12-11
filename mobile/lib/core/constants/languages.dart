/// Supported vocabulary and translation languages, aligned with the
/// LexiLearn Browser Extension (`model.js`).
class LexiLanguage {
  const LexiLanguage({
    required this.code,
    required this.name,
    required this.nativeName,
    required this.ttsLocale,
  });

  final String code;
  final String name;
  final String nativeName;
  final String ttsLocale;
}

class SupportedLanguages {
  SupportedLanguages._();

  static const LexiLanguage english = LexiLanguage(
    code: 'en',
    name: 'English',
    nativeName: 'English',
    ttsLocale: 'en-US',
  );

  static const LexiLanguage french = LexiLanguage(
    code: 'fr',
    name: 'French',
    nativeName: 'Français',
    ttsLocale: 'fr-FR',
  );

  static const LexiLanguage german = LexiLanguage(
    code: 'de',
    name: 'German',
    nativeName: 'Deutsch',
    ttsLocale: 'de-DE',
  );

  static const LexiLanguage arabic = LexiLanguage(
    code: 'ar',
    name: 'Arabic',
    nativeName: 'العربية',
    ttsLocale: 'ar-SA',
  );

  /// Primary learning languages supported across Mobile and Browser Extension.
  static const List<LexiLanguage> learning = [english, french, german];

  /// Supported translation target languages.
  static const List<LexiLanguage> translationTargets = [
    english,
    french,
    german,
    arabic,
  ];

  static final Map<String, LexiLanguage> _byCode = {
    for (final lang in translationTargets) lang.code: lang,
  };

  static LexiLanguage byCode(String code) {
    return _byCode[code.toLowerCase()] ?? english;
  }

  static bool isLearningLanguage(String code) {
    return code == 'en' || code == 'fr' || code == 'de';
  }

  static bool isTranslationLanguage(String code) {
    return _byCode.containsKey(code.toLowerCase());
  }
}
