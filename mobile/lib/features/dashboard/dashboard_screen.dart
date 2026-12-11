import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/constants/languages.dart';
import '../../core/models/app_settings.dart';
import '../../core/models/review_log.dart';
import '../../core/models/vocabulary_entry.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/supabase_sync_service.dart';
import '../../shared/widgets/empty_state.dart';
import '../../shared/widgets/language_badge.dart';
import '../../shared/widgets/mastery_signal_meter.dart';
import '../../shared/widgets/sync_status_chip.dart';
import '../flashcards/flashcard_session_screen.dart';
import '../settings/settings_screen.dart';
import '../vocabulary/learned_words_screen.dart';
import '../vocabulary/word_detail_screen.dart';
import '../vocabulary/word_form_sheet.dart';

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  int _spotlightIndex = 0;

  String _greeting() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good morning';
    if (hour < 18) return 'Good afternoon';
    return 'Good evening';
  }

  int _computeStreak(List<ReviewLog> logs) {
    if (logs.isEmpty) return 0;
    final activeDays = logs
        .map((l) {
          final local = l.reviewedAt.toLocal();
          return DateTime(local.year, local.month, local.day);
        })
        .toSet();

    final now = DateTime.now();
    var cursor = DateTime(now.year, now.month, now.day);
    if (!activeDays.contains(cursor)) {
      cursor = cursor.subtract(const Duration(days: 1));
      if (!activeDays.contains(cursor)) return 0;
    }

    int streak = 0;
    while (activeDays.contains(cursor)) {
      streak++;
      cursor = cursor.subtract(const Duration(days: 1));
    }
    return streak;
  }

  Future<bool> _pronounce(String text, String lang) async {
    final res = await ref.read(ttsServiceProvider).speak(text, lang);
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
    final selectedLang = ref.watch(selectedLanguageProvider);
    final settings = ref.watch(settingsProvider).value ?? const AppSettings();
    final todayReviews = ref.watch(todayReviewCountProvider).value ?? 0;
    final syncStatus =
        ref.watch(syncStatusProvider).value ?? CloudSyncState.localOnly;
    final lastSyncError = ref.watch(lastSyncErrorProvider);
    final scheduler = ref.watch(spacedRepetitionProvider);

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    final allVocab = vocabAsync.value ?? [];
    final filtered = selectedLang == null
        ? allVocab
        : allVocab.where((e) => e.language == selectedLang).toList();

    final logsByWord = <String, List<ReviewLog>>{};
    for (final l in reviewLogs) {
      logsByWord.putIfAbsent(l.vocabularyId, () => []).add(l);
    }

    final totalCount = filtered.length;
    final newCount = filtered.where((e) => e.isNew).length;
    final dueCount = filtered.where((e) => !e.isNew && e.isDue()).length;
    final overdueCount = filtered.where((e) => e.isOverdue()).length;
    final weakWords = filtered
        .where((e) => scheduler.isWeakWord(e, logsByWord[e.id] ?? const []))
        .toList();
    final weakCount = weakWords.length;
    final matureCount = filtered.where((e) => e.isMature).length;
    final inProgressCount =
        filtered.where((e) => e.isLearning || e.isReviewing).length;

    final smartQueue = scheduler.buildSmartQueue(
      allEntries: allVocab,
      allLogs: reviewLogs,
      languageFilter: selectedLang,
    );
    final estimatedMinutes = max(1, (smartQueue.length * 0.35).ceil());
    final streakDays = _computeStreak(reviewLogs);

    final spotlightPool = smartQueue.isNotEmpty ? smartQueue : filtered;
    final VocabularyEntry? spotlightEntry = spotlightPool.isEmpty
        ? null
        : spotlightPool[_spotlightIndex % spotlightPool.length];

    final recent = [...filtered]
      ..sort((a, b) {
        final byCreated = b.createdAt.compareTo(a.createdAt);
        return byCreated != 0 ? byCreated : a.id.compareTo(b.id);
      });
    final recentTop = recent.take(5).toList();
    final learnedWords = sortLearnedWords(filtered);
    final learnedTop = learnedWords.take(5).toList();

    final dailyGoal = settings.dailyGoal <= 0 ? 20 : settings.dailyGoal;
    final goalProgress = (todayReviews / dailyGoal).clamp(0.0, 1.0);

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                Icons.auto_stories_rounded,
                color: scheme.primary,
                size: 20,
              ),
            ),
            const SizedBox(width: 8),
            const Flexible(
              child: Text(
                'LexiLearn',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        actions: [
          SyncStatusChip(
            status: syncStatus,
            onTap: () async {
              final currentErr = ref.read(lastSyncErrorProvider);
              if (currentErr != null && currentErr.isNotEmpty) {
                final retry = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Supabase Sync Error'),
                    content: SelectableText(currentErr),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(ctx).pop(false),
                        child: const Text('Close'),
                      ),
                      FilledButton.icon(
                        onPressed: () => Navigator.of(ctx).pop(true),
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('Retry Sync'),
                      ),
                    ],
                  ),
                );
                if (retry != true) return;
              }
              final res =
                  await ref.read(syncStatusProvider.notifier).syncNow();
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      res.errorMessage ??
                          'Synced with Supabase (${res.pulledCount} words pulled, ${res.pushedCount} updates pushed).',
                    ),
                  ),
                );
              }
            },
          ),
          IconButton(
            tooltip: isDark ? 'Switch to light theme' : 'Switch to dark theme',
            icon: Icon(
              isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
            ),
            onPressed: () {
              ref
                  .read(settingsProvider.notifier)
                  .setThemeMode(isDark ? ThemeMode.light : ThemeMode.dark);
            },
          ),
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const SettingsScreen()),
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          if (ref.read(syncServiceProvider).isConfigured) {
            await ref.read(syncStatusProvider.notifier).syncNow();
          }
          await ref.read(vocabularyProvider.notifier).refresh();
          ref.invalidate(todayReviewCountProvider);
          ref.invalidate(reviewLogsProvider);
          ref.invalidate(syncStatusProvider);
        },
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: [
            if (lastSyncError != null && lastSyncError.isNotEmpty) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 14),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: scheme.errorContainer.withValues(alpha: 0.85),
                  borderRadius: BorderRadius.circular(16),
                  border:
                      Border.all(color: scheme.error.withValues(alpha: 0.5)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.error_outline_rounded,
                      color: scheme.onErrorContainer,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Supabase Sync Issue',
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: scheme.onErrorContainer,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 3),
                          SelectableText(
                            lastSyncError,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onErrorContainer,
                            ),
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: scheme.onErrorContainer,
                      ),
                      onPressed: () =>
                          ref.read(syncStatusProvider.notifier).syncNow(),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            ],
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _greeting(),
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.5,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        smartQueue.isNotEmpty
                            ? 'Your memory deck is ready.'
                            : 'All scheduled reviews complete.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFB923C).withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: const Color(0xFFFB923C).withValues(alpha: 0.38),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.local_fire_department_rounded,
                        size: 18,
                        color: Color(0xFFFB923C),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        '$streakDays ${streakDays == 1 ? 'day' : 'days'}',
                        style: const TextStyle(
                          color: Color(0xFFFB923C),
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  ChoiceChip(
                    label: const Text('All Languages'),
                    selected: selectedLang == null,
                    onSelected: (_) => ref
                        .read(selectedLanguageProvider.notifier)
                        .select(null),
                  ),
                  const SizedBox(width: 8),
                  for (final lang in SupportedLanguages.learning) ...[
                    ChoiceChip(
                      label: Text(lang.name),
                      selected: selectedLang == lang.code,
                      onSelected: (_) => ref
                          .read(selectedLanguageProvider.notifier)
                          .select(lang.code),
                    ),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Redesigned Home Cockpit Hero Card with Memory Ring & Time Estimate
            Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: isDark
                      ? [
                          const Color(0xFF1D2042),
                          const Color(0xFF131722),
                        ]
                      : [
                          const Color(0xFFEEF2FF),
                          const Color(0xFFFFFFFF),
                        ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: scheme.primary.withValues(alpha: isDark ? 0.35 : 0.25),
                ),
                boxShadow: [
                  if (isDark)
                    BoxShadow(
                      color: scheme.primary.withValues(alpha: 0.08),
                      blurRadius: 24,
                      offset: const Offset(0, 8),
                    ),
                ],
              ),
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'DAILY MEMORY COCKPIT',
                              style: TextStyle(
                                color: scheme.primary,
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.1,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              todayReviews >= dailyGoal
                                  ? 'Daily target achieved!'
                                  : (smartQueue.isNotEmpty
                                        ? '${smartQueue.length} words ready (~$estimatedMinutes min)'
                                        : 'Ready for extra practice'),
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.4,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Verified Recall (01–04) · Dictation, reverse translation, definitions & unseen sentences.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 16),
                      SizedBox(
                        width: 74,
                        height: 74,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            SizedBox(
                              width: 74,
                              height: 74,
                              child: CircularProgressIndicator(
                                value: goalProgress,
                                strokeWidth: 7,
                                backgroundColor:
                                    scheme.outline.withValues(alpha: 0.25),
                                color: todayReviews >= dailyGoal
                                    ? scheme.secondary
                                    : scheme.primary,
                                strokeCap: StrokeCap.round,
                              ),
                            ),
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '$todayReviews/$dailyGoal',
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                Text(
                                  'today',
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      if (overdueCount > 0)
                        _QueuePill(
                          label: '$overdueCount overdue',
                          color: scheme.error,
                        ),
                      _QueuePill(
                        label: '$dueCount due',
                        color: scheme.tertiary,
                      ),
                      _QueuePill(
                        label: '$newCount new',
                        color: scheme.primary,
                      ),
                      if (weakCount > 0)
                        _QueuePill(
                          label: '$weakCount weak',
                          color: const Color(0xFFFB923C),
                        ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: FilledButton.icon(
                          style: weakCount > 0
                              ? FilledButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 14,
                                  ),
                                )
                              : null,
                          onPressed: filtered.isNotEmpty
                              ? () => Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => FlashcardSessionScreen(
                                        languageFilter: selectedLang,
                                      ),
                                    ),
                                  )
                              : () => WordFormSheet.show(
                                    context,
                                    initialLanguage: selectedLang,
                                  ),
                          icon: Icon(
                            filtered.isNotEmpty
                                ? Icons.play_arrow_rounded
                                : Icons.add_rounded,
                          ),
                          label: Text(
                            filtered.isNotEmpty
                                ? (smartQueue.isNotEmpty
                                      ? (weakCount > 0
                                            ? 'Start (${smartQueue.length})'
                                            : 'Start Session (${smartQueue.length} · ~${estimatedMinutes}m)')
                                      : 'Practice Deck')
                                : 'Add First Word',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      if (weakCount > 0) ...[
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 14,
                              ),
                            ),
                            onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => FlashcardSessionScreen(
                                  languageFilter: selectedLang,
                                  difficultOnly: true,
                                ),
                              ),
                            ),
                            icon: const Icon(
                              Icons.fitness_center_rounded,
                              size: 17,
                            ),
                            label: Text(
                              'Weak ($weakCount)',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),

            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _StatTile(
                    label: 'Total Deck',
                    value: '$totalCount',
                    icon: Icons.library_books_rounded,
                    color: scheme.primary,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _StatTile(
                    label: 'In Progress',
                    value: '$inProgressCount',
                    icon: Icons.trending_up_rounded,
                    color: scheme.tertiary,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _StatTile(
                    label: 'Mature',
                    value: '$matureCount',
                    icon: Icons.verified_rounded,
                    color: scheme.secondary,
                  ),
                ),
              ],
            ),

            // "Word of the Moment" Spotlight Card
            if (spotlightEntry != null) ...[
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.auto_awesome_rounded,
                        size: 18,
                        color: scheme.tertiary,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Spotlight Focus',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                  if (spotlightPool.length > 1)
                    TextButton.icon(
                      onPressed: () =>
                          setState(() => _spotlightIndex += 1),
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('Next Word'),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Card(
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          WordDetailScreen(entryId: spotlightEntry.id),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            LanguageBadge(
                              code: spotlightEntry.language,
                              compact: true,
                            ),
                            const SizedBox(width: 8),
                            MasterySignalMeter(
                              state: spotlightEntry.masteryState,
                              isDifficult: scheduler.isWeakWord(
                                spotlightEntry,
                                logsByWord[spotlightEntry.id] ?? const [],
                              ),
                            ),
                            const Spacer(),
                            PulsingSpeakerButton(
                              compact: true,
                              onSpeak: () => _pronounce(
                                spotlightEntry.word,
                                spotlightEntry.language,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        EditorialWordDisplay(
                          text: spotlightEntry.word,
                          language: spotlightEntry.language,
                          centered: false,
                        ),
                        if (spotlightEntry.translation.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          ArabicTranslationText(
                            text: spotlightEntry.translation,
                            large: false,
                            centered: false,
                          ),
                        ],
                        if (spotlightEntry.example.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Text(
                            '“${spotlightEntry.example}”',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ],

            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    'Recent Vocabulary',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Row(
                  children: [
                    TextButton.icon(
                      onPressed: () => WordFormSheet.show(
                        context,
                        initialLanguage: selectedLang,
                      ),
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Add Word'),
                    ),
                    if (recentTop.isNotEmpty)
                      TextButton(
                        onPressed: () => ref
                            .read(navigationIndexProvider.notifier)
                            .setIndex(1),
                        child: const Text('See all'),
                      ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (vocabAsync.isLoading && allVocab.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (recentTop.isEmpty)
              EmptyStateCard(
                icon: Icons.auto_stories_rounded,
                title: 'No words saved yet',
                subtitle:
                    'Add your first English, French, or German word or sentence to begin adaptive spaced-repetition learning.',
                actionLabel: 'Add Word',
                onAction: () => WordFormSheet.show(
                  context,
                  initialLanguage: selectedLang,
                ),
              )
            else
              for (final entry in recentTop) ...[
                Card(
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                    leading: LanguageBadge(code: entry.language, compact: true),
                    title: Text(
                      entry.word,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: LexiTheme.isSentenceEntry(entry.word)
                            ? 14.5
                            : 16,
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
                    trailing: MasterySignalMeter(
                      state: entry.masteryState,
                      isDifficult: scheduler.isWeakWord(
                        entry,
                        logsByWord[entry.id] ?? const [],
                      ),
                    ),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => WordDetailScreen(entryId: entry.id),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],

            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Learned Words',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (learnedWords.isNotEmpty) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.secondary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '${learnedWords.length}',
                      style: TextStyle(
                        color: scheme.secondary,
                        fontWeight: FontWeight.w800,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => LearnedWordsScreen(
                          initialLanguage: selectedLang,
                        ),
                      ),
                    ),
                    child: const Text('See all'),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            if (learnedTop.isEmpty)
              const EmptyStateCard(
                icon: Icons.emoji_events_outlined,
                title: 'No learned words yet',
                subtitle:
                    'Words show up here once you recall them correctly across several spaced reviews.',
              )
            else
              for (final entry in learnedTop) ...[
                LearnedWordTile(
                  entry: entry,
                  onSpeak: () => _pronounce(entry.word, entry.language),
                ),
                const SizedBox(height: 8),
              ],
          ],
        ),
      ),
    );
  }
}

class _QueuePill extends StatelessWidget {
  const _QueuePill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color, size: 20),
            const SizedBox(height: 10),
            Text(
              value,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
