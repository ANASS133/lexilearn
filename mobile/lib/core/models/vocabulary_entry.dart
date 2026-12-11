import 'dart:math';

import '../utils/text_normalizer.dart';

/// Synchronization state of a local vocabulary entry.
enum SyncStatus {
  pending,
  synced,
  failed,
  conflict;

  static SyncStatus fromString(String? value) {
    switch (value) {
      case 'synced':
        return SyncStatus.synced;
      case 'failed':
        return SyncStatus.failed;
      case 'conflict':
        return SyncStatus.conflict;
      case 'pending':
      default:
        return SyncStatus.pending;
    }
  }
}

/// Evidence-based mastery stage of a vocabulary entry.
///
/// A word is never marked as mature or mastered merely because its translation
/// was viewed; it must progress through spaced-repetition intervals with
/// demonstrated active recall.
enum WordMasteryState {
  newWord('New'),
  learning('Learning'),
  reviewing('Reviewing'),
  mature('Mature');

  const WordMasteryState(this.label);
  final String label;
}

/// Vocabulary entry compatible with the LexiLearn Browser Extension schema
/// (`extension/model.js`) and Supabase `public.vocabulary` table.
class VocabularyEntry {
  const VocabularyEntry({
    required this.id,
    required this.word,
    required this.language,
    required this.translation,
    required this.translationLanguage,
    this.example = '',
    this.notes = '',
    this.sourceUrl = '',
    this.sourceTitle = '',
    required this.createdAt,
    required this.updatedAt,
    this.reviewCount = 0,
    this.repetitions = 0,
    this.intervalDays = 0,
    this.easeFactor = 2.5,
    required this.nextReviewAt,
    this.lastReviewedAt,
    this.syncStatus = SyncStatus.pending,
    this.deleted = false,
    this.serverVersion = 0,
    this.userId,
  });

  final String id;
  final String word;
  final String language;
  final String translation;
  final String translationLanguage;
  final String example;
  final String notes;
  final String sourceUrl;
  final String sourceTitle;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int reviewCount;
  final int repetitions;
  final double intervalDays;
  final double easeFactor;
  final DateTime nextReviewAt;
  final DateTime? lastReviewedAt;
  final SyncStatus syncStatus;
  final bool deleted;
  final int serverVersion;
  final String? userId;

  String get normalizedWord => TextNormalizer.normalizeWord(word);

  bool isDue([DateTime? reference]) {
    if (deleted) return false;
    final now = reference ?? DateTime.now().toUtc();
    return !nextReviewAt.isAfter(now);
  }

  /// Overdue means the word has been reviewed at least once and its scheduled
  /// review time has already passed by more than 6 hours (or is in a short
  /// relearning lapse).
  bool isOverdue([DateTime? reference]) {
    if (deleted || reviewCount == 0) return false;
    final now = reference ?? DateTime.now().toUtc();
    if (nextReviewAt.isAfter(now)) return false;
    if (repetitions == 0 || intervalDays < 1) return true;
    return now.difference(nextReviewAt).inHours >= 6;
  }

  /// Mastery classification based on demonstrated retrieval history:
  /// - `newWord`: never reviewed (`reviewCount == 0`)
  /// - `learning`: in initial acquisition or relearning (`repetitions < 2` or `intervalDays < 3`)
  /// - `reviewing`: consolidating in medium-term memory (`repetitions >= 2`, `3 <= intervalDays < 21`)
  /// - `mature`: strong long-term interval (`repetitions >= 4`, `intervalDays >= 21`, `easeFactor >= 2.0`)
  WordMasteryState get masteryState {
    if (reviewCount == 0) return WordMasteryState.newWord;
    if (repetitions >= 4 && intervalDays >= 21 && easeFactor >= 2.0) {
      return WordMasteryState.mature;
    }
    if (repetitions >= 2 && intervalDays >= 3) {
      return WordMasteryState.reviewing;
    }
    return WordMasteryState.learning;
  }

  bool get isNew => !deleted && masteryState == WordMasteryState.newWord;
  bool get isLearning => !deleted && masteryState == WordMasteryState.learning;
  bool get isReviewing =>
      !deleted && masteryState == WordMasteryState.reviewing;
  bool get isMature => !deleted && masteryState == WordMasteryState.mature;

  /// Backward-compatible alias for words that have exited initial learning
  /// (`reviewing` or `mature`).
  bool get isLearned =>
      !deleted &&
      (masteryState == WordMasteryState.reviewing ||
          masteryState == WordMasteryState.mature);

  /// Identifies difficult / weak words from scheduling metadata:
  /// - Forgotten / lapsed after previous reviews (`reviewCount > 0 && repetitions == 0`)
  /// - Low ease factor (`easeFactor < 2.25`)
  /// - High review count relative to successful repetitions (`reviewCount >= 3 && repetitions <= 1`)
  bool get isDifficult {
    if (deleted || reviewCount == 0) return false;
    if (repetitions == 0) return true;
    if (easeFactor < 2.25) return true;
    if (reviewCount >= 3 && repetitions <= 1) return true;
    if (reviewCount >= 5 && intervalDays < 4) return true;
    return false;
  }

  /// Estimated current memory retrievability $R \in [0.0, 1.0]$ using an
  /// exponential forgetting curve $R = e^{-t / S}$ where stability $S$ scales
  /// with `intervalDays` and `easeFactor`.
  double estimatedRetrievability([DateTime? reference]) {
    if (deleted || reviewCount == 0) return 0.0;
    final now = reference ?? DateTime.now().toUtc();
    final anchor = lastReviewedAt ?? updatedAt;
    final elapsedDays =
        max(0.0, now.difference(anchor).inMinutes / 1440.0);
    final stability =
        max(0.25, (intervalDays <= 0 ? 0.25 : intervalDays) * (easeFactor / 2.2));
    // At t == intervalDays, R ≈ 0.90 when on schedule.
    final r = exp(-0.10536 * (elapsedDays / stability));
    return r.clamp(0.05, 1.0);
  }

  VocabularyEntry copyWith({
    String? id,
    String? word,
    String? language,
    String? translation,
    String? translationLanguage,
    String? example,
    String? notes,
    String? sourceUrl,
    String? sourceTitle,
    DateTime? createdAt,
    DateTime? updatedAt,
    int? reviewCount,
    int? repetitions,
    double? intervalDays,
    double? easeFactor,
    DateTime? nextReviewAt,
    DateTime? lastReviewedAt,
    bool clearLastReviewedAt = false,
    SyncStatus? syncStatus,
    bool? deleted,
    int? serverVersion,
    String? userId,
  }) {
    return VocabularyEntry(
      id: id ?? this.id,
      word: word ?? this.word,
      language: language ?? this.language,
      translation: translation ?? this.translation,
      translationLanguage: translationLanguage ?? this.translationLanguage,
      example: example ?? this.example,
      notes: notes ?? this.notes,
      sourceUrl: sourceUrl ?? this.sourceUrl,
      sourceTitle: sourceTitle ?? this.sourceTitle,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      reviewCount: reviewCount ?? this.reviewCount,
      repetitions: repetitions ?? this.repetitions,
      intervalDays: intervalDays ?? this.intervalDays,
      easeFactor: easeFactor ?? this.easeFactor,
      nextReviewAt: nextReviewAt ?? this.nextReviewAt,
      lastReviewedAt:
          clearLastReviewedAt ? null : (lastReviewedAt ?? this.lastReviewedAt),
      syncStatus: syncStatus ?? this.syncStatus,
      deleted: deleted ?? this.deleted,
      serverVersion: serverVersion ?? this.serverVersion,
      userId: userId ?? this.userId,
    );
  }

  /// SQLite row representation (includes local sync metadata).
  Map<String, Object?> toDbMap() {
    return {
      'id': id,
      'word': word,
      'normalized_word': normalizedWord,
      'language': language,
      'translation': translation,
      'translation_language': translationLanguage,
      'example': example,
      'notes': notes,
      'source_url': sourceUrl,
      'source_title': sourceTitle,
      'created_at': createdAt.toUtc().toIso8601String(),
      'updated_at': updatedAt.toUtc().toIso8601String(),
      'review_count': reviewCount,
      'repetitions': repetitions,
      'interval_days': intervalDays,
      'ease_factor': easeFactor,
      'next_review_at': nextReviewAt.toUtc().toIso8601String(),
      'last_reviewed_at': lastReviewedAt?.toUtc().toIso8601String(),
      'sync_status': syncStatus.name,
      'deleted': deleted ? 1 : 0,
      'server_version': serverVersion,
      'user_id': userId,
    };
  }

  /// Cloud payload compatible with Supabase `lexilearn_apply` & Browser Extension.
  Map<String, dynamic> toCloudJson() {
    return {
      'id': id,
      'word': word,
      'language': language,
      'translation': translation,
      'translation_language': translationLanguage,
      'example': example,
      'notes': notes,
      'source_url': sourceUrl,
      'source_title': sourceTitle,
      'created_at': createdAt.toUtc().toIso8601String(),
      'updated_at': updatedAt.toUtc().toIso8601String(),
      'review_count': reviewCount,
      'repetitions': repetitions,
      'interval_days': intervalDays.round(),
      'ease_factor': easeFactor,
      'next_review_at': nextReviewAt.toUtc().toIso8601String(),
      if (lastReviewedAt != null)
        'last_reviewed_at': lastReviewedAt!.toUtc().toIso8601String(),
      'deleted': deleted,
      'server_version': serverVersion,
    };
  }

  factory VocabularyEntry.fromDbMap(Map<String, Object?> map) {
    final now = DateTime.now().toUtc();
    return VocabularyEntry(
      id: map['id'] as String,
      word: map['word'] as String,
      language: map['language'] as String,
      translation: (map['translation'] as String?) ?? '',
      translationLanguage: (map['translation_language'] as String?) ?? 'ar',
      example: (map['example'] as String?) ?? '',
      notes: (map['notes'] as String?) ?? '',
      sourceUrl: (map['source_url'] as String?) ?? '',
      sourceTitle: (map['source_title'] as String?) ?? '',
      createdAt:
          DateTime.tryParse((map['created_at'] as String?) ?? '')?.toUtc() ??
              now,
      updatedAt:
          DateTime.tryParse((map['updated_at'] as String?) ?? '')?.toUtc() ??
              now,
      reviewCount: (map['review_count'] as num?)?.toInt() ?? 0,
      repetitions: (map['repetitions'] as num?)?.toInt() ?? 0,
      intervalDays: (map['interval_days'] as num?)?.toDouble() ?? 0,
      easeFactor: (map['ease_factor'] as num?)?.toDouble() ?? 2.5,
      nextReviewAt:
          DateTime.tryParse((map['next_review_at'] as String?) ?? '')?.toUtc() ??
              now,
      lastReviewedAt: map['last_reviewed_at'] != null
          ? DateTime.tryParse(map['last_reviewed_at'] as String)?.toUtc()
          : null,
      syncStatus: SyncStatus.fromString(map['sync_status'] as String?),
      deleted: ((map['deleted'] as num?)?.toInt() ?? 0) == 1,
      serverVersion: (map['server_version'] as num?)?.toInt() ?? 0,
      userId: map['user_id'] as String?,
    );
  }

  factory VocabularyEntry.fromCloudJson(Map<String, dynamic> json) {
    final now = DateTime.now().toUtc();
    return VocabularyEntry(
      id: json['id'] as String,
      word: (json['word'] as String?) ?? '',
      language: (json['language'] as String?) ?? 'en',
      translation: (json['translation'] as String?) ?? '',
      translationLanguage: (json['translation_language'] as String?) ?? 'ar',
      example: (json['example'] as String?) ?? '',
      notes: (json['notes'] as String?) ?? '',
      sourceUrl: (json['source_url'] as String?) ?? '',
      sourceTitle: (json['source_title'] as String?) ?? '',
      createdAt:
          DateTime.tryParse((json['created_at'] as String?) ?? '')?.toUtc() ??
              now,
      updatedAt:
          DateTime.tryParse((json['updated_at'] as String?) ?? '')?.toUtc() ??
              now,
      reviewCount: (json['review_count'] as num?)?.toInt() ?? 0,
      repetitions: (json['repetitions'] as num?)?.toInt() ?? 0,
      intervalDays: (json['interval_days'] as num?)?.toDouble() ?? 0,
      easeFactor: (json['ease_factor'] as num?)?.toDouble() ?? 2.5,
      nextReviewAt:
          DateTime.tryParse((json['next_review_at'] as String?) ?? '')?.toUtc() ??
              now,
      lastReviewedAt: json['last_reviewed_at'] is String
          ? DateTime.tryParse(json['last_reviewed_at'] as String)?.toUtc()
          : null,
      syncStatus: SyncStatus.synced,
      deleted: (json['deleted'] as bool?) ?? false,
      serverVersion: (json['server_version'] as num?)?.toInt() ?? 0,
      userId: json['user_id'] as String?,
    );
  }
}
