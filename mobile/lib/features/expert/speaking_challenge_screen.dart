import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/constants/languages.dart';
import '../../core/models/quiz_result.dart';
import '../../core/models/vocabulary_entry.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/gemini_exercise_service.dart';
import '../../core/services/speech_recognition_service.dart';
import '../../shared/widgets/empty_state.dart';
import '../../shared/widgets/language_badge.dart';
import '../../shared/widgets/mastery_signal_meter.dart';
import 'expert_drills_screen.dart';

/// 06 · Speaking Challenge
///
/// Answer a realistic spoken question verbally while naturally incorporating
/// 2–3 required learned words. Uses native Android `SpeechRecognizer` for live
/// dictation and Gemini to evaluate fluency, grammar, and accurate word usage.
class SpeakingChallengeScreen extends ConsumerStatefulWidget {
  const SpeakingChallengeScreen({
    super.key,
    this.languageFilter,
    this.learnedOnly = false,
  });

  final String? languageFilter;
  final bool learnedOnly;

  @override
  ConsumerState<SpeakingChallengeScreen> createState() =>
      _SpeakingChallengeScreenState();
}

class _SpeakingChallengeScreenState
    extends ConsumerState<SpeakingChallengeScreen>
    with SingleTickerProviderStateMixin {
  static const Uuid _uuid = Uuid();

  final TextEditingController _transcriptController = TextEditingController();
  late final AnimationController _micPulse;
  late final SpeechRecognitionService _stt;

  late String _language;
  bool _initialized = false;
  bool _loadingPrompt = false;
  bool _evaluating = false;
  bool _listening = false;
  String _partialSpeech = '';
  String? _error;

  List<VocabularyEntry> _targetEntries = [];
  SpeakingPrompt? _prompt;
  SpeakingEval? _eval;

  @override
  void initState() {
    super.initState();
    _micPulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    );
    _stt = ref.read(speechRecognitionProvider);
    _stt.onListeningChanged = (active) {
      if (!mounted) return;
      setState(() {
        _listening = active;
        if (!active) _partialSpeech = '';
      });
      if (active) {
        _micPulse.repeat(reverse: true);
      } else {
        _micPulse.stop();
        _micPulse.reset();
      }
    };
    _stt.onPartialResult = (partial) {
      if (!mounted) return;
      setState(() => _partialSpeech = partial);
    };
    _stt.onFinalResult = (finalText) {
      if (!mounted) return;
      final current = _transcriptController.text.trim();
      final combined =
          current.isEmpty ? finalText : '$current $finalText';
      _transcriptController.text = combined;
      _transcriptController.selection = TextSelection.collapsed(
        offset: combined.length,
      );
      setState(() => _partialSpeech = '');
    };
    _stt.onError = (msg) {
      if (!mounted) return;
      setState(() => _error = msg);
    };
    _transcriptController.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _stt.clearCallbacks();
    _stt.stopListening();
    _micPulse.dispose();
    _transcriptController.dispose();
    super.dispose();
  }

  String _pickBestLanguage(List<VocabularyEntry> all) {
    if (widget.languageFilter != null &&
        SupportedLanguages.learning.any((l) => l.code == widget.languageFilter)) {
      return widget.languageFilter!;
    }
    String best = 'en';
    int bestScore = -1;
    for (final lang in SupportedLanguages.learning) {
      final inLang = all.where((e) => !e.deleted && e.language == lang.code);
      final learnedCount = inLang.where((e) => e.isLearned).length;
      final score =
          widget.learnedOnly ? learnedCount : (learnedCount * 10 + inLang.length);
      if (score > bestScore) {
        bestScore = score;
        best = lang.code;
      }
    }
    return best;
  }

  void _init(List<VocabularyEntry> all) {
    if (_initialized) return;
    _initialized = true;
    _language = _pickBestLanguage(all);
    _prepareRound(all, triggerFetch: true);
  }

  void _prepareRound(List<VocabularyEntry> all, {bool triggerFetch = false}) {
    _targetEntries = selectExpertWords(
      all,
      languageFilter: _language,
      learnedOnly: widget.learnedOnly,
      preferLearned: true,
      singleWordsOnly: true,
      count: 3,
    );
    _transcriptController.clear();
    _partialSpeech = '';
    _prompt = null;
    _eval = null;
    _error = null;
    if (triggerFetch && _targetEntries.length >= 2) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadQuestion());
    }
  }

  Future<void> _loadQuestion() async {
    if (!mounted || _targetEntries.isEmpty) return;
    setState(() {
      _loadingPrompt = true;
      _error = null;
      _prompt = null;
      _eval = null;
    });

    final res =
        await ref.read(geminiExerciseServiceProvider).generateSpeakingPrompt(
              language: _language,
              targetWords: _targetEntries.map((e) => e.word).toList(),
            );

    if (!mounted) return;
    if (!res.isSuccess || res.data == null) {
      setState(() {
        _loadingPrompt = false;
        _error = res.errorMessage ?? 'Could not generate speaking question.';
      });
      return;
    }

    setState(() {
      _loadingPrompt = false;
      _prompt = res.data;
    });

    final autoPlay =
        ref.read(settingsProvider).value?.autoPlayPronunciation ?? true;
    if (autoPlay && res.data!.question.isNotEmpty) {
      await _speak(res.data!.question);
    }
  }

  Future<void> _toggleMic() async {
    HapticFeedback.mediumImpact();
    if (_listening) {
      await _stt.stopListening();
      return;
    }
    await ref.read(ttsServiceProvider).stop();
    setState(() => _error = null);
    final outcome = await _stt.startListening(_language);
    if (!mounted) return;
    if (!outcome.started && !outcome.permissionRequested && outcome.error != null) {
      setState(() => _error = outcome.error);
    }
  }

  Future<void> _submitSpokenAnswer() async {
    final prompt = _prompt;
    if (_evaluating || prompt == null) return;
    if (_listening) {
      await _stt.stopListening();
    }

    final transcript = [
      _transcriptController.text.trim(),
      _partialSpeech.trim(),
    ].where((s) => s.isNotEmpty).join(' ').trim();

    if (transcript.split(RegExp(r'\s+')).length < 6) {
      setState(
        () => _error =
            'Speak a fuller answer (at least 6 words) incorporating the required words.',
      );
      return;
    }

    _transcriptController.text = transcript;
    setState(() {
      _evaluating = true;
      _partialSpeech = '';
      _error = null;
    });

    final res =
        await ref.read(geminiExerciseServiceProvider).evaluateSpeakingResponse(
              language: _language,
              question: prompt.question,
              targetWords: _targetEntries.map((e) => e.word).toList(),
              transcript: transcript,
            );

    if (!mounted) return;
    if (!res.isSuccess || res.data == null) {
      setState(() {
        _evaluating = false;
        _error = res.errorMessage ?? 'Could not evaluate spoken response.';
      });
      return;
    }

    final eval = res.data!;
    if (eval.passed) {
      HapticFeedback.mediumImpact();
    } else {
      HapticFeedback.heavyImpact();
    }

    setState(() {
      _evaluating = false;
      _eval = eval;
    });

    await ref.read(databaseProvider).saveQuizResult(
          QuizResult(
            id: _uuid.v4(),
            mode: 'speakingChallenge',
            languageFilter: _language,
            totalQuestions: _targetEntries.length,
            correctAnswers: eval.correctlyUsedCount,
            completedAt: DateTime.now().toUtc(),
          ),
        );
    ref.invalidate(quizResultsProvider);
  }

  Future<bool> _speak(String text) async {
    final res = await ref.read(ttsServiceProvider).speak(text, _language);
    return res.usedSlow;
  }

  @override
  Widget build(BuildContext context) {
    final vocabAsync = ref.watch(vocabularyProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('06 · Speaking Challenge')),
      body: vocabAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
        data: (all) {
          _init(all);

          if (_targetEntries.length < 2) {
            return Padding(
              padding: const EdgeInsets.all(20),
              child: Center(
                child: EmptyStateCard(
                  icon: Icons.mic_none_rounded,
                  title: 'Need at least 2 single words',
                  subtitle: widget.learnedOnly
                      ? 'Master at least 2 words in ${SupportedLanguages.byCode(_language).name} or disable Learned Only.'
                      : 'Add at least 2 words in ${SupportedLanguages.byCode(_language).name} to start a Speaking Challenge.',
                  actionLabel: 'Back',
                  onAction: () => Navigator.of(context).pop(),
                ),
              ),
            );
          }

          final liveText = [
            _transcriptController.text.trim(),
            _partialSpeech.trim(),
          ].where((s) => s.isNotEmpty).join(' ');
          final targetWords = _targetEntries.map((e) => e.word).toList();
          final detected = GeminiExerciseService.detectTargetWordsInText(
            liveText,
            targetWords,
          );
          final prompt = _prompt;
          final eval = _eval;
          final langName = SupportedLanguages.byCode(_language).name;

          return SafeArea(
            top: false,
            child: ListView(
              padding: const EdgeInsets.all(18),
              children: [
                // Required target words card
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            LanguageBadge(code: _language),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Incorporate while speaking',
                                style: theme.textTheme.labelLarge?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            Text(
                              '${detected.length}/${_targetEntries.length}',
                              style: TextStyle(
                                color: detected.length == _targetEntries.length
                                    ? scheme.secondary
                                    : scheme.primary,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final e in _targetEntries)
                              Builder(
                                builder: (context) {
                                  final hit = detected.contains(e.word);
                                  return ActionChip(
                                    avatar: Icon(
                                      hit
                                          ? Icons.check_circle_rounded
                                          : Icons.record_voice_over_outlined,
                                      size: 16,
                                      color: hit
                                          ? scheme.secondary
                                          : scheme.onSurfaceVariant,
                                    ),
                                    backgroundColor: hit
                                        ? scheme.secondary
                                            .withValues(alpha: 0.14)
                                        : null,
                                    label: Text(
                                      e.word,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        color: hit ? scheme.secondary : null,
                                      ),
                                    ),
                                    onPressed: () {
                                      if (e.translation.trim().isNotEmpty) {
                                        ScaffoldMessenger.of(context)
                                            .hideCurrentSnackBar();
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          SnackBar(
                                            duration:
                                                const Duration(seconds: 2),
                                            content: Text(
                                              '${e.word} → ${e.translation}',
                                            ),
                                          ),
                                        );
                                      }
                                    },
                                  );
                                },
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 14),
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
                          const SizedBox(height: 14),
                          Text(
                            'Preparing a $langName speaking question...',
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
                            _error ?? 'Could not load speaking question.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: scheme.error),
                          ),
                          const SizedBox(height: 14),
                          FilledButton.icon(
                            onPressed: _loadQuestion,
                            icon: const Icon(Icons.refresh_rounded),
                            label: const Text('Retry'),
                          ),
                        ],
                      ),
                    ),
                  )
                else ...[
                  // Question card
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: scheme.primary.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  (prompt.contextNote.isNotEmpty
                                          ? prompt.contextNote
                                          : 'SPONTANEOUS SPEAKING')
                                      .toUpperCase(),
                                  style: TextStyle(
                                    color: scheme.primary,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.6,
                                  ),
                                ),
                              ),
                              const Spacer(),
                              PulsingSpeakerButton(
                                compact: true,
                                onSpeak: () => _speak(prompt.question),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Text(
                            prompt.question,
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                              height: 1.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(height: 16),
                  // Big interactive microphone control
                  if (eval == null) ...[
                    Center(
                      child: Column(
                        children: [
                          ScaleTransition(
                            scale: Tween<double>(begin: 1.0, end: 1.12).animate(
                              CurvedAnimation(
                                parent: _micPulse,
                                curve: Curves.easeInOut,
                              ),
                            ),
                            child: SizedBox(
                              width: 82,
                              height: 82,
                              child: FilledButton(
                                style: FilledButton.styleFrom(
                                  shape: const CircleBorder(),
                                  padding: EdgeInsets.zero,
                                  backgroundColor: _listening
                                      ? scheme.error
                                      : scheme.primary,
                                  foregroundColor: _listening
                                      ? scheme.onError
                                      : scheme.onPrimary,
                                ),
                                onPressed: _evaluating ? null : _toggleMic,
                                child: Icon(
                                  _listening
                                      ? Icons.stop_rounded
                                      : Icons.mic_rounded,
                                  size: 38,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            _listening
                                ? 'Listening in $langName… Tap to stop'
                                : 'Tap the microphone and answer in $langName',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: _listening
                                  ? scheme.error
                                  : scheme.onSurfaceVariant,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (_partialSpeech.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.primary.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                '“$_partialSpeech…”',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontStyle: FontStyle.italic,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],

                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Spoken transcript',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      if (eval == null &&
                          _transcriptController.text.trim().isNotEmpty)
                        TextButton(
                          onPressed: () {
                            _transcriptController.clear();
                            setState(() => _partialSpeech = '');
                          },
                          child: const Text('Clear'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  TextField(
                    controller: _transcriptController,
                    enabled: eval == null && !_evaluating,
                    minLines: 3,
                    maxLines: 6,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      hintText:
                          'Your $langName speech appears here live (you can tap the mic multiple times to continue)...',
                      alignLabelWithHint: true,
                    ),
                  ),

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
                      onPressed: _evaluating ? null : _submitSpokenAnswer,
                      icon: _evaluating
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.auto_awesome_rounded),
                      label: Text(
                        _evaluating
                            ? 'Evaluating spoken answer...'
                            : 'Evaluate Spoken Answer',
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
                                      ? 'Passed · ${eval.overallScore}/100'
                                      : 'Keep Practicing · ${eval.overallScore}/100',
                                  passed: eval.passed,
                                ),
                                Chip(label: Text('Fluency ${eval.fluencyScore}%')),
                                Chip(label: Text('Grammar ${eval.grammarScore}%')),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Text(eval.feedback),
                            const SizedBox(height: 12),
                            for (final wc in eval.wordChecks)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Icon(
                                      wc.used && wc.usedCorrectly
                                          ? Icons.check_circle_rounded
                                          : Icons.cancel_rounded,
                                      size: 18,
                                      color: wc.used && wc.usedCorrectly
                                          ? scheme.secondary
                                          : scheme.error,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        '${wc.word}: ${wc.note.isNotEmpty ? wc.note : (wc.used ? 'Used' : 'Missing')}',
                                        style: theme.textTheme.bodySmall,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            if (eval.naturalModelAnswer.isNotEmpty) ...[
                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  Text(
                                    'Natural Spoken Model Answer',
                                    style: theme.textTheme.labelLarge?.copyWith(
                                      color: scheme.secondary,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const Spacer(),
                                  PulsingSpeakerButton(
                                    compact: true,
                                    onSpeak: () =>
                                        _speak(eval.naturalModelAnswer),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: scheme.surfaceContainerLow,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  '“${eval.naturalModelAnswer}”',
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontStyle: FontStyle.italic,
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
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () {
                              setState(() => _prepareRound(all, triggerFetch: true));
                            },
                            icon: const Icon(Icons.refresh_rounded),
                            label: const Text('New Question'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton(
                            onPressed: () => Navigator.of(context).pop(),
                            child: const Text('Done'),
                          ),
                        ),
                      ],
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
