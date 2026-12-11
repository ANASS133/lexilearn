import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/constants/languages.dart';
import '../../core/models/review_log.dart';
import '../../core/models/vocabulary_entry.dart';
import '../../core/providers/app_providers.dart';
import '../../shared/widgets/empty_state.dart';
import '../../shared/widgets/language_badge.dart';
import '../../shared/widgets/mastery_signal_meter.dart';
import 'word_detail_screen.dart';
import 'word_form_sheet.dart';

enum VocabSort {
  recent('Recently added'),
  alphabetical('A – Z'),
  dueDate('Next review');

  const VocabSort(this.label);
  final String label;
}

class VocabularyScreen extends ConsumerStatefulWidget {
  const VocabularyScreen({super.key});

  @override
  ConsumerState<VocabularyScreen> createState() => _VocabularyScreenState();
}

class _VocabularyScreenState extends ConsumerState<VocabularyScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String? _languageFilter;
  bool _dueOnly = false;
  bool _learnedOnly = false;
  bool _sentencesOnly = false;
  VocabSort _sort = VocabSort.recent;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<VocabularyEntry> _applyFilters(List<VocabularyEntry> entries) {
    final query = _searchQuery.trim().toLowerCase();
    final filtered = entries.where((e) {
      if (_languageFilter != null && e.language != _languageFilter) {
        return false;
      }
      if (_dueOnly && !e.isDue()) {
        return false;
      }
      if (_learnedOnly && !e.isLearned) {
        return false;
      }
      if (_sentencesOnly && !LexiTheme.isSentenceEntry(e.word)) {
        return false;
      }
      if (query.isNotEmpty) {
        final inWord = e.word.toLowerCase().contains(query);
        final inTrans = e.translation.toLowerCase().contains(query);
        final inExample = e.example.toLowerCase().contains(query);
        final inNotes = e.notes.toLowerCase().contains(query);
        if (!inWord && !inTrans && !inExample && !inNotes) return false;
      }
      return true;
    }).toList();

    switch (_sort) {
      case VocabSort.recent:
        filtered.sort((a, b) {
          final byCreated = b.createdAt.compareTo(a.createdAt);
          return byCreated != 0 ? byCreated : a.id.compareTo(b.id);
        });
      case VocabSort.alphabetical:
        filtered.sort((a, b) {
          final byWord = a.word.toLowerCase().compareTo(b.word.toLowerCase());
          return byWord != 0 ? byWord : a.id.compareTo(b.id);
        });
      case VocabSort.dueDate:
        filtered.sort((a, b) => a.nextReviewAt.compareTo(b.nextReviewAt));
    }
    return filtered;
  }

  Future<bool> _speak(VocabularyEntry entry) async {
    final res = await ref
        .read(ttsServiceProvider)
        .speak(entry.word, entry.language);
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
    final reviewLogs =
        ref.watch(reviewLogsProvider).value ?? const <ReviewLog>[];
    final scheduler = ref.watch(spacedRepetitionProvider);
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final logsByWord = <String, List<ReviewLog>>{};
    for (final l in reviewLogs) {
      logsByWord.putIfAbsent(l.vocabularyId, () => []).add(l);
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Vocabulary'),
        actions: [
          PopupMenuButton<VocabSort>(
            tooltip: 'Sort order',
            icon: const Icon(Icons.sort_rounded),
            initialValue: _sort,
            onSelected: (value) => setState(() => _sort = value),
            itemBuilder: (ctx) => VocabSort.values
                .map(
                  (s) => CheckedPopupMenuItem(
                    value: s,
                    checked: _sort == s,
                    child: Text(s.label),
                  ),
                )
                .toList(),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => WordFormSheet.show(
          context,
          initialLanguage: _languageFilter,
        ),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add Word'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: 'Search words, sentences, Arabic meanings...',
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
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Row(
              children: [
                FilterChip(
                  label: const Text('All'),
                  selected: _languageFilter == null,
                  onSelected: (_) => setState(() => _languageFilter = null),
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
                FilterChip(
                  avatar: Icon(
                    Icons.schedule_rounded,
                    size: 16,
                    color:
                        _dueOnly ? scheme.onPrimaryContainer : scheme.primary,
                  ),
                  label: const Text('Due'),
                  selected: _dueOnly,
                  onSelected: (val) => setState(() => _dueOnly = val),
                ),
                const SizedBox(width: 8),
                FilterChip(
                  avatar: Icon(
                    Icons.emoji_events_rounded,
                    size: 16,
                    color: _learnedOnly
                        ? scheme.onPrimaryContainer
                        : scheme.secondary,
                  ),
                  label: const Text('Learned'),
                  selected: _learnedOnly,
                  onSelected: (val) => setState(() => _learnedOnly = val),
                ),
                const SizedBox(width: 8),
                FilterChip(
                  avatar: Icon(
                    Icons.format_quote_rounded,
                    size: 16,
                    color: _sentencesOnly
                        ? scheme.onPrimaryContainer
                        : scheme.tertiary,
                  ),
                  label: const Text('Sentences'),
                  selected: _sentencesOnly,
                  onSelected: (val) => setState(() => _sentencesOnly = val),
                ),
              ],
            ),
          ),
          Expanded(
            child: vocabAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text('Failed to load vocabulary: $err'),
                ),
              ),
              data: (allEntries) {
                final items = _applyFilters(allEntries);
                if (allEntries.isEmpty) {
                  return ListView(
                    padding: const EdgeInsets.all(20),
                    children: [
                      EmptyStateCard(
                        icon: Icons.menu_book_rounded,
                        title: 'Your vocabulary is empty',
                        subtitle:
                            'Save English, French, or German words and sentences to start building your personal deck.',
                        actionLabel: 'Add First Word',
                        onAction: () => WordFormSheet.show(context),
                      ),
                    ],
                  );
                }
                if (items.isEmpty) {
                  return ListView(
                    padding: const EdgeInsets.all(20),
                    children: [
                      EmptyStateCard(
                        icon: Icons.filter_list_off_rounded,
                        title: 'No matching entries',
                        subtitle:
                            'Try clearing your search query or adjusting the language, learned, and sentence filters.',
                        actionLabel: 'Clear Filters',
                        onAction: () {
                          _searchController.clear();
                          setState(() {
                            _searchQuery = '';
                            _languageFilter = null;
                            _dueOnly = false;
                            _learnedOnly = false;
                            _sentencesOnly = false;
                          });
                        },
                      ),
                    ],
                  );
                }

                return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final entry = items[index];
                    final isDue = entry.isDue();
                    final isSentence = LexiTheme.isSentenceEntry(entry.word);
                    final accent = LexiTheme.languageAccent(
                      entry.language,
                      isDark: isDark,
                    );
                    final isWeak = scheduler.isWeakWord(
                      entry,
                      logsByWord[entry.id] ?? const [],
                    );

                    return Card(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => WordDetailScreen(entryId: entry.id),
                          ),
                        ),
                        child: Container(
                          decoration: isSentence
                              ? BoxDecoration(
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border(
                                    left: BorderSide(color: accent, width: 4),
                                  ),
                                )
                              : null,
                          padding: const EdgeInsets.all(15),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        LanguageBadge(
                                          code: entry.language,
                                          compact: true,
                                        ),
                                        const SizedBox(width: 8),
                                        MasterySignalMeter(
                                          state: entry.masteryState,
                                          isDifficult: isWeak,
                                        ),
                                        if (isDue) ...[
                                          const SizedBox(width: 6),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 7,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: scheme.tertiary
                                                  .withValues(alpha: 0.16),
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              'DUE',
                                              style: TextStyle(
                                                color: scheme.tertiary,
                                                fontSize: 10,
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                    const SizedBox(height: 10),
                                    Text(
                                      entry.word,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w800,
                                            height: isSentence ? 1.4 : 1.25,
                                          ),
                                    ),
                                    if (entry.translation.isNotEmpty) ...[
                                      const SizedBox(height: 4),
                                      Text(
                                        entry.translation,
                                        textDirection: TextDirection.rtl,
                                        maxLines: isSentence ? 2 : 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: scheme.secondary,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 14,
                                          height: 1.45,
                                        ),
                                      ),
                                    ],
                                    if (entry.example.isNotEmpty &&
                                        !isSentence) ...[
                                      const SizedBox(height: 4),
                                      Text(
                                        '“${entry.example}”',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: scheme.onSurfaceVariant,
                                          fontSize: 12.5,
                                          fontStyle: FontStyle.italic,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              PulsingSpeakerButton(
                                compact: true,
                                onSpeak: () => _speak(entry),
                              ),
                              Icon(
                                Icons.chevron_right_rounded,
                                color: scheme.onSurfaceVariant,
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
