import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/constants/languages.dart';
import '../../core/models/quiz_result.dart';
import '../../core/models/vocabulary_entry.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/gemini_exercise_service.dart';
import '../../shared/widgets/empty_state.dart';
import '../../shared/widgets/language_badge.dart';
import '../../shared/widgets/mastery_signal_meter.dart';
import 'expert_drills_screen.dart';

/// Picks the best single language when no filter was explicitly passed
/// (preferring whichever language has the most learned words, then total words).
String _resolveBestLanguage(
  List<VocabularyEntry> all, {
  String? preferred,
  bool learnedOnly = false,
}) {
  if (preferred != null &&
      SupportedLanguages.learning.any((l) => l.code == preferred)) {
    return preferred;
  }
  String best = 'en';
  int bestScore = -1;
  for (final lang in SupportedLanguages.learning) {
    final inLang = all.where((e) => !e.deleted && e.language == lang.code);
    final learnedCount = inLang.where((e) => e.isLearned).length;
    final totalCount = inLang.length;
    final score = learnedOnly ? learnedCount : (learnedCount * 10 + totalCount);
    if (score > bestScore) {
      bestScore = score;
      best = lang.code;
    }
  }
  return best;
}

// =============================================================================
// 08 · AI CONVERSATION CHALLENGE (5 LEARNED WORDS)
// =============================================================================

class AiConversationScreen extends ConsumerStatefulWidget {
  const AiConversationScreen({
    super.key,
    this.languageFilter,
    this.learnedOnly = false,
  });

  final String? languageFilter;
  final bool learnedOnly;

  @override
  ConsumerState<AiConversationScreen> createState() =>
      _AiConversationScreenState();
}

class _AiConversationScreenState extends ConsumerState<AiConversationScreen> {
  static const Uuid _uuid = Uuid();
  final TextEditingController _inputController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  late String _language;
  bool _initialized = false;
  bool _starting = false;
  bool _sending = false;
  bool _finished = false;
  String? _error;

  String _scenarioTitle = '';
  List<VocabularyEntry> _targetEntries = [];
  final Set<String> _verifiedWords = {};
  final List<ConversationTurn> _turns = [];
  final List<String> _grammarTips = [];

  @override
  void dispose() {
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _init(List<VocabularyEntry> all) {
    if (_initialized) return;
    _initialized = true;
    _language = _resolveBestLanguage(
      all,
      preferred: widget.languageFilter,
      learnedOnly: widget.learnedOnly,
    );
    _prepareTargets(all);
    if (_targetEntries.length >= 3) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _startChat());
    }
  }

  void _prepareTargets(List<VocabularyEntry> all) {
    _targetEntries = selectExpertWords(
      all,
      languageFilter: _language,
      learnedOnly: widget.learnedOnly,
      preferLearned: true,
      singleWordsOnly: true,
      count: 5,
    );
  }

  Future<void> _startChat() async {
    if (_targetEntries.isEmpty) return;
    setState(() {
      _starting = true;
      _error = null;
      _finished = false;
      _verifiedWords.clear();
      _turns.clear();
      _grammarTips.clear();
      _scenarioTitle = '';
    });

    final res = await ref.read(geminiExerciseServiceProvider).startConversation(
          language: _language,
          targetWords: _targetEntries.map((e) => e.word).toList(),
        );

    if (!mounted) return;
    if (!res.isSuccess || res.data == null) {
      setState(() {
        _starting = false;
        _error = res.errorMessage ?? 'Could not start AI conversation.';
      });
      return;
    }

    setState(() {
      _starting = false;
      _scenarioTitle = res.data!.scenarioTitle;
      _turns.add(
        ConversationTurn(isUser: false, text: res.data!.openingMessage),
      );
    });
  }

  Future<void> _sendMessage() async {
    final text = _inputController.text.trim();
    if (text.isEmpty || _sending || _starting) return;

    final allWords = _targetEntries.map((e) => e.word).toList();
    final remaining = allWords.where((w) => !_verifiedWords.contains(w)).toSet();

    _inputController.clear();
    setState(() {
      _sending = true;
      _error = null;
      _turns.add(ConversationTurn(isUser: true, text: text));
    });
    _scrollToBottom();

    final res =
        await ref.read(geminiExerciseServiceProvider).sendConversationTurn(
              language: _language,
              scenarioTitle: _scenarioTitle,
              allTargetWords: allWords,
              remainingTargetWords: remaining,
              history: _turns.sublist(0, _turns.length - 1),
              userMessage: text,
            );

    if (!mounted) return;
    if (!res.isSuccess || res.data == null) {
      setState(() {
        _sending = false;
        _error = res.errorMessage ?? 'Failed to reach Gemini.';
      });
      return;
    }

    final reply = res.data!;
    final newlyVerified = <String>[];
    for (final wf in reply.wordFeedback) {
      if (!wf.usedNaturally) continue;
      // Match case-insensitively back to exact target word string.
      final match = allWords.cast<String?>().firstWhere(
            (t) => t!.toLowerCase() == wf.word.toLowerCase(),
            orElse: () => null,
          );
      if (match != null && _verifiedWords.add(match)) {
        newlyVerified.add(match);
      }
    }

    if (newlyVerified.isNotEmpty) {
      HapticFeedback.mediumImpact();
    }
    if (reply.grammarTip.isNotEmpty) {
      _grammarTips.add(reply.grammarTip);
    }

    setState(() {
      _sending = false;
      // Attach verified words & grammar tip to the user's last turn.
      final lastUserIdx = _turns.length - 1;
      _turns[lastUserIdx] = ConversationTurn(
        isUser: true,
        text: text,
        verifiedWords: newlyVerified,
        grammarTip: reply.grammarTip.isNotEmpty ? reply.grammarTip : null,
      );
      _turns.add(ConversationTurn(isUser: false, text: reply.reply));
    });
    _scrollToBottom();

    if (_verifiedWords.length >= _targetEntries.length) {
      await _finishConversation();
    }
  }

  Future<void> _finishConversation() async {
    if (_finished) return;
    setState(() => _finished = true);
    await ref.read(databaseProvider).saveQuizResult(
          QuizResult(
            id: _uuid.v4(),
            mode: 'aiConversation',
            languageFilter: _language,
            totalQuestions: _targetEntries.length,
            correctAnswers: _verifiedWords.length,
            completedAt: DateTime.now().toUtc(),
          ),
        );
    ref.invalidate(quizResultsProvider);
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent + 120,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOut,
        );
      }
    });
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
      appBar: AppBar(
        title: const Text('08 · AI Conversation'),
        actions: [
          if (!_finished && _turns.any((t) => t.isUser))
            TextButton(
              onPressed: _finishConversation,
              child: const Text('Finish'),
            ),
        ],
      ),
      body: vocabAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
        data: (all) {
          _init(all);

          if (_targetEntries.length < 3) {
            return Padding(
              padding: const EdgeInsets.all(20),
              child: Center(
                child: EmptyStateCard(
                  icon: Icons.forum_outlined,
                  title: 'Need at least 3 single words',
                  subtitle: widget.learnedOnly
                      ? 'Master at least 3 words in ${SupportedLanguages.byCode(_language).name} or disable Learned Only.'
                      : 'Add at least 3 words in ${SupportedLanguages.byCode(_language).name} to start an AI Conversation Challenge.',
                  actionLabel: 'Back',
                  onAction: () => Navigator.of(context).pop(),
                ),
              ),
            );
          }

          if (_finished) {
            return SafeArea(
              top: false,
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  ExpertSessionSummary(
                    title: 'Conversation Complete',
                    passedCount: _verifiedWords.length,
                    totalCount: _targetEntries.length,
                    subtitle:
                        'You naturally incorporated ${_verifiedWords.length} of ${_targetEntries.length} target words in ${SupportedLanguages.byCode(_language).name}.',
                    onDone: () => Navigator.of(context).pop(),
                  ),
                  if (_grammarTips.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Language Tips From Your Chat',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 10),
                            for (final tip in _grammarTips) ...[
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Text('• $tip'),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () {
                      _prepareTargets(all);
                      _startChat();
                    },
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Start New 5-Word Conversation'),
                  ),
                ],
              ),
            );
          }

          return SafeArea(
            top: false,
            child: Column(
              children: [
                // Target words tracker bar
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLow,
                    border: Border(
                      bottom: BorderSide(color: scheme.outlineVariant),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          LanguageBadge(code: _language, compact: true),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _scenarioTitle.isNotEmpty
                                  ? _scenarioTitle
                                  : 'Use these words naturally in chat',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelLarge?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          Text(
                            '${_verifiedWords.length}/${_targetEntries.length}',
                            style: TextStyle(
                              color: scheme.secondary,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final e in _targetEntries)
                            Builder(
                              builder: (context) {
                                final done = _verifiedWords.contains(e.word);
                                return ActionChip(
                                  avatar: Icon(
                                    done
                                        ? Icons.check_circle_rounded
                                        : Icons.radio_button_unchecked_rounded,
                                    size: 16,
                                    color: done
                                        ? scheme.secondary
                                        : scheme.onSurfaceVariant,
                                  ),
                                  backgroundColor: done
                                      ? scheme.secondary.withValues(alpha: 0.16)
                                      : null,
                                  label: Text(
                                    e.word,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      color: done ? scheme.secondary : null,
                                    ),
                                  ),
                                  onPressed: () {
                                    if (e.translation.trim().isNotEmpty) {
                                      ScaffoldMessenger.of(context)
                                          .hideCurrentSnackBar();
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        SnackBar(
                                          duration: const Duration(seconds: 2),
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

                // Chat transcript
                Expanded(
                  child: _starting
                      ? const Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              CircularProgressIndicator(),
                              SizedBox(height: 14),
                              Text('Starting conversation with Gemini...'),
                            ],
                          ),
                        )
                      : (_turns.isEmpty && _error != null)
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      _error!,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(color: scheme.error),
                                    ),
                                    const SizedBox(height: 14),
                                    FilledButton.icon(
                                      onPressed: _startChat,
                                      icon: const Icon(Icons.refresh_rounded),
                                      label: const Text('Retry'),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : ListView.builder(
                              controller: _scrollController,
                              padding: const EdgeInsets.all(16),
                              itemCount: _turns.length + (_sending ? 1 : 0),
                              itemBuilder: (context, idx) {
                                if (idx == _turns.length) {
                                  return Align(
                                    alignment: Alignment.centerLeft,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 8,
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            'Replying...',
                                            style: TextStyle(
                                              color: scheme.onSurfaceVariant,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                }

                                final turn = _turns[idx];
                                return Align(
                                  alignment: turn.isUser
                                      ? Alignment.centerRight
                                      : Alignment.centerLeft,
                                  child: Container(
                                    constraints: BoxConstraints(
                                      maxWidth:
                                          MediaQuery.sizeOf(context).width *
                                              0.82,
                                    ),
                                    margin: const EdgeInsets.only(bottom: 12),
                                    padding: const EdgeInsets.all(14),
                                    decoration: BoxDecoration(
                                      color: turn.isUser
                                          ? scheme.primaryContainer
                                          : scheme.surfaceContainerHigh,
                                      borderRadius: BorderRadius.circular(16),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Flexible(
                                              child: Text(
                                                turn.text,
                                                style: theme.textTheme.bodyLarge
                                                    ?.copyWith(
                                                      color: turn.isUser
                                                          ? scheme
                                                              .onPrimaryContainer
                                                          : scheme.onSurface,
                                                      height: 1.4,
                                                    ),
                                              ),
                                            ),
                                            if (!turn.isUser) ...[
                                              const SizedBox(width: 4),
                                              PulsingSpeakerButton(
                                                compact: true,
                                                onSpeak: () =>
                                                    _speak(turn.text),
                                              ),
                                            ],
                                          ],
                                        ),
                                        if (turn.verifiedWords.isNotEmpty) ...[
                                          const SizedBox(height: 8),
                                          Wrap(
                                            spacing: 6,
                                            runSpacing: 4,
                                            children: [
                                              for (final w
                                                  in turn.verifiedWords)
                                                ExpertStatusPill(
                                                  label: 'Used: $w',
                                                  passed: true,
                                                ),
                                            ],
                                          ),
                                        ],
                                        if (turn.grammarTip != null) ...[
                                          const SizedBox(height: 8),
                                          Container(
                                            padding: const EdgeInsets.all(8),
                                            decoration: BoxDecoration(
                                              color: scheme.surface
                                                  .withValues(alpha: 0.55),
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                            child: Text(
                                              'Tip: ${turn.grammarTip}',
                                              style: theme.textTheme.bodySmall
                                                  ?.copyWith(
                                                    color: scheme.tertiary,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                ),

                if (_error != null && _turns.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 4,
                    ),
                    child: Text(
                      _error!,
                      style: TextStyle(color: scheme.error, fontSize: 12),
                    ),
                  ),

                // Input bar
                Container(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                  decoration: BoxDecoration(
                    color: scheme.surface,
                    border: Border(
                      top: BorderSide(color: scheme.outlineVariant),
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (ExpertAccentChips.charsFor(_language).isNotEmpty) ...[
                        ExpertAccentChips(
                          language: _language,
                          controller: _inputController,
                        ),
                        const SizedBox(height: 6),
                      ],
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _inputController,
                              enabled: !_sending && !_starting,
                              textCapitalization: TextCapitalization.sentences,
                              textInputAction: TextInputAction.send,
                              onSubmitted: (_) => _sendMessage(),
                              decoration: InputDecoration(
                                hintText:
                                    'Reply in ${SupportedLanguages.byCode(_language).name}...',
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton.filled(
                            onPressed:
                                (_sending || _starting) ? null : _sendMessage,
                            icon: const Icon(Icons.send_rounded),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

// =============================================================================
// 10 · VOCABULARY WRITING CHALLENGE (5–10 LEARNED WORDS PARAGRAPH)
// =============================================================================

class ParagraphWritingScreen extends ConsumerStatefulWidget {
  const ParagraphWritingScreen({
    super.key,
    this.languageFilter,
    this.learnedOnly = false,
  });

  final String? languageFilter;
  final bool learnedOnly;

  @override
  ConsumerState<ParagraphWritingScreen> createState() =>
      _ParagraphWritingScreenState();
}

class _ParagraphWritingScreenState
    extends ConsumerState<ParagraphWritingScreen> {
  static const Uuid _uuid = Uuid();
  final TextEditingController _paragraphController = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  late String _language;
  int _targetCount = 5;
  bool _initialized = false;
  bool _loadingPrompt = false;
  bool _evaluating = false;
  String? _topicPrompt;
  String? _error;
  List<VocabularyEntry> _targetEntries = [];
  ParagraphWritingEval? _eval;

  @override
  void initState() {
    super.initState();
    _paragraphController.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _paragraphController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _init(List<VocabularyEntry> all) {
    if (_initialized) return;
    _initialized = true;
    _language = _resolveBestLanguage(
      all,
      preferred: widget.languageFilter,
      learnedOnly: widget.learnedOnly,
    );
    _shuffleTargets(all);
  }

  void _shuffleTargets(List<VocabularyEntry> all) {
    _targetEntries = selectExpertWords(
      all,
      languageFilter: _language,
      learnedOnly: widget.learnedOnly,
      preferLearned: true,
      singleWordsOnly: true,
      count: _targetCount,
    );
    _topicPrompt = null;
    _eval = null;
    _error = null;
  }

  Future<void> _generateTopic() async {
    if (_loadingPrompt || _targetEntries.isEmpty) return;
    setState(() {
      _loadingPrompt = true;
      _error = null;
    });
    final res =
        await ref.read(geminiExerciseServiceProvider).generateWritingPrompt(
              language: _language,
              targetWords: _targetEntries.map((e) => e.word).toList(),
            );
    if (!mounted) return;
    setState(() {
      _loadingPrompt = false;
      if (res.isSuccess && res.data != null) {
        _topicPrompt = res.data;
      } else {
        _error = res.errorMessage;
      }
    });
  }

  Future<void> _submitParagraph() async {
    if (_evaluating || _targetEntries.isEmpty) return;
    final text = _paragraphController.text.trim();
    final wordCount =
        text.isEmpty ? 0 : text.split(RegExp(r'\s+')).where((s) => s.isNotEmpty).length;
    if (wordCount < 25) {
      setState(
        () => _error =
            'Write a full paragraph (at least 25 words; currently $wordCount).',
      );
      return;
    }

    setState(() {
      _evaluating = true;
      _error = null;
    });

    final res =
        await ref.read(geminiExerciseServiceProvider).evaluateParagraphWriting(
              language: _language,
              targetWords: _targetEntries.map((e) => e.word).toList(),
              paragraph: text,
              topicPrompt: _topicPrompt,
            );

    if (!mounted) return;
    if (!res.isSuccess || res.data == null) {
      setState(() {
        _evaluating = false;
        _error = res.errorMessage ?? 'Could not evaluate paragraph.';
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
            mode: 'paragraphWriting',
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
      appBar: AppBar(title: const Text('10 · Vocabulary Writing')),
      body: vocabAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
        data: (all) {
          _init(all);

          if (_targetEntries.length < 3) {
            return Padding(
              padding: const EdgeInsets.all(20),
              child: Center(
                child: EmptyStateCard(
                  icon: Icons.article_outlined,
                  title: 'Need at least 3 single words',
                  subtitle: widget.learnedOnly
                      ? 'Master at least 3 words in ${SupportedLanguages.byCode(_language).name} or turn off Learned Only.'
                      : 'Add at least 3 words in ${SupportedLanguages.byCode(_language).name} to start a paragraph writing challenge.',
                  actionLabel: 'Back',
                  onAction: () => Navigator.of(context).pop(),
                ),
              ),
            );
          }

          final targetWords = _targetEntries.map((e) => e.word).toList();
          final detected = GeminiExerciseService.detectTargetWordsInText(
            _paragraphController.text,
            targetWords,
          );
          final writtenWords = _paragraphController.text.trim().isEmpty
              ? 0
              : _paragraphController.text
                  .trim()
                  .split(RegExp(r'\s+'))
                  .length;
          final eval = _eval;
          final langName = SupportedLanguages.byCode(_language).name;

          return SafeArea(
            top: false,
            child: ListView(
              padding: const EdgeInsets.all(18),
              children: [
                // Configuration row (before evaluation)
                if (eval == null) ...[
                  Row(
                    children: [
                      LanguageBadge(code: _language),
                      const SizedBox(width: 8),
                      for (final n in [5, 7, 10]) ...[
                        ChoiceChip(
                          label: Text('$n words'),
                          selected: _targetCount == n,
                          onSelected: (_) => setState(() {
                            _targetCount = n;
                            _shuffleTargets(all);
                          }),
                        ),
                        const SizedBox(width: 6),
                      ],
                      const Spacer(),
                      IconButton(
                        tooltip: 'Shuffle words',
                        icon: const Icon(Icons.shuffle_rounded),
                        onPressed: () => setState(() => _shuffleTargets(all)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                ],

                // Target word bank card
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Incorporate ${_targetEntries.length} Words',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              'Detected ${detected.length}/${_targetEntries.length}',
                              style: TextStyle(
                                color: detected.length == _targetEntries.length
                                    ? scheme.secondary
                                    : scheme.primary,
                                fontWeight: FontWeight.w800,
                                fontSize: 12.5,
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
                                          : Icons.circle_outlined,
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
                        const SizedBox(height: 12),
                        if (_topicPrompt != null)
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: scheme.primary.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              'Topic: $_topicPrompt',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontStyle: FontStyle.italic,
                                height: 1.4,
                              ),
                            ),
                          )
                        else if (eval == null)
                          TextButton.icon(
                            onPressed: _loadingPrompt ? null : _generateTopic,
                            icon: _loadingPrompt
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(
                                    Icons.auto_awesome_outlined,
                                    size: 16,
                                  ),
                            label: const Text('Suggest a topic prompt'),
                          ),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 14),
                TextField(
                  controller: _paragraphController,
                  focusNode: _focusNode,
                  enabled: eval == null && !_evaluating,
                  minLines: 6,
                  maxLines: 12,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    hintText:
                        'Write a coherent $langName paragraph weaving in all ${_targetEntries.length} words above...',
                    alignLabelWithHint: true,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '$writtenWords words written',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      'Tap any word chip for Arabic hint',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),

                if (eval == null) ...[
                  const SizedBox(height: 10),
                  ExpertAccentChips(
                    language: _language,
                    controller: _paragraphController,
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
                    onPressed: _evaluating ? null : _submitParagraph,
                    icon: _evaluating
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.auto_awesome_rounded),
                    label: Text(
                      _evaluating
                          ? 'Gemini is reviewing your paragraph...'
                          : 'Evaluate Paragraph',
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
                                    : 'Keep Polishing · ${eval.overallScore}/100',
                                passed: eval.passed,
                              ),
                              Chip(
                                label: Text('Vocab ${eval.vocabularyScore}%'),
                              ),
                              Chip(
                                label: Text('Grammar ${eval.grammarScore}%'),
                              ),
                              Chip(
                                label: Text('Flow ${eval.coherenceScore}%'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Text(
                            'Target Word Verification (${eval.correctlyUsedCount}/${eval.wordChecks.length})',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 8),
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
                          if (eval.strengths.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Text(
                              'Strengths',
                              style: theme.textTheme.labelLarge?.copyWith(
                                color: scheme.secondary,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 4),
                            for (final s in eval.strengths)
                              Text('• $s', style: theme.textTheme.bodySmall),
                          ],
                          if (eval.improvements.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Text(
                              'Improvements',
                              style: theme.textTheme.labelLarge?.copyWith(
                                color: scheme.tertiary,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 4),
                            for (final imp in eval.improvements)
                              Text('• $imp', style: theme.textTheme.bodySmall),
                          ],
                          if (eval.polishedParagraph.isNotEmpty) ...[
                            const SizedBox(height: 14),
                            Row(
                              children: [
                                Text(
                                  'Polished Native Version',
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    color: scheme.primary,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const Spacer(),
                                PulsingSpeakerButton(
                                  compact: true,
                                  onSpeak: () =>
                                      _speak(eval.polishedParagraph),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: scheme.surfaceContainerLow,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                eval.polishedParagraph,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  height: 1.5,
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
                            _paragraphController.clear();
                            setState(() => _shuffleTargets(all));
                          },
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('New Word Set'),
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
            ),
          );
        },
      ),
    );
  }
}
