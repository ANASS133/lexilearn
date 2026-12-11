import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/constants/languages.dart';
import '../../core/models/review_log.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/spaced_repetition_service.dart';
import '../expert/expert_drills_screen.dart';
import '../expert/expert_studio_screen.dart';
import '../expert/speaking_challenge_screen.dart';
import '../flashcards/flashcard_session_screen.dart';

class PracticeScreen extends ConsumerStatefulWidget {
  const PracticeScreen({super.key});

  @override
  ConsumerState<PracticeScreen> createState() => _PracticeScreenState();
}

class _PracticeScreenState extends ConsumerState<PracticeScreen> {
  String? _selectedLanguage;
  bool _learnedOnly = false;

  @override
  Widget build(BuildContext context) {
    final vocab = ref.watch(vocabularyProvider).value ?? [];
    final reviewLogs =
        ref.watch(reviewLogsProvider).value ?? const <ReviewLog>[];
    final scheduler = ref.watch(spacedRepetitionProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final filtered = vocab.where((e) {
      if (e.deleted) return false;
      if (_selectedLanguage != null && e.language != _selectedLanguage) {
        return false;
      }
      if (_learnedOnly && !e.isLearned) return false;
      return true;
    }).toList();

    final logsByWord = <String, List<ReviewLog>>{};
    for (final l in reviewLogs) {
      logsByWord.putIfAbsent(l.vocabularyId, () => []).add(l);
    }

    final weakWords = filtered
        .where((e) => scheduler.isWeakWord(e, logsByWord[e.id] ?? const []))
        .toList();
    final dictationCount = filtered.length;
    final translatedCount =
        filtered.where((e) => e.translation.trim().isNotEmpty).length;
    final definitionCount =
        filtered.where((e) => !LexiTheme.isSentenceEntry(e.word)).length;
    final contextualCount = filtered
        .where(
          (e) =>
              !LexiTheme.isSentenceEntry(e.word) ||
              SpacedRepetitionService.buildMaskedExample(e.example, e.word) !=
                  null,
        )
        .length;

    return Scaffold(
      appBar: AppBar(title: const Text('Verified Practice')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Focus language & scope',
            style: theme.textTheme.labelLarge?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: const Text('All Languages'),
                selected: _selectedLanguage == null,
                onSelected: (_) => setState(() => _selectedLanguage = null),
              ),
              for (final lang in SupportedLanguages.learning)
                ChoiceChip(
                  label: Text(lang.name),
                  selected: _selectedLanguage == lang.code,
                  onSelected: (_) =>
                      setState(() => _selectedLanguage = lang.code),
                ),
              FilterChip(
                avatar: Icon(
                  Icons.emoji_events_rounded,
                  size: 16,
                  color: _learnedOnly
                      ? scheme.onPrimaryContainer
                      : scheme.secondary,
                ),
                label: const Text('Learned Only'),
                selected: _learnedOnly,
                onSelected: (v) => setState(() => _learnedOnly = v),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Text(
            'HARD CORE EXERCISES (01–04)',
            style: theme.textTheme.labelMedium?.copyWith(
              color: scheme.primary,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.9,
            ),
          ),
          const SizedBox(height: 10),
          _PracticeModeCard(
            code: '01',
            difficulty: 'HARD',
            icon: Icons.headphones_rounded,
            accentColor: scheme.primary,
            title: 'Blind Audio Dictation',
            subtitle:
                'Listen to a word without seeing it or its translation, then type it accurately. Trains listening and spelling.',
            badgeText: '$dictationCount words',
            actionLabel: dictationCount > 0
                ? 'Start Blind Dictation'
                : 'Add Words First',
            onPressed: dictationCount > 0
                ? () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => FlashcardSessionScreen(
                          languageFilter: _selectedLanguage,
                          learnedOnly: _learnedOnly,
                          stageOverride: LearningStage.blindDictation,
                        ),
                      ),
                    )
                : null,
          ),
          const SizedBox(height: 14),
          _PracticeModeCard(
            code: '02',
            difficulty: 'HARD',
            icon: Icons.keyboard_alt_rounded,
            accentColor: scheme.tertiary,
            title: 'Reverse Translation',
            subtitle:
                'See the Arabic meaning and type its foreign-language equivalent without suggestions. Tests independent retrieval.',
            badgeText: '$translatedCount words',
            actionLabel: translatedCount > 0
                ? 'Start Reverse Translation'
                : 'Need Translated Words',
            onPressed: translatedCount > 0
                ? () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => FlashcardSessionScreen(
                          languageFilter: _selectedLanguage,
                          learnedOnly: _learnedOnly,
                          stageOverride: LearningStage.reverseTranslation,
                        ),
                      ),
                    )
                : null,
          ),
          const SizedBox(height: 14),
          _PracticeModeCard(
            code: '03',
            difficulty: 'HARD',
            icon: Icons.menu_book_rounded,
            accentColor: scheme.secondary,
            title: 'Definition Challenge',
            subtitle:
                'Read a definition in the target language and type the matching word — no choices, no Arabic translation.',
            badgeText: '$definitionCount words',
            actionLabel: definitionCount > 0
                ? 'Start Definition Challenge'
                : 'Need Single Words',
            onPressed: definitionCount > 0
                ? () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => FlashcardSessionScreen(
                          languageFilter: _selectedLanguage,
                          learnedOnly: _learnedOnly,
                          stageOverride: LearningStage.definitionChallenge,
                        ),
                      ),
                    )
                : null,
          ),
          const SizedBox(height: 14),
          _PracticeModeCard(
            code: '04',
            difficulty: 'HARD',
            icon: Icons.short_text_rounded,
            accentColor: const Color(0xFF38BDF8),
            title: 'Unseen Sentence Completion',
            subtitle:
                'Complete a fresh sentence without choices or translation hints. Tests genuine contextual understanding.',
            badgeText: '$contextualCount eligible',
            actionLabel: contextualCount > 0
                ? 'Start Sentence Completion'
                : 'Add Words First',
            onPressed: contextualCount > 0
                ? () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => FlashcardSessionScreen(
                          languageFilter: _selectedLanguage,
                          learnedOnly: _learnedOnly,
                          stageOverride: LearningStage.unseenSentenceCompletion,
                        ),
                      ),
                    )
                : null,
          ),
          const SizedBox(height: 14),
          _PracticeModeCard(
            code: 'SRS',
            difficulty: 'TARGETED',
            icon: Icons.fitness_center_rounded,
            accentColor: const Color(0xFFFB923C),
            title: 'Weak Words Studio',
            subtitle:
                'Drills words with repeated lapses or low ease factors using strict verified typing — wrong answers cannot earn positive ratings.',
            badgeText: '${weakWords.length} weak',
            actionLabel: weakWords.isNotEmpty
                ? 'Train Weak Words'
                : 'No Weak Words Detected',
            onPressed: weakWords.isNotEmpty
                ? () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => FlashcardSessionScreen(
                          languageFilter: _selectedLanguage,
                          difficultOnly: true,
                        ),
                      ),
                    )
                : null,
          ),
          const SizedBox(height: 24),
          Row(
            children: [
              Icon(
                Icons.auto_awesome_rounded,
                size: 16,
                color: scheme.secondary,
              ),
              const SizedBox(width: 6),
              Text(
                'EXPERT AI STUDIO · GEMINI (05–10)',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: scheme.secondary,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.9,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _PracticeModeCard(
            code: '05',
            difficulty: 'EXPERT',
            icon: Icons.edit_note_rounded,
            accentColor: const Color(0xFFA78BFA),
            title: 'Original Sentence Production',
            subtitle:
                'Write your own original sentence using a required vocabulary word. Gemini evaluates grammar, naturalness, and accurate meaning.',
            badgeText: '$definitionCount words',
            actionLabel: definitionCount > 0
                ? 'Start Sentence Production'
                : 'Add Words First',
            onPressed: definitionCount > 0
                ? () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => OriginalSentenceScreen(
                          languageFilter: _selectedLanguage,
                          learnedOnly: _learnedOnly,
                        ),
                      ),
                    )
                : null,
          ),
          const SizedBox(height: 14),
          _PracticeModeCard(
            code: '06',
            difficulty: 'EXPERT',
            icon: Icons.mic_rounded,
            accentColor: const Color(0xFFEC4899),
            title: 'Speaking Challenge',
            subtitle:
                'Answer an open-ended question verbally using speech recognition while naturally incorporating required learned words.',
            badgeText: '$definitionCount eligible',
            actionLabel: definitionCount >= 2
                ? 'Start Speaking Challenge'
                : 'Need 2+ Words',
            onPressed: definitionCount >= 2
                ? () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => SpeakingChallengeScreen(
                          languageFilter: _selectedLanguage,
                          learnedOnly: _learnedOnly,
                        ),
                      ),
                    )
                : null,
          ),
          const SizedBox(height: 14),
          _PracticeModeCard(
            code: '07',
            difficulty: 'EXPERT',
            icon: Icons.build_circle_outlined,
            accentColor: const Color(0xFFF43F5E),
            title: 'Error Correction',
            subtitle:
                'Identify and fix realistic vocabulary, preposition, gender, or grammar mistakes inside flawed sentences.',
            badgeText: '$definitionCount words',
            actionLabel: definitionCount > 0
                ? 'Start Error Correction'
                : 'Add Words First',
            onPressed: definitionCount > 0
                ? () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => ErrorCorrectionScreen(
                          languageFilter: _selectedLanguage,
                          learnedOnly: _learnedOnly,
                        ),
                      ),
                    )
                : null,
          ),
          const SizedBox(height: 14),
          _PracticeModeCard(
            code: '08',
            difficulty: 'EXPERT',
            icon: Icons.forum_rounded,
            accentColor: const Color(0xFF10B981),
            title: 'AI Conversation Challenge',
            subtitle:
                'Hold a natural conversation with Gemini while organically weaving in five target words from your vocabulary.',
            badgeText: '$definitionCount eligible',
            actionLabel: definitionCount >= 3
                ? 'Start AI Conversation'
                : 'Need 3+ Words',
            onPressed: definitionCount >= 3
                ? () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => AiConversationScreen(
                          languageFilter: _selectedLanguage,
                          learnedOnly: _learnedOnly,
                        ),
                      ),
                    )
                : null,
          ),
          const SizedBox(height: 14),
          _PracticeModeCard(
            code: '09',
            difficulty: 'EXPERT',
            icon: Icons.compare_arrows_rounded,
            accentColor: const Color(0xFFEAB308),
            title: 'Synonym Precision (B2–C1)',
            subtitle:
                'Distinguish closely related words in contrasting contexts, explain their nuance differences, and use them precisely.',
            badgeText: '$definitionCount words',
            actionLabel: definitionCount > 0
                ? 'Start Synonym Precision'
                : 'Add Words First',
            onPressed: definitionCount > 0
                ? () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => SynonymPrecisionScreen(
                          languageFilter: _selectedLanguage,
                          learnedOnly: _learnedOnly,
                        ),
                      ),
                    )
                : null,
          ),
          const SizedBox(height: 14),
          _PracticeModeCard(
            code: '10',
            difficulty: 'EXPERT',
            icon: Icons.article_rounded,
            accentColor: const Color(0xFF06B6D4),
            title: 'Vocabulary Writing Challenge',
            subtitle:
                'Write a cohesive paragraph incorporating 5 to 10 randomly selected words and receive a detailed Gemini critique.',
            badgeText: '$definitionCount eligible',
            actionLabel: definitionCount >= 3
                ? 'Start Writing Challenge'
                : 'Need 3+ Words',
            onPressed: definitionCount >= 3
                ? () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => ParagraphWritingScreen(
                          languageFilter: _selectedLanguage,
                          learnedOnly: _learnedOnly,
                        ),
                      ),
                    )
                : null,
          ),
        ],
      ),
    );
  }
}

class _PracticeModeCard extends StatelessWidget {
  const _PracticeModeCard({
    required this.code,
    required this.difficulty,
    required this.icon,
    required this.accentColor,
    required this.title,
    required this.subtitle,
    required this.badgeText,
    required this.actionLabel,
    required this.onPressed,
  });

  final String code;
  final String difficulty;
  final IconData icon;
  final Color accentColor;
  final String title;
  final String subtitle;
  final String badgeText;
  final String actionLabel;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: accentColor.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, color: accentColor),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            code,
                            style: TextStyle(
                              color: accentColor,
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.6,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: accentColor.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              difficulty,
                              style: TextStyle(
                                color: accentColor,
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.6,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    badgeText,
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              subtitle,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: onPressed,
                child: Text(actionLabel),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
