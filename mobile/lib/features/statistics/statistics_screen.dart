import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../app/theme.dart';
import '../../core/constants/languages.dart';
import '../../core/models/app_settings.dart';
import '../../core/models/review_log.dart';
import '../../core/providers/app_providers.dart';

class StatisticsScreen extends ConsumerWidget {
  const StatisticsScreen({super.key});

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

  List<({String label, int count})> _last7DaysActivity(List<ReviewLog> logs) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final counts = <DateTime, int>{};

    for (final log in logs) {
      final local = log.reviewedAt.toLocal();
      final day = DateTime(local.year, local.month, local.day);
      counts[day] = (counts[day] ?? 0) + 1;
    }

    final fmt = DateFormat.E();
    return List.generate(7, (idx) {
      final day = today.subtract(Duration(days: 6 - idx));
      return (label: fmt.format(day), count: counts[day] ?? 0);
    });
  }

  List<({DateTime date, int count})> _last30DaysHeatmap(List<ReviewLog> logs) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final counts = <DateTime, int>{};

    for (final log in logs) {
      final local = log.reviewedAt.toLocal();
      final day = DateTime(local.year, local.month, local.day);
      counts[day] = (counts[day] ?? 0) + 1;
    }

    return List.generate(30, (idx) {
      final day = today.subtract(Duration(days: 29 - idx));
      return (date: day, count: counts[day] ?? 0);
    });
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vocab = ref.watch(vocabularyProvider).value ?? [];
    final reviewLogs = ref.watch(reviewLogsProvider).value ?? [];
    final quizResults = ref.watch(quizResultsProvider).value ?? [];
    final todayReviews = ref.watch(todayReviewCountProvider).value ?? 0;
    final settings = ref.watch(settingsProvider).value ?? const AppSettings();
    final scheduler = ref.watch(spacedRepetitionProvider);

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    final logsByWord = <String, List<ReviewLog>>{};
    for (final l in reviewLogs) {
      logsByWord.putIfAbsent(l.vocabularyId, () => []).add(l);
    }

    final totalWords = vocab.length;
    final newWords = vocab.where((e) => e.isNew).length;
    final learningWords = vocab.where((e) => e.isLearning).length;
    final reviewingWords = vocab.where((e) => e.isReviewing).length;
    final matureWords = vocab.where((e) => e.isMature).length;
    final difficultWords = vocab
        .where((e) => scheduler.isWeakWord(e, logsByWord[e.id] ?? const []))
        .length;
    final dueWords = vocab.where((e) => e.isDue()).length;

    final completedReviews = reviewLogs.length;
    final successfulRecalls =
        reviewLogs.where((l) => l.isSuccessfulRecall).length;
    final recallAccuracy = completedReviews == 0
        ? null
        : ((successfulRecalls / completedReviews) * 100).round();

    final reviewedWords = vocab.where((e) => e.reviewCount > 0).toList();
    final estimatedRetention = reviewedWords.isEmpty
        ? null
        : ((reviewedWords.fold<double>(
                      0.0,
                      (sum, e) => sum + e.estimatedRetrievability(),
                    ) /
                    reviewedWords.length) *
                100)
            .round();

    final streakDays = _computeStreak(reviewLogs);

    final quizAttempts = quizResults.length;
    final totalQuizQ =
        quizResults.fold<int>(0, (sum, r) => sum + r.totalQuestions);
    final totalQuizCorrect =
        quizResults.fold<int>(0, (sum, r) => sum + r.correctAnswers);
    final quizAccuracy =
        totalQuizQ == 0 ? 0 : ((totalQuizCorrect / totalQuizQ) * 100).round();

    final activity = _last7DaysActivity(reviewLogs);
    final maxActivity = max(
      1,
      activity.fold<int>(0, (m, d) => max(m, d.count)),
    );
    final heatmap30 = _last30DaysHeatmap(reviewLogs);
    final maxHeat = max(
      1,
      heatmap30.fold<int>(0, (m, d) => max(m, d.count)),
    );

    final dailyGoal = settings.dailyGoal <= 0 ? 20 : settings.dailyGoal;

    return Scaffold(
      appBar: AppBar(title: const Text('Mastery & Brain Map')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 1.4,
            children: [
              _MetricCard(
                label: 'Total Vocabulary',
                value: '$totalWords',
                icon: Icons.library_books_rounded,
                color: scheme.primary,
              ),
              _MetricCard(
                label: 'Due for Review',
                value: '$dueWords',
                icon: Icons.schedule_rounded,
                color: scheme.tertiary,
              ),
              _MetricCard(
                label: 'Recall Accuracy',
                value: recallAccuracy == null ? '—' : '$recallAccuracy%',
                icon: Icons.psychology_alt_rounded,
                color: scheme.secondary,
              ),
              _MetricCard(
                label: 'Est. Retention',
                value:
                    estimatedRetention == null ? '—' : '$estimatedRetention%',
                icon: Icons.insights_rounded,
                color: const Color(0xFF38BDF8),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Visual Memory Pipeline Funnel (New -> Learning -> Reviewing -> Mature)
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
                        'Memory Pipeline Funnel',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (difficultWords > 0)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFB923C)
                                .withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '$difficultWords weak',
                            style: const TextStyle(
                              color: Color(0xFFFB923C),
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Words flow from initial discovery into permanent long-term retention (21d+ interval, 4+ repetitions).',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 14),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: SizedBox(
                      height: 14,
                      child: Row(
                        children: [
                          if (totalWords == 0)
                            Expanded(
                              child: Container(
                                color: scheme.surfaceContainerHighest,
                              ),
                            )
                          else ...[
                            if (newWords > 0)
                              Expanded(
                                flex: newWords,
                                child: Container(color: scheme.outline),
                              ),
                            if (learningWords > 0)
                              Expanded(
                                flex: learningWords,
                                child: Container(color: scheme.tertiary),
                              ),
                            if (reviewingWords > 0)
                              Expanded(
                                flex: reviewingWords,
                                child: Container(color: scheme.primary),
                              ),
                            if (matureWords > 0)
                              Expanded(
                                flex: matureWords,
                                child: Container(color: scheme.secondary),
                              ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: _PipelineStageBox(
                          stage: '1 · New',
                          count: newWords,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _PipelineStageBox(
                          stage: '2 · Learning',
                          count: learningWords,
                          color: scheme.tertiary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _PipelineStageBox(
                          stage: '3 · Reviewing',
                          count: reviewingWords,
                          color: scheme.primary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _PipelineStageBox(
                          stage: '4 · Mature',
                          count: matureWords,
                          color: scheme.secondary,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 16),
          // GitHub-Style 30-Day Consistency Heatmap
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          '30-Day Consistency Heatmap',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Row(
                        children: [
                          const Icon(
                            Icons.local_fire_department_rounded,
                            size: 16,
                            color: Color(0xFFFB923C),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '$streakDays-day streak',
                            style: const TextStyle(
                              color: Color(0xFFFB923C),
                              fontWeight: FontWeight.w800,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '$todayReviews / $dailyGoal reviews today · $completedReviews lifetime reviews',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 14),
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 10,
                          mainAxisSpacing: 6,
                          crossAxisSpacing: 6,
                          childAspectRatio: 1.0,
                        ),
                    itemCount: heatmap30.length,
                    itemBuilder: (context, idx) {
                      final cell = heatmap30[idx];
                      final intensity = cell.count == 0
                          ? 0.0
                          : (0.28 + 0.72 * (cell.count / maxHeat))
                              .clamp(0.28, 1.0);
                      final bgColor = cell.count == 0
                          ? scheme.surfaceContainerHighest.withValues(
                              alpha: 0.45,
                            )
                          : scheme.secondary.withValues(alpha: intensity);
                      return Tooltip(
                        message:
                            '${DateFormat.MMMd().format(cell.date)}: ${cell.count} reviews',
                        child: Container(
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: bgColor,
                            borderRadius: BorderRadius.circular(7),
                            border: Border.all(
                              color: cell.count > 0
                                  ? scheme.secondary.withValues(alpha: 0.5)
                                  : scheme.outline.withValues(alpha: 0.2),
                            ),
                          ),
                          child: Text(
                            '${cell.date.day}',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: cell.count > 0
                                  ? FontWeight.w800
                                  : FontWeight.w500,
                              color: cell.count > 0
                                  ? (isDark ? Colors.white : Colors.black87)
                                  : scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '7-Day Retrieval Activity',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    height: 120,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        for (final day in activity)
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                Text(
                                  '${day.count}',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Container(
                                  height: max(
                                    6.0,
                                    (day.count / maxActivity) * 70.0,
                                  ),
                                  width: 20,
                                  decoration: BoxDecoration(
                                    color: day.count > 0
                                        ? scheme.primary
                                        : scheme.surfaceContainerHighest,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  day.label,
                                  style: theme.textTheme.labelSmall,
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Words by Language',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 12),
                  for (final lang in SupportedLanguages.learning) ...[
                    Builder(
                      builder: (context) {
                        final count = vocab
                            .where((e) => e.language == lang.code)
                            .length;
                        final ratio =
                            totalWords == 0 ? 0.0 : count / totalWords;
                        final accent = LexiTheme.languageAccent(
                          lang.code,
                          isDark: isDark,
                        );
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    lang.name,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    '$count',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w800,
                                      color: accent,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: LinearProgressIndicator(
                                  value: ratio,
                                  minHeight: 6,
                                  color: accent,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Retrieval & Session Performance',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Demonstrated recall (Good / Easy)',
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                      Text(
                        '$successfulRecalls / $completedReviews',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Completed practice sessions',
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                      Text(
                        '$quizAttempts',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Session exercise accuracy',
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                      Text(
                        quizAttempts == 0 ? '—' : '$quizAccuracy%',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: scheme.secondary,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PipelineStageBox extends StatelessWidget {
  const _PipelineStageBox({
    required this.stage,
    required this.count,
    required this.color,
  });

  final String stage;
  final int count;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Column(
        children: [
          Text(
            '$count',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              stage,
              maxLines: 1,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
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
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Icon(icon, color: color, size: 22),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
