import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../app/theme.dart';
import '../../core/constants/languages.dart';
import '../../core/models/quiz_result.dart';
import '../../core/models/vocabulary_entry.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/gemini_exercise_service.dart';
import '../../core/services/lexical_enrichment_service.dart';
import '../../core/services/spaced_repetition_service.dart';
import '../../shared/widgets/empty_state.dart';
import '../../shared/widgets/language_badge.dart';
import '../../shared/widgets/mastery_signal_meter.dart';

/// Shared helper to pick words for Expert exercises, preferring learned words
/// when [preferLearned] is true, and respecting [languageFilter] and [learnedOnly].
List<VocabularyEntry> selectExpertWords(
  List<VocabularyEntry> allEntries, {
  String? languageFilter,
  bool learnedOnly = false,
  bool preferLearned = true,
  bool singleWordsOnly = false,
  int count = 6,
}) {
  final rng = Random();
  final eligible = allEntries.where((e) {
    if (e.deleted || e.word.trim().isEmpty) return false;
    if (languageFilter != null && e.language != languageFilter) return false;
    if (learnedOnly && !e.isLearned) return false;
    if (singleWordsOnly && LexiTheme.isSentenceEntry(e.word)) return false;
    return true;
  }).toList();

  if (eligible.isEmpty) return const [];

  if (preferLearned && !learnedOnly) {
    final learned = eligible.where((e) => e.isLearned).toList()..shuffle(rng);
    final rest = eligible.where((e) => !e.isLearned).toList()..shuffle(rng);
    return [...learned, ...rest].take(count).toList();
  }

  eligible.shuffle(rng);
  return eligible.take(count).toList();
}

/// Shared FR/DE accent chip strip that inserts characters into the supplied controller.
class ExpertAccentChips extends StatelessWidget {
  const ExpertAccentChips({
    super.key,
    required this.language,
    required this.controller,
    this.focusNode,
  });

  final String language;
  final TextEditingController controller;
  final FocusNode? focusNode;

  static List<String> charsFor(String lang) => switch (lang) {
        'fr' => const ['é', 'è', 'ê', 'à', 'ç', 'ô', 'û', 'œ'],
        'de' => const ['ä', 'ö', 'ü', 'ß'],
        _ => const [],
      };

  @override
  Widget build(BuildContext context) {
    final chars = charsFor(language);
    if (chars.isEmpty) return const SizedBox.shrink();

    return Wrap(
      spacing: 6,
      runSpacing: 6,
      alignment: WrapAlignment.center,
      children: [
        for (final ch in chars)
          ActionChip(
            label: Text(ch, style: const TextStyle(fontWeight: FontWeight.w700)),
            onPressed: () {
              HapticFeedback.selectionClick();
              final text = controller.text;
              final sel = controller.selection;
              final start = sel.start >= 0 ? sel.start : text.length;
              final end = sel.end >= 0 ? sel.end : text.length;
              controller.value = TextEditingValue(
                text: text.replaceRange(start, end, ch),
                selection: TextSelection.collapsed(offset: start + ch.length),
              );
              focusNode?.requestFocus();
            },
          ),
      ],
    );
  }
}

class ExpertStatusPill extends StatelessWidget {
  const ExpertStatusPill({
    super.key,
    required this.label,
    required this.passed,
  });

  final String label;
  final bool passed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = passed ? scheme.secondary : scheme.error;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            passed ? Icons.check_circle_rounded : Icons.cancel_rounded,
            size: 15,
            color: color,
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class ExpertSessionSummary extends StatelessWidget {
  const ExpertSessionSummary({
    super.key,
    required this.title,
    required this.passedCount,
    required this.totalCount,
    required this.subtitle,
    required this.onDone,
  });

  final String title;
  final int passedCount;
  final int totalCount;
  final String subtitle;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final pct = totalCount == 0 ? 100 : ((passedCount / totalCount) * 100).round();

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
                    color: (pct >= 70 ? scheme.secondary : scheme.primary)
                        .withValues(alpha: 0.14),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    pct >= 70
                        ? Icons.emoji_events_rounded
                        : Icons.auto_awesome_rounded,
                    size: 48,
                    color: pct >= 70 ? scheme.secondary : scheme.primary,
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '$passedCount / $totalCount passed ($pct%)',
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  subtitle,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: onDone,
                    child: const Text('Back to Practice'),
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

// =============================================================================
// 05 · ORIGINAL SENTENCE PRODUCTION
// =============================================================================

class OriginalSentenceScreen extends ConsumerStatefulWidget {
  const OriginalSentenceScreen({
    super.key,
    this.languageFilter,
    this.learnedOnly = false,
  });

  final String? languageFilter;
  final bool learnedOnly;

  @override
  ConsumerState<OriginalSentenceScreen> createState() =>
      _OriginalSentenceScreenState();
}

class _OriginalSentenceScreenState
    extends ConsumerState<OriginalSentenceScreen> {
  static const Uuid _uuid = Uuid();
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  List<VocabularyEntry> _words = [];
  bool _initialized = false;
  int _index = 0;
  int _passedCount = 0;
  bool _finished = false;
  bool _evaluating = false;
  bool _showTranslation = false;
  bool _savedAsExample = false;
  String? _error;
  SentenceProductionEval? _eval;

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _init(List<VocabularyEntry> all) {
    if (_initialized) return;
    _initialized = true;
    _words = selectExpertWords(
      all,
      languageFilter: widget.languageFilter,
      learnedOnly: widget.learnedOnly,
      preferLearned: true,
      singleWordsOnly: true,
      count: 6,
    );
  }

  Future<void> _submit() async {
    if (_evaluating || _words.isEmpty) return;
    final entry = _words[_index];
    final text = _controller.text.trim();
    if (text.split(RegExp(r'\s+')).length < 4) {
      setState(() => _error = 'Write a full sentence (at least 4 words).');
      return;
    }
    if (GeminiExerciseService.isCopiedFromExample(text, entry.example)) {
      setState(
        () => _error =
            'Write your own original sentence instead of copying the saved example.',
      );
      return;
    }

    setState(() {
      _evaluating = true;
      _error = null;
    });

    final res = await ref
        .read(geminiExerciseServiceProvider)
        .evaluateOriginalSentence(
          targetWord: entry.word,
          language: entry.language,
          userSentence: text,
          arabicMeaning: entry.translation,
        );

    if (!mounted) return;
    if (!res.isSuccess || res.data == null) {
      setState(() {
        _evaluating = false;
        _error = res.errorMessage ?? 'Evaluation failed. Try again.';
      });
      return;
    }

    final eval = res.data!;
    if (eval.passed) {
      HapticFeedback.mediumImpact();
      _passedCount += 1;
    } else {
      HapticFeedback.heavyImpact();
    }

    setState(() {
      _evaluating = false;
      _eval = eval;
    });
  }

  Future<void> _saveUserSentenceAsExample(VocabularyEntry entry) async {
    final best = (_eval?.correctedSentence.isNotEmpty == true
            ? _eval!.correctedSentence
            : _controller.text.trim())
        .trim();
    if (best.isEmpty) return;
    await ref.read(vocabularyProvider.notifier).saveWord(
          existing: entry,
          word: entry.word,
          language: entry.language,
          translation: entry.translation,
          translationLanguage: entry.translationLanguage,
          example: best,
          notes: entry.notes,
          sourceUrl: entry.sourceUrl,
          sourceTitle: entry.sourceTitle,
        );
    if (!mounted) return;
    setState(() => _savedAsExample = true);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Saved as your example sentence!')),
    );
  }

  Future<void> _recordAndAdvance(ReviewRating chosenRating) async {
    final entry = _words[_index];
    final passed = _eval?.passed == true;
    final effective = SpacedRepetitionService.enforceRatingForOutcome(
      chosenRating,
      isCorrect: passed,
      usedHint: _showTranslation,
    );
    await ref.read(vocabularyProvider.notifier).recordReview(
          entry,
          effective,
          stage: 'originalSentence',
        );

    if (!mounted) return;
    if (_index + 1 < _words.length) {
      setState(() {
        _index += 1;
        _controller.clear();
        _eval = null;
        _error = null;
        _showTranslation = false;
        _savedAsExample = false;
      });
      _focusNode.requestFocus();
      return;
    }

    setState(() => _finished = true);
    await ref.read(databaseProvider).saveQuizResult(
          QuizResult(
            id: _uuid.v4(),
            mode: 'originalSentence',
            languageFilter: widget.languageFilter,
            totalQuestions: _words.length,
            correctAnswers: _passedCount,
            completedAt: DateTime.now().toUtc(),
          ),
        );
    ref.invalidate(quizResultsProvider);
  }

  Future<bool> _speak(String text, String lang) async {
    final res = await ref.read(ttsServiceProvider).speak(text, lang);
    return res.usedSlow;
  }

  @override
  Widget build(BuildContext context) {
    final vocabAsync = ref.watch(vocabularyProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('05 · Original Sentence')),
      body: vocabAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
        data: (all) {
          _init(all);
          if (_words.isEmpty) {
            return Padding(
              padding: const EdgeInsets.all(20),
              child: Center(
                child: EmptyStateCard(
                  icon: Icons.edit_note_rounded,
                  title: 'No eligible words',
                  subtitle: widget.learnedOnly
                      ? 'Master a few single words first or turn off Learned Only.'
                      : 'Add single words in the selected language to practice original sentence writing.',
                  actionLabel: 'Back',
                  onAction: () => Navigator.of(context).pop(),
                ),
              ),
            );
          }

          if (_finished) {
            return ExpertSessionSummary(
              title: 'Sentence Production Complete',
              passedCount: _passedCount,
              totalCount: _words.length,
              subtitle:
                  'Your active usage reviews were recorded in spaced repetition.',
              onDone: () => Navigator.of(context).pop(),
            );
          }

          final entry = _words[_index];
          final langName = SupportedLanguages.byCode(entry.language).name;
          final eval = _eval;

          return SafeArea(
            top: false,
            child: ListView(
              padding: const EdgeInsets.all(18),
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Word ${_index + 1} of ${_words.length}',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      'Passed: $_passedCount',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: scheme.secondary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(
                    value: (_index + (eval != null ? 1 : 0)) / _words.length,
                    minHeight: 6,
                  ),
                ),
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            LanguageBadge(code: entry.language),
                            const SizedBox(width: 8),
                            MasterySignalMeter(state: entry.masteryState),
                            const Spacer(),
                            PulsingSpeakerButton(
                              compact: true,
                              onSpeak: () => _speak(entry.word, entry.language),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        EditorialWordDisplay(
                          text: entry.word,
                          language: entry.language,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Write an original $langName sentence demonstrating the meaning of this word.',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        if (entry.translation.trim().isNotEmpty) ...[
                          const SizedBox(height: 10),
                          if (_showTranslation || eval != null)
                            ArabicTranslationText(
                              text: entry.translation,
                              large: false,
                            )
                          else
                            Center(
                              child: TextButton.icon(
                                onPressed: () =>
                                    setState(() => _showTranslation = true),
                                icon: const Icon(
                                  Icons.lightbulb_outline_rounded,
                                  size: 16,
                                ),
                                label: const Text(
                                  'Peek Arabic meaning (caps rating to Hard)',
                                ),
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _controller,
                  focusNode: _focusNode,
                  enabled: eval == null && !_evaluating,
                  minLines: 3,
                  maxLines: 5,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    hintText:
                        'Write your own $langName sentence using "${entry.word}"...',
                    alignLabelWithHint: true,
                  ),
                ),
                if (eval == null) ...[
                  const SizedBox(height: 10),
                  ExpertAccentChips(
                    language: entry.language,
                    controller: _controller,
                    focusNode: _focusNode,
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _error!,
                    style: TextStyle(
                      color: scheme.error,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                if (eval == null)
                  FilledButton.icon(
                    onPressed: _evaluating ? null : _submit,
                    icon: _evaluating
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.auto_awesome_rounded),
                    label: Text(
                      _evaluating
                          ? 'Gemini is evaluating...'
                          : 'Evaluate Sentence',
                    ),
                  )
                else ...[
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              ExpertStatusPill(
                                label: eval.passed
                                    ? 'Passed · ${eval.score}/100'
                                    : 'Needs Work · ${eval.score}/100',
                                passed: eval.passed,
                              ),
                              const SizedBox(width: 8),
                              ExpertStatusPill(
                                label: 'Usage',
                                passed: eval.wordUsedCorrectly,
                              ),
                              const SizedBox(width: 6),
                              ExpertStatusPill(
                                label: 'Grammar',
                                passed: eval.grammarOk,
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Text(
                            eval.feedback,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              height: 1.45,
                            ),
                          ),
                          if (eval.correctedSentence.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Text(
                              'Corrected Version',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: scheme.onSurfaceVariant,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              eval.correctedSentence,
                              style: theme.textTheme.bodyLarge?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                          if (eval.nativeUpgrade.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Native B2/C1 Upgrade',
                                        style: theme.textTheme.labelMedium
                                            ?.copyWith(
                                              color: scheme.secondary,
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        '“${eval.nativeUpgrade}”',
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                              fontStyle: FontStyle.italic,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                                PulsingSpeakerButton(
                                  compact: true,
                                  onSpeak: () => _speak(
                                    eval.nativeUpgrade,
                                    entry.language,
                                  ),
                                ),
                              ],
                            ),
                          ],
                          if (eval.passed && !_savedAsExample) ...[
                            const SizedBox(height: 12),
                            OutlinedButton.icon(
                              onPressed: () =>
                                  _saveUserSentenceAsExample(entry),
                              icon: const Icon(Icons.bookmark_add_outlined),
                              label: const Text('Save as My Example'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (!eval.passed) ...[
                    Text(
                      'Sentence failed evaluation — positive ratings are locked.',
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
                      onPressed: () => _recordAndAdvance(ReviewRating.again),
                      icon: const Icon(Icons.replay_rounded),
                      label: const Text('Schedule Relearn (Again) & Next'),
                    ),
                  ] else
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () =>
                                _recordAndAdvance(ReviewRating.hard),
                            child: const Text('Hard & Next'),
                          ),
                        ),
                        if (!_showTranslation) ...[
                          const SizedBox(width: 10),
                          Expanded(
                            flex: 2,
                            child: FilledButton.icon(
                              onPressed: () =>
                                  _recordAndAdvance(ReviewRating.good),
                              icon: const Icon(Icons.arrow_forward_rounded),
                              label: const Text('Good & Next'),
                            ),
                          ),
                        ],
                      ],
                    ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

// =============================================================================
// 07 · ERROR CORRECTION
// =============================================================================

class ErrorCorrectionScreen extends ConsumerStatefulWidget {
  const ErrorCorrectionScreen({
    super.key,
    this.languageFilter,
    this.learnedOnly = false,
  });

  final String? languageFilter;
  final bool learnedOnly;

  @override
  ConsumerState<ErrorCorrectionScreen> createState() =>
      _ErrorCorrectionScreenState();
}

class _ErrorCorrectionScreenState extends ConsumerState<ErrorCorrectionScreen> {
  static const Uuid _uuid = Uuid();
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  List<VocabularyEntry> _words = [];
  bool _initialized = false;
  int _index = 0;
  int _passedCount = 0;
  bool _finished = false;
  bool _loadingPrompt = false;
  bool _evaluating = false;
  bool _showHint = false;
  String? _error;
  ErrorCorrectionPrompt? _prompt;
  ErrorCorrectionEval? _eval;

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _init(List<VocabularyEntry> all) {
    if (_initialized) return;
    _initialized = true;
    _words = selectExpertWords(
      all,
      languageFilter: widget.languageFilter,
      learnedOnly: widget.learnedOnly,
      preferLearned: true,
      singleWordsOnly: true,
      count: 6,
    );
    if (_words.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadCurrentPrompt());
    }
  }

  Future<void> _loadCurrentPrompt() async {
    if (!mounted || _words.isEmpty) return;
    final entry = _words[_index];
    setState(() {
      _loadingPrompt = true;
      _error = null;
      _prompt = null;
      _eval = null;
      _showHint = false;
    });

    final res = await ref
        .read(geminiExerciseServiceProvider)
        .generateErrorCorrection(
          targetWord: entry.word,
          language: entry.language,
          arabicMeaning: entry.translation,
        );

    if (!mounted) return;
    if (!res.isSuccess || res.data == null) {
      setState(() {
        _loadingPrompt = false;
        _error = res.errorMessage ?? 'Could not generate error challenge.';
      });
      return;
    }

    _controller.text = res.data!.flawedSentence;
    setState(() {
      _loadingPrompt = false;
      _prompt = res.data;
    });
  }

  Future<void> _submitCorrection() async {
    final prompt = _prompt;
    if (_evaluating || prompt == null) return;
    final edited = _controller.text.trim();
    if (edited.isEmpty) {
      setState(() => _error = 'Enter your corrected sentence.');
      return;
    }
    if (edited.toLowerCase() == prompt.flawedSentence.trim().toLowerCase()) {
      setState(
        () => _error = 'Edit the sentence to fix the mistake before verifying.',
      );
      return;
    }

    setState(() {
      _evaluating = true;
      _error = null;
    });

    final res = await ref
        .read(geminiExerciseServiceProvider)
        .evaluateErrorCorrection(
          language: _words[_index].language,
          challenge: prompt,
          userCorrection: edited,
        );

    if (!mounted) return;
    if (!res.isSuccess || res.data == null) {
      setState(() {
        _evaluating = false;
        _error = res.errorMessage ?? 'Evaluation failed.';
      });
      return;
    }

    if (res.data!.passed) {
      HapticFeedback.mediumImpact();
      _passedCount += 1;
    } else {
      HapticFeedback.heavyImpact();
    }

    setState(() {
      _evaluating = false;
      _eval = res.data;
    });
  }

  Future<void> _next() async {
    if (_index + 1 < _words.length) {
      setState(() => _index += 1);
      await _loadCurrentPrompt();
      return;
    }
    setState(() => _finished = true);
    await ref.read(databaseProvider).saveQuizResult(
          QuizResult(
            id: _uuid.v4(),
            mode: 'errorCorrection',
            languageFilter: widget.languageFilter,
            totalQuestions: _words.length,
            correctAnswers: _passedCount,
            completedAt: DateTime.now().toUtc(),
          ),
        );
    ref.invalidate(quizResultsProvider);
  }

  Future<bool> _speak(String text, String lang) async {
    final res = await ref.read(ttsServiceProvider).speak(text, lang);
    return res.usedSlow;
  }

  @override
  Widget build(BuildContext context) {
    final vocabAsync = ref.watch(vocabularyProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('07 · Error Correction')),
      body: vocabAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
        data: (all) {
          _init(all);
          if (_words.isEmpty) {
            return Padding(
              padding: const EdgeInsets.all(20),
              child: Center(
                child: EmptyStateCard(
                  icon: Icons.build_circle_outlined,
                  title: 'No eligible words',
                  subtitle:
                      'Add vocabulary in the selected language to run Error Correction.',
                  actionLabel: 'Back',
                  onAction: () => Navigator.of(context).pop(),
                ),
              ),
            );
          }

          if (_finished) {
            return ExpertSessionSummary(
              title: 'Error Correction Complete',
              passedCount: _passedCount,
              totalCount: _words.length,
              subtitle:
                  'Spotting preposition, gender, and collocation flaws builds real precision.',
              onDone: () => Navigator.of(context).pop(),
            );
          }

          final entry = _words[_index];
          final prompt = _prompt;
          final eval = _eval;

          return SafeArea(
            top: false,
            child: ListView(
              padding: const EdgeInsets.all(18),
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Sentence ${_index + 1} of ${_words.length}',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      'Fixed: $_passedCount',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: scheme.secondary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(
                    value: (_index + (eval != null ? 1 : 0)) / _words.length,
                    minHeight: 6,
                  ),
                ),
                const SizedBox(height: 16),
                if (_loadingPrompt)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 40,
                      ),
                      child: Column(
                        children: [
                          const CircularProgressIndicator(),
                          const SizedBox(height: 16),
                          Text(
                            'Crafting a linguistic precision challenge for "${entry.word}"...',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  )
                else if (prompt == null)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        children: [
                          Text(
                            _error ?? 'Could not load challenge.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: scheme.error),
                          ),
                          const SizedBox(height: 14),
                          FilledButton.icon(
                            onPressed: _loadCurrentPrompt,
                            icon: const Icon(Icons.refresh_rounded),
                            label: const Text('Retry'),
                          ),
                        ],
                      ),
                    ),
                  )
                else ...[
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              LanguageBadge(code: entry.language),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: scheme.error.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  'SPOT & FIX THE ERROR',
                                  style: TextStyle(
                                    color: scheme.error,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.6,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Text(
                            prompt.flawedSentence,
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                              height: 1.45,
                            ),
                          ),
                          const SizedBox(height: 10),
                          if (_showHint || eval != null)
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: scheme.tertiary.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                '${prompt.errorCategory.toUpperCase()}: ${prompt.hint}',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: scheme.tertiary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            )
                          else
                            TextButton.icon(
                              onPressed: () => setState(() => _showHint = true),
                              icon: const Icon(
                                Icons.lightbulb_outline_rounded,
                                size: 16,
                              ),
                              label: const Text('Show error category hint'),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Your corrected sentence',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      if (eval == null)
                        TextButton(
                          onPressed: () =>
                              _controller.text = prompt.flawedSentence,
                          child: const Text('Reset'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  TextField(
                    controller: _controller,
                    focusNode: _focusNode,
                    enabled: eval == null && !_evaluating,
                    minLines: 2,
                    maxLines: 4,
                    decoration: const InputDecoration(
                      hintText: 'Rewrite the sentence correctly...',
                    ),
                  ),
                  if (eval == null) ...[
                    const SizedBox(height: 10),
                    ExpertAccentChips(
                      language: entry.language,
                      controller: _controller,
                      focusNode: _focusNode,
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      _error!,
                      style: TextStyle(
                        color: scheme.error,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  if (eval == null)
                    FilledButton.icon(
                      onPressed: _evaluating ? null : _submitCorrection,
                      icon: _evaluating
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.check_rounded),
                      label: Text(
                        _evaluating
                            ? 'Checking correction...'
                            : 'Verify Correction',
                      ),
                    )
                  else ...[
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ExpertStatusPill(
                              label: eval.passed
                                  ? 'Fixed · ${eval.score}/100'
                                  : 'Missed · ${eval.score}/100',
                              passed: eval.passed,
                            ),
                            const SizedBox(height: 12),
                            Text(eval.feedback),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Ideal Correction',
                                        style: theme.textTheme.labelMedium
                                            ?.copyWith(
                                              color: scheme.secondary,
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        eval.idealCorrection.isNotEmpty
                                            ? eval.idealCorrection
                                            : prompt.idealCorrection,
                                        style: theme.textTheme.bodyLarge
                                            ?.copyWith(
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                                PulsingSpeakerButton(
                                  compact: true,
                                  onSpeak: () => _speak(
                                    eval.idealCorrection.isNotEmpty
                                        ? eval.idealCorrection
                                        : prompt.idealCorrection,
                                    entry.language,
                                  ),
                                ),
                              ],
                            ),
                            if (eval.ruleTakeaway.isNotEmpty) ...[
                              const SizedBox(height: 12),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: scheme.surfaceContainerLow,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  'Rule: ${eval.ruleTakeaway}',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      onPressed: _next,
                      icon: const Icon(Icons.arrow_forward_rounded),
                      label: Text(
                        _index + 1 < _words.length
                            ? 'Next Sentence'
                            : 'Finish Session',
                      ),
                    ),
                  ],
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

// =============================================================================
// 09 · SYNONYM PRECISION (B2–C1)
// =============================================================================

class SynonymPrecisionScreen extends ConsumerStatefulWidget {
  const SynonymPrecisionScreen({
    super.key,
    this.languageFilter,
    this.learnedOnly = false,
  });

  final String? languageFilter;
  final bool learnedOnly;

  @override
  ConsumerState<SynonymPrecisionScreen> createState() =>
      _SynonymPrecisionScreenState();
}

class _SynonymPrecisionScreenState
    extends ConsumerState<SynonymPrecisionScreen> {
  static const Uuid _uuid = Uuid();
  final TextEditingController _blankAController = TextEditingController();
  final TextEditingController _blankBController = TextEditingController();
  final TextEditingController _explainController = TextEditingController();
  final TextEditingController _sentenceController = TextEditingController();
  late TextEditingController _activeController = _blankAController;

  List<VocabularyEntry> _words = [];
  bool _initialized = false;
  int _index = 0;
  int _passedCount = 0;
  bool _finished = false;
  bool _loadingPrompt = false;
  bool _evaluating = false;
  String? _error;
  SynonymPrecisionPrompt? _prompt;
  SynonymPrecisionEval? _eval;

  @override
  void dispose() {
    _blankAController.dispose();
    _blankBController.dispose();
    _explainController.dispose();
    _sentenceController.dispose();
    super.dispose();
  }

  void _init(List<VocabularyEntry> all) {
    if (_initialized) return;
    _initialized = true;
    _words = selectExpertWords(
      all,
      languageFilter: widget.languageFilter,
      learnedOnly: widget.learnedOnly,
      preferLearned: true,
      singleWordsOnly: true,
      count: 5,
    );
    if (_words.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadCurrentPrompt());
    }
  }

  Future<void> _loadCurrentPrompt() async {
    if (!mounted || _words.isEmpty) return;
    final entry = _words[_index];
    setState(() {
      _loadingPrompt = true;
      _error = null;
      _prompt = null;
      _eval = null;
      _blankAController.clear();
      _blankBController.clear();
      _explainController.clear();
      _sentenceController.clear();
      _activeController = _blankAController;
    });

    List<String> seeds = const [];
    try {
      final info = await LexicalEnrichmentService.instance.fetchInsights(
        entry.word,
        entry.language,
      );
      seeds = info.synonyms;
    } catch (_) {}

    final res = await ref
        .read(geminiExerciseServiceProvider)
        .generateSynonymPrecision(
          targetWord: entry.word,
          language: entry.language,
          seedSynonyms: seeds,
        );

    if (!mounted) return;
    if (!res.isSuccess || res.data == null) {
      setState(() {
        _loadingPrompt = false;
        _error = res.errorMessage ?? 'Could not build synonym challenge.';
      });
      return;
    }

    setState(() {
      _loadingPrompt = false;
      _prompt = res.data;
    });
  }

  Future<void> _submit() async {
    final prompt = _prompt;
    if (_evaluating || prompt == null) return;
    if (_blankAController.text.trim().isEmpty ||
        _blankBController.text.trim().isEmpty ||
        _explainController.text.trim().length < 8 ||
        _sentenceController.text.trim().split(RegExp(r'\s+')).length < 4) {
      setState(
        () => _error =
            'Complete both blanks, explain the nuance difference, and write a full sentence.',
      );
      return;
    }

    setState(() {
      _evaluating = true;
      _error = null;
    });

    final entry = _words[_index];
    final res = await ref
        .read(geminiExerciseServiceProvider)
        .evaluateSynonymPrecision(
          targetWord: entry.word,
          language: entry.language,
          challenge: prompt,
          userBlankA: _blankAController.text,
          userBlankB: _blankBController.text,
          userExplanation: _explainController.text,
          userSentence: _sentenceController.text,
        );

    if (!mounted) return;
    if (!res.isSuccess || res.data == null) {
      setState(() {
        _evaluating = false;
        _error = res.errorMessage ?? 'Evaluation failed.';
      });
      return;
    }

    if (res.data!.passed) {
      HapticFeedback.mediumImpact();
      _passedCount += 1;
    } else {
      HapticFeedback.heavyImpact();
    }

    setState(() {
      _evaluating = false;
      _eval = res.data;
    });
  }

  Future<void> _next() async {
    if (_index + 1 < _words.length) {
      setState(() => _index += 1);
      await _loadCurrentPrompt();
      return;
    }
    setState(() => _finished = true);
    await ref.read(databaseProvider).saveQuizResult(
          QuizResult(
            id: _uuid.v4(),
            mode: 'synonymPrecision',
            languageFilter: widget.languageFilter,
            totalQuestions: _words.length,
            correctAnswers: _passedCount,
            completedAt: DateTime.now().toUtc(),
          ),
        );
    ref.invalidate(quizResultsProvider);
  }

  @override
  Widget build(BuildContext context) {
    final vocabAsync = ref.watch(vocabularyProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('09 · Synonym Precision')),
      body: vocabAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
        data: (all) {
          _init(all);
          if (_words.isEmpty) {
            return Padding(
              padding: const EdgeInsets.all(20),
              child: Center(
                child: EmptyStateCard(
                  icon: Icons.compare_arrows_rounded,
                  title: 'No eligible words',
                  subtitle:
                      'Add single words in the selected language to practice B2–C1 synonym nuance.',
                  actionLabel: 'Back',
                  onAction: () => Navigator.of(context).pop(),
                ),
              ),
            );
          }

          if (_finished) {
            return ExpertSessionSummary(
              title: 'Synonym Precision Complete',
              passedCount: _passedCount,
              totalCount: _words.length,
              subtitle:
                  'Mastering nuance between near-synonyms unlocks B2–C1 fluency.',
              onDone: () => Navigator.of(context).pop(),
            );
          }

          final entry = _words[_index];
          final prompt = _prompt;
          final eval = _eval;

          return SafeArea(
            top: false,
            child: ListView(
              padding: const EdgeInsets.all(18),
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Set ${_index + 1} of ${_words.length}',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      'Passed: $_passedCount',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: scheme.secondary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(
                    value: (_index + (eval != null ? 1 : 0)) / _words.length,
                    minHeight: 6,
                  ),
                ),
                const SizedBox(height: 16),
                if (_loadingPrompt)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 40,
                      ),
                      child: Column(
                        children: [
                          const CircularProgressIndicator(),
                          const SizedBox(height: 16),
                          Text(
                            'Building near-synonym precision set for "${entry.word}"...',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  )
                else if (prompt == null)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        children: [
                          Text(
                            _error ?? 'Could not load synonym set.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: scheme.error),
                          ),
                          const SizedBox(height: 14),
                          FilledButton.icon(
                            onPressed: _loadCurrentPrompt,
                            icon: const Icon(Icons.refresh_rounded),
                            label: const Text('Retry'),
                          ),
                        ],
                      ),
                    ),
                  )
                else ...[
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              LanguageBadge(code: entry.language),
                              const SizedBox(width: 8),
                              Text(
                                'B2–C1 NEAR-SYNONYM SET',
                                style: TextStyle(
                                  color: scheme.primary,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.6,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final w in prompt.words)
                                Chip(
                                  label: Text(
                                    w,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '1. Fill each contrasting sentence',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'A) ${prompt.fillBlankA}',
                            style: theme.textTheme.bodyLarge?.copyWith(
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _blankAController,
                            enabled: eval == null && !_evaluating,
                            onTap: () => _activeController = _blankAController,
                            decoration: const InputDecoration(
                              hintText: 'Best word for sentence A...',
                            ),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            'B) ${prompt.fillBlankB}',
                            style: theme.textTheme.bodyLarge?.copyWith(
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _blankBController,
                            enabled: eval == null && !_evaluating,
                            onTap: () => _activeController = _blankBController,
                            decoration: const InputDecoration(
                              hintText: 'Best word for sentence B...',
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            '2. Explain the difference',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 6),
                          TextField(
                            controller: _explainController,
                            enabled: eval == null && !_evaluating,
                            minLines: 2,
                            maxLines: 3,
                            onTap: () => _activeController = _explainController,
                            decoration: const InputDecoration(
                              hintText:
                                  'Briefly explain when to use each word (target language, English, or Arabic)...',
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            '3. Use "${entry.word}" in your own sentence',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 6),
                          TextField(
                            controller: _sentenceController,
                            enabled: eval == null && !_evaluating,
                            minLines: 2,
                            maxLines: 3,
                            onTap: () =>
                                _activeController = _sentenceController,
                            decoration: InputDecoration(
                              hintText:
                                  'Write an original sentence capturing the exact nuance of "${entry.word}"...',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (eval == null) ...[
                    const SizedBox(height: 10),
                    ExpertAccentChips(
                      language: entry.language,
                      controller: _activeController,
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      _error!,
                      style: TextStyle(
                        color: scheme.error,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  if (eval == null)
                    FilledButton.icon(
                      onPressed: _evaluating ? null : _submit,
                      icon: _evaluating
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.auto_awesome_rounded),
                      label: Text(
                        _evaluating
                            ? 'Evaluating nuance...'
                            : 'Evaluate Synonym Precision',
                      ),
                    )
                  else ...[
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                ExpertStatusPill(
                                  label: eval.passed
                                      ? 'Mastered · ${eval.score}/100'
                                      : 'Keep Refining · ${eval.score}/100',
                                  passed: eval.passed,
                                ),
                                ExpertStatusPill(
                                  label: 'Blanks',
                                  passed: eval.blanksCorrect,
                                ),
                                ExpertStatusPill(
                                  label: 'Nuance',
                                  passed: eval.explanationAccurate,
                                ),
                                ExpertStatusPill(
                                  label: 'Sentence',
                                  passed: eval.sentenceNatural,
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Text(
                              'Expected blanks: A → ${prompt.answerA} · B → ${prompt.answerB}',
                              style: theme.textTheme.labelLarge?.copyWith(
                                color: scheme.primary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(eval.feedback),
                            if (eval.nuanceSummary.isNotEmpty) ...[
                              const SizedBox(height: 12),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: scheme.surfaceContainerLow,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  eval.nuanceSummary,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    height: 1.45,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      onPressed: _next,
                      icon: const Icon(Icons.arrow_forward_rounded),
                      label: Text(
                        _index + 1 < _words.length
                            ? 'Next Synonym Set'
                            : 'Finish Session',
                      ),
                    ),
                  ],
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
