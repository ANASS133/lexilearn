import 'dart:convert';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/services.dart' show MethodChannel;

import '../models/app_settings.dart';
import '../models/review_log.dart';
import '../models/vocabulary_entry.dart';
import 'spaced_repetition_service.dart';

/// Pushes vocabulary and daily progress snapshots to native Android home screen
/// widgets (`WordOfHourWidgetProvider` and `DailyGoalWidgetProvider`).
class HomeWidgetService {
  HomeWidgetService._();

  static const MethodChannel _channel = MethodChannel('lexilearn/native');
  static String? _lastFingerprint;

  static Future<void> sync({
    required List<VocabularyEntry> allEntries,
    required List<ReviewLog> reviewLogs,
    required AppSettings settings,
    required int todayReviews,
    required SpacedRepetitionService scheduler,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;

    final active = allEntries.where((e) => !e.deleted).toList();
    final logsByWord = <String, List<ReviewLog>>{};
    for (final log in reviewLogs) {
      logsByWord.putIfAbsent(log.vocabularyId, () => []).add(log);
    }

    final dueCount = active.where((e) => !e.isNew && e.isDue()).length;
    final overdueCount = active.where((e) => e.isOverdue()).length;
    final newCount = active.where((e) => e.isNew).length;
    final weakCount = active
        .where((e) => scheduler.isWeakWord(e, logsByWord[e.id] ?? const []))
        .length;
    final dailyGoal = settings.dailyGoal <= 0 ? 20 : settings.dailyGoal;

    // Prioritize words for the "Word of the Hour" widget:
    // overdue -> due -> weak -> new -> most recently added.
    final prioritized = [...active]..sort((a, b) {
        final pa = _priorityScore(a, scheduler, logsByWord[a.id] ?? const []);
        final pb = _priorityScore(b, scheduler, logsByWord[b.id] ?? const []);
        if (pa != pb) return pa.compareTo(pb);
        return b.createdAt.compareTo(a.createdAt);
      });

    final wordsPayload = prioritized.take(30).map((e) {
      final masteryLabel = e.isOverdue()
          ? 'Overdue'
          : (!e.isNew && e.isDue())
              ? 'Due'
              : e.masteryState.label;
      return {
        'id': e.id,
        'word': e.word,
        'language': e.language,
        'translation': e.translation,
        'example': e.example,
        'mastery': masteryLabel,
      };
    }).toList();

    final wordsJson = jsonEncode(wordsPayload);
    final fingerprint =
        '$todayReviews|$dailyGoal|$dueCount|$overdueCount|$weakCount|$newCount|${active.length}|$wordsJson';
    if (fingerprint == _lastFingerprint) return;
    _lastFingerprint = fingerprint;

    try {
      await _channel.invokeMethod<bool>('updateHomeWidgets', {
        'wordsJson': wordsJson,
        'todayReviews': todayReviews,
        'dailyGoal': dailyGoal,
        'dueCount': dueCount,
        'overdueCount': overdueCount,
        'weakCount': weakCount,
        'newCount': newCount,
        'totalCount': active.length,
      });
    } catch (_) {
      // Never block UI if native widget bridge is unavailable (e.g. in tests).
    }
  }

  static int _priorityScore(
    VocabularyEntry entry,
    SpacedRepetitionService scheduler,
    List<ReviewLog> logs,
  ) {
    if (entry.isOverdue()) return 0;
    if (!entry.isNew && entry.isDue()) return 1;
    if (scheduler.isWeakWord(entry, logs)) return 2;
    if (entry.isNew) return 3;
    return 4;
  }
}
