import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/core/models/vocabulary_entry.dart';
import 'package:lexilearn/core/services/spaced_repetition_service.dart';

void main() {
  const scheduler = SpacedRepetitionService();
  final now = DateTime.utc(2026, 11, 24, 12);

  VocabularyEntry word(
    String id, {
    int reviewCount = 3,
    int repetitions = 3,
    double intervalDays = 7,
    double ease = 2.5,
    required DateTime nextReviewAt,
    String language = 'en',
  }) => VocabularyEntry(
    id: id,
    word: id,
    language: language,
    translation: 't-$id',
    translationLanguage: 'ar',
    createdAt: now.subtract(const Duration(days: 60)),
    updatedAt: now,
    nextReviewAt: nextReviewAt,
    lastReviewedAt: nextReviewAt.subtract(Duration(days: intervalDays.round())),
    reviewCount: reviewCount,
    repetitions: repetitions,
    intervalDays: intervalDays,
    easeFactor: ease,
  );

  test(
    'sprint picks at most 5 words, most urgent first, no new/future words',
    () {
      final entries = [
        for (int i = 0; i < 8; i++)
          word('due$i', nextReviewAt: now.subtract(Duration(days: i + 1))),
        word('new', reviewCount: 0, repetitions: 0, nextReviewAt: now),
        word('future', nextReviewAt: now.add(const Duration(days: 5))),
      ];

      final queue = scheduler.buildSprintQueue(
        allEntries: entries,
        allLogs: const [],
        now: now,
      );

      expect(queue.length, SpacedRepetitionService.sprintSessionWords);
      expect(queue.map((e) => e.id), ['due7', 'due6', 'due5', 'due4', 'due3']);
    },
  );

  test(
    'sprint includes weak words that are not yet due, after overdue ones',
    () {
      final entries = [
        word('weak', ease: 1.6, nextReviewAt: now.add(const Duration(days: 2))),
        word('healthy', nextReviewAt: now.add(const Duration(days: 2))),
        word(
          'fr',
          language: 'fr',
          nextReviewAt: now.subtract(const Duration(days: 3)),
        ),
      ];

      final all = scheduler.buildSprintQueue(
        allEntries: entries,
        allLogs: const [],
        now: now,
      );
      expect(all.map((e) => e.id), ['fr', 'weak']);

      final enOnly = scheduler.buildSprintQueue(
        allEntries: entries,
        allLogs: const [],
        languageFilter: 'en',
        now: now,
      );
      expect(enOnly.map((e) => e.id), ['weak']);
    },
  );
}
