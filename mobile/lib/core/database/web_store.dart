import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../models/app_settings.dart';
import '../models/quiz_result.dart';
import '../models/review_log.dart';
import '../models/sync_queue_item.dart';
import '../models/vocabulary_entry.dart';
import '../utils/text_normalizer.dart';

/// Browser-compatible persistence adapter backed by `SharedPreferences`
/// (`localStorage`) for Flutter Web, where `sqflite` is unavailable.
class WebStore {
  WebStore._();

  static final WebStore instance = WebStore._();
  static const Uuid _uuid = Uuid();

  static const String _kVocab = 'lexilearn_web_vocabulary';
  static const String _kQueue = 'lexilearn_web_sync_queue';
  static const String _kReviews = 'lexilearn_web_review_logs';
  static const String _kQuizzes = 'lexilearn_web_quiz_results';
  static const String _kPrefs = 'lexilearn_web_preferences';

  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  Future<List<Map<String, Object?>>> _readList(String key) async {
    final prefs = await _prefs;
    final raw = prefs.getString(key);
    if (raw == null || raw.isEmpty) return [];
    final decoded = jsonDecode(raw) as List<dynamic>;
    return decoded
        .map((e) => Map<String, Object?>.from(e as Map))
        .toList();
  }

  Future<void> _writeList(String key, List<Map<String, Object?>> rows) async {
    final prefs = await _prefs;
    await prefs.setString(key, jsonEncode(rows));
  }

  Future<List<VocabularyEntry>> getAllVocabulary({
    bool includeDeleted = false,
  }) async {
    final rows = await _readList(_kVocab);
    final entries = rows.map(VocabularyEntry.fromDbMap).where((e) {
      return includeDeleted || !e.deleted;
    }).toList()
      ..sort((a, b) {
        final byCreated = b.createdAt.compareTo(a.createdAt);
        return byCreated != 0 ? byCreated : a.id.compareTo(b.id);
      });
    return entries;
  }

  Future<VocabularyEntry?> getVocabularyById(String id) async {
    final rows = await _readList(_kVocab);
    for (final row in rows) {
      if (row['id'] == id) return VocabularyEntry.fromDbMap(row);
    }
    return null;
  }

  Future<VocabularyEntry?> findDuplicate(
    String word,
    String language, {
    String? excludeId,
  }) async {
    final normalized = TextNormalizer.normalizeWord(word);
    if (normalized.isEmpty) return null;
    final all = await getAllVocabulary();
    for (final entry in all) {
      if (excludeId != null && entry.id == excludeId) continue;
      if (entry.language == language && entry.normalizedWord == normalized) {
        return entry;
      }
    }
    return null;
  }

  Future<void> upsertVocabulary(
    VocabularyEntry entry, {
    bool enqueueSync = true,
  }) async {
    final rows = await _readList(_kVocab);
    rows.removeWhere((r) => r['id'] == entry.id);
    rows.add(entry.toDbMap());
    await _writeList(_kVocab, rows);

    if (enqueueSync) {
      await _enqueueMutation(
        entityId: entry.id,
        operation: SyncOperation.upsert,
        payload: jsonEncode(entry.toCloudJson()),
      );
    }
  }

  Future<void> softDeleteVocabulary(String id) async {
    final existing = await getVocabularyById(id);
    if (existing == null) return;
    final tombstoned = existing.copyWith(
      deleted: true,
      updatedAt: DateTime.now().toUtc(),
      syncStatus: SyncStatus.pending,
    );
    await upsertVocabulary(tombstoned, enqueueSync: false);
    await _enqueueMutation(
      entityId: id,
      operation: SyncOperation.delete,
      payload: jsonEncode(tombstoned.toCloudJson()),
    );
  }

  Future<void> recordReview({
    required VocabularyEntry updatedEntry,
    required String rating,
    DateTime? reviewedAt,
    double? previousInterval,
    String? stage,
  }) async {
    await upsertVocabulary(updatedEntry, enqueueSync: true);
    final logs = await _readList(_kReviews);
    final log = ReviewLog(
      id: _uuid.v4(),
      vocabularyId: updatedEntry.id,
      rating: rating,
      reviewedAt: (reviewedAt ?? DateTime.now()).toUtc(),
      word: updatedEntry.word,
      language: updatedEntry.language,
      previousInterval: previousInterval,
      intervalDays: updatedEntry.intervalDays,
      stage: stage,
    );
    logs.add(log.toDbMap());
    await _writeList(_kReviews, logs);
    await _enqueueMutation(
      entityId: log.id,
      operation: SyncOperation.reviewLog,
      payload: jsonEncode(log.toCloudJson()),
    );
  }

  Future<void> _enqueueMutation({
    required String entityId,
    required SyncOperation operation,
    required String payload,
  }) async {
    final queue = await _readList(_kQueue);
    queue.removeWhere((item) => item['entity_id'] == entityId);
    queue.add(
      SyncQueueItem(
        id: _uuid.v4(),
        entityId: entityId,
        operation: operation,
        payload: payload,
        createdAt: DateTime.now().toUtc(),
      ).toDbMap(),
    );
    await _writeList(_kQueue, queue);
  }

  Future<List<SyncQueueItem>> getPendingSyncQueue() async {
    final rows = await _readList(_kQueue);
    return rows.map(SyncQueueItem.fromDbMap).toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  }

  Future<int> getPendingSyncCount() async {
    final rows = await _readList(_kQueue);
    return rows.length;
  }

  Future<void> markSyncItemSucceeded(
    String queueId,
    VocabularyEntry serverEntry,
  ) async {
    final queue = await _readList(_kQueue);
    queue.removeWhere((r) => r['id'] == queueId);
    await _writeList(_kQueue, queue);

    final existing = await getVocabularyById(serverEntry.id);
    await upsertVocabulary(
      serverEntry.copyWith(
        syncStatus: SyncStatus.synced,
        lastReviewedAt: serverEntry.lastReviewedAt ?? existing?.lastReviewedAt,
      ),
      enqueueSync: false,
    );
  }

  Future<void> markSyncConflict(String queueId, String entityId) async {
    final queue = await _readList(_kQueue);
    queue.removeWhere((r) => r['id'] == queueId);
    await _writeList(_kQueue, queue);

    final existing = await getVocabularyById(entityId);
    if (existing != null) {
      await upsertVocabulary(
        existing.copyWith(syncStatus: SyncStatus.conflict),
        enqueueSync: false,
      );
    }
  }

  Future<void> requeueConflict(String id) async {
    final existing = await getVocabularyById(id);
    if (existing == null) return;
    final updated = existing.copyWith(
      syncStatus: SyncStatus.pending,
      updatedAt: DateTime.now().toUtc(),
    );
    await upsertVocabulary(updated, enqueueSync: true);
  }

  Future<void> markSyncItemFailed(
    String queueId,
    String entityId,
    String error,
  ) async {
    final queue = await _readList(_kQueue);
    for (final row in queue) {
      if (row['id'] == queueId) {
        row['retry_count'] = ((row['retry_count'] as num?)?.toInt() ?? 0) + 1;
        row['last_error'] = error;
      }
    }
    await _writeList(_kQueue, queue);

    final existing = await getVocabularyById(entityId);
    if (existing != null) {
      await upsertVocabulary(
        existing.copyWith(syncStatus: SyncStatus.failed),
        enqueueSync: false,
      );
    }
  }

  Future<void> mergeCloudEntries(List<VocabularyEntry> cloudEntries) async {
    if (cloudEntries.isEmpty) return;
    final rows = await _readList(_kVocab);
    final byId = <String, Map<String, Object?>>{
      for (final r in rows) r['id'] as String: r,
    };

    for (final cloud in cloudEntries) {
      final localRow = byId[cloud.id];
      if (localRow == null) {
        if (!cloud.deleted) {
          final hasDup = byId.values.any((r) =>
              ((r['deleted'] as num?)?.toInt() ?? 0) == 0 &&
              r['language'] == cloud.language &&
              r['normalized_word'] == cloud.normalizedWord);
          if (!hasDup) {
            byId[cloud.id] =
                cloud.copyWith(syncStatus: SyncStatus.synced).toDbMap();
          }
        }
        continue;
      }

      final local = VocabularyEntry.fromDbMap(localRow);
      if (cloud.serverVersion <= local.serverVersion) continue;
      if (local.syncStatus != SyncStatus.synced) {
        byId[cloud.id] =
            local.copyWith(syncStatus: SyncStatus.conflict).toDbMap();
        continue;
      }
      byId[cloud.id] = cloud
          .copyWith(
            syncStatus: SyncStatus.synced,
            lastReviewedAt: cloud.lastReviewedAt ?? local.lastReviewedAt,
          )
          .toDbMap();
    }

    await _writeList(_kVocab, byId.values.toList());
  }

  Future<void> deleteSyncItem(String queueId) async {
    final queue = await _readList(_kQueue);
    queue.removeWhere((r) => r['id'] == queueId);
    await _writeList(_kQueue, queue);
  }

  Future<void> mergeCloudReviewLogs(List<ReviewLog> cloudLogs) async {
    if (cloudLogs.isEmpty) return;
    final rows = await _readList(_kReviews);
    final existingIds = <String>{
      for (final r in rows)
        if (r['id'] is String) r['id'] as String,
    };
    for (final log in cloudLogs) {
      if (existingIds.add(log.id)) {
        rows.add(log.toDbMap());
      }
    }
    await _writeList(_kReviews, rows);
  }

  Future<void> mergeCloudQuizResults(List<QuizResult> cloudResults) async {
    if (cloudResults.isEmpty) return;
    final rows = await _readList(_kQuizzes);
    final existingIds = <String>{
      for (final r in rows)
        if (r['id'] is String) r['id'] as String,
    };
    for (final res in cloudResults) {
      if (existingIds.add(res.id)) {
        rows.add(res.toDbMap());
      }
    }
    await _writeList(_kQuizzes, rows);
  }

  Future<void> saveQuizResult(QuizResult result) async {
    final rows = await _readList(_kQuizzes);
    if (!rows.any((r) => r['id'] == result.id)) {
      rows.add(result.toDbMap());
      await _writeList(_kQuizzes, rows);
    }
    await _enqueueMutation(
      entityId: result.id,
      operation: SyncOperation.quizResult,
      payload: jsonEncode(result.toCloudJson()),
    );
  }

  Future<List<QuizResult>> getQuizResults({int limit = 50}) async {
    final rows = await _readList(_kQuizzes);
    final results = rows.map(QuizResult.fromDbMap).toList()
      ..sort((a, b) => b.completedAt.compareTo(a.completedAt));
    return results.take(limit).toList();
  }

  Future<List<ReviewLog>> getReviewLogs({int limit = 500}) async {
    final rows = await _readList(_kReviews);
    final logs = rows.map(ReviewLog.fromDbMap).toList()
      ..sort((a, b) => b.reviewedAt.compareTo(a.reviewedAt));
    return logs.take(limit).toList();
  }

  Future<int> getTodayReviewCount() async {
    final nowLocal = DateTime.now();
    final startOfDayUtc =
        DateTime(nowLocal.year, nowLocal.month, nowLocal.day).toUtc();
    final logs = await getReviewLogs(limit: 5000);
    return logs.where((l) => !l.reviewedAt.isBefore(startOfDayUtc)).length;
  }

  Future<AppSettings> getSettings() async {
    final prefs = await _prefs;
    final raw = prefs.getString(_kPrefs);
    if (raw == null || raw.isEmpty) return const AppSettings();
    final map = Map<String, String>.from(jsonDecode(raw) as Map);

    ThemeMode themeMode = ThemeMode.dark;
    if (map['theme_mode'] == 'light') themeMode = ThemeMode.light;
    if (map['theme_mode'] == 'system') themeMode = ThemeMode.system;

    return AppSettings(
      themeMode: themeMode,
      defaultLearningLanguage: map['default_learning_language'] ?? 'en',
      preferredTranslationLanguage:
          map['preferred_translation_language'] ?? 'ar',
      dailyGoal: int.tryParse(map['daily_goal'] ?? '') ?? 20,
      speechRate: double.tryParse(map['speech_rate'] ?? '') ?? 0.45,
      autoPlayPronunciation: map['auto_play_pronunciation'] == 'true',
      lastSyncedAt: map['last_synced_at'] != null
          ? DateTime.tryParse(map['last_synced_at']!)?.toUtc()
          : null,
      supabaseUrl: (map['supabase_url'] ?? '').trim().isNotEmpty
          ? map['supabase_url']!.trim()
          : AppSettings.defaultSupabaseUrl,
      supabaseKey: (map['supabase_key'] ?? '').trim().isNotEmpty
          ? map['supabase_key']!.trim()
          : AppSettings.defaultSupabaseKey,
    );
  }

  Future<void> saveSettings(AppSettings settings) async {
    final prefs = await _prefs;
    final map = <String, String>{
      'theme_mode': settings.themeMode.name,
      'default_learning_language': settings.defaultLearningLanguage,
      'preferred_translation_language': settings.preferredTranslationLanguage,
      'daily_goal': settings.dailyGoal.toString(),
      'speech_rate': settings.speechRate.toStringAsFixed(2),
      'auto_play_pronunciation': settings.autoPlayPronunciation.toString(),
      'supabase_url': settings.supabaseUrl,
      'supabase_key': settings.supabaseKey,
      if (settings.lastSyncedAt != null)
        'last_synced_at': settings.lastSyncedAt!.toUtc().toIso8601String(),
    };
    await prefs.setString(_kPrefs, jsonEncode(map));
  }
}
