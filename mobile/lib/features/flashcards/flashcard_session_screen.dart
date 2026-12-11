import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../app/theme.dart';
import '../../core/constants/languages.dart';
import '../../core/models/quiz_result.dart';
import '../../core/models/review_log.dart';
import '../../core/models/vocabulary_entry.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/lexical_enrichment_service.dart';
import '../../core/services/spaced_repetition_service.dart';
import '../../shared/widgets/empty_state.dart';
import '../../shared/widgets/language_badge.dart';
import '../../shared/widgets/mastery_signal_meter.dart';

/// Verified adaptive learning session powered strictly by active recall,
/// spelling, audio dictation, monolingual definitions, and fresh context.
///
/// Multiple-choice guessing, self-evaluated "Got it" passes, and positive
/// ratings after incorrect answers are strictly eliminated.
class FlashcardSessionScreen extends ConsumerStatefulWidget {
  const FlashcardSessionScreen({
    super.key,
    this.languageFilter,
    this.difficultOnly = false,
    this.learnedOnly = false,
    this.stageOverride,
  });

  final String? languageFilter;
  final bool difficultOnly;
  final bool learnedOnly;
  final LearningStage? stageOverride;

  @override
  ConsumerState<FlashcardSessionScreen> createState() =>
      _FlashcardSessionScreenState();
}

class _FlashcardSessionScreenState
    extends ConsumerState<FlashcardSessionScreen> {
  static const Uuid _uuid = Uuid();

  /// Remembers sentences already shown during this app run so repeated sessions
  /// always rotate to fresh, unseen sentences.
  static final Map<String, Set<String>> _usedSentencesByWord = {};

  final TextEditingController _typedController = TextEditingController();
  final FocusNode _typedFocusNode = FocusNode();

  List<LearningStep> _steps = [];
  bool _initialized = false;
  bool _submitting = false;
  bool _loadingStepContent = false;
  int _stepGeneration = 0;

  // Current step state
  bool _revealed = false;
  bool? _stepSucceeded;
  bool _accentNotice = false;
  bool _usedTranslationHint = false;
  bool _audioError = false;
  String? _stepFallbackNotice;

  /// Mistakes made on *earlier* steps for a given word in this session.
  final Map<String, int> _priorMistakesByWord = {};
  final Set<String> _requeuedWords = {};

  int _completedSteps = 0;
  int _completedWords = 0;
  int _firstAttemptCorrectWords = 0;
  final Map<ReviewRating, int> _ratingCounts = {
    for (final r in ReviewRating.values) r: 0,
  };

  @override
  void dispose() {
    _typedController.dispose();
    _typedFocusNode.dispose();
    super.dispose();
  }

  String _screenTitle() {
    if (widget.stageOverride != null) {
      return widget.stageOverride!.title;
    }
    if (widget.difficultOnly) return 'Weak Words Studio';
    if (widget.learnedOnly) return 'Verify Learned Words';
    return 'Verified Learning';
  }

  void _initSession(
    List<VocabularyEntry> allEntries,
    List<ReviewLog> allLogs,
  ) {
    if (_initialized) return;
    _initialized = true;

    final scheduler = ref.read(spacedRepetitionProvider);
    List<VocabularyEntry> selectedWords;

    if (widget.stageOverride != null) {
      selectedWords = _selectWordsForStageOverride(
        allEntries: allEntries,
        allLogs: allLogs,
        stage: widget.stageOverride!,
      );
    } else {
      selectedWords = scheduler.buildSmartQueue(
        allEntries: allEntries,
        allLogs: allLogs,
        languageFilter: widget.languageFilter,
        weakWordsOnly: widget.difficultOnly,
        learnedOnly: widget.learnedOnly,
      );
    }

    final builtSteps = <LearningStep>[];
    for (final word in selectedWords) {
      if (widget.stageOverride != null) {
        builtSteps.add(_buildSingleOverrideStep(word, widget.stageOverride!));
      } else {
        builtSteps.addAll(
          scheduler.buildAdaptiveStepsForWord(word, allEntries),
        );
      }
    }

    _steps = builtSteps;
    if (_steps.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _prepareCurrentStep();
      });
    }
  }

  List<VocabularyEntry> _selectWordsForStageOverride({
    required List<VocabularyEntry> allEntries,
    required List<ReviewLog> allLogs,
    required LearningStage stage,
  }) {
    final scheduler = ref.read(spacedRepetitionProvider);
    bool eligible(VocabularyEntry e) {
      if (e.deleted) return false;
      if (widget.languageFilter != null && e.language != widget.languageFilter) {
        return false;
      }
      if (widget.learnedOnly && !e.isLearned) return false;
      switch (stage) {
        case LearningStage.reverseTranslation:
          return e.translation.trim().isNotEmpty;
        case LearningStage.definitionChallenge:
          return !LexiTheme.isSentenceEntry(e.word);
        case LearningStage.unseenSentenceCompletion:
          return !LexiTheme.isSentenceEntry(e.word) ||
              SpacedRepetitionService.buildMaskedExample(e.example, e.word) !=
                  null;
        case LearningStage.blindDictation:
        case LearningStage.studyPreview:
          return e.word.trim().isNotEmpty;
      }
    }

    final filteredPool = allEntries.where(eligible).toList();
    if (filteredPool.isEmpty) return const [];

    // Prioritize smart queue order, then pad with remaining eligible words so
    // focused practice drills always stay productive.
    final prioritized = scheduler.buildSmartQueue(
      allEntries: filteredPool,
      allLogs: allLogs,
      languageFilter: widget.languageFilter,
      weakWordsOnly: widget.difficultOnly,
      learnedOnly: widget.learnedOnly,
      maxWords: SpacedRepetitionService.maxSessionWords,
    );

    final seenIds = prioritized.map((e) => e.id).toSet();
    final rest = filteredPool.where((e) => !seenIds.contains(e.id)).toList()
      ..sort((a, b) => a.nextReviewAt.compareTo(b.nextReviewAt));

    final combined = [...prioritized, ...rest];
    return combined.take(SpacedRepetitionService.maxSessionWords).toList();
  }

  LearningStep _buildSingleOverrideStep(
    VocabularyEntry word,
    LearningStage stage,
  ) {
    final fallbackMasked = stage == LearningStage.unseenSentenceCompletion
        ? SpacedRepetitionService.buildMaskedExample(word.example, word.word)
        : null;
    return LearningStep(
      entry: word,
      stage: stage,
      isFinalStepForWord: true,
      maskedSentence: fallbackMasked,
      rawSentence: fallbackMasked != null ? word.example.trim() : null,
      isFreshSentence: false,
    );
  }

  Future<bool> _pronounce(
    String text,
    String lang, {
    bool? slow,
    bool showErrorBanner = false,
  }) async {
    final res = await ref
        .read(ttsServiceProvider)
        .speak(text, lang, slow: slow);
    if (!res.success && mounted) {
      if (showErrorBanner) {
        setState(() => _audioError = true);
      }
      if (res.message != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(res.message!)),
        );
      }
    } else if (res.success && mounted && _audioError) {
      setState(() => _audioError = false);
    }
    return res.usedSlow;
  }

  void _resetStepUi() {
    _revealed = false;
    _stepSucceeded = null;
    _accentNotice = false;
    _usedTranslationHint = false;
    _audioError = false;
    _stepFallbackNotice = null;
    _loadingStepContent = false;
    _typedController.clear();
  }

  /// Hydrates dynamic content for the active step (fresh unseen sentences for
  /// `04`, target-language definitions for `03`, and automatic audio playback
  /// for `01` / `studyPreview`), and pre-warms lexical data for the next step.
  Future<void> _prepareCurrentStep() async {
    if (!mounted || _steps.isEmpty) return;
    final gen = ++_stepGeneration;
    final step = _steps.first;
    final entry = step.entry;

    // Pre-warm the next step's lexical data in the background.
    if (_steps.length > 1) {
      final next = _steps[1];
      if (next.stage == LearningStage.definitionChallenge ||
          next.stage == LearningStage.unseenSentenceCompletion) {
        unawaited(
          LexicalEnrichmentService.instance
              .fetchInsights(next.entry.word, next.entry.language)
              .catchError((_) => const LexicalInsights()),
        );
      }
    }

    if (step.stage == LearningStage.blindDictation) {
      await _pronounce(
        entry.word,
        entry.language,
        slow: false,
        showErrorBanner: true,
      );
      if (mounted && gen == _stepGeneration && !_revealed) {
        _typedFocusNode.requestFocus();
      }
      return;
    }

    if (step.stage == LearningStage.studyPreview) {
      final autoPlay =
          ref.read(settingsProvider).value?.autoPlayPronunciation ?? true;
      if (autoPlay) {
        await _pronounce(entry.word, entry.language);
      }
      return;
    }

    if (step.stage == LearningStage.reverseTranslation) {
      if (mounted && !_revealed) {
        _typedFocusNode.requestFocus();
      }
      return;
    }

    if (step.stage == LearningStage.definitionChallenge) {
      if (step.definitionPrompt != null && step.definitionPrompt!.isNotEmpty) {
        _typedFocusNode.requestFocus();
        return;
      }
      setState(() => _loadingStepContent = true);

      String? rawDef;
      String? pos;
      try {
        final insights = await LexicalEnrichmentService.instance.fetchInsights(
          entry.word,
          entry.language,
        );
        final primary = insights.primaryDefinition;
        if (primary != null) {
          rawDef = primary.definition;
          pos = primary.partOfSpeech;
        }
      } catch (_) {}

      if (rawDef == null || rawDef.trim().isEmpty) {
        final aiDef = await ref
            .read(geminiServiceProvider)
            .generateMonolingualDefinition(
              word: entry.word,
              language: entry.language,
            );
        if (aiDef != null) {
          rawDef = aiDef.definition;
          pos = aiDef.partOfSpeech;
        }
      }

      if (!mounted || gen != _stepGeneration || _steps.isEmpty) return;

      if (rawDef != null && rawDef.trim().isNotEmpty) {
        final safeDef = SpacedRepetitionService.maskWordInDefinition(
          rawDef,
          entry.word,
        );
        setState(() {
          _steps[0] = _steps[0].copyWith(
            definitionPrompt: safeDef,
            partOfSpeech: pos,
          );
          _loadingStepContent = false;
        });
        _typedFocusNode.requestFocus();
      } else {
        // Seamless verified fallback if offline & no dictionary entry exists.
        final fallbackStage = entry.translation.trim().isNotEmpty
            ? LearningStage.reverseTranslation
            : LearningStage.blindDictation;
        setState(() {
          _steps[0] = _steps[0].copyWith(stage: fallbackStage);
          _loadingStepContent = false;
          _stepFallbackNotice =
              'No monolingual definition available offline — switched to ${fallbackStage.shortLabel}.';
        });
        if (fallbackStage == LearningStage.blindDictation) {
          await _pronounce(
            entry.word,
            entry.language,
            slow: false,
            showErrorBanner: true,
          );
        }
        if (mounted && gen == _stepGeneration && !_revealed) {
          _typedFocusNode.requestFocus();
        }
      }
      return;
    }

    if (step.stage == LearningStage.unseenSentenceCompletion) {
      if (step.isFreshSentence && step.maskedSentence != null) {
        _typedFocusNode.requestFocus();
        return;
      }
      setState(() => _loadingStepContent = true);

      final used = _usedSentencesByWord.putIfAbsent(entry.id, () => <String>{});
      final candidates = <String>[];

      try {
        final insights = await LexicalEnrichmentService.instance.fetchInsights(
          entry.word,
          entry.language,
        );
        candidates.addAll(insights.allExampleSentences);
      } catch (_) {}

      var picked = SpacedRepetitionService.pickFreshMaskedSentence(
        entry,
        candidates,
        previouslyUsed: used,
      );

      // If open corpora didn't provide an unseen sentence, ask Gemini for a brand-new one.
      if (picked == null || !picked.isFresh) {
        final avoid = <String>[
          if (entry.example.trim().isNotEmpty) entry.example.trim(),
          ...used,
        ];
        final aiSentence = await ref
            .read(geminiServiceProvider)
            .generateUnseenSentence(
              word: entry.word,
              language: entry.language,
              avoidSentences: avoid,
            );
        if (aiSentence != null) {
          final aiPicked = SpacedRepetitionService.pickFreshMaskedSentence(
            entry,
            [aiSentence, ...candidates],
            previouslyUsed: used,
          );
          if (aiPicked != null && aiPicked.isFresh) {
            picked = aiPicked;
          }
        }
      }

      if (!mounted || gen != _stepGeneration || _steps.isEmpty) return;

      if (picked != null) {
        if (picked.isFresh) {
          used.add(picked.rawSentence);
        }
        setState(() {
          _steps[0] = _steps[0].copyWith(
            maskedSentence: picked!.maskedSentence,
            rawSentence: picked.rawSentence,
            isFreshSentence: picked.isFresh,
          );
          _loadingStepContent = false;
        });
        _typedFocusNode.requestFocus();
      } else {
        final fallbackStage = entry.translation.trim().isNotEmpty
            ? LearningStage.reverseTranslation
            : LearningStage.blindDictation;
        setState(() {
          _steps[0] = _steps[0].copyWith(stage: fallbackStage);
          _loadingStepContent = false;
          _stepFallbackNotice =
              'Could not load a fresh sentence — switched to ${fallbackStage.shortLabel}.';
        });
        if (fallbackStage == LearningStage.blindDictation) {
          await _pronounce(
            entry.word,
            entry.language,
            slow: false,
            showErrorBanner: true,
          );
        }
        if (mounted && gen == _stepGeneration && !_revealed) {
          _typedFocusNode.requestFocus();
        }
      }
    }
  }

  void _handleTypedSubmit(LearningStep step) {
    if (_revealed || _loadingStepContent) return;
    if (_typedController.text.trim().isEmpty) {
      _typedFocusNode.requestFocus();
      return;
    }
    final eval = SpacedRepetitionService.evaluateTypedRecall(
      userInput: _typedController.text,
      expectedWord: step.entry.word,
    );
    if (eval.isCorrect) {
      HapticFeedback.mediumImpact();
    } else {
      HapticFeedback.heavyImpact();
    }
    setState(() {
      _stepSucceeded = eval.isCorrect;
      _accentNotice = eval.accentDifferenceOnly;
      _revealed = true;
    });
    _pronounce(step.entry.word, step.entry.language);
  }

  void _handleRevealFailure(LearningStep step) {
    if (_revealed || _loadingStepContent) return;
    HapticFeedback.heavyImpact();
    setState(() {
      _stepSucceeded = false;
      _accentNotice = false;
      _revealed = true;
    });
    _pronounce(step.entry.word, step.entry.language);
  }

  void _insertAccentChar(String ch) {
    HapticFeedback.selectionClick();
    final text = _typedController.text;
    final selection = _typedController.selection;
    final start = selection.start >= 0 ? selection.start : text.length;
    final end = selection.end >= 0 ? selection.end : text.length;
    final updated = text.replaceRange(start, end, ch);
    _typedController.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: start + ch.length),
    );
    _typedFocusNode.requestFocus();
  }

  Future<void> _advanceNonFinalStep() async {
    if (_steps.isEmpty) return;
    HapticFeedback.selectionClick();
    final current = _steps.first;
    final failedStep =
        current.stage.isVerifiedExercise && _stepSucceeded == false;

    setState(() {
      _completedSteps += 1;
      _steps.removeAt(0);
      if (failedStep) {
        _priorMistakesByWord[current.entry.id] =
            (_priorMistakesByWord[current.entry.id] ?? 0) + 1;
        // Requeue a verified typing check (never a passive flip card).
        final recoveryStage = current.entry.translation.trim().isNotEmpty
            ? LearningStage.reverseTranslation
            : LearningStage.blindDictation;
        _steps.add(
          LearningStep(
            entry: current.entry,
            stage: recoveryStage,
            isFinalStepForWord: false,
          ),
        );
      }
      _resetStepUi();
    });
    await _prepareCurrentStep();
  }

  Future<void> _finishWordWithRating(ReviewRating chosenRating) async {
    if (_submitting || _steps.isEmpty) return;
    HapticFeedback.lightImpact();
    setState(() => _submitting = true);

    try {
      final currentStep = _steps.first;
      final word = currentStep.entry;
      final priorMistakes = _priorMistakesByWord[word.id] ?? 0;
      final isCorrect = _stepSucceeded == true;

      // Strict enforcement: incorrect answers can NEVER receive positive ratings.
      final effectiveRating = SpacedRepetitionService.enforceRatingForOutcome(
        chosenRating,
        isCorrect: isCorrect,
        priorMistakes: priorMistakes,
        usedHint: _usedTranslationHint,
        accentDifferenceOnly: _accentNotice,
      );

      final updatedWord = await ref
          .read(vocabularyProvider.notifier)
          .recordReview(
            word,
            effectiveRating,
            stage: currentStep.stage.name,
          );

      if (!mounted) return;
      setState(() {
        _ratingCounts[effectiveRating] =
            (_ratingCounts[effectiveRating] ?? 0) + 1;
        _completedSteps += 1;
        _completedWords += 1;
        if (isCorrect &&
            priorMistakes == 0 &&
            !_usedTranslationHint &&
            (effectiveRating == ReviewRating.good ||
                effectiveRating == ReviewRating.easy)) {
          _firstAttemptCorrectWords += 1;
        }
        _steps.removeAt(0);

        if (effectiveRating == ReviewRating.again &&
            _requeuedWords.add(word.id)) {
          final recoveryStage = updatedWord.translation.trim().isNotEmpty
              ? LearningStage.reverseTranslation
              : LearningStage.blindDictation;
          _steps.add(
            LearningStep(
              entry: updatedWord,
              stage: recoveryStage,
              isFinalStepForWord: true,
            ),
          );
        }

        _resetStepUi();
      });

      if (_steps.isEmpty && _completedWords > 0) {
        await ref.read(databaseProvider).saveQuizResult(
              QuizResult(
                id: _uuid.v4(),
                mode: widget.stageOverride?.name ?? 'learning',
                languageFilter: widget.languageFilter,
                totalQuestions: _completedWords,
                correctAnswers: _firstAttemptCorrectWords,
                completedAt: DateTime.now().toUtc(),
              ),
            );
        ref.invalidate(quizResultsProvider);
      } else {
        await _prepareCurrentStep();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to save review: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final vocabAsync = ref.watch(vocabularyProvider);
    final logsAsync = ref.watch(reviewLogsProvider);
    final scheduler = ref.watch(spacedRepetitionProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: Text(_screenTitle())),
      body: vocabAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(child: Text('Error loading session: $err')),
        data: (allEntries) {
          final allLogs = logsAsync.value ?? const <ReviewLog>[];
          _initSession(allEntries, allLogs);

          if (_steps.isEmpty && _completedSteps == 0) {
            return Padding(
              padding: const EdgeInsets.all(20),
              child: Center(
                child: EmptyStateCard(
                  icon: Icons.celebration_rounded,
                  title: widget.difficultOnly
                      ? 'No weak words detected'
                      : (widget.learnedOnly
                            ? 'No learned words to verify'
                            : 'All caught up for now!'),
                  subtitle: widget.difficultOnly
                      ? 'Your recall accuracy and ease factors look strong across your vocabulary.'
                      : (widget.stageOverride != null
                            ? 'Add eligible words in the selected language to practice ${widget.stageOverride!.title}.'
                            : (widget.languageFilter != null
                                  ? 'No ${SupportedLanguages.byCode(widget.languageFilter!).name} words are due or new right now.'
                                  : 'You have completed all due reviews and new words. Collect more vocabulary or check back when cards become due.')),
                  actionLabel: 'Back',
                  onAction: () => Navigator.of(context).pop(),
                ),
              ),
            );
          }

          if (_steps.isEmpty) {
            return _SessionSummary(
              completedWords: _completedWords,
              firstAttemptCorrect: _firstAttemptCorrectWords,
              ratingCounts: _ratingCounts,
              onDone: () => Navigator.of(context).pop(),
            );
          }

          final totalSteps = _completedSteps + _steps.length;
          final progress = totalSteps == 0 ? 0.0 : _completedSteps / totalSteps;
          final currentStep = _steps.first;
          final entry = currentStep.entry;

          return SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: _StageProgressionBar(
                          activeStage: currentStep.stage,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${_completedSteps + 1} / $totalSteps',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 6,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
                      child: SingleChildScrollView(
                        key: ValueKey(
                          '${entry.id}_${currentStep.stage.name}_$_completedSteps',
                        ),
                        child: _buildExerciseCard(
                          context: context,
                          step: currentStep,
                          entry: entry,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  _buildBottomControls(
                    context: context,
                    step: currentStep,
                    entry: entry,
                    scheduler: scheduler,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildExerciseCard({
    required BuildContext context,
    required LearningStep step,
    required VocabularyEntry entry,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final langAccent = LexiTheme.languageAccent(entry.language, isDark: isDark);

    Widget buildHeader({bool showSpeaker = false}) {
      return Row(
        children: [
          LanguageBadge(code: entry.language),
          const SizedBox(width: 8),
          MasterySignalMeter(
            state: entry.masteryState,
            isDifficult: entry.isDifficult,
          ),
          const Spacer(),
          if (showSpeaker)
            PulsingSpeakerButton(
              onSpeak: () => _pronounce(entry.word, entry.language),
            ),
        ],
      );
    }

    BoxDecoration cardDecoration() {
      return BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: langAccent.withValues(alpha: isDark ? 0.35 : 0.28),
          width: 1.2,
        ),
        boxShadow: [
          if (isDark)
            BoxShadow(
              color: langAccent.withValues(alpha: 0.06),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
        ],
      );
    }

    if (step.stage == LearningStage.studyPreview) {
      return Container(
        decoration: cardDecoration(),
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            buildHeader(showSpeaker: true),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                'NEW WORD · STUDY BEFORE VERIFICATION',
                style: TextStyle(
                  color: scheme.primary,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6,
                ),
              ),
            ),
            const SizedBox(height: 16),
            EditorialWordDisplay(text: entry.word, language: entry.language),
            LexicalInsightsStrip(word: entry.word, language: entry.language),
            const SizedBox(height: 16),
            ArabicTranslationText(text: entry.translation),
            if (entry.example.isNotEmpty) ...[
              const SizedBox(height: 18),
              Divider(color: scheme.outlineVariant),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      '“${entry.example}”',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontStyle: FontStyle.italic,
                        height: 1.45,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  PulsingSpeakerButton(
                    compact: true,
                    onSpeak: () => _pronounce(entry.example, entry.language),
                  ),
                ],
              ),
            ],
            if (entry.notes.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                entry.notes,
                textDirection: TextDirection.rtl,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.5,
                ),
              ),
            ],
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                'Study carefully — you must verify spelling and recall on the next step to earn credit.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (_loadingStepContent) {
      return Container(
        decoration: cardDecoration(),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 44),
        child: Column(
          children: [
            buildHeader(showSpeaker: false),
            const SizedBox(height: 32),
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(
              step.stage == LearningStage.definitionChallenge
                  ? 'Loading target-language definition...'
                  : 'Preparing a fresh unseen sentence...',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
    }

    final accentChars = entry.language == 'fr'
        ? const ['é', 'è', 'ê', 'à', 'ç', 'ô', 'û', 'œ']
        : (entry.language == 'de'
              ? const ['ä', 'ö', 'ü', 'ß']
              : const <String>[]);

    final langName = SupportedLanguages.byCode(entry.language).name;

    return Container(
      decoration: cardDecoration(),
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          buildHeader(showSpeaker: _revealed),
          if (_stepFallbackNotice != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                _stepFallbackNotice!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
          const SizedBox(height: 18),

          // Exercise-specific prompt area
          if (step.stage == LearningStage.blindDictation) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 22),
              decoration: BoxDecoration(
                color: langAccent.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: langAccent.withValues(alpha: 0.25),
                ),
              ),
              child: Column(
                children: [
                  Text(
                    'BLIND AUDIO DICTATION · $langName'.toUpperCase(),
                    style: TextStyle(
                      color: langAccent,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: () => _pronounce(
                          entry.word,
                          entry.language,
                          slow: false,
                          showErrorBanner: true,
                        ),
                        icon: const Icon(Icons.volume_up_rounded),
                        label: const Text('Play Audio'),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton.icon(
                        onPressed: () => _pronounce(
                          entry.word,
                          entry.language,
                          slow: true,
                          showErrorBanner: true,
                        ),
                        icon: const Icon(Icons.slow_motion_video_rounded, size: 18),
                        label: const Text('0.7x Slow'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Listen carefully without seeing the word or translation, then type what you hear.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  if (_audioError && !_revealed) ...[
                    const SizedBox(height: 10),
                    Text(
                      'Audio voice unavailable on this device.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.error,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (entry.translation.trim().isNotEmpty) ...[
                      const SizedBox(height: 6),
                      TextButton(
                        onPressed: () {
                          setState(() {
                            _audioError = false;
                            _steps[0] = _steps[0].copyWith(
                              stage: LearningStage.reverseTranslation,
                            );
                          });
                          _typedFocusNode.requestFocus();
                        },
                        child: const Text('Switch to Reverse Translation'),
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ] else if (step.stage == LearningStage.reverseTranslation) ...[
            ArabicTranslationText(text: entry.translation),
            const SizedBox(height: 8),
            Text(
              'Type the $langName equivalent without suggestions',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ] else if (step.stage == LearningStage.definitionChallenge) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    step.partOfSpeech != null && step.partOfSpeech!.isNotEmpty
                        ? '${step.partOfSpeech!.toUpperCase()} · MONOLINGUAL DEFINITION'
                        : 'MONOLINGUAL DEFINITION',
                    style: TextStyle(
                      color: scheme.primary,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: langAccent.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(14),
                border: Border(
                  left: BorderSide(color: langAccent, width: 4),
                ),
              ),
              child: Text(
                step.definitionPrompt ?? '',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  height: 1.45,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Identify and type the $langName word — no Arabic translation.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ] else if (step.stage == LearningStage.unseenSentenceCompletion) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: (step.isFreshSentence
                            ? scheme.secondary
                            : scheme.outline)
                        .withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    step.isFreshSentence
                        ? 'FRESH UNSEEN SENTENCE'
                        : 'SAVED SENTENCE (OFFLINE)',
                    style: TextStyle(
                      color: step.isFreshSentence
                          ? scheme.secondary
                          : scheme.onSurfaceVariant,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: langAccent.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(14),
                border: Border(
                  left: BorderSide(color: langAccent, width: 4),
                ),
              ),
              child: Text(
                step.maskedSentence ?? '',
                textAlign: TextAlign.start,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  height: 1.45,
                ),
              ),
            ),
            if (!_revealed && entry.translation.trim().isNotEmpty) ...[
              const SizedBox(height: 10),
              if (_usedTranslationHint)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.tertiary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: scheme.tertiary.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Column(
                    children: [
                      ArabicTranslationText(
                        text: entry.translation,
                        large: false,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Translation hint revealed · Max rating capped at Hard',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.tertiary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                )
              else
                Center(
                  child: TextButton.icon(
                    onPressed: () =>
                        setState(() => _usedTranslationHint = true),
                    icon: const Icon(Icons.lightbulb_outline_rounded, size: 16),
                    label: const Text(
                      'Reveal translation hint (caps rating to Hard)',
                    ),
                  ),
                ),
            ],
          ],

          const SizedBox(height: 18),
          TextField(
            controller: _typedController,
            focusNode: _typedFocusNode,
            enabled: !_revealed,
            autofocus: true,
            textAlign: TextAlign.center,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _handleTypedSubmit(step),
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
            decoration: InputDecoration(
              hintText: switch (step.stage) {
                LearningStage.blindDictation => 'Type what you hear...',
                LearningStage.reverseTranslation => 'Type the $langName word...',
                LearningStage.definitionChallenge => 'Type the matching word...',
                LearningStage.unseenSentenceCompletion =>
                  'Type the missing word...',
                LearningStage.studyPreview => '',
              },
            ),
          ),
          if (!_revealed && accentChars.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              alignment: WrapAlignment.center,
              children: [
                for (final ch in accentChars)
                  ActionChip(
                    label: Text(
                      ch,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    onPressed: () => _insertAccentChar(ch),
                  ),
              ],
            ),
          ],

          if (_revealed) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: (_stepSucceeded == true
                        ? scheme.secondary
                        : scheme.error)
                    .withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: (_stepSucceeded == true
                          ? scheme.secondary
                          : scheme.error)
                      .withValues(alpha: 0.5),
                ),
              ),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        _stepSucceeded == true
                            ? Icons.check_circle_rounded
                            : Icons.cancel_rounded,
                        color: _stepSucceeded == true
                            ? scheme.secondary
                            : scheme.error,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          _stepSucceeded == true
                              ? (_accentNotice
                                    ? 'Correct! Watch accents: ${entry.word}'
                                    : 'Verified: ${entry.word}')
                              : 'Correct word: ${entry.word}',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: _stepSucceeded == true
                                ? scheme.secondary
                                : scheme.error,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (entry.translation.trim().isNotEmpty) ...[
                    const SizedBox(height: 8),
                    ArabicTranslationText(
                      text: entry.translation,
                      large: false,
                    ),
                  ],
                  if ((step.rawSentence ?? entry.example).trim().isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      '“${(step.rawSentence ?? entry.example).trim()}”',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBottomControls({
    required BuildContext context,
    required LearningStep step,
    required VocabularyEntry entry,
    required SpacedRepetitionService scheduler,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    if (step.stage == LearningStage.studyPreview) {
      return FilledButton.icon(
        onPressed: _advanceNonFinalStep,
        icon: const Icon(Icons.verified_outlined),
        label: const Text('Start Verified Recall'),
      );
    }

    if (_loadingStepContent) {
      return const SizedBox.shrink();
    }

    if (!_revealed) {
      return Row(
        children: [
          Expanded(
            child: OutlinedButton(
              onPressed: () => _handleRevealFailure(step),
              child: const Text('Show Answer'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: FilledButton.icon(
              onPressed: () => _handleTypedSubmit(step),
              icon: const Icon(Icons.check_rounded),
              label: const Text('Verify Answer'),
            ),
          ),
        ],
      );
    }

    if (!step.isFinalStepForWord) {
      return FilledButton.icon(
        onPressed: _advanceNonFinalStep,
        icon: const Icon(Icons.arrow_forward_rounded),
        label: Text(
          _stepSucceeded == true
              ? 'Next Verification Step'
              : 'Continue (Will Retry Word)',
        ),
      );
    }

    final priorMistakes = _priorMistakesByWord[entry.id] ?? 0;
    final isCorrect = _stepSucceeded == true;
    final allowed = SpacedRepetitionService.allowedRatingsForOutcome(
      isCorrect: isCorrect,
      priorMistakes: priorMistakes,
      usedHint: _usedTranslationHint,
      accentDifferenceOnly: _accentNotice,
    );

    // Incorrect answer: positive ratings are strictly impossible.
    if (!isCorrect) {
      final againInterval = scheduler.previewInterval(
        entry,
        ReviewRating.again,
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Incorrect recall — positive ratings are locked.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.error,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: scheme.error,
              foregroundColor: scheme.onError,
            ),
            onPressed: _submitting
                ? null
                : () => _finishWordWithRating(ReviewRating.again),
            icon: const Icon(Icons.replay_rounded),
            label: Text('Relearn · Again ($againInterval)'),
          ),
        ],
      );
    }

    String? capMessage;
    if (_usedTranslationHint) {
      capMessage = 'Translation hint used — Good and Easy are locked.';
    } else if (priorMistakes > 0) {
      capMessage = 'Missed an earlier step — Good and Easy are locked.';
    } else if (_accentNotice) {
      capMessage = 'Accent difference — Easy is locked.';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (capMessage != null) ...[
          Text(
            capMessage,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.tertiary,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
        ],
        Row(
          children: [
            _RatingButton(
              rating: ReviewRating.again,
              intervalText: scheduler.previewInterval(entry, ReviewRating.again),
              color: scheme.error,
              enabled: allowed.contains(ReviewRating.again) && !_submitting,
              onTap: () => _finishWordWithRating(ReviewRating.again),
            ),
            const SizedBox(width: 8),
            _RatingButton(
              rating: ReviewRating.hard,
              intervalText: scheduler.previewInterval(entry, ReviewRating.hard),
              color: scheme.tertiary,
              enabled: allowed.contains(ReviewRating.hard) && !_submitting,
              onTap: () => _finishWordWithRating(ReviewRating.hard),
            ),
            const SizedBox(width: 8),
            _RatingButton(
              rating: ReviewRating.good,
              intervalText: scheduler.previewInterval(entry, ReviewRating.good),
              color: scheme.primary,
              enabled: allowed.contains(ReviewRating.good) && !_submitting,
              onTap: () => _finishWordWithRating(ReviewRating.good),
            ),
            const SizedBox(width: 8),
            _RatingButton(
              rating: ReviewRating.easy,
              intervalText: scheduler.previewInterval(entry, ReviewRating.easy),
              color: scheme.secondary,
              enabled: allowed.contains(ReviewRating.easy) && !_submitting,
              onTap: () => _finishWordWithRating(ReviewRating.easy),
            ),
          ],
        ),
      ],
    );
  }
}

class _StageProgressionBar extends StatelessWidget {
  const _StageProgressionBar({required this.activeStage});

  final LearningStage activeStage;

  static const _verifiedStages = [
    LearningStage.blindDictation,
    LearningStage.reverseTranslation,
    LearningStage.definitionChallenge,
    LearningStage.unseenSentenceCompletion,
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final activeIdx = _verifiedStages.indexOf(activeStage);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (activeStage == LearningStage.studyPreview) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: scheme.primary,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              'PRE',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                color: scheme.onPrimary,
              ),
            ),
          ),
          const SizedBox(width: 8),
        ] else ...[
          for (int i = 0; i < _verifiedStages.length; i++) ...[
            Container(
              width: 24,
              height: 22,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: i == activeIdx
                    ? scheme.primary
                    : (i < activeIdx
                          ? scheme.primary.withValues(alpha: 0.22)
                          : scheme.surfaceContainerHighest),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Text(
                _verifiedStages[i].badgeCode,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: i == activeIdx
                      ? scheme.onPrimary
                      : (i < activeIdx
                            ? scheme.primary
                            : scheme.onSurfaceVariant),
                ),
              ),
            ),
            if (i < _verifiedStages.length - 1)
              Container(
                width: 8,
                height: 2,
                color: i < activeIdx
                    ? scheme.primary.withValues(alpha: 0.5)
                    : scheme.outlineVariant,
              ),
          ],
          const SizedBox(width: 10),
        ],
        Flexible(
          child: Text(
            activeStage.title.contains('·')
                ? activeStage.title.split('·').last.trim()
                : activeStage.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: scheme.primary,
              fontWeight: FontWeight.w800,
              fontSize: 13,
            ),
          ),
        ),
      ],
    );
  }
}

class _RatingButton extends StatelessWidget {
  const _RatingButton({
    required this.rating,
    required this.intervalText,
    required this.color,
    required this.enabled,
    required this.onTap,
  });

  final ReviewRating rating;
  final String intervalText;
  final Color color;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final effectiveColor = enabled ? color : color.withValues(alpha: 0.35);
    return Expanded(
      child: OutlinedButton(
        onPressed: enabled ? onTap : null,
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
          side: BorderSide(
            color: enabled
                ? color.withValues(alpha: 0.65)
                : color.withValues(alpha: 0.2),
          ),
          backgroundColor: enabled
              ? color.withValues(alpha: 0.11)
              : Colors.transparent,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                rating.label,
                maxLines: 1,
                style: TextStyle(
                  color: effectiveColor,
                  fontWeight: FontWeight.w800,
                  fontSize: 13,
                ),
              ),
            ),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                enabled ? rating.subtitle : 'Locked',
                maxLines: 1,
                style: TextStyle(
                  color: effectiveColor.withValues(alpha: 0.8),
                  fontSize: 10,
                ),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              intervalText,
              maxLines: 1,
              style: TextStyle(
                color: effectiveColor.withValues(alpha: 0.9),
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SessionSummary extends StatelessWidget {
  const _SessionSummary({
    required this.completedWords,
    required this.firstAttemptCorrect,
    required this.ratingCounts,
    required this.onDone,
  });

  final int completedWords;
  final int firstAttemptCorrect;
  final Map<ReviewRating, int> ratingCounts;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final accuracy = completedWords == 0
        ? 100
        : ((firstAttemptCorrect / completedWords) * 100).round();

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: scheme.secondary.withValues(alpha: 0.14),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.task_alt_rounded,
                    size: 48,
                    color: scheme.secondary,
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Verified Session Complete',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'You verified $completedWords ${completedWords == 1 ? 'word' : 'words'} with $accuracy% unassisted first-try mastery.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 20),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: ReviewRating.values
                      .map(
                        (r) => Chip(
                          label: Text('${r.label}: ${ratingCounts[r] ?? 0}'),
                        ),
                      )
                      .toList(),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: onDone,
                    child: const Text('Return to Cockpit'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
