import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../models/app_settings.dart';
import '../models/quiz_result.dart';
import '../models/review_log.dart';
import '../models/sync_queue_item.dart';
import '../models/vocabulary_entry.dart';
import '../utils/text_normalizer.dart';
import 'web_store.dart';

/// Local SQLite database for LexiLearn.
///
/// Acts as the single source of truth for offline-first operation.
/// Never drops or clears user vocabulary on startup.
class AppDatabase {
  AppDatabase._();

  static final AppDatabase instance = AppDatabase._();
  static const String _dbName = 'lexilearn.db';
  static const int _dbVersion = 1;
  static const Uuid _uuid = Uuid();

  Database? _db;

  Future<Database> get database async {
    if (_db != null && _db!.isOpen) return _db!;
    final dbPath = await getDatabasesPath();
    final path = p.join(dbPath, _dbName);
    _db = await openDatabase(
      path,
      version: _dbVersion,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
    return _db!;
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS vocabulary (
        id TEXT PRIMARY KEY,
        word TEXT NOT NULL,
        normalized_word TEXT NOT NULL,
        language TEXT NOT NULL,
        translation TEXT NOT NULL DEFAULT '',
        translation_language TEXT NOT NULL,
        example TEXT NOT NULL DEFAULT '',
        notes TEXT NOT NULL DEFAULT '',
        source_url TEXT NOT NULL DEFAULT '',
        source_title TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        review_count INTEGER NOT NULL DEFAULT 0,
        repetitions INTEGER NOT NULL DEFAULT 0,
        interval_days REAL NOT NULL DEFAULT 0,
        ease_factor REAL NOT NULL DEFAULT 2.5,
        next_review_at TEXT NOT NULL,
        last_reviewed_at TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        deleted INTEGER NOT NULL DEFAULT 0,
        server_version INTEGER NOT NULL DEFAULT 0,
        user_id TEXT
      )
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_vocabulary_norm_lang
      ON vocabulary (normalized_word, language, deleted)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_vocabulary_due
      ON vocabulary (deleted, next_review_at)
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_queue (
        id TEXT PRIMARY KEY,
        entity_id TEXT NOT NULL,
        operation TEXT NOT NULL,
        payload TEXT NOT NULL,
        created_at TEXT NOT NULL,
        retry_count INTEGER NOT NULL DEFAULT 0,
        last_error TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS review_logs (
        id TEXT PRIMARY KEY,
        vocabulary_id TEXT NOT NULL,
        rating TEXT NOT NULL,
        reviewed_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_review_logs_date
      ON review_logs (reviewed_at)
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS quiz_results (
        id TEXT PRIMARY KEY,
        language_filter TEXT,
        total_questions INTEGER NOT NULL,
        correct_answers INTEGER NOT NULL,
        completed_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS preferences (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    // Safe additive migration strategy: ensure all tables exist without
    // modifying or deleting existing user rows.
    await _onCreate(db, newVersion);
  }

  // ---------------------------------------------------------------------------
  // Vocabulary CRUD & Duplicate Detection
  // ---------------------------------------------------------------------------

  Future<List<VocabularyEntry>> getAllVocabulary({
    bool includeDeleted = false,
  }) async {
    if (kIsWeb) return WebStore.instance.getAllVocabulary(includeDeleted: includeDeleted);
    final db = await database;
    final rows = await db.query(
      'vocabulary',
      where: includeDeleted ? null : 'deleted = 0',
      orderBy: 'created_at DESC, id ASC',
    );
    return rows.map(VocabularyEntry.fromDbMap).toList();
  }

  Future<VocabularyEntry?> getVocabularyById(String id) async {
    if (kIsWeb) return WebStore.instance.getVocabularyById(id);
    final db = await database;
    final rows = await db.query(
      'vocabulary',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return VocabularyEntry.fromDbMap(rows.first);
  }

  Future<VocabularyEntry?> findDuplicate(
    String word,
    String language, {
    String? excludeId,
  }) async {
    if (kIsWeb) {
      return WebStore.instance.findDuplicate(word, language, excludeId: excludeId);
    }
    final db = await database;
    final normalized = TextNormalizer.normalizeWord(word);
    if (normalized.isEmpty) return null;

    final rows = await db.query(
      'vocabulary',
      where: excludeId != null
          ? 'normalized_word = ? AND language = ? AND deleted = 0 AND id != ?'
          : 'normalized_word = ? AND language = ? AND deleted = 0',
      whereArgs: excludeId != null
          ? [normalized, language, excludeId]
          : [normalized, language],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return VocabularyEntry.fromDbMap(rows.first);
  }

  Future<void> upsertVocabulary(
    VocabularyEntry entry, {
    bool enqueueSync = true,
  }) async {
    if (kIsWeb) {
      return WebStore.instance.upsertVocabulary(entry, enqueueSync: enqueueSync);
    }
    final db = await database;
    await db.transaction((txn) async {
      await txn.insert(
        'vocabulary',
        entry.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      if (enqueueSync) {
        await _enqueueMutationTxn(
          txn,
          entityId: entry.id,
          operation: SyncOperation.upsert,
          payload: jsonEncode(entry.toCloudJson()),
        );
      }
    });
  }

  Future<void> softDeleteVocabulary(String id) async {
    if (kIsWeb) return WebStore.instance.softDeleteVocabulary(id);
    final db = await database;
    final existing = await getVocabularyById(id);
    if (existing == null) return;

    final now = DateTime.now().toUtc();
    final tombstoned = existing.copyWith(
      deleted: true,
      updatedAt: now,
      syncStatus: SyncStatus.pending,
    );

    await db.transaction((txn) async {
      await txn.update(
        'vocabulary',
        tombstoned.toDbMap(),
        where: 'id = ?',
        whereArgs: [id],
      );
      await _enqueueMutationTxn(
        txn,
        entityId: id,
        operation: SyncOperation.delete,
        payload: jsonEncode(tombstoned.toCloudJson()),
      );
    });
  }

  /// Atomically updates vocabulary schedule, logs the review, and queues sync.
  Future<void> recordReview({
    required VocabularyEntry updatedEntry,
    required String rating,
    DateTime? reviewedAt,
    double? previousInterval,
    String? stage,
  }) async {
    if (kIsWeb) {
      return WebStore.instance.recordReview(
        updatedEntry: updatedEntry,
        rating: rating,
        reviewedAt: reviewedAt,
        previousInterval: previousInterval,
        stage: stage,
      );
    }
    final db = await database;
    final timestamp = (reviewedAt ?? DateTime.now()).toUtc();
    final log = ReviewLog(
      id: _uuid.v4(),
      vocabularyId: updatedEntry.id,
      rating: rating,
      reviewedAt: timestamp,
      word: updatedEntry.word,
      language: updatedEntry.language,
      previousInterval: previousInterval,
      intervalDays: updatedEntry.intervalDays,
      stage: stage,
    );

    await db.transaction((txn) async {
      await txn.update(
        'vocabulary',
        updatedEntry.toDbMap(),
        where: 'id = ?',
        whereArgs: [updatedEntry.id],
      );
      await txn.insert(
        'review_logs',
        log.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      await _enqueueMutationTxn(
        txn,
        entityId: updatedEntry.id,
        operation: SyncOperation.upsert,
        payload: jsonEncode(updatedEntry.toCloudJson()),
      );
      await _enqueueMutationTxn(
        txn,
        entityId: log.id,
        operation: SyncOperation.reviewLog,
        payload: jsonEncode(log.toCloudJson()),
      );
    });
  }

  Future<void> _enqueueMutationTxn(
    Transaction txn, {
    required String entityId,
    required SyncOperation operation,
    required String payload,
  }) async {
    // Collapse older pending mutations for the same entity so the queue stays compact.
    await txn.delete(
      'sync_queue',
      where: 'entity_id = ?',
      whereArgs: [entityId],
    );
    final item = SyncQueueItem(
      id: _uuid.v4(),
      entityId: entityId,
      operation: operation,
      payload: payload,
      createdAt: DateTime.now().toUtc(),
    );
    await txn.insert('sync_queue', item.toDbMap());
  }

  // ---------------------------------------------------------------------------
  // Sync Queue & Cloud Merge
  // ---------------------------------------------------------------------------

  Future<List<SyncQueueItem>> getPendingSyncQueue() async {
    if (kIsWeb) return WebStore.instance.getPendingSyncQueue();
    final db = await database;
    final rows = await db.query('sync_queue', orderBy: 'created_at ASC');
    return rows.map(SyncQueueItem.fromDbMap).toList();
  }

  Future<int> getPendingSyncCount() async {
    if (kIsWeb) return WebStore.instance.getPendingSyncCount();
    final db = await database;
    final result = await db.rawQuery('SELECT COUNT(*) as c FROM sync_queue');
    return Sqflite.firstIntValue(result) ?? 0;
  }

  Future<void> markSyncItemSucceeded(
    String queueId,
    VocabularyEntry serverEntry,
  ) async {
    if (kIsWeb) return WebStore.instance.markSyncItemSucceeded(queueId, serverEntry);
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('sync_queue', where: 'id = ?', whereArgs: [queueId]);
      final existingRows = await txn.query(
        'vocabulary',
        columns: ['last_reviewed_at'],
        where: 'id = ?',
        whereArgs: [serverEntry.id],
        limit: 1,
      );
      final existingLastReviewed = existingRows.isNotEmpty &&
              existingRows.first['last_reviewed_at'] is String
          ? DateTime.tryParse(existingRows.first['last_reviewed_at'] as String)
              ?.toUtc()
          : null;
      await txn.insert(
        'vocabulary',
        serverEntry
            .copyWith(
              syncStatus: SyncStatus.synced,
              lastReviewedAt:
                  serverEntry.lastReviewedAt ?? existingLastReviewed,
            )
            .toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  Future<void> markSyncConflict(String queueId, String entityId) async {
    if (kIsWeb) return WebStore.instance.markSyncConflict(queueId, entityId);
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('sync_queue', where: 'id = ?', whereArgs: [queueId]);
      await txn.update(
        'vocabulary',
        {'sync_status': SyncStatus.conflict.name},
        where: 'id = ?',
        whereArgs: [entityId],
      );
    });
  }

  Future<void> requeueConflict(String id) async {
    if (kIsWeb) return WebStore.instance.requeueConflict(id);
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
    if (kIsWeb) return WebStore.instance.markSyncItemFailed(queueId, entityId, error);
    final db = await database;
    await db.transaction((txn) async {
      await txn.rawUpdate(
        'UPDATE sync_queue SET retry_count = retry_count + 1, last_error = ? WHERE id = ?',
        [error, queueId],
      );
      await txn.update(
        'vocabulary',
        {'sync_status': SyncStatus.failed.name},
        where: 'id = ?',
        whereArgs: [entityId],
      );
    });
  }

  /// Merges cloud entries into SQLite without overwriting newer pending local edits.
  Future<void> mergeCloudEntries(List<VocabularyEntry> cloudEntries) async {
    if (kIsWeb) return WebStore.instance.mergeCloudEntries(cloudEntries);
    if (cloudEntries.isEmpty) return;
    final db = await database;
    await db.transaction((txn) async {
      final remoteIds = <String>{};
      for (final cloud in cloudEntries) {
        remoteIds.add(cloud.id);
        final localRows = await txn.query(
          'vocabulary',
          where: 'id = ?',
          whereArgs: [cloud.id],
          limit: 1,
        );

        if (localRows.isEmpty) {
          if (!cloud.deleted) {
            final dupRows = await txn.query(
              'vocabulary',
              where: 'normalized_word = ? AND language = ? AND deleted = 0',
              whereArgs: [cloud.normalizedWord, cloud.language],
              limit: 1,
            );
            if (dupRows.isNotEmpty) {
              continue;
            }
            await txn.insert(
              'vocabulary',
              cloud.copyWith(syncStatus: SyncStatus.synced).toDbMap(),
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
          continue;
        }

        final local = VocabularyEntry.fromDbMap(localRows.first);
        if (cloud.serverVersion <= local.serverVersion &&
            local.syncStatus == SyncStatus.synced &&
            local.deleted == cloud.deleted) {
          continue;
        }
        if (local.syncStatus == SyncStatus.pending) {
          // Keep pending local edit so next push resolves it via version check.
          continue;
        }

        await txn.insert(
          'vocabulary',
          cloud
              .copyWith(
                syncStatus: SyncStatus.synced,
                lastReviewedAt: cloud.lastReviewedAt ?? local.lastReviewedAt,
              )
              .toDbMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      // Prune synced local entries that were permanently removed from Supabase
      final allSyncedRows = await txn.query(
        'vocabulary',
        columns: ['id'],
        where: "sync_status = 'synced' AND deleted = 0",
      );
      for (final r in allSyncedRows) {
        final id = r['id'] as String;
        if (!remoteIds.contains(id)) {
          await txn.update(
            'vocabulary',
            {'deleted': 1},
            where: 'id = ?',
            whereArgs: [id],
          );
        }
      }
    });
  }

  Future<void> deleteSyncItem(String queueId) async {
    if (kIsWeb) return WebStore.instance.deleteSyncItem(queueId);
    final db = await database;
    await db.delete('sync_queue', where: 'id = ?', whereArgs: [queueId]);
  }

  /// Merges remote review logs into local SQLite idempotently by UUID.
  Future<void> mergeCloudReviewLogs(List<ReviewLog> cloudLogs) async {
    if (kIsWeb) return WebStore.instance.mergeCloudReviewLogs(cloudLogs);
    if (cloudLogs.isEmpty) return;
    final db = await database;
    await db.transaction((txn) async {
      for (final log in cloudLogs) {
        await txn.insert(
          'review_logs',
          log.toDbMap(),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    });
  }

  /// Merges remote quiz/practice results into local SQLite idempotently by UUID.
  Future<void> mergeCloudQuizResults(List<QuizResult> cloudResults) async {
    if (kIsWeb) return WebStore.instance.mergeCloudQuizResults(cloudResults);
    if (cloudResults.isEmpty) return;
    final db = await database;
    await db.transaction((txn) async {
      for (final res in cloudResults) {
        await txn.insert(
          'quiz_results',
          res.toDbMap(),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    });
  }

  // ---------------------------------------------------------------------------
  // Quiz Results & Review Statistics
  // ---------------------------------------------------------------------------

  Future<void> saveQuizResult(QuizResult result) async {
    if (kIsWeb) return WebStore.instance.saveQuizResult(result);
    final db = await database;
    await db.transaction((txn) async {
      await txn.insert(
        'quiz_results',
        result.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      await _enqueueMutationTxn(
        txn,
        entityId: result.id,
        operation: SyncOperation.quizResult,
        payload: jsonEncode(result.toCloudJson()),
      );
    });
  }

  Future<List<QuizResult>> getQuizResults({int limit = 50}) async {
    if (kIsWeb) return WebStore.instance.getQuizResults(limit: limit);
    final db = await database;
    final rows = await db.query(
      'quiz_results',
      orderBy: 'completed_at DESC',
      limit: limit,
    );
    return rows.map(QuizResult.fromDbMap).toList();
  }

  Future<List<ReviewLog>> getReviewLogs({int limit = 500}) async {
    if (kIsWeb) return WebStore.instance.getReviewLogs(limit: limit);
    final db = await database;
    final rows = await db.query(
      'review_logs',
      orderBy: 'reviewed_at DESC',
      limit: limit,
    );
    return rows.map(ReviewLog.fromDbMap).toList();
  }

  Future<int> getTodayReviewCount() async {
    if (kIsWeb) return WebStore.instance.getTodayReviewCount();
    final db = await database;
    final nowLocal = DateTime.now();
    final startOfDayUtc = DateTime(
      nowLocal.year,
      nowLocal.month,
      nowLocal.day,
    ).toUtc().toIso8601String();

    final result = await db.rawQuery(
      'SELECT COUNT(*) as c FROM review_logs WHERE reviewed_at >= ?',
      [startOfDayUtc],
    );
    return Sqflite.firstIntValue(result) ?? 0;
  }

  // ---------------------------------------------------------------------------
  // Preferences
  // ---------------------------------------------------------------------------

  Future<AppSettings> getSettings() async {
    if (kIsWeb) return WebStore.instance.getSettings();
    final db = await database;
    final rows = await db.query('preferences');
    final map = <String, String>{
      for (final row in rows) row['key'] as String: row['value'] as String,
    };

    ThemeMode themeMode = ThemeMode.dark;
    if (map['theme_mode'] == 'light') themeMode = ThemeMode.light;
    if (map['theme_mode'] == 'system') themeMode = ThemeMode.system;

    return AppSettings(
      themeMode: themeMode,
      defaultLearningLanguage: map['default_learning_language'] ?? 'en',
      preferredTranslationLanguage:
          map['preferred_translation_language'] ?? 'ar',
      dailyGoal: int.tryParse(map['daily_goal'] ?? '') ?? 20,
      speechRate: double.tryParse(map['speech_rate'] ?? '') ?? 0.52,
      autoPlayPronunciation: map['auto_play_pronunciation'] != 'false',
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
    if (kIsWeb) return WebStore.instance.saveSettings(settings);
    final db = await database;
    final entries = <String, String>{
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

    await db.transaction((txn) async {
      for (final entry in entries.entries) {
        await txn.insert(
          'preferences',
          {'key': entry.key, 'value': entry.value},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }
}
