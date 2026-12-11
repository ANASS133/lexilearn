import 'gemini_translation_service.dart';

/// Result wrapper for Gemini-powered Expert exercises (`05`, `07`, `08`, `09`, `10`).
class ExpertCallResult<T> {
  const ExpertCallResult.success(this.data) : errorMessage = null;
  const ExpertCallResult.failure(this.errorMessage) : data = null;

  final T? data;
  final String? errorMessage;

  bool get isSuccess => data != null;
}

/// 05 · Original Sentence Production evaluation.
class SentenceProductionEval {
  const SentenceProductionEval({
    required this.passed,
    required this.wordUsedCorrectly,
    required this.grammarOk,
    required this.score,
    required this.feedback,
    required this.correctedSentence,
    required this.nativeUpgrade,
  });

  final bool passed;
  final bool wordUsedCorrectly;
  final bool grammarOk;
  final int score;
  final String feedback;
  final String correctedSentence;
  final String nativeUpgrade;

  factory SentenceProductionEval.fromJson(Map<String, dynamic> json) {
    final wordOk = json['word_used_correctly'] == true;
    final grammarOk = json['grammar_ok'] == true;
    final rawPassed = json['passed'] == true;
    final score = ((json['score'] as num?)?.round() ?? 0).clamp(0, 100);
    return SentenceProductionEval(
      // Strict mastery gate: cannot pass if target word was misused or grammar failed.
      passed: rawPassed && wordOk && grammarOk,
      wordUsedCorrectly: wordOk,
      grammarOk: grammarOk,
      score: score,
      feedback: (json['feedback'] as String? ?? '').trim(),
      correctedSentence: (json['corrected_sentence'] as String? ?? '').trim(),
      nativeUpgrade: (json['native_upgrade'] as String? ?? '').trim(),
    );
  }
}

/// 06 · Speaking Challenge prompt & evaluation.
class SpeakingPrompt {
  const SpeakingPrompt({
    required this.question,
    required this.contextNote,
  });

  final String question;
  final String contextNote;

  factory SpeakingPrompt.fromJson(Map<String, dynamic> json) {
    return SpeakingPrompt(
      question: (json['question'] as String? ?? '').trim(),
      contextNote: (json['context_note'] as String? ?? '').trim(),
    );
  }
}

class SpeakingEval {
  const SpeakingEval({
    required this.passed,
    required this.overallScore,
    required this.fluencyScore,
    required this.grammarScore,
    required this.wordChecks,
    required this.feedback,
    required this.naturalModelAnswer,
  });

  final bool passed;
  final int overallScore;
  final int fluencyScore;
  final int grammarScore;
  final List<ParagraphWordCheck> wordChecks;
  final String feedback;
  final String naturalModelAnswer;

  int get correctlyUsedCount =>
      wordChecks.where((w) => w.used && w.usedCorrectly).length;

  factory SpeakingEval.fromJson(Map<String, dynamic> json) {
    final checks = <ParagraphWordCheck>[];
    if (json['word_checks'] is List) {
      for (final raw in (json['word_checks'] as List).whereType<Map>()) {
        final w = (raw['word'] as String? ?? '').trim();
        if (w.isEmpty) continue;
        checks.add(
          ParagraphWordCheck(
            word: w,
            used: raw['used'] == true,
            usedCorrectly: raw['used_correctly'] == true,
            note: (raw['note'] as String? ?? '').trim(),
          ),
        );
      }
    }
    final overall =
        ((json['overall_score'] as num?)?.round() ?? 0).clamp(0, 100);
    final allWordsOk = checks.isEmpty ||
        checks.where((w) => w.used && w.usedCorrectly).length >=
            ((checks.length + 1) ~/ 2);
    return SpeakingEval(
      passed: json['passed'] == true && overall >= 70 && allWordsOk,
      overallScore: overall,
      fluencyScore:
          ((json['fluency_score'] as num?)?.round() ?? overall).clamp(0, 100),
      grammarScore:
          ((json['grammar_score'] as num?)?.round() ?? overall).clamp(0, 100),
      wordChecks: checks,
      feedback: (json['feedback'] as String? ?? '').trim(),
      naturalModelAnswer:
          (json['natural_model_answer'] as String? ?? '').trim(),
    );
  }
}

/// 07 · Error Correction challenge prompt.
class ErrorCorrectionPrompt {
  const ErrorCorrectionPrompt({
    required this.flawedSentence,
    required this.errorCategory,
    required this.hint,
    required this.idealCorrection,
    required this.explanation,
  });

  final String flawedSentence;
  final String errorCategory;
  final String hint;
  final String idealCorrection;
  final String explanation;

  factory ErrorCorrectionPrompt.fromJson(Map<String, dynamic> json) {
    return ErrorCorrectionPrompt(
      flawedSentence: (json['flawed_sentence'] as String? ?? '').trim(),
      errorCategory: (json['error_category'] as String? ?? 'grammar').trim(),
      hint: (json['hint'] as String? ?? '').trim(),
      idealCorrection: (json['ideal_correction'] as String? ?? '').trim(),
      explanation: (json['explanation'] as String? ?? '').trim(),
    );
  }
}

/// 07 · Error Correction evaluation.
class ErrorCorrectionEval {
  const ErrorCorrectionEval({
    required this.passed,
    required this.score,
    required this.feedback,
    required this.idealCorrection,
    required this.ruleTakeaway,
  });

  final bool passed;
  final int score;
  final String feedback;
  final String idealCorrection;
  final String ruleTakeaway;

  factory ErrorCorrectionEval.fromJson(Map<String, dynamic> json) {
    final score = ((json['score'] as num?)?.round() ?? 0).clamp(0, 100);
    return ErrorCorrectionEval(
      passed: json['passed'] == true && score >= 70,
      score: score,
      feedback: (json['feedback'] as String? ?? '').trim(),
      idealCorrection: (json['ideal_correction'] as String? ?? '').trim(),
      ruleTakeaway: (json['rule_takeaway'] as String? ?? '').trim(),
    );
  }
}

/// 08 · AI Conversation Challenge message & turn evaluation.
class ConversationTurn {
  const ConversationTurn({
    required this.isUser,
    required this.text,
    this.grammarTip,
    this.verifiedWords = const [],
  });

  final bool isUser;
  final String text;
  final String? grammarTip;
  final List<String> verifiedWords;
}

class ConversationStartResult {
  const ConversationStartResult({
    required this.scenarioTitle,
    required this.openingMessage,
  });

  final String scenarioTitle;
  final String openingMessage;

  factory ConversationStartResult.fromJson(Map<String, dynamic> json) {
    return ConversationStartResult(
      scenarioTitle:
          (json['scenario_title'] as String? ?? 'Real-World Conversation')
              .trim(),
      openingMessage: (json['opening_message'] as String? ?? '').trim(),
    );
  }
}

class ConversationWordFeedback {
  const ConversationWordFeedback({
    required this.word,
    required this.usedNaturally,
    required this.note,
  });

  final String word;
  final bool usedNaturally;
  final String note;
}

class ConversationReplyResult {
  const ConversationReplyResult({
    required this.reply,
    required this.wordFeedback,
    required this.grammarTip,
  });

  final String reply;
  final List<ConversationWordFeedback> wordFeedback;
  final String grammarTip;

  List<String> get naturallyUsedWords => wordFeedback
      .where((w) => w.usedNaturally)
      .map((w) => w.word)
      .toList();

  factory ConversationReplyResult.fromJson(Map<String, dynamic> json) {
    final rawList = json['word_feedback'];
    final items = <ConversationWordFeedback>[];
    if (rawList is List) {
      for (final raw in rawList.whereType<Map>()) {
        final w = (raw['word'] as String? ?? '').trim();
        if (w.isEmpty) continue;
        items.add(
          ConversationWordFeedback(
            word: w,
            usedNaturally: raw['used_naturally'] == true,
            note: (raw['note'] as String? ?? '').trim(),
          ),
        );
      }
    }
    return ConversationReplyResult(
      reply: (json['reply'] as String? ?? '').trim(),
      wordFeedback: items,
      grammarTip: (json['grammar_tip'] as String? ?? '').trim(),
    );
  }
}

/// 09 · Synonym Precision challenge prompt.
class SynonymPrecisionPrompt {
  const SynonymPrecisionPrompt({
    required this.words,
    required this.fillBlankA,
    required this.answerA,
    required this.fillBlankB,
    required this.answerB,
    required this.explainPrompt,
    required this.nuanceGuide,
  });

  final List<String> words;
  final String fillBlankA;
  final String answerA;
  final String fillBlankB;
  final String answerB;
  final String explainPrompt;
  final String nuanceGuide;

  factory SynonymPrecisionPrompt.fromJson(Map<String, dynamic> json) {
    final rawWords = json['words'];
    final words = <String>[];
    if (rawWords is List) {
      for (final item in rawWords) {
        final w = item.toString().trim();
        if (w.isNotEmpty) words.add(w);
      }
    }
    return SynonymPrecisionPrompt(
      words: words,
      fillBlankA: (json['fill_blank_a'] as String? ?? '').trim(),
      answerA: (json['answer_a'] as String? ?? '').trim(),
      fillBlankB: (json['fill_blank_b'] as String? ?? '').trim(),
      answerB: (json['answer_b'] as String? ?? '').trim(),
      explainPrompt: (json['explain_prompt'] as String? ?? '').trim(),
      nuanceGuide: (json['nuance_guide'] as String? ?? '').trim(),
    );
  }
}

/// 09 · Synonym Precision evaluation.
class SynonymPrecisionEval {
  const SynonymPrecisionEval({
    required this.passed,
    required this.score,
    required this.blanksCorrect,
    required this.explanationAccurate,
    required this.sentenceNatural,
    required this.feedback,
    required this.nuanceSummary,
  });

  final bool passed;
  final int score;
  final bool blanksCorrect;
  final bool explanationAccurate;
  final bool sentenceNatural;
  final String feedback;
  final String nuanceSummary;

  factory SynonymPrecisionEval.fromJson(Map<String, dynamic> json) {
    final blanks = json['blanks_correct'] == true;
    final expOk = json['explanation_accurate'] == true;
    final sentOk = json['sentence_natural'] == true;
    final score = ((json['score'] as num?)?.round() ?? 0).clamp(0, 100);
    return SynonymPrecisionEval(
      passed: json['passed'] == true && blanks && expOk && sentOk,
      score: score,
      blanksCorrect: blanks,
      explanationAccurate: expOk,
      sentenceNatural: sentOk,
      feedback: (json['feedback'] as String? ?? '').trim(),
      nuanceSummary: (json['nuance_summary'] as String? ?? '').trim(),
    );
  }
}

/// 10 · Vocabulary Writing Challenge per-word check & paragraph evaluation.
class ParagraphWordCheck {
  const ParagraphWordCheck({
    required this.word,
    required this.used,
    required this.usedCorrectly,
    required this.note,
  });

  final String word;
  final bool used;
  final bool usedCorrectly;
  final String note;
}

class ParagraphWritingEval {
  const ParagraphWritingEval({
    required this.passed,
    required this.overallScore,
    required this.vocabularyScore,
    required this.grammarScore,
    required this.coherenceScore,
    required this.wordChecks,
    required this.strengths,
    required this.improvements,
    required this.polishedParagraph,
  });

  final bool passed;
  final int overallScore;
  final int vocabularyScore;
  final int grammarScore;
  final int coherenceScore;
  final List<ParagraphWordCheck> wordChecks;
  final List<String> strengths;
  final List<String> improvements;
  final String polishedParagraph;

  int get correctlyUsedCount =>
      wordChecks.where((w) => w.used && w.usedCorrectly).length;

  factory ParagraphWritingEval.fromJson(Map<String, dynamic> json) {
    final checks = <ParagraphWordCheck>[];
    if (json['word_checks'] is List) {
      for (final raw in (json['word_checks'] as List).whereType<Map>()) {
        final w = (raw['word'] as String? ?? '').trim();
        if (w.isEmpty) continue;
        checks.add(
          ParagraphWordCheck(
            word: w,
            used: raw['used'] == true,
            usedCorrectly: raw['used_correctly'] == true,
            note: (raw['note'] as String? ?? '').trim(),
          ),
        );
      }
    }
    List<String> strList(Object? raw) {
      if (raw is! List) return const [];
      return raw
          .map((e) => e.toString().trim())
          .where((s) => s.isNotEmpty)
          .toList();
    }

    final overall = ((json['overall_score'] as num?)?.round() ?? 0).clamp(0, 100);
    return ParagraphWritingEval(
      passed: json['passed'] == true && overall >= 70,
      overallScore: overall,
      vocabularyScore:
          ((json['vocabulary_score'] as num?)?.round() ?? overall).clamp(0, 100),
      grammarScore:
          ((json['grammar_score'] as num?)?.round() ?? overall).clamp(0, 100),
      coherenceScore:
          ((json['coherence_score'] as num?)?.round() ?? overall).clamp(0, 100),
      wordChecks: checks,
      strengths: strList(json['strengths']),
      improvements: strList(json['improvements']),
      polishedParagraph: (json['polished_paragraph'] as String? ?? '').trim(),
    );
  }
}

/// Powers LexiLearn's Phase 2 Gemini Expert exercises (`05`, `07`, `08`, `09`, `10`).
class GeminiExerciseService {
  const GeminiExerciseService(this._gemini);

  final GeminiTranslationService _gemini;

  static String languageName(String code) => switch (code) {
        'fr' => 'French',
        'de' => 'German',
        _ => 'English',
      };

  static String _normalizeForComparison(String s) {
    return s
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r"""[.,!?;:"'«»„“”()\[\]{}]"""), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String _stripDiacritics(String s) {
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

  static String _stripLeadingArticle(String s) {
    return s
        .replaceFirst(
          RegExp(
            r"^(?:the|a|an|le|la|les|un|une|des|du|l'|d'|der|die|das|ein|eine|einen|einem|einer)\s+",
            caseSensitive: false,
          ),
          '',
        )
        .trim();
  }

  /// Returns `true` if the learner merely pasted or copied [savedExample].
  static bool isCopiedFromExample(String userSentence, String savedExample) {
    final u = _normalizeForComparison(userSentence);
    final ex = _normalizeForComparison(savedExample);
    if (u.isEmpty || ex.isEmpty) return false;
    return u == ex;
  }

  /// Live client-side detector indicating which [targetWords] appear in [text]
  /// (tolerating leading articles and minor inflection stems) before Gemini
  /// verifies accurate semantic/grammatical usage.
  static Set<String> detectTargetWordsInText(
    String text,
    Iterable<String> targetWords,
  ) {
    final normText = _stripDiacritics(_normalizeForComparison(text));
    if (normText.isEmpty) return const {};

    final matched = <String>{};
    for (final word in targetWords) {
      final cleanTarget = _stripDiacritics(
        _normalizeForComparison(_stripLeadingArticle(word)),
      );
      if (cleanTarget.isEmpty) continue;
      if (cleanTarget.contains(' ')) {
        if (normText.contains(cleanTarget)) {
          matched.add(word);
        }
        continue;
      }
      // Match whole word or common inflected stem (at least 4 chars for prefix).
      final exactRx = RegExp('(?<![a-z0-9])${RegExp.escape(cleanTarget)}(?![a-z0-9])');
      if (exactRx.hasMatch(normText)) {
        matched.add(word);
        continue;
      }
      if (cleanTarget.length >= 5) {
        final stem = cleanTarget.substring(0, cleanTarget.length - 1);
        final stemRx = RegExp('(?<![a-z0-9])${RegExp.escape(stem)}[a-z]{0,5}(?![a-z0-9])');
        if (stemRx.hasMatch(normText)) {
          matched.add(word);
        }
      }
    }
    return matched;
  }

  /// 05 · Evaluates an original sentence written by the learner.
  Future<ExpertCallResult<SentenceProductionEval>> evaluateOriginalSentence({
    required String targetWord,
    required String language,
    required String userSentence,
    String? arabicMeaning,
  }) async {
    final lang = languageName(language);
    const schema = {
      'type': 'OBJECT',
      'properties': {
        'passed': {'type': 'BOOLEAN'},
        'word_used_correctly': {'type': 'BOOLEAN'},
        'grammar_ok': {'type': 'BOOLEAN'},
        'score': {'type': 'INTEGER'},
        'feedback': {'type': 'STRING'},
        'corrected_sentence': {'type': 'STRING'},
        'native_upgrade': {'type': 'STRING'},
      },
      'required': [
        'passed',
        'word_used_correctly',
        'grammar_ok',
        'score',
        'feedback',
        'corrected_sentence',
        'native_upgrade',
      ],
    };

    final res = await _gemini.callStructuredJson(
      systemInstruction:
          'You are a strict but encouraging $lang language examiner for LexiLearn. '
          'Evaluate whether the learner wrote a genuine, grammatically sound sentence '
          'that uses the target word with accurate meaning and collocation. '
          'Reject vague filler sentences like "I know the word X". '
          'Return only valid JSON matching the schema.',
      userPrompt:
          'Target language: $lang\n'
          'Required vocabulary word: "$targetWord"\n'
          '${arabicMeaning != null && arabicMeaning.trim().isNotEmpty ? 'Reference Arabic meaning: "$arabicMeaning"\n' : ''}'
          'Learner sentence: "${userSentence.trim()}"\n\n'
          'Grade strictly (0-100). Set passed=true ONLY if word_used_correctly=true, '
          'grammar_ok=true, and the sentence demonstrates real meaning (score >= 75). '
          'Keep feedback concise (1-2 sentences). Provide corrected_sentence and a natural B2/C1 native_upgrade.',
      responseSchema: schema,
      temperature: 0.2,
    );

    if (!res.isSuccess || res.data == null) {
      return ExpertCallResult.failure(
        res.errorMessage ?? 'Could not evaluate sentence.',
      );
    }
    return ExpertCallResult.success(SentenceProductionEval.fromJson(res.data!));
  }

  /// 06 · Generates a spoken interview/discussion question tailored to 2–3 words.
  Future<ExpertCallResult<SpeakingPrompt>> generateSpeakingPrompt({
    required String language,
    required List<String> targetWords,
  }) async {
    final lang = languageName(language);
    const schema = {
      'type': 'OBJECT',
      'properties': {
        'question': {'type': 'STRING'},
        'context_note': {'type': 'STRING'},
      },
      'required': ['question', 'context_note'],
    };

    final res = await _gemini.callStructuredJson(
      systemInstruction:
          'You design spontaneous speaking prompts in $lang for LexiLearn. '
          'Ask ONE natural, engaging, open-ended question strictly in $lang '
          'that invites a 2-4 sentence spoken answer where the target words fit organically. '
          'Do NOT mention the target words inside the question. Return only valid JSON.',
      userPrompt:
          'Target language: $lang\n'
          'Required learned words to incorporate verbally: ${targetWords.join(', ')}\n'
          'Provide question (in $lang) and a brief context_note (1 short phrase like "Opinion · Daily Life").',
      responseSchema: schema,
      temperature: 0.7,
    );

    if (!res.isSuccess || res.data == null) {
      return ExpertCallResult.failure(
        res.errorMessage ?? 'Could not generate speaking question.',
      );
    }
    final parsed = SpeakingPrompt.fromJson(res.data!);
    if (parsed.question.isEmpty) {
      return const ExpertCallResult.failure(
        'Gemini returned an empty speaking question.',
      );
    }
    return ExpertCallResult.success(parsed);
  }

  /// 06 · Evaluates the learner's spoken transcript for fluency, grammar, and target words.
  Future<ExpertCallResult<SpeakingEval>> evaluateSpeakingResponse({
    required String language,
    required String question,
    required List<String> targetWords,
    required String transcript,
  }) async {
    final lang = languageName(language);
    const schema = {
      'type': 'OBJECT',
      'properties': {
        'passed': {'type': 'BOOLEAN'},
        'overall_score': {'type': 'INTEGER'},
        'fluency_score': {'type': 'INTEGER'},
        'grammar_score': {'type': 'INTEGER'},
        'word_checks': {
          'type': 'ARRAY',
          'items': {
            'type': 'OBJECT',
            'properties': {
              'word': {'type': 'STRING'},
              'used': {'type': 'BOOLEAN'},
              'used_correctly': {'type': 'BOOLEAN'},
              'note': {'type': 'STRING'},
            },
            'required': ['word', 'used', 'used_correctly', 'note'],
          },
        },
        'feedback': {'type': 'STRING'},
        'natural_model_answer': {'type': 'STRING'},
      },
      'required': [
        'passed',
        'overall_score',
        'fluency_score',
        'grammar_score',
        'word_checks',
        'feedback',
        'natural_model_answer',
      ],
    };

    final res = await _gemini.callStructuredJson(
      systemInstruction:
          'You are a $lang speaking examiner for LexiLearn. '
          'Evaluate the learner\'s transcribed spoken answer (ignore missing speech-to-text punctuation). '
          'Check EVERY required target word (exact string) in word_checks for whether it was used (accept inflections/conjugations) '
          'and used naturally with correct meaning. Score fluency, grammar, and overall (0-100). '
          'Provide concise spoken coaching feedback and a natural_model_answer (2-3 spoken sentences in $lang incorporating the target words). '
          'Return only valid JSON.',
      userPrompt:
          'Language: $lang\n'
          'Spoken question: "$question"\n'
          'Required vocabulary words: ${targetWords.join(', ')}\n'
          'Learner spoken transcript: "${transcript.trim()}"',
      responseSchema: schema,
      temperature: 0.25,
    );

    if (!res.isSuccess || res.data == null) {
      return ExpertCallResult.failure(
        res.errorMessage ?? 'Could not evaluate spoken response.',
      );
    }
    return ExpertCallResult.success(SpeakingEval.fromJson(res.data!));
  }

  /// 07 · Generates a flawed sentence for Error Correction.
  Future<ExpertCallResult<ErrorCorrectionPrompt>> generateErrorCorrection({
    required String targetWord,
    required String language,
    String? arabicMeaning,
  }) async {
    final lang = languageName(language);
    const schema = {
      'type': 'OBJECT',
      'properties': {
        'flawed_sentence': {'type': 'STRING'},
        'error_category': {
          'type': 'STRING',
          'enum': [
            'preposition',
            'grammar',
            'gender_article',
            'collocation',
            'vocabulary',
          ],
        },
        'hint': {'type': 'STRING'},
        'ideal_correction': {'type': 'STRING'},
        'explanation': {'type': 'STRING'},
      },
      'required': [
        'flawed_sentence',
        'error_category',
        'hint',
        'ideal_correction',
        'explanation',
      ],
    };

    final res = await _gemini.callStructuredJson(
      systemInstruction:
          'You design B2-C1 linguistic precision error-correction drills in $lang for LexiLearn. '
          'Create ONE realistic sentence (10-22 words) involving the target word that contains '
          'exactly 1 or 2 subtle, realistic learner errors (wrong preposition, wrong grammatical gender/case, '
          'wrong verb form, false-friend collocation, or misuse of the word). '
          'The flawed sentence must differ clearly from ideal_correction. '
          'Return only valid JSON matching the schema.',
      userPrompt:
          'Target language: $lang\n'
          'Focus vocabulary word: "$targetWord"\n'
          '${arabicMeaning != null && arabicMeaning.trim().isNotEmpty ? 'Arabic meaning: "$arabicMeaning"\n' : ''}'
          'Create a flawed_sentence with a clear linguistic mistake, plus error_category, a brief non-spoiler hint, ideal_correction, and explanation.',
      responseSchema: schema,
      temperature: 0.65,
    );

    if (!res.isSuccess || res.data == null) {
      return ExpertCallResult.failure(
        res.errorMessage ?? 'Could not generate error correction challenge.',
      );
    }
    final parsed = ErrorCorrectionPrompt.fromJson(res.data!);
    if (parsed.flawedSentence.isEmpty || parsed.idealCorrection.isEmpty) {
      return const ExpertCallResult.failure(
        'Gemini returned an incomplete error correction prompt.',
      );
    }
    return ExpertCallResult.success(parsed);
  }

  /// 07 · Evaluates the learner's correction of a flawed sentence.
  Future<ExpertCallResult<ErrorCorrectionEval>> evaluateErrorCorrection({
    required String language,
    required ErrorCorrectionPrompt challenge,
    required String userCorrection,
  }) async {
    final lang = languageName(language);
    const schema = {
      'type': 'OBJECT',
      'properties': {
        'passed': {'type': 'BOOLEAN'},
        'score': {'type': 'INTEGER'},
        'feedback': {'type': 'STRING'},
        'ideal_correction': {'type': 'STRING'},
        'rule_takeaway': {'type': 'STRING'},
      },
      'required': [
        'passed',
        'score',
        'feedback',
        'ideal_correction',
        'rule_takeaway',
      ],
    };

    final res = await _gemini.callStructuredJson(
      systemInstruction:
          'You grade error-correction answers in $lang for LexiLearn. '
          'Accept any grammatically and semantically valid fix that resolves the original error '
          'without introducing new errors. Reject unchanged sentences or broken fixes. '
          'Return only valid JSON matching the schema.',
      userPrompt:
          'Target language: $lang\n'
          'Original flawed sentence: "${challenge.flawedSentence}"\n'
          'Intended error (${challenge.errorCategory}): ${challenge.explanation}\n'
          'Reference correction: "${challenge.idealCorrection}"\n'
          'Learner correction: "${userCorrection.trim()}"\n\n'
          'Evaluate strictly (0-100). Provide concise feedback, ideal_correction, and a short rule_takeaway.',
      responseSchema: schema,
      temperature: 0.2,
    );

    if (!res.isSuccess || res.data == null) {
      return ExpertCallResult.failure(
        res.errorMessage ?? 'Could not evaluate correction.',
      );
    }
    return ExpertCallResult.success(ErrorCorrectionEval.fromJson(res.data!));
  }

  /// 08 · Starts an AI Conversation Challenge targeting 5 words.
  Future<ExpertCallResult<ConversationStartResult>> startConversation({
    required String language,
    required List<String> targetWords,
  }) async {
    final lang = languageName(language);
    const schema = {
      'type': 'OBJECT',
      'properties': {
        'scenario_title': {'type': 'STRING'},
        'opening_message': {'type': 'STRING'},
      },
      'required': ['scenario_title', 'opening_message'],
    };

    final res = await _gemini.callStructuredJson(
      systemInstruction:
          'You are a natural, friendly native $lang conversation partner in LexiLearn. '
          'Create a realistic real-world scenario where the learner can naturally weave in '
          'their target vocabulary words during conversation. '
          'Write opening_message strictly in $lang (2-3 natural sentences ending with an open question). '
          'Do NOT list the target words in your message. Return only valid JSON.',
      userPrompt:
          'Target language: $lang\n'
          'Learner target words to incorporate naturally: ${targetWords.join(', ')}\n'
          'Choose a concrete everyday or professional scenario where these words fit naturally, and start the conversation.',
      responseSchema: schema,
      temperature: 0.7,
    );

    if (!res.isSuccess || res.data == null) {
      return ExpertCallResult.failure(
        res.errorMessage ?? 'Could not start AI conversation.',
      );
    }
    final parsed = ConversationStartResult.fromJson(res.data!);
    if (parsed.openingMessage.isEmpty) {
      return const ExpertCallResult.failure(
        'Gemini returned an empty conversation opener.',
      );
    }
    return ExpertCallResult.success(parsed);
  }

  /// 08 · Processes a learner turn in AI Conversation and verifies target word usage.
  Future<ExpertCallResult<ConversationReplyResult>> sendConversationTurn({
    required String language,
    required String scenarioTitle,
    required List<String> allTargetWords,
    required Set<String> remainingTargetWords,
    required List<ConversationTurn> history,
    required String userMessage,
  }) async {
    final lang = languageName(language);
    const schema = {
      'type': 'OBJECT',
      'properties': {
        'reply': {'type': 'STRING'},
        'word_feedback': {
          'type': 'ARRAY',
          'items': {
            'type': 'OBJECT',
            'properties': {
              'word': {'type': 'STRING'},
              'used_naturally': {'type': 'BOOLEAN'},
              'note': {'type': 'STRING'},
            },
            'required': ['word', 'used_naturally', 'note'],
          },
        },
        'grammar_tip': {'type': 'STRING'},
      },
      'required': ['reply', 'word_feedback', 'grammar_tip'],
    };

    final transcript = history
        .take(12)
        .map((t) => '${t.isUser ? "Learner" : "Partner"}: ${t.text}')
        .join('\n');

    final res = await _gemini.callStructuredJson(
      systemInstruction:
          'You are a natural native $lang conversation partner and examiner for LexiLearn. '
          '1) Reply naturally in $lang (2-3 sentences + a follow-up question that gently invites the remaining target words without explicitly naming them). '
          '2) Check the learner\'s LATEST message against the remaining target words: ONLY include words the learner attempted in this latest message inside word_feedback, using the EXACT word string from the target list. '
          'Mark used_naturally=true ONLY if used with accurate meaning and grammar (inflected/conjugated forms count). '
          '3) If the learner made a noticeable grammar or phrasing mistake in their latest message, put a concise 1-sentence correction in grammar_tip; otherwise set grammar_tip to "". '
          'Return only valid JSON.',
      userPrompt:
          'Language: $lang\n'
          'Scenario: $scenarioTitle\n'
          'All target words: ${allTargetWords.join(', ')}\n'
          'Remaining unused target words: ${remainingTargetWords.join(', ')}\n\n'
          'Conversation so far:\n$transcript\n'
          'Learner (latest message): ${userMessage.trim()}',
      responseSchema: schema,
      temperature: 0.55,
    );

    if (!res.isSuccess || res.data == null) {
      return ExpertCallResult.failure(
        res.errorMessage ?? 'Could not send message to Gemini.',
      );
    }
    final parsed = ConversationReplyResult.fromJson(res.data!);
    if (parsed.reply.isEmpty) {
      return const ExpertCallResult.failure('Gemini returned an empty reply.');
    }
    return ExpertCallResult.success(parsed);
  }

  /// 09 · Generates a B2-C1 Synonym Precision challenge around [targetWord].
  Future<ExpertCallResult<SynonymPrecisionPrompt>> generateSynonymPrecision({
    required String targetWord,
    required String language,
    List<String> seedSynonyms = const [],
  }) async {
    final lang = languageName(language);
    const schema = {
      'type': 'OBJECT',
      'properties': {
        'words': {
          'type': 'ARRAY',
          'items': {'type': 'STRING'},
        },
        'fill_blank_a': {'type': 'STRING'},
        'answer_a': {'type': 'STRING'},
        'fill_blank_b': {'type': 'STRING'},
        'answer_b': {'type': 'STRING'},
        'explain_prompt': {'type': 'STRING'},
        'nuance_guide': {'type': 'STRING'},
      },
      'required': [
        'words',
        'fill_blank_a',
        'answer_a',
        'fill_blank_b',
        'answer_b',
        'explain_prompt',
        'nuance_guide',
      ],
    };

    final seedHint = seedSynonyms.isNotEmpty
        ? 'Optional dictionary synonyms for inspiration: ${seedSynonyms.take(5).join(', ')}\n'
        : '';

    final res = await _gemini.callStructuredJson(
      systemInstruction:
          'You design B2-C1 Synonym Precision exercises in $lang for LexiLearn. '
          'Choose 2 or 3 closely related, commonly confused synonyms/near-synonyms in $lang '
          'that MUST include the target word. '
          'Create two contrasting sentences (fill_blank_a and fill_blank_b) with "_____" where '
          'answer_a and answer_b are DIFFERENT words from your words list and each blank uniquely fits its answer by nuance, register, or collocation. '
          'Never include the answer word inside the sentence. Return only valid JSON.',
      userPrompt:
          'Target language: $lang\n'
          'Target word (MUST be in words list): "$targetWord"\n'
          '$seedHint'
          'Provide words (2-3 items), fill_blank_a + answer_a, fill_blank_b + answer_b, '
          'explain_prompt (asking the learner to explain the nuance difference and write a sentence with "$targetWord"), '
          'and nuance_guide (concise comparison reference).',
      responseSchema: schema,
      temperature: 0.45,
    );

    if (!res.isSuccess || res.data == null) {
      return ExpertCallResult.failure(
        res.errorMessage ?? 'Could not generate synonym precision challenge.',
      );
    }
    final parsed = SynonymPrecisionPrompt.fromJson(res.data!);
    if (parsed.words.length < 2 ||
        parsed.fillBlankA.isEmpty ||
        parsed.fillBlankB.isEmpty) {
      return const ExpertCallResult.failure(
        'Gemini returned an incomplete synonym challenge.',
      );
    }
    return ExpertCallResult.success(parsed);
  }

  /// 09 · Evaluates the learner's Synonym Precision answers (2 blanks + explanation + sentence).
  Future<ExpertCallResult<SynonymPrecisionEval>> evaluateSynonymPrecision({
    required String targetWord,
    required String language,
    required SynonymPrecisionPrompt challenge,
    required String userBlankA,
    required String userBlankB,
    required String userExplanation,
    required String userSentence,
  }) async {
    final lang = languageName(language);
    const schema = {
      'type': 'OBJECT',
      'properties': {
        'passed': {'type': 'BOOLEAN'},
        'score': {'type': 'INTEGER'},
        'blanks_correct': {'type': 'BOOLEAN'},
        'explanation_accurate': {'type': 'BOOLEAN'},
        'sentence_natural': {'type': 'BOOLEAN'},
        'feedback': {'type': 'STRING'},
        'nuance_summary': {'type': 'STRING'},
      },
      'required': [
        'passed',
        'score',
        'blanks_correct',
        'explanation_accurate',
        'sentence_natural',
        'feedback',
        'nuance_summary',
      ],
    };

    final res = await _gemini.callStructuredJson(
      systemInstruction:
          'You are a B2-C1 $lang lexical nuance examiner for LexiLearn. '
          'Grade all three parts strictly: (1) both contrasting sentence blanks (accept proper inflection/conjugation), '
          '(2) whether the learner accurately distinguished the nuance between the words (accept explanations written in $lang, English, or Arabic), '
          '(3) whether the learner\'s original sentence uses the target word naturally with its true nuance. '
          'Return only valid JSON.',
      userPrompt:
          'Language: $lang\n'
          'Word set: ${challenge.words.join(' vs ')}\n'
          'Target word for original sentence: "$targetWord"\n'
          'Nuance reference: ${challenge.nuanceGuide}\n\n'
          'Blank A: "${challenge.fillBlankA}" | Expected: "${challenge.answerA}" | Learner: "${userBlankA.trim()}"\n'
          'Blank B: "${challenge.fillBlankB}" | Expected: "${challenge.answerB}" | Learner: "${userBlankB.trim()}"\n'
          'Learner explanation of differences: "${userExplanation.trim()}"\n'
          'Learner original sentence using "$targetWord": "${userSentence.trim()}"\n\n'
          'Provide strict score (0-100), boolean checks, concise feedback, and a crisp nuance_summary.',
      responseSchema: schema,
      temperature: 0.2,
    );

    if (!res.isSuccess || res.data == null) {
      return ExpertCallResult.failure(
        res.errorMessage ?? 'Could not evaluate synonym precision.',
      );
    }
    return ExpertCallResult.success(SynonymPrecisionEval.fromJson(res.data!));
  }

  /// 10 · Generates a cohesive writing topic prompt connecting 5–10 learned words.
  Future<ExpertCallResult<String>> generateWritingPrompt({
    required String language,
    required List<String> targetWords,
  }) async {
    final lang = languageName(language);
    const schema = {
      'type': 'OBJECT',
      'properties': {
        'topic_prompt': {'type': 'STRING'},
      },
      'required': ['topic_prompt'],
    };

    final res = await _gemini.callStructuredJson(
      systemInstruction:
          'You create short, inspiring B2-C1 paragraph writing prompts in $lang for LexiLearn. '
          'Write a 1-2 sentence prompt that naturally ties together the learner\'s selected words '
          'without listing the words inside the prompt. Return only valid JSON.',
      userPrompt:
          'Target language: $lang\n'
          'Words to weave into a paragraph: ${targetWords.join(', ')}\n'
          'Write one concrete, engaging topic_prompt in $lang.',
      responseSchema: schema,
      temperature: 0.7,
    );

    if (!res.isSuccess || res.data == null) {
      return ExpertCallResult.failure(
        res.errorMessage ?? 'Could not generate writing prompt.',
      );
    }
    final prompt = (res.data!['topic_prompt'] as String? ?? '').trim();
    if (prompt.isEmpty) {
      return const ExpertCallResult.failure('Empty writing prompt returned.');
    }
    return ExpertCallResult.success(prompt);
  }

  /// 10 · Evaluates a learner's multi-word paragraph incorporating 5–10 vocabulary words.
  Future<ExpertCallResult<ParagraphWritingEval>> evaluateParagraphWriting({
    required String language,
    required List<String> targetWords,
    required String paragraph,
    String? topicPrompt,
  }) async {
    final lang = languageName(language);
    const schema = {
      'type': 'OBJECT',
      'properties': {
        'passed': {'type': 'BOOLEAN'},
        'overall_score': {'type': 'INTEGER'},
        'vocabulary_score': {'type': 'INTEGER'},
        'grammar_score': {'type': 'INTEGER'},
        'coherence_score': {'type': 'INTEGER'},
        'word_checks': {
          'type': 'ARRAY',
          'items': {
            'type': 'OBJECT',
            'properties': {
              'word': {'type': 'STRING'},
              'used': {'type': 'BOOLEAN'},
              'used_correctly': {'type': 'BOOLEAN'},
              'note': {'type': 'STRING'},
            },
            'required': ['word', 'used', 'used_correctly', 'note'],
          },
        },
        'strengths': {
          'type': 'ARRAY',
          'items': {'type': 'STRING'},
        },
        'improvements': {
          'type': 'ARRAY',
          'items': {'type': 'STRING'},
        },
        'polished_paragraph': {'type': 'STRING'},
      },
      'required': [
        'passed',
        'overall_score',
        'vocabulary_score',
        'grammar_score',
        'coherence_score',
        'word_checks',
        'strengths',
        'improvements',
        'polished_paragraph',
      ],
    };

    final res = await _gemini.callStructuredJson(
      systemInstruction:
          'You are an expert $lang writing examiner for LexiLearn. '
          'Evaluate the learner\'s paragraph on vocabulary accuracy, grammar, and narrative coherence. '
          'In word_checks, include EVERY required word using the exact string from the target list, '
          'checking whether it was used (accepting proper inflections/conjugations) and whether it was used correctly in context. '
          'Provide 2-3 concise strengths, 2-3 specific improvements, and a natural polished_paragraph preserving the learner\'s ideas and target words. '
          'Set passed=true only if overall_score >= 70 and at least 80% of target words were used correctly. '
          'Return only valid JSON.',
      userPrompt:
          'Target language: $lang\n'
          '${topicPrompt != null && topicPrompt.trim().isNotEmpty ? 'Topic prompt: "$topicPrompt"\n' : ''}'
          'Required vocabulary words (${targetWords.length}): ${targetWords.join(', ')}\n\n'
          'Learner paragraph:\n"""\n${paragraph.trim()}\n"""',
      responseSchema: schema,
      temperature: 0.25,
      timeout: const Duration(seconds: 28),
    );

    if (!res.isSuccess || res.data == null) {
      return ExpertCallResult.failure(
        res.errorMessage ?? 'Could not evaluate paragraph.',
      );
    }
    return ExpertCallResult.success(ParagraphWritingEval.fromJson(res.data!));
  }
}
