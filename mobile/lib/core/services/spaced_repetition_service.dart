import 'dart:math';

import '../models/review_log.dart';
import '../models/vocabulary_entry.dart';

enum ReviewRating {
  again('Again', 'Forgot'),
  hard('Hard', 'Difficult'),
  good('Good', 'Remembered'),
  easy('Easy', 'Instant');

  const ReviewRating(this.label, this.subtitle);
  final String label;
  final String subtitle;
}

/// Verified exercise stages for LexiLearn.
///
/// A word is never mastered by multiple-choice recognition or passive self-rating.
/// Every scheduled review requires verified spelling, retrieval, comprehension,
/// or contextual completion.
enum LearningStage {
  studyPreview(
    'Study Preview',
    'Inspect spelling, pronunciation, and meaning before verified recall',
    'PRE',
    'Preview',
  ),
  blindDictation(
    '01 · Blind Audio Dictation',
    'Listen without text and type the exact word',
    '01',
    'Dictation',
  ),
  reverseTranslation(
    '02 · Reverse Translation',
    'See the Arabic meaning and type the foreign word without suggestions',
    '02',
    'Reverse',
  ),
  definitionChallenge(
    '03 · Definition Challenge',
    'Read the target-language definition and type the matching word',
    '03',
    'Definition',
  ),
  unseenSentenceCompletion(
    '04 · Unseen Sentence Completion',
    'Complete a fresh sentence without choices or translation hints',
    '04',
    'Context',
  );

  const LearningStage(this.title, this.instruction, this.badgeCode, this.shortLabel);
  final String title;
  final String instruction;
  final String badgeCode;
  final String shortLabel;

  bool get isVerifiedExercise => this != LearningStage.studyPreview;
}

/// A single exercise step inside a verified adaptive learning session.
class LearningStep {
  const LearningStep({
    required this.entry,
    required this.stage,
    required this.isFinalStepForWord,
    this.maskedSentence,
    this.rawSentence,
    this.isFreshSentence = false,
    this.definitionPrompt,
    this.partOfSpeech,
  });

  final VocabularyEntry entry;
  final LearningStage stage;
  final bool isFinalStepForWord;
  final String? maskedSentence;
  final String? rawSentence;
  final bool isFreshSentence;
  final String? definitionPrompt;
  final String? partOfSpeech;

  LearningStep copyWith({
    VocabularyEntry? entry,
    LearningStage? stage,
    bool? isFinalStepForWord,
    String? maskedSentence,
    String? rawSentence,
    bool? isFreshSentence,
    String? definitionPrompt,
    String? partOfSpeech,
  }) {
    return LearningStep(
      entry: entry ?? this.entry,
      stage: stage ?? this.stage,
      isFinalStepForWord: isFinalStepForWord ?? this.isFinalStepForWord,
      maskedSentence: maskedSentence ?? this.maskedSentence,
      rawSentence: rawSentence ?? this.rawSentence,
      isFreshSentence: isFreshSentence ?? this.isFreshSentence,
      definitionPrompt: definitionPrompt ?? this.definitionPrompt,
      partOfSpeech: partOfSpeech ?? this.partOfSpeech,
    );
  }
}

/// Evidence-based spaced-repetition and adaptive learning engine.
///
/// Enhances SM-2 with overdue elapsed-time awareness (FSRS-inspired overdue
/// bonus when recalled after a longer delay, and fast relearning steps when
/// forgotten) while staying 100% compatible with the Supabase `vocabulary`
/// schema (`review_count`, `repetitions`, `interval_days`, `ease_factor`,
/// `next_review_at`, `last_reviewed_at`).
class SpacedRepetitionService {
  const SpacedRepetitionService();

  static const double minEaseFactor = 1.3;
  static const double maxEaseFactor = 3.0;
  static const double _againIntervalDays = 10 / 1440; // 10 minutes
  static const int defaultDailyNewLimit = 7;
  static const int maxSessionWords = 15;
  static const int sprintSessionWords = 5;

  /// Computes the next review schedule based on the learner's recall rating.
  ///
  /// - `again`: resets repetitions to `0`, schedules a 10-minute relearning
  ///   step, and reduces ease factor by `0.20`.
  /// - `hard`: keeps word in short consolidation (`1.2x` current interval,
  ///   minimum 1 day) and reduces ease factor by `0.15`.
  /// - `good`: progresses `1d -> 3d -> 7d -> round(effectiveInterval * ease)`,
  ///   accounting for overdue days actually remembered.
  /// - `easy`: accelerates interval (`4d -> 10d -> round(effectiveInterval * ease * 1.3)`)
  ///   and increases ease factor by `0.15`.
  VocabularyEntry schedule(
    VocabularyEntry entry,
    ReviewRating rating, {
    DateTime? now,
  }) {
    final reference = (now ?? DateTime.now()).toUtc();
    double ease = entry.easeFactor;
    int repetitions = entry.repetitions;
    final double scheduledInterval = entry.intervalDays > 0
        ? entry.intervalDays
        : 1.0;

    // Respect overdue reviews: if a card was overdue and the user still
    // remembered it (Good/Easy), credit a portion of the extra elapsed days.
    double elapsedDays = scheduledInterval;
    if (entry.lastReviewedAt != null) {
      final actualElapsed =
          reference.difference(entry.lastReviewedAt!).inMinutes / 1440.0;
      if (actualElapsed > scheduledInterval) {
        elapsedDays =
            scheduledInterval + (actualElapsed - scheduledInterval) * 0.5;
      }
    }

    double days;

    switch (rating) {
      case ReviewRating.again:
        repetitions = 0;
        days = _againIntervalDays;
        ease -= 0.20;
      case ReviewRating.hard:
        repetitions = max(1, repetitions);
        days = max(1.0, (scheduledInterval * 1.2).roundToDouble());
        ease -= 0.15;
      case ReviewRating.good:
        repetitions += 1;
        if (repetitions == 1) {
          days = 1.0;
        } else if (repetitions == 2) {
          days = 3.0;
        } else if (repetitions == 3) {
          days = 7.0;
        } else {
          days = max(
            scheduledInterval + 1.0,
            (elapsedDays * ease).roundToDouble(),
          );
        }
      case ReviewRating.easy:
        repetitions += 1;
        if (repetitions == 1) {
          days = 4.0;
        } else if (repetitions == 2) {
          days = 10.0;
        } else {
          days = max(
            scheduledInterval + 2.0,
            (elapsedDays * ease * 1.3).roundToDouble(),
          );
        }
        ease += 0.15;
    }

    final clampedEase = ease.clamp(minEaseFactor, maxEaseFactor);
    final nextReview = reference.add(
      Duration(milliseconds: (days * Duration.millisecondsPerDay).round()),
    );

    return entry.copyWith(
      reviewCount: entry.reviewCount + 1,
      repetitions: repetitions,
      intervalDays: days,
      easeFactor: clampedEase,
      nextReviewAt: nextReview,
      lastReviewedAt: reference,
      updatedAt: reference,
      syncStatus: SyncStatus.pending,
    );
  }

  /// Human-readable preview of the next interval for a given rating button.
  String previewInterval(VocabularyEntry entry, ReviewRating rating) {
    final preview = schedule(entry, rating, now: DateTime.now().toUtc());
    final days = preview.intervalDays;
    if (days < 1) {
      final mins = max(1, (days * 1440).round());
      return '${mins}m';
    }
    final rounded = days.round();
    if (rounded == 1) return '1d';
    if (rounded < 30) return '${rounded}d';
    if (rounded < 365) {
      final months = (rounded / 30).round();
      return '${months}mo';
    }
    final years = (rounded / 365).toStringAsFixed(1);
    return '${years}y';
  }

  /// Computes a composite weakness score ($\ge 0$). Words with score $\ge 2.0$
  /// are automatically prioritized in Weak Words mode and daily sessions.
  double computeWeaknessScore(
    VocabularyEntry entry,
    List<ReviewLog> recentLogsForWord,
  ) {
    if (entry.deleted || entry.reviewCount == 0) return 0.0;
    double score = 0.0;

    // 1. Lapsed / forgotten state
    if (entry.repetitions == 0) score += 3.5;

    // 2. Low ease factor
    if (entry.easeFactor < 2.3) {
      score += (2.5 - entry.easeFactor) * 4.0;
    }

    // 3. Slow progression (many reviews but still low repetitions/interval)
    if (entry.reviewCount >= 3 && entry.repetitions <= 1) {
      score += 2.0;
    }
    if (entry.reviewCount >= 5 && entry.intervalDays < 4) {
      score += 1.5;
    }

    // 4. Recent mistakes from review logs
    final recent = recentLogsForWord.take(5).toList();
    for (int i = 0; i < recent.length; i++) {
      final weight = i == 0 ? 2.5 : (i == 1 ? 1.5 : 1.0);
      if (recent[i].rating == 'again') {
        score += 1.5 * weight;
      } else if (recent[i].rating == 'hard') {
        score += 0.6 * weight;
      }
    }

    return score;
  }

  /// Returns true if the word qualifies as a weak word based on scheduling
  /// metadata or recent review log mistakes.
  bool isWeakWord(
    VocabularyEntry entry, [
    List<ReviewLog> logsForWord = const [],
  ]) {
    if (entry.deleted || entry.reviewCount == 0) return false;
    if (entry.isDifficult) return true;
    return computeWeaknessScore(entry, logsForWord) >= 2.0;
  }

  /// Returns the set of ratings permitted for a verified exercise outcome.
  ///
  /// - Incorrect answer or revealed answer (`!isCorrect`): ONLY `Again` is allowed.
  ///   Positive ratings (`Hard`, `Good`, `Easy`) are strictly blocked.
  /// - Correct answer after using a hint or stumbling on an earlier step for the
  ///   same word: capped at `Hard` (`Good` and `Easy` blocked).
  /// - Correct answer with accent/diacritic differences only: `Easy` blocked.
  /// - Exact unassisted recall: all ratings allowed.
  static Set<ReviewRating> allowedRatingsForOutcome({
    required bool isCorrect,
    int priorMistakes = 0,
    bool usedHint = false,
    bool accentDifferenceOnly = false,
  }) {
    if (!isCorrect) {
      return const {ReviewRating.again};
    }
    if (usedHint || priorMistakes > 0) {
      return const {ReviewRating.again, ReviewRating.hard};
    }
    if (accentDifferenceOnly) {
      return const {ReviewRating.again, ReviewRating.hard, ReviewRating.good};
    }
    return const {
      ReviewRating.again,
      ReviewRating.hard,
      ReviewRating.good,
      ReviewRating.easy,
    };
  }

  /// Clamps [chosen] into the ratings permitted by [allowedRatingsForOutcome].
  static ReviewRating enforceRatingForOutcome(
    ReviewRating chosen, {
    required bool isCorrect,
    int priorMistakes = 0,
    bool usedHint = false,
    bool accentDifferenceOnly = false,
  }) {
    final allowed = allowedRatingsForOutcome(
      isCorrect: isCorrect,
      priorMistakes: priorMistakes,
      usedHint: usedHint,
      accentDifferenceOnly: accentDifferenceOnly,
    );
    if (allowed.contains(chosen)) return chosen;
    if (!isCorrect) return ReviewRating.again;
    if (usedHint || priorMistakes > 0) return ReviewRating.hard;
    return ReviewRating.good;
  }

  /// Selects and orders vocabulary for a Smart Daily Learning Session:
  /// 1. Overdue & forgotten words
  /// 2. Due reviews
  /// 3. Weak words due soon
  /// 4. New words (capped dynamically so the learner is never overwhelmed)
  List<VocabularyEntry> buildSmartQueue({
    required List<VocabularyEntry> allEntries,
    required List<ReviewLog> allLogs,
    String? languageFilter,
    bool weakWordsOnly = false,
    bool learnedOnly = false,
    int maxWords = maxSessionWords,
    int dailyNewLimit = defaultDailyNewLimit,
    DateTime? now,
  }) {
    final reference = (now ?? DateTime.now()).toUtc();
    final logsByWord = <String, List<ReviewLog>>{};
    for (final log in allLogs) {
      logsByWord.putIfAbsent(log.vocabularyId, () => []).add(log);
    }

    final candidates = allEntries.where((e) {
      if (e.deleted) return false;
      if (languageFilter != null && e.language != languageFilter) return false;
      return true;
    }).toList();

    if (learnedOnly) {
      final learned = candidates.where((e) => e.isLearned).toList()
        ..sort((a, b) {
          final ra = a.estimatedRetrievability(reference);
          final rb = b.estimatedRetrievability(reference);
          final byRet = ra.compareTo(rb);
          return byRet != 0
              ? byRet
              : a.nextReviewAt.compareTo(b.nextReviewAt);
        });
      return learned.take(maxWords).toList();
    }

    if (weakWordsOnly) {
      final weak =
          candidates
              .where((e) => isWeakWord(e, logsByWord[e.id] ?? const []))
              .toList()
            ..sort((a, b) {
              final sa = computeWeaknessScore(a, logsByWord[a.id] ?? const []);
              final sb = computeWeaknessScore(b, logsByWord[b.id] ?? const []);
              final byScore = sb.compareTo(sa);
              return byScore != 0
                  ? byScore
                  : a.nextReviewAt.compareTo(b.nextReviewAt);
            });
      return weak.take(maxWords).toList();
    }

    // Separate into priority buckets:
    final overdueOrForgotten = <VocabularyEntry>[];
    final dueReviews = <VocabularyEntry>[];
    final newWords = <VocabularyEntry>[];

    for (final entry in candidates) {
      if (entry.reviewCount == 0) {
        newWords.add(entry);
      } else if (entry.isDue(reference)) {
        if (entry.repetitions == 0 || entry.isOverdue(reference)) {
          overdueOrForgotten.add(entry);
        } else {
          dueReviews.add(entry);
        }
      }
    }

    overdueOrForgotten.sort((a, b) {
      // Forgotten words (repetitions == 0) come first, then oldest nextReviewAt
      if (a.repetitions == 0 && b.repetitions != 0) return -1;
      if (b.repetitions == 0 && a.repetitions != 0) return 1;
      return a.nextReviewAt.compareTo(b.nextReviewAt);
    });

    dueReviews.sort((a, b) => a.nextReviewAt.compareTo(b.nextReviewAt));

    // Oldest collected new words first (FIFO) or most recently collected:
    newWords.sort((a, b) => a.createdAt.compareTo(b.createdAt));

    final selected = <VocabularyEntry>[];
    for (final e in overdueOrForgotten) {
      if (selected.length >= maxWords) break;
      selected.add(e);
    }
    for (final e in dueReviews) {
      if (selected.length >= maxWords) break;
      selected.add(e);
    }

    // Adapt new-word limit to workload: if many reviews are due, introduce
    // fewer new words; still allow at least 2 new words if space remains.
    final remainingSlots = max(0, maxWords - selected.length);
    final adaptiveNewCap = selected.length >= 10
        ? min(2, remainingSlots)
        : min(dailyNewLimit, remainingSlots);

    for (final e in newWords.take(adaptiveNewCap)) {
      selected.add(e);
    }

    // If no due reviews and no new words exist, include weak words or earliest
    // upcoming reviews so "Start Learning" is always productive when requested.
    if (selected.isEmpty && candidates.isNotEmpty) {
      final weakFallback =
          candidates
              .where((e) => isWeakWord(e, logsByWord[e.id] ?? const []))
              .toList()
            ..sort((a, b) => a.nextReviewAt.compareTo(b.nextReviewAt));
      for (final e in weakFallback) {
        if (selected.length >= min(8, maxWords)) break;
        selected.add(e);
      }
    }

    return selected;
  }

  /// Urgency score for the 2-Minute Quick Sprint. Due words get a base boost
  /// plus credit for how far past their interval they are (relative to the
  /// interval, so 3 days late on a 1-day card outranks 3 days late on a
  /// 60-day card); weakness score is added on top. Returns `0` for words that
  /// are neither due nor weak.
  double computeSprintUrgency(
    VocabularyEntry entry,
    List<ReviewLog> logsForWord,
    DateTime reference,
  ) {
    if (entry.deleted || entry.reviewCount == 0) return 0.0;
    final weakness = computeWeaknessScore(entry, logsForWord);
    final isWeak = entry.isDifficult || weakness >= 2.0;
    final isDue = entry.isDue(reference);
    if (!isDue && !isWeak) return 0.0;

    double score = weakness;
    if (isDue) {
      final lateDays =
          reference.difference(entry.nextReviewAt).inMinutes / 1440.0;
      final interval = entry.intervalDays > 1 ? entry.intervalDays : 1.0;
      score += 3.0 + min(lateDays / interval, 5.0) * 2.0;
    }
    return score;
  }

  /// Selects the [maxWords] most urgent already-studied words (overdue, due,
  /// or weak) for a 2-Minute Quick Sprint. New words are excluded: a sprint
  /// is for clearing review debt, not introducing material.
  List<VocabularyEntry> buildSprintQueue({
    required List<VocabularyEntry> allEntries,
    required List<ReviewLog> allLogs,
    String? languageFilter,
    int maxWords = sprintSessionWords,
    DateTime? now,
  }) {
    final reference = (now ?? DateTime.now()).toUtc();
    final logsByWord = <String, List<ReviewLog>>{};
    for (final log in allLogs) {
      logsByWord.putIfAbsent(log.vocabularyId, () => []).add(log);
    }

    final scored = <(VocabularyEntry, double)>[];
    for (final e in allEntries) {
      if (e.deleted || e.reviewCount == 0) continue;
      if (languageFilter != null && e.language != languageFilter) continue;
      final urgency = computeSprintUrgency(
        e,
        logsByWord[e.id] ?? const [],
        reference,
      );
      if (urgency > 0) scored.add((e, urgency));
    }

    scored.sort((a, b) {
      final byScore = b.$2.compareTo(a.$2);
      return byScore != 0
          ? byScore
          : a.$1.nextReviewAt.compareTo(b.$1.nextReviewAt);
    });
    return scored.take(maxWords).map((s) => s.$1).toList();
  }

  static bool _isLongSentenceEntry(String word) {
    final trimmed = word.trim();
    return trimmed.length >= 45 || trimmed.split(RegExp(r'\s+')).length >= 5;
  }

  /// Generates adaptive verified exercise steps for a word.
  ///
  /// Multiple-choice recognition and self-graded flip cards are eliminated:
  /// every word must pass objective typed verification before scheduling.
  /// - **New (`reviewCount == 0`)**:
  ///   `Study Preview` → `02 Reverse Translation` (or `01 Blind Audio Dictation` if untranslated)
  /// - **Early Learning / Weak (`repetitions <= 1` or `isDifficult`)**:
  ///   `01 Blind Audio Dictation` → `02 Reverse Translation` (if translated)
  /// - **Reviewing (`repetitions == 2..3`)**:
  ///   `03 Definition Challenge` (or `02 Reverse Translation` for long sentences) → `04 Unseen Sentence Completion`
  /// - **Mature (`repetitions >= 4`)**:
  ///   Rotates across high-challenge single-step verifications:
  ///   `04 Unseen Sentence Completion`, `03 Definition Challenge`, and `01 Blind Audio Dictation`.
  List<LearningStep> buildAdaptiveStepsForWord(
    VocabularyEntry entry,
    List<VocabularyEntry> allEntries, {
    Random? random,
  }) {
    final hasTranslation = entry.translation.trim().isNotEmpty;
    final isLongSentence = _isLongSentenceEntry(entry.word);
    final stages = <LearningStage>[];

    if (entry.reviewCount == 0) {
      // Brief preview followed immediately by verified typing (no "Got it" pass).
      stages.add(LearningStage.studyPreview);
      stages.add(
        hasTranslation
            ? LearningStage.reverseTranslation
            : LearningStage.blindDictation,
      );
    } else if (entry.repetitions <= 1 || entry.isDifficult) {
      // Listening + spelling, then independent Arabic -> Foreign retrieval.
      stages.add(LearningStage.blindDictation);
      if (hasTranslation) {
        stages.add(LearningStage.reverseTranslation);
      }
    } else if (entry.repetitions <= 3) {
      if (isLongSentence) {
        stages.add(LearningStage.blindDictation);
        if (hasTranslation) {
          stages.add(LearningStage.reverseTranslation);
        }
      } else {
        stages.add(LearningStage.definitionChallenge);
        stages.add(LearningStage.unseenSentenceCompletion);
      }
    } else {
      // Mature word: rotate across fresh context, monolingual definition, and blind dictation.
      if (isLongSentence) {
        stages.add(
          entry.reviewCount.isEven
              ? LearningStage.blindDictation
              : (hasTranslation
                    ? LearningStage.reverseTranslation
                    : LearningStage.blindDictation),
        );
      } else {
        switch (entry.reviewCount % 3) {
          case 0:
            stages.add(LearningStage.unseenSentenceCompletion);
          case 1:
            stages.add(LearningStage.definitionChallenge);
          default:
            stages.add(LearningStage.blindDictation);
        }
      }
    }

    final fallbackMasked = buildMaskedExample(entry.example, entry.word);
    final steps = <LearningStep>[];
    for (int i = 0; i < stages.length; i++) {
      final st = stages[i];
      final isLast = i == stages.length - 1;
      steps.add(
        LearningStep(
          entry: entry,
          stage: st,
          isFinalStepForWord: isLast,
          maskedSentence: st == LearningStage.unseenSentenceCompletion
              ? fallbackMasked
              : null,
          rawSentence: st == LearningStage.unseenSentenceCompletion &&
                  fallbackMasked != null
              ? entry.example.trim()
              : null,
          isFreshSentence: false,
        ),
      );
    }
    return steps;
  }

  /// Selects a fresh, unseen sentence from [freshCandidates] that differs from
  /// [entry.example] and [previouslyUsed], and cleanly masks [entry.word].
  /// Falls back to [entry.example] (`isFresh: false`) only when no fresh
  /// candidate can be masked.
  static ({String rawSentence, String maskedSentence, bool isFresh})?
      pickFreshMaskedSentence(
    VocabularyEntry entry,
    Iterable<String> freshCandidates, {
    Set<String> previouslyUsed = const {},
  }) {
    String norm(String s) =>
        s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

    final savedNorm = norm(entry.example);
    final usedNorms = previouslyUsed.map(norm).toSet();

    ({String rawSentence, String maskedSentence, bool isFresh})? reusableFresh;

    for (final raw in freshCandidates) {
      final trimmed = raw.trim();
      if (trimmed.length < 12) continue;
      final n = norm(trimmed);
      if (savedNorm.isNotEmpty && n == savedNorm) continue;
      final masked = buildMaskedExample(trimmed, entry.word);
      if (masked == null) continue;
      if (!usedNorms.contains(n)) {
        return (rawSentence: trimmed, maskedSentence: masked, isFresh: true);
      }
      reusableFresh ??= (
        rawSentence: trimmed,
        maskedSentence: masked,
        isFresh: true,
      );
    }

    if (reusableFresh != null) return reusableFresh;

    final fallbackMasked = buildMaskedExample(entry.example, entry.word);
    if (fallbackMasked != null) {
      return (
        rawSentence: entry.example.trim(),
        maskedSentence: fallbackMasked,
        isFresh: false,
      );
    }
    return null;
  }

  /// Masks any accidental appearance of [word] inside a dictionary [definition]
  /// so `03 · Definition Challenge` never leaks the answer.
  static String maskWordInDefinition(String definition, String word) {
    var out = definition.trim();
    final cleanTarget = word.trim();
    if (out.isEmpty || cleanTarget.isEmpty) return out;

    final candidates = <String>[cleanTarget];
    final bare = cleanTarget
        .replaceFirst(
          RegExp(
            r"^(?:the|a|an|le|la|les|un|une|des|du|l'|d'|der|die|das|ein|eine|einen|einem|einer)\s+",
            caseSensitive: false,
          ),
          '',
        )
        .trim();
    if (bare.isNotEmpty && bare.toLowerCase() != cleanTarget.toLowerCase()) {
      candidates.add(bare);
    }

    for (final term in candidates) {
      if (term.length < 3) continue;
      final rx = RegExp(
        '(?<!\\p{L})${RegExp.escape(term)}(?!\\p{L})',
        caseSensitive: false,
        unicode: true,
      );
      out = out.replaceAll(rx, '_____');
    }
    return out;
  }

  /// Replaces the target word in the example sentence with `_____`.
  /// Returns `null` if the example sentence is too short or does not contain
  /// the target word.
  static String? buildMaskedExample(String example, String word) {
    final cleanExample = example.trim();
    final cleanTarget = word.trim();
    if (cleanExample.length < 12 || cleanTarget.isEmpty) return null;
    if (cleanExample.toLowerCase() == cleanTarget.toLowerCase()) return null;

    final escaped = RegExp.escape(cleanTarget);
    final exactWordRx = RegExp(
      '(?<!\\p{L})$escaped(?!\\p{L})',
      caseSensitive: false,
      unicode: true,
    );
    if (exactWordRx.hasMatch(cleanExample)) {
      return cleanExample.replaceFirst(exactWordRx, '_____');
    }
    final exactRegex = RegExp(escaped, caseSensitive: false);
    if (exactRegex.hasMatch(cleanExample)) {
      return cleanExample.replaceFirst(exactRegex, '_____');
    }

    // Also handle common articles in French/German/English (e.g., "le livre" -> "livre")
    final parts = cleanTarget.split(RegExp(r'\s+'));
    if (parts.length >= 2) {
      final headWord = parts.last;
      if (headWord.length >= 3) {
        final headRx = RegExp(
          '(?<!\\p{L})${RegExp.escape(headWord)}(?!\\p{L})',
          caseSensitive: false,
          unicode: true,
        );
        if (headRx.hasMatch(cleanExample)) {
          return cleanExample.replaceFirst(headRx, '_____');
        }
      }
    }
    return null;
  }

  /// Evaluates typed recall across all verified exercises (01–04), accepting
  /// sensible capitalization and punctuation variants, flagging diacritic-only
  /// slips, and rejecting mismatched grammatical articles (e.g. `die Tisch`
  /// when expecting `der Tisch`).
  static ({bool isCorrect, bool accentDifferenceOnly}) evaluateTypedRecall({
    required String userInput,
    required String expectedWord,
  }) {
    String clean(String s) {
      return s
          .trim()
          .toLowerCase()
          .replaceAll(RegExp(r"""[.,!?;:"'«»„“”()\[\]{}]"""), '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
    }

    String stripDiacritics(String s) {
      return s
          .replaceAll(RegExp(r'[àáâãäå]'), 'a')
          .replaceAll('æ', 'ae')
          .replaceAll('ç', 'c')
          .replaceAll(RegExp(r'[èéêë]'), 'e')
          .replaceAll(RegExp(r'[ìíîï]'), 'i')
          .replaceAll('ñ', 'n')
          .replaceAll(RegExp(r'[òóôõö]'), 'o')
          .replaceAll('œ', 'oe')
          .replaceAll(RegExp(r'[ùúûü]'), 'u')
          .replaceAll(RegExp(r'[ýÿ]'), 'y')
          .replaceAll('ß', 'ss');
    }

    final articleRx = RegExp(
      r"^(the|a|an|le|la|les|un|une|des|du|l'|d'|der|die|das|ein|eine|einen|einem|einer)\s+",
      caseSensitive: false,
    );

    ({String? article, String body}) splitArticle(String s) {
      final m = articleRx.firstMatch(s);
      if (m == null) return (article: null, body: s);
      return (
        article: m.group(1)!.toLowerCase(),
        body: s.substring(m.end).trim(),
      );
    }

    final inputClean = clean(userInput);
    final expectedClean = clean(expectedWord);
    if (inputClean.isEmpty) {
      return (isCorrect: false, accentDifferenceOnly: false);
    }

    if (inputClean == expectedClean) {
      return (isCorrect: true, accentDifferenceOnly: false);
    }

    final inSplit = splitArticle(inputClean);
    final expSplit = splitArticle(expectedClean);

    // If both specify a leading article (e.g., German der/die/das or French le/la),
    // a mismatched article is explicitly incorrect.
    if (inSplit.article != null &&
        expSplit.article != null &&
        inSplit.article != expSplit.article) {
      return (isCorrect: false, accentDifferenceOnly: false);
    }

    if (inSplit.body == expSplit.body &&
        (inSplit.article == null || expSplit.article == null || inSplit.article == expSplit.article)) {
      return (isCorrect: true, accentDifferenceOnly: false);
    }

    final inputBase = stripDiacritics(inputClean);
    final expectedBase = stripDiacritics(expectedClean);
    if (inputBase == expectedBase) {
      return (isCorrect: true, accentDifferenceOnly: true);
    }

    if (stripDiacritics(inSplit.body) == stripDiacritics(expSplit.body) &&
        (inSplit.article == null || expSplit.article == null || inSplit.article == expSplit.article)) {
      return (isCorrect: true, accentDifferenceOnly: true);
    }

    return (isCorrect: false, accentDifferenceOnly: false);
  }
}
