/// Text normalization and input validation helpers matching
/// `browser-extension/model.js`.
class TextNormalizer {
  TextNormalizer._();

  static final RegExp _whitespaceRegex = RegExp(r'\s+');
  static final RegExp _httpUrlRegex = RegExp(r'^https?://', caseSensitive: false);

  /// Trims, collapses internal whitespace, and lowercases for duplicate detection.
  static String normalizeWord(String input) {
    return input.trim().replaceAll(_whitespaceRegex, ' ').toLowerCase();
  }

  /// Cleans display text by trimming and collapsing repeated whitespace.
  static String cleanWord(String input) {
    return input.trim().replaceAll(_whitespaceRegex, ' ');
  }

  /// Validates a vocabulary word (non-empty, <= 200 chars).
  static String? validateWord(String? value) {
    final cleaned = cleanWord(value ?? '');
    if (cleaned.isEmpty) {
      return 'Enter a word or short phrase.';
    }
    if (cleaned.length > 200) {
      return 'Word or phrase must be 200 characters or fewer.';
    }
    return null;
  }

  /// Validates an optional source URL (must start with http:// or https://).
  static String? validateSourceUrl(String? value) {
    final trimmed = (value ?? '').trim();
    if (trimmed.isEmpty) return null;
    if (!_httpUrlRegex.hasMatch(trimmed)) {
      return 'Source URL must start with https:// or http://';
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasAuthority) {
      return 'Enter a valid URL.';
    }
    if (trimmed.length > 4000) {
      return 'URL is too long.';
    }
    return null;
  }
}
