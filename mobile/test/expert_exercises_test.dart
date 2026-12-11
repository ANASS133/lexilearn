import 'package:flutter_test/flutter_test.dart';
import 'package:lexilearn/core/models/vocabulary_entry.dart';
import 'package:lexilearn/core/services/gemini_exercise_service.dart';
import 'package:lexilearn/features/expert/expert_drills_screen.dart';

void main() {
  group('GeminiExerciseService client guards & detection', () {
    test('isCopiedFromExample detects verbatim or punctuation-tweaked copies', () {
      expect(
        GeminiExerciseService.isCopiedFromExample(
          'She remained resilient after the setback!',
          'She remained resilient after the setback.',
        ),
        isTrue,
      );
      expect(
        GeminiExerciseService.isCopiedFromExample(
          'Our team stayed resilient during the product launch.',
          'She remained resilient after the setback.',
        ),
        isFalse,
      );
    });

    test('detectTargetWordsInText matches articles, diacritics, and stems', () {
      final hits = GeminiExerciseService.detectTargetWordsInText(
        'Nous avons visité une belle ecole près du Tisch et nous sommes résilients.',
        ['der Tisch', 'école', 'résilient', 'unmatched'],
      );

      expect(hits, containsAll(['der Tisch', 'école', 'résilient']));
      expect(hits, isNot(contains('unmatched')));
    });
  });

  group('Strict JSON parser gates for Expert exercises', () {
    test('05 SentenceProductionEval blocks pass if usage or grammar failed', () {
      final badUsage = SentenceProductionEval.fromJson({
        'passed': true,
        'word_used_correctly': false,
        'grammar_ok': true,
        'score': 85,
        'feedback': 'Misused word.',
        'corrected_sentence': 'Fixed.',
        'native_upgrade': 'Native.',
      });
      expect(badUsage.passed, isFalse);

      final good = SentenceProductionEval.fromJson({
        'passed': true,
        'word_used_correctly': true,
        'grammar_ok': true,
        'score': 92,
        'feedback': 'Great!',
        'corrected_sentence': 'Great.',
        'native_upgrade': 'Excellent.',
      });
      expect(good.passed, isTrue);
      expect(good.score, 92);
    });

    test('06 SpeakingEval checks required word count and score threshold', () {
      final pass = SpeakingEval.fromJson({
        'passed': true,
        'overall_score': 84,
        'fluency_score': 82,
        'grammar_score': 86,
        'word_checks': [
          {'word': 'resilient', 'used': true, 'used_correctly': true, 'note': 'Natural'},
          {'word': 'candid', 'used': true, 'used_correctly': true, 'note': 'Great'},
          {'word': 'nuance', 'used': false, 'used_correctly': false, 'note': 'Missed'},
        ],
        'feedback': 'Clear spontaneous speech.',
        'natural_model_answer': 'A candid leader stays resilient.',
      });
      expect(pass.passed, isTrue);
      expect(pass.correctlyUsedCount, 2);

      final failMissedWords = SpeakingEval.fromJson({
        'passed': true,
        'overall_score': 80,
        'fluency_score': 80,
        'grammar_score': 80,
        'word_checks': [
          {'word': 'resilient', 'used': false, 'used_correctly': false, 'note': 'Missing'},
          {'word': 'candid', 'used': false, 'used_correctly': false, 'note': 'Missing'},
        ],
        'feedback': 'Missed target words.',
        'natural_model_answer': 'Model.',
      });
      expect(failMissedWords.passed, isFalse);
    });

    test('07 ErrorCorrectionEval requires score >= 70 to pass', () {
      final lowScore = ErrorCorrectionEval.fromJson({
        'passed': true,
        'score': 60,
        'feedback': 'Still broken.',
        'ideal_correction': 'Fixed.',
        'rule_takeaway': 'Use dative.',
      });
      expect(lowScore.passed, isFalse);
    });

    test('08 ConversationReplyResult extracts naturally used words only', () {
      final res = ConversationReplyResult.fromJson({
        'reply': 'Sehr gut!',
        'word_feedback': [
          {'word': 'Entscheidung', 'used_naturally': true, 'note': 'Great!'},
          {'word': 'trotzdem', 'used_naturally': false, 'note': 'Wrong order'},
        ],
        'grammar_tip': 'Check verb-second word order.',
      });
      expect(res.naturallyUsedWords, ['Entscheidung']);
      expect(res.grammarTip, isNotEmpty);
    });

    test('09 SynonymPrecisionEval requires all 3 parts to pass', () {
      final missedNuance = SynonymPrecisionEval.fromJson({
        'passed': true,
        'score': 80,
        'blanks_correct': true,
        'explanation_accurate': false,
        'sentence_natural': true,
        'feedback': 'Revisit register.',
        'nuance_summary': 'Summary.',
      });
      expect(missedNuance.passed, isFalse);
    });

    test('10 ParagraphWritingEval counts correctly used words and clamps scores', () {
      final eval = ParagraphWritingEval.fromJson({
        'passed': true,
        'overall_score': 105,
        'vocabulary_score': 90,
        'grammar_score': 85,
        'coherence_score': 88,
        'word_checks': [
          {'word': 'alpha', 'used': true, 'used_correctly': true, 'note': 'ok'},
          {'word': 'beta', 'used': true, 'used_correctly': false, 'note': 'bad'},
          {'word': 'gamma', 'used': false, 'used_correctly': false, 'note': 'missing'},
        ],
        'strengths': ['Clear flow'],
        'improvements': ['Check beta'],
        'polished_paragraph': 'Polished text.',
      });
      expect(eval.passed, isTrue);
      expect(eval.overallScore, 100);
      expect(eval.correctlyUsedCount, 1);
    });
  });

  test('selectExpertWords prioritizes learned words and respects filters', () {
    final now = DateTime.utc(2026, 12, 7);
    VocabularyEntry w(String id, String text, String lang, {bool learned = false}) =>
        VocabularyEntry(
          id: id,
          word: text,
          language: lang,
          translation: 'ترجمة',
          translationLanguage: 'ar',
          createdAt: now,
          updatedAt: now,
          nextReviewAt: now,
          reviewCount: learned ? 3 : 0,
          repetitions: learned ? 3 : 0,
          intervalDays: learned ? 7 : 0,
        );

    final pool = [
      w('1', 'resilient', 'en', learned: true),
      w('2', 'candid', 'en', learned: false),
      w('3', 'This is a very long sentence entry that should be excluded.', 'en', learned: true),
      w('4', 'maison', 'fr', learned: true),
    ];

    final enOnly = selectExpertWords(
      pool,
      languageFilter: 'en',
      singleWordsOnly: true,
      count: 1,
    );
    expect(enOnly.map((e) => e.id).toList(), ['1']);

    final learnedOnly = selectExpertWords(
      pool,
      languageFilter: 'en',
      learnedOnly: true,
      singleWordsOnly: true,
      count: 5,
    );
    expect(learnedOnly.map((e) => e.id).toList(), ['1']);
  });
}
