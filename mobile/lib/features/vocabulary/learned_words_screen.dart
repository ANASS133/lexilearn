import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/constants/languages.dart';
import '../../core/models/vocabulary_entry.dart';
import '../../core/providers/app_providers.dart';
import '../../shared/widgets/empty_state.dart';
import '../../shared/widgets/language_badge.dart';
import '../../shared/widgets/mastery_signal_meter.dart';
import '../expert/expert_studio_screen.dart';
import '../expert/speaking_challenge_screen.dart';
import '../flashcards/flashcard_session_screen.dart';
import 'word_detail_screen.dart';

/// Sorts learned words so the most recently reviewed come first.
List<VocabularyEntry> sortLearnedWords(Iterable<VocabularyEntry> entries) {
  final list = entries.where((e) => e.isLearned).toList();
  list.sort((a, b) {
    final aTime = a.lastReviewedAt ?? a.updatedAt;
    final bTime = b.lastReviewedAt ?? b.updatedAt;
    final byTime = bTime.compareTo(aTime);
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  });
  return list;
}

enum _LearnedFilter {
  all('All learned'),
  mastered('Mastered'),
  reviewing('Reviewing');

  const _LearnedFilter(this.label);
  final String label;
}

/// Lists every word the learner has moved past initial acquisition:
/// words in the `reviewing` stage and fully `mature` (mastered) words.
class LearnedWordsScreen extends ConsumerStatefulWidget {
  const LearnedWordsScreen({super.key, this.initialLanguage});

  final String? initialLanguage;

  @override
  ConsumerState<LearnedWordsScreen> createState() => _LearnedWordsScreenState();
}

class _LearnedWordsScreenState extends ConsumerState<LearnedWordsScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String? _languageFilter;
  _LearnedFilter _stageFilter = _LearnedFilter.all;

  @override
  void initState() {
    super.initState();
    _languageFilter = widget.initialLanguage;
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<bool> _speak(VocabularyEntry entry) async {
    final res =
        await ref.read(ttsServiceProvider).speak(entry.word, entry.language);
    if (!res.success && mounted && res.message != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res.message!)),
      );
    }
    return res.usedSlow;
  }

  @override
  Widget build(BuildContext context) {
    final vocabAsync = ref.watch(vocabularyProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Learned Words')),
      body: vocabAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('Failed to load vocabulary: $err'),
          ),
        ),
        data: (allEntries) {
          final inLanguage = allEntries
              .where((e) =>
                  _languageFilter == null || e.language == _languageFilter)
              .toList();
          final learned = sortLearnedWords(inLanguage);
          final masteredCount = learned.where((e) => e.isMature).length;
          final reviewingCount = learned.length - masteredCount;
          final activeTotal = inLanguage.where((e) => !e.deleted).length;

          final query = _searchQuery.trim().toLowerCase();
          final items = learned.where((e) {
            if (_stageFilter == _LearnedFilter.mastered && !e.isMature) {
              return false;
            }
            if (_stageFilter == _LearnedFilter.reviewing && !e.isReviewing) {
              return false;
            }
            if (query.isEmpty) return true;
            return e.word.toLowerCase().contains(query) ||
                e.translation.toLowerCase().contains(query) ||
                e.example.toLowerCase().contains(query) ||
                e.notes.toLowerCase().contains(query);
          }).toList();

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              _LearnedSummaryCard(
                learnedCount: learned.length,
                masteredCount: masteredCount,
                reviewingCount: reviewingCount,
                totalCount: activeTotal,
                onVerifyLearned: learned.isNotEmpty
                    ? () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => FlashcardSessionScreen(
                              languageFilter: _languageFilter,
                              learnedOnly: true,
                            ),
                          ),
                        )
                    : null,
                onSpeakLearned: learned.length >= 2
                    ? () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => SpeakingChallengeScreen(
                              languageFilter: _languageFilter,
                              learnedOnly: true,
                            ),
                          ),
                        )
                    : null,
                onAiChatLearned: learned.length >= 3
                    ? () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => AiConversationScreen(
                              languageFilter: _languageFilter,
                              learnedOnly: true,
                            ),
                          ),
                        )
                    : null,
                onWriteParagraphLearned: learned.length >= 3
                    ? () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => ParagraphWritingScreen(
                              languageFilter: _languageFilter,
                              learnedOnly: true,
                            ),
                          ),
                        )
                    : null,
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _searchController,
                decoration: InputDecoration(
                  hintText: 'Search learned words...',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: _searchQuery.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear_rounded),
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _searchQuery = '');
                          },
                        )
                      : null,
                ),
                onChanged: (value) => setState(() => _searchQuery = value),
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final f in _LearnedFilter.values) ...[
                      ChoiceChip(
                        label: Text(f.label),
                        selected: _stageFilter == f,
                        onSelected: (_) => setState(() => _stageFilter = f),
                      ),
                      const SizedBox(width: 8),
                    ],
                    const SizedBox(width: 8),
                    FilterChip(
                      label: const Text('All languages'),
                      selected: _languageFilter == null,
                      onSelected: (_) =>
                          setState(() => _languageFilter = null),
                    ),
                    const SizedBox(width: 8),
                    for (final lang in SupportedLanguages.learning) ...[
                      FilterChip(
                        label: Text(lang.name),
                        selected: _languageFilter == lang.code,
                        onSelected: (_) => setState(() {
                          _languageFilter =
                              _languageFilter == lang.code ? null : lang.code;
                        }),
                      ),
                      const SizedBox(width: 8),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              if (learned.isEmpty)
                const EmptyStateCard(
                  icon: Icons.emoji_events_outlined,
                  title: 'No learned words yet',
                  subtitle:
                      'Words appear here once you recall them correctly across several spaced reviews. Keep practicing!',
                )
              else if (items.isEmpty)
                EmptyStateCard(
                  icon: Icons.filter_list_off_rounded,
                  title: 'No matching learned words',
                  subtitle: 'Try a different search or filter.',
                  actionLabel: 'Clear Filters',
                  onAction: () {
                    _searchController.clear();
                    setState(() {
                      _searchQuery = '';
                      _stageFilter = _LearnedFilter.all;
                      _languageFilter = null;
                    });
                  },
                )
              else
                for (final entry in items) ...[
                  LearnedWordTile(
                    entry: entry,
                    onSpeak: () => _speak(entry),
                  ),
                  const SizedBox(height: 8),
                ],
              if (items.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'Showing ${items.length} of ${learned.length} learned',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _LearnedSummaryCard extends StatelessWidget {
  const _LearnedSummaryCard({
    required this.learnedCount,
    required this.masteredCount,
    required this.reviewingCount,
    required this.totalCount,
    this.onVerifyLearned,
    this.onSpeakLearned,
    this.onAiChatLearned,
    this.onWriteParagraphLearned,
  });

  final int learnedCount;
  final int masteredCount;
  final int reviewingCount;
  final int totalCount;
  final VoidCallback? onVerifyLearned;
  final VoidCallback? onSpeakLearned;
  final VoidCallback? onAiChatLearned;
  final VoidCallback? onWriteParagraphLearned;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final progress = totalCount == 0 ? 0.0 : learnedCount / totalCount;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.emoji_events_rounded, color: scheme.secondary),
                const SizedBox(width: 8),
                Text(
                  '$learnedCount learned',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const Spacer(),
                Text(
                  'of $totalCount words',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 8,
                color: scheme.secondary,
                backgroundColor: scheme.secondary.withValues(alpha: 0.15),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                _CountLabel(
                  color: scheme.secondary,
                  label: '$masteredCount mastered',
                ),
                _CountLabel(
                  color: scheme.primary,
                  label: '$reviewingCount reviewing',
                ),
              ],
            ),
            if (onVerifyLearned != null) ...[
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonalIcon(
                  onPressed: onVerifyLearned,
                  icon: const Icon(Icons.verified_outlined, size: 18),
                  label: const Text('Verify Learned Words (01–04)'),
                ),
              ),
            ],
            if (onSpeakLearned != null ||
                onAiChatLearned != null ||
                onWriteParagraphLearned != null) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (onSpeakLearned != null)
                    OutlinedButton.icon(
                      onPressed: onSpeakLearned,
                      icon: const Icon(Icons.mic_none_rounded, size: 16),
                      label: const Text('Speak (06)'),
                    ),
                  if (onAiChatLearned != null)
                    OutlinedButton.icon(
                      onPressed: onAiChatLearned,
                      icon: const Icon(Icons.forum_outlined, size: 16),
                      label: const Text('AI Chat (08)'),
                    ),
                  if (onWriteParagraphLearned != null)
                    OutlinedButton.icon(
                      onPressed: onWriteParagraphLearned,
                      icon: const Icon(Icons.article_outlined, size: 16),
                      label: const Text('Write (10)'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CountLabel extends StatelessWidget {
  const _CountLabel({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
        ),
      ],
    );
  }
}

/// Compact card for a learned word, reused by the dashboard section.
class LearnedWordTile extends StatelessWidget {
  const LearnedWordTile({super.key, required this.entry, this.onSpeak});

  final VocabularyEntry entry;
  final Future<bool> Function()? onSpeak;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isSentence = LexiTheme.isSentenceEntry(entry.word);

    return Card(
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        leading: LanguageBadge(code: entry.language, compact: true),
        title: Text(
          entry.word,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: isSentence ? 14.5 : 16,
          ),
        ),
        subtitle: entry.translation.isNotEmpty
            ? Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(
                  entry.translation,
                  textDirection: TextDirection.rtl,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: scheme.secondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              )
            : const Text('No translation'),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            MasterySignalMeter(state: entry.masteryState, showLabel: false),
            if (onSpeak != null)
              PulsingSpeakerButton(compact: true, onSpeak: onSpeak!),
          ],
        ),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => WordDetailScreen(entryId: entry.id),
          ),
        ),
      ),
    );
  }
}
