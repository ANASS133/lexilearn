import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/core/models/vocabulary_entry.dart';
import 'package:lexilearn/core/services/spaced_repetition_service.dart';

void main() {
  const scheduler = SpacedRepetitionService();
  final now = DateTime.utc(2026, 12, 7, 10);

  VocabularyEntry makeWord({
    String id = 'w1',
    String word = 'der Tisch',
    String language = 'de',
    String translation = 'الطاولة',
    String example = 'Das Buch liegt auf dem Tisch.',
    int reviewCount = 0,
    int repetitions = 0,
    double intervalDays = 0,
    double easeFactor = 2.5,
    DateTime? lastReviewedAt,
    DateTime? nextReviewAt,
  }) {
    return VocabularyEntry(
      id: id,
      word: word,
      language: language,
      translation: translation,
      translationLanguage: 'ar',
      example: example,
      createdAt: now.subtract(const Duration(days: 30)),
      updatedAt: now,
      reviewCount: reviewCount,
      repetitions: repetitions,
      intervalDays: intervalDays,
      easeFactor: easeFactor,
      lastReviewedAt: lastReviewedAt,
      nextReviewAt: nextReviewAt ?? now,
    );
  }

  group('Strict rating enforcement', () {
    test('incorrect answers strictly forbid Hard, Good, and Easy', () {
      final allowed = SpacedRepetitionService.allowedRatingsForOutcome(
        isCorrect: false,
      );
      expect(allowed, {ReviewRating.again});

      for (final attempt in ReviewRating.values) {
        expect(
          SpacedRepetitionService.enforceRatingForOutcome(
            attempt,
            isCorrect: false,
          ),
          ReviewRating.again,
        );
      }
    });

    test('translation hint or prior mistakes cap rating at Hard', () {
      expect(
        SpacedRepetitionService.allowedRatingsForOutcome(
          isCorrect: true,
          usedHint: true,
        ),
        {ReviewRating.again, ReviewRating.hard},
      );
      expect(
        SpacedRepetitionService.enforceRatingForOutcome(
          ReviewRating.easy,
          isCorrect: true,
          usedHint: true,
        ),
        ReviewRating.hard,
      );
      expect(
        SpacedRepetitionService.enforceRatingForOutcome(
          ReviewRating.good,
          isCorrect: true,
          priorMistakes: 1,
        ),
        ReviewRating.hard,
      );
    });

    test('accent difference locks Easy but allows Good', () {
      expect(
        SpacedRepetitionService.allowedRatingsForOutcome(
          isCorrect: true,
          accentDifferenceOnly: true,
        ),
        {ReviewRating.again, ReviewRating.hard, ReviewRating.good},
      );
      expect(
        SpacedRepetitionService.enforceRatingForOutcome(
          ReviewRating.easy,
          isCorrect: true,
          accentDifferenceOnly: true,
        ),
        ReviewRating.good,
      );
    });

    test('exact unassisted recall unlocks all ratings', () {
      expect(
        SpacedRepetitionService.allowedRatingsForOutcome(isCorrect: true),
        ReviewRating.values.toSet(),
      );
    });
  });

  group('Adaptive verified pipeline', () {
    test('brand-new word uses study preview followed by verified typing', () {
      final entry = makeWord(reviewCount: 0, repetitions: 0);
      final steps = scheduler.buildAdaptiveStepsForWord(entry, [entry]);

      expect(steps.length, 2);
      expect(steps[0].stage, LearningStage.studyPreview);
      expect(steps[0].isFinalStepForWord, isFalse);
      expect(steps[1].stage, LearningStage.reverseTranslation);
      expect(steps[1].isFinalStepForWord, isTrue);
    });

    test('early learning words use Blind Dictation then Reverse Translation', () {
      final entry = makeWord(reviewCount: 1, repetitions: 1, intervalDays: 1);
      final steps = scheduler.buildAdaptiveStepsForWord(entry, [entry]);

      expect(
        steps.map((s) => s.stage).toList(),
        [LearningStage.blindDictation, LearningStage.reverseTranslation],
      );
      expect(steps.every((s) => s.stage.isVerifiedExercise), isTrue);
    });

    test('reviewing words use Definition Challenge then Unseen Sentence Completion', () {
      final entry = makeWord(reviewCount: 3, repetitions: 2, intervalDays: 3);
      final steps = scheduler.buildAdaptiveStepsForWord(entry, [entry]);

      expect(
        steps.map((s) => s.stage).toList(),
        [
          LearningStage.definitionChallenge,
          LearningStage.unseenSentenceCompletion,
        ],
      );
    });

    test('mature words rotate across unseen context, definition, and blind dictation', () {
      final s0 = scheduler.buildAdaptiveStepsForWord(
        makeWord(reviewCount: 6, repetitions: 4, intervalDays: 25),
        const [],
      );
      final s1 = scheduler.buildAdaptiveStepsForWord(
        makeWord(reviewCount: 7, repetitions: 5, intervalDays: 40),
        const [],
      );
      final s2 = scheduler.buildAdaptiveStepsForWord(
        makeWord(reviewCount: 8, repetitions: 6, intervalDays: 60),
        const [],
      );

      expect(s0.single.stage, LearningStage.unseenSentenceCompletion);
      expect(s1.single.stage, LearningStage.definitionChallenge);
      expect(s2.single.stage, LearningStage.blindDictation);
    });
  });

  group('Typed recall & article precision', () {
    test('rejects wrong grammatical article in German and French', () {
      final wrongDe = SpacedRepetitionService.evaluateTypedRecall(
        userInput: 'die Tisch',
        expectedWord: 'der Tisch',
      );
      expect(wrongDe.isCorrect, isFalse);

      final rightDe = SpacedRepetitionService.evaluateTypedRecall(
        userInput: 'der Tisch',
        expectedWord: 'der Tisch',
      );
      expect(rightDe.isCorrect, isTrue);
      expect(rightDe.accentDifferenceOnly, isFalse);

      final wrongFr = SpacedRepetitionService.evaluateTypedRecall(
        userInput: 'le maison',
        expectedWord: 'la maison',
      );
      expect(wrongFr.isCorrect, isFalse);
    });

    test('flags accent-only differences accurately', () {
      final accentSlip = SpacedRepetitionService.evaluateTypedRecall(
        userInput: 'ecole',
        expectedWord: 'école',
      );
      expect(accentSlip.isCorrect, isTrue);
      expect(accentSlip.accentDifferenceOnly, isTrue);
    });
  });

  group('Fresh unseen sentences & definition masking', () {
    test('skips saved example and rotates through unseen fresh sentences', () {
      final entry = makeWord(
        word: 'resilient',
        language: 'en',
        example: 'She remained resilient after the setback.',
      );
      const fresh1 = 'A resilient ecosystem recovers quickly after storms.';
      const fresh2 = 'Small businesses proved surprisingly resilient last year.';

      final firstPick = SpacedRepetitionService.pickFreshMaskedSentence(
        entry,
        [entry.example, fresh1, fresh2],
      );
      expect(firstPick, isNotNull);
      expect(firstPick!.isFresh, isTrue);
      expect(firstPick.rawSentence, fresh1);
      expect(firstPick.maskedSentence, contains('_____'));
      expect(firstPick.maskedSentence.toLowerCase(), isNot(contains('resilient')));

      final secondPick = SpacedRepetitionService.pickFreshMaskedSentence(
        entry,
        [entry.example, fresh1, fresh2],
        previouslyUsed: {fresh1},
      );
      expect(secondPick, isNotNull);
      expect(secondPick!.isFresh, isTrue);
      expect(secondPick.rawSentence, fresh2);
    });

    test('falls back to saved example only when no fresh sentence exists', () {
      final entry = makeWord(
        word: 'resilient',
        language: 'en',
        example: 'She remained resilient after the setback.',
      );
      final fallback = SpacedRepetitionService.pickFreshMaskedSentence(
        entry,
        const ['An unrelated sentence without the target word.'],
      );
      expect(fallback, isNotNull);
      expect(fallback!.isFresh, isFalse);
      expect(fallback.rawSentence, entry.example);
    });

    test('maskWordInDefinition hides accidental target word leaks', () {
      final masked = SpacedRepetitionService.maskWordInDefinition(
        'A table or Tisch used for dining.',
        'der Tisch',
      );
      expect(masked, 'A table or _____ used for dining.');
    });
  });

  test('learnedOnly queue prioritizes fading learned words first', () {
    final freshMature = makeWord(
      id: 'fresh',
      word: 'alpha',
      reviewCount: 5,
      repetitions: 5,
      intervalDays: 30,
      lastReviewedAt: now.subtract(const Duration(days: 1)),
      nextReviewAt: now.add(const Duration(days: 29)),
    );
    final fadingReviewing = makeWord(
      id: 'fading',
      word: 'beta',
      reviewCount: 3,
      repetitions: 2,
      intervalDays: 3,
      lastReviewedAt: now.subtract(const Duration(days: 10)),
      nextReviewAt: now.subtract(const Duration(days: 7)),
    );
    final stillNew = makeWord(id: 'new', word: 'gamma', reviewCount: 0);

    final queue = scheduler.buildSmartQueue(
      allEntries: [freshMature, fadingReviewing, stillNew],
      allLogs: const [],
      learnedOnly: true,
      now: now,
    );

    expect(queue.map((e) => e.id).toList(), ['fading', 'fresh']);
  });
}
