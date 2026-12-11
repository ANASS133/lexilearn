import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/core/models/review_log.dart';
import 'package:lexilearn/core/models/vocabulary_entry.dart';
import 'package:lexilearn/core/services/spaced_repetition_service.dart';
import 'package:lexilearn/core/services/supabase_sync_service.dart';
import 'package:lexilearn/core/utils/text_normalizer.dart';

void main() {
  test('TextNormalizer normalizes whitespace and casing for duplicate detection', () {
    expect(TextNormalizer.normalizeWord('  Nevertheless  '), 'nevertheless');
    expect(TextNormalizer.normalizeWord('Good   Morning'), 'good morning');
    expect(TextNormalizer.validateWord(''), isNotNull);
    expect(TextNormalizer.validateSourceUrl('https://example.com'), isNull);
    expect(TextNormalizer.validateSourceUrl('ftp://example.com'), isNotNull);
  });

  test('SpacedRepetitionService matches browser extension SM-2 semantics', () {
    const scheduler = SpacedRepetitionService();
    final now = DateTime.utc(2026, 11, 22, 12);
    final entry = VocabularyEntry(
      id: 'test-id',
      word: 'Nevertheless',
      language: 'en',
      translation: 'Néanmoins',
      translationLanguage: 'fr',
      createdAt: now,
      updatedAt: now,
      nextReviewAt: now,
    );

    final good1 = scheduler.schedule(entry, ReviewRating.good, now: now);
    expect(good1.repetitions, 1);
    expect(good1.intervalDays, 1);
    expect(good1.reviewCount, 1);

    final good2 = scheduler.schedule(good1, ReviewRating.good, now: now);
    expect(good2.repetitions, 2);
    expect(good2.intervalDays, 3);

    final good3 = scheduler.schedule(good2, ReviewRating.good, now: now);
    expect(good3.repetitions, 3);
    expect(good3.intervalDays, 7);

    final again = scheduler.schedule(good3, ReviewRating.again, now: now);
    expect(again.repetitions, 0);
    expect(again.easeFactor, closeTo(2.3, 0.001));
    expect(again.intervalDays, closeTo(10 / 1440, 0.0001));
  });

  test('Cloud JSON and queued sync sanitizer emit integers for integer Postgres columns', () {
    final now = DateTime.utc(2026, 11, 26, 16);
    final entry = VocabularyEntry(
      id: '11111111-1111-1111-1111-111111111111',
      word: 'Entscheidung',
      language: 'de',
      translation: 'قرار',
      translationLanguage: 'ar',
      createdAt: now,
      updatedAt: now,
      nextReviewAt: now,
      intervalDays: 3.0,
      repetitions: 2,
      reviewCount: 2,
    );

    final cloudJson = entry.toCloudJson();
    expect(cloudJson['interval_days'], isA<int>());
    expect(cloudJson['interval_days'], 3);
    expect(jsonEncode(cloudJson), contains('"interval_days":3'));

    final lapsedEntry = entry.copyWith(intervalDays: 10 / 1440);
    expect(lapsedEntry.toCloudJson()['interval_days'], 0);

    final log = ReviewLog(
      id: '22222222-2222-2222-2222-222222222222',
      vocabularyId: entry.id,
      rating: 'good',
      reviewedAt: now,
      previousInterval: 1.0,
      intervalDays: 3.0,
    );
    final logJson = log.toCloudJson();
    expect(logJson['previous_interval'], isA<int>());
    expect(logJson['previous_interval'], 1);
    expect(logJson['interval_days'], isA<int>());
    expect(logJson['interval_days'], 3);

    final sanitized = SupabaseSyncService.sanitizeVocabularyPayload({
      'id': entry.id,
      'user_id': 'abc',
      'interval_days': 3.0,
      'repetitions': 2.0,
      'review_count': '2.0',
      'server_version': 1.0,
    });
    expect(sanitized.containsKey('user_id'), isFalse);
    expect(sanitized['interval_days'], allOf(isA<int>(), 3));
    expect(sanitized['repetitions'], allOf(isA<int>(), 2));
    expect(sanitized['review_count'], allOf(isA<int>(), 2));
    expect(sanitized['server_version'], allOf(isA<int>(), 1));
  });
}
