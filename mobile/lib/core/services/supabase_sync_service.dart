import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../database/app_database.dart';
import '../models/app_settings.dart';
import '../models/quiz_result.dart';
import '../models/review_log.dart';
import '../models/sync_queue_item.dart';
import '../models/vocabulary_entry.dart';
import 'gemini_translation_service.dart';

/// High-level cloud sync state shown in the UI.
enum CloudSyncState {
  localOnly('Local Only'),
  connected('Connected'),
  syncing('Syncing'),
  pendingChanges('Pending Changes'),
  syncFailed('Sync Failed');

  const CloudSyncState(this.label);
  final String label;
}

class EnrichedWordResult {
  const EnrichedWordResult({
    required this.word,
    required this.language,
    required this.translation,
    required this.example,
    required this.exampleAr,
    required this.confidence,
  });

  final String word;
  final String language;
  final String translation;
  final String example;
  final String exampleAr;
  final String confidence;
}

class SyncRunResult {
  const SyncRunResult({
    required this.state,
    this.pushedCount = 0,
    this.pulledCount = 0,
    this.errorMessage,
  });

  final CloudSyncState state;
  final int pushedCount;
  final int pulledCount;
  final String? errorMessage;
}

/// Offline-first Supabase synchronization and authentication service.
///
/// Reads `SUPABASE_URL` and `SUPABASE_ANON_KEY` from `--dart-define`.
/// When not configured, the app operates 100% locally without errors.
class SupabaseSyncService {
  SupabaseSyncService(this._db);

  final AppDatabase _db;

  static const String envSupabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const String envSupabaseKey =
      String.fromEnvironment('SUPABASE_ANON_KEY');

  static bool _initialized = false;
  static String _activeUrl = '';
  static String _activeKey = '';
  static String? _lastError;
  static RealtimeChannel? _realtimeChannel;

  bool get isConfigured => _initialized;
  String? get lastError => _lastError;

  /// Subscribes to live Postgres changes on `public.vocabulary` and
  /// `public.review_logs` so any word added or reviewed on the Browser
  /// Extension or Web app triggers an immediate sync on the phone.
  void subscribeRealtime(void Function() onRemoteChange) {
    final client = _client;
    if (client == null || _realtimeChannel != null) return;
    try {
      final channel = client.channel('public:lexilearn_sync');
      channel
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'vocabulary',
            callback: (_) => onRemoteChange(),
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.insert,
            schema: 'public',
            table: 'review_logs',
            callback: (_) => onRemoteChange(),
          )
          .subscribe();
      _realtimeChannel = channel;
    } catch (_) {}
  }

  static Future<void> disposeRealtime() async {
    final ch = _realtimeChannel;
    _realtimeChannel = null;
    if (ch != null && _initialized) {
      try {
        await Supabase.instance.client.removeChannel(ch);
      } catch (_) {}
    }
  }

  static void validateConfig(String url, String key) {
    if (url.isEmpty && key.isEmpty) return;
    final parsed = Uri.tryParse(url);
    if (parsed == null || parsed.scheme != 'https' || !parsed.hasAuthority) {
      throw ArgumentError('Supabase URL must be a valid HTTPS origin.');
    }
    if (key.startsWith('sb_secret_') || key.contains('service_role')) {
      throw ArgumentError(
        'Never enter a secret or service-role key. Use the public sb_publishable_ key.',
      );
    }
    if (!key.startsWith('sb_publishable_') && !key.startsWith('eyJ')) {
      throw ArgumentError('Enter a valid public sb_publishable_ or anon key.');
    }
  }

  static Future<void> initialize({
    required String url,
    required String key,
  }) async {
    var effectiveUrl = envSupabaseUrl.isNotEmpty ? envSupabaseUrl : url.trim();
    var effectiveKey = envSupabaseKey.isNotEmpty ? envSupabaseKey : key.trim();
    if (effectiveUrl.isEmpty || effectiveKey.isEmpty) {
      final assetEnv = await _loadEnvAsset();
      if (effectiveUrl.isEmpty) {
        effectiveUrl =
            (assetEnv['SUPABASE_URL'] ?? AppSettings.defaultSupabaseUrl).trim();
      }
      if (effectiveKey.isEmpty) {
        effectiveKey =
            (assetEnv['SUPABASE_ANON_KEY'] ?? AppSettings.defaultSupabaseKey)
                .trim();
      }
    }
    if (effectiveUrl.isEmpty || effectiveKey.isEmpty) return;
    if (_initialized &&
        _activeUrl == effectiveUrl &&
        _activeKey == effectiveKey) {
      return;
    }
    validateConfig(effectiveUrl, effectiveKey);
    if (_initialized) {
      await disposeRealtime();
      await Supabase.instance.dispose();
      _initialized = false;
    }
    try {
      await Supabase.initialize(
        url: effectiveUrl,
        publishableKey: effectiveKey,
      );
      _initialized = true;
      _activeUrl = effectiveUrl;
      _activeKey = effectiveKey;
      _lastError = null;
      final client = Supabase.instance.client;
      if (client.auth.currentSession == null) {
        await client.auth.signInAnonymously();
      }
    } catch (e) {
      _lastError = e.toString();
    }
  }

  static Future<Map<String, String>> _loadEnvAsset() async {
    try {
      final raw = await rootBundle.loadString('.env');
      final out = <String, String>{};
      for (final line in raw.split(RegExp(r'\r?\n'))) {
        final trimmed = line.trim();
        if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
        final eq = trimmed.indexOf('=');
        if (eq <= 0) continue;
        final k = trimmed.substring(0, eq).trim();
        var v = trimmed.substring(eq + 1).trim();
        if ((v.startsWith('"') && v.endsWith('"') && v.length >= 2) ||
            (v.startsWith("'") && v.endsWith("'") && v.length >= 2)) {
          v = v.substring(1, v.length - 1);
        }
        out[k] = v;
      }
      return out;
    } catch (_) {
      return const {};
    }
  }

  SupabaseClient? get _client =>
      _initialized ? Supabase.instance.client : null;

  User? get currentUser => _client?.auth.currentUser;
  bool get isAuthenticated => currentUser != null;

  Future<void> ensureAnonymousSession() async {
    final client = _client;
    if (client == null) {
      throw StateError('Cloud sync is not configured.');
    }
    if (client.auth.currentSession == null) {
      await client.auth.signInAnonymously();
    }
  }

  /// Calls Google Gemini API directly (via [GeminiTranslationService]) to
  /// detect source language (`en` | `fr` | `de`), translate to Arabic (`ar`),
  /// and generate an example sentence + Arabic translation.
  Future<EnrichedWordResult?> translateWord(
    String word, {
    String? context,
    String? languageHint,
  }) {
    return GeminiTranslationService().translateWord(
      word,
      context: context,
      languageHint: languageHint,
    );
  }

  /// Detailed Gemini translation call preserving HTTP status and sanitized errors.
  Future<GeminiTranslationResult> translateWordDetailed(
    String word, {
    String? context,
    String? languageHint,
  }) {
    return GeminiTranslationService().translateWordDetailed(
      word,
      context: context,
      languageHint: languageHint,
    );
  }

  /// Fetches all active vocabulary directly from Supabase (no local storage).
  Future<List<VocabularyEntry>> fetchRemoteVocabulary() async {
    final client = _client;
    if (!isConfigured || client == null) {
      throw StateError('Supabase client is not configured.');
    }
    await ensureAnonymousSession();
    final response = await client
        .from('vocabulary')
        .select()
        .eq('deleted', false)
        .order('created_at', ascending: false)
        .order('id', ascending: true);

    final list = (response as List<dynamic>)
        .map((row) => VocabularyEntry.fromCloudJson(row as Map<String, dynamic>))
        .toList();
    list.sort((a, b) {
      final byCreated = b.createdAt.compareTo(a.createdAt);
      return byCreated != 0 ? byCreated : a.id.compareTo(b.id);
    });
    return list;
  }

  static int? _coerceInt(Object? value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) {
      final d = value.toDouble();
      return d.isFinite ? d.round() : null;
    }
    if (value is String) {
      final trimmed = value.trim();
      if (trimmed.isEmpty) return null;
      final asInt = int.tryParse(trimmed);
      if (asInt != null) return asInt;
      final asDouble = double.tryParse(trimmed);
      if (asDouble != null && asDouble.isFinite) return asDouble.round();
    }
    return null;
  }

  static void _coerceIntField(Map<String, dynamic> target, String key) {
    if (!target.containsKey(key) || target[key] == null) return;
    final coerced = _coerceInt(target[key]);
    if (coerced != null) {
      target[key] = coerced;
    }
  }

  /// Normalizes queued or freshly serialized vocabulary payloads so Postgres
  /// integer columns (such as `interval_days` in legacy schemas) never fail on
  /// `"3.0"` strings/floats.
  static Map<String, dynamic> sanitizeVocabularyPayload(
    Map<String, dynamic> raw,
  ) {
    final out = Map<String, dynamic>.from(raw);
    out.remove('user_id');
    _coerceIntField(out, 'review_count');
    _coerceIntField(out, 'repetitions');
    _coerceIntField(out, 'server_version');
    _coerceIntField(out, 'interval_days');
    return out;
  }

  static Map<String, dynamic> sanitizeReviewLogPayload(
    Map<String, dynamic> raw,
  ) {
    final out = Map<String, dynamic>.from(raw);
    _coerceIntField(out, 'previous_interval');
    _coerceIntField(out, 'interval_days');
    return out;
  }

  static Map<String, dynamic> sanitizeQuizResultPayload(
    Map<String, dynamic> raw,
  ) {
    final out = Map<String, dynamic>.from(raw);
    _coerceIntField(out, 'total_questions');
    _coerceIntField(out, 'correct_answers');
    return out;
  }

  /// Applies a vocabulary create/update/delete/review directly to Supabase.
  Future<VocabularyEntry> applyRemoteVocabulary(VocabularyEntry entry) async {
    final client = _client;
    if (!isConfigured || client == null) {
      throw StateError('Supabase client is not configured.');
    }
    await ensureAnonymousSession();
    Map<String, dynamic> rpcResult;
    try {
      rpcResult = await client.rpc(
        'lexilearn_apply',
        params: {
          'p_entry': sanitizeVocabularyPayload(entry.toCloudJson()),
          'p_expected_version': entry.serverVersion,
        },
      ) as Map<String, dynamic>;
    } on PostgrestException catch (e) {
      if (entry.deleted && e.message.contains('Cloud row missing')) {
        return entry;
      }
      rethrow;
    }

    if (rpcResult['conflict'] == true &&
        rpcResult['reason'] == 'version_mismatch' &&
        rpcResult['entry'] is Map<String, dynamic>) {
      final latest = VocabularyEntry.fromCloudJson(
        rpcResult['entry'] as Map<String, dynamic>,
      );
      final retryEntry = entry.copyWith(
        serverVersion: latest.serverVersion,
        updatedAt: DateTime.now().toUtc(),
      );
      rpcResult = await client.rpc(
        'lexilearn_apply',
        params: {
          'p_entry': sanitizeVocabularyPayload(retryEntry.toCloudJson()),
          'p_expected_version': latest.serverVersion,
        },
      ) as Map<String, dynamic>;
    }

    if (rpcResult['conflict'] == true) {
      if (rpcResult['entry'] is Map<String, dynamic>) {
        return VocabularyEntry.fromCloudJson(
          rpcResult['entry'] as Map<String, dynamic>,
        );
      }
      throw StateError('Conflict while saving vocabulary to Supabase.');
    }
    if (rpcResult['entry'] is Map<String, dynamic>) {
      return VocabularyEntry.fromCloudJson(
        rpcResult['entry'] as Map<String, dynamic>,
      );
    }
    return entry;
  }

  Future<CloudSyncState> computeStatus() async {
    if (!isConfigured) {
      return _lastError != null
          ? CloudSyncState.syncFailed
          : CloudSyncState.localOnly;
    }
    if (_lastError != null && _lastError!.isNotEmpty) {
      return CloudSyncState.syncFailed;
    }
    if (!isAuthenticated) {
      return CloudSyncState.localOnly;
    }
    final pending = await _db.getPendingSyncQueue();
    if (pending.isEmpty) {
      return CloudSyncState.connected;
    }
    final hasFailure = pending.any((item) => item.retryCount > 0);
    return hasFailure
        ? CloudSyncState.syncFailed
        : CloudSyncState.pendingChanges;
  }

  /// Pushes queued local mutations via version-checked `lexilearn_apply` RPC
  /// and pulls cloud records for the authenticated user.
  Future<SyncRunResult> synchronize() async {
    final client = _client;
    if (!isConfigured || client == null) {
      return const SyncRunResult(
        state: CloudSyncState.localOnly,
        errorMessage: 'Cloud sync is not configured.',
      );
    }

    int pushed = 0;
    int pulled = 0;
    int conflicts = 0;

    try {
      await ensureAnonymousSession();
      final queue = await _db.getPendingSyncQueue();
      final vocabItems = queue
          .where(
            (i) =>
                i.operation == SyncOperation.upsert ||
                i.operation == SyncOperation.delete,
          )
          .toList();
      final logItems = queue
          .where((i) => i.operation == SyncOperation.reviewLog)
          .toList();
      final resultItems = queue
          .where((i) => i.operation == SyncOperation.quizResult)
          .toList();

      for (final item in vocabItems) {
        try {
          final decoded = sanitizeVocabularyPayload(
            jsonDecode(item.payload) as Map<String, dynamic>,
          );
          if (item.operation == SyncOperation.delete) {
            decoded['deleted'] = true;
          }

          final local = await _db.getVocabularyById(item.entityId);
          final expectedVersion = local?.serverVersion ??
              _coerceInt(decoded['server_version']) ??
              0;

          var rpcResult = await client.rpc(
            'lexilearn_apply',
            params: {
              'p_entry': decoded,
              'p_expected_version': expectedVersion,
            },
          ) as Map<String, dynamic>;

          if (rpcResult['conflict'] == true &&
              rpcResult['reason'] == 'version_mismatch' &&
              rpcResult['entry'] is Map<String, dynamic>) {
            final latest = VocabularyEntry.fromCloudJson(
              rpcResult['entry'] as Map<String, dynamic>,
            );
            final retryPayload = sanitizeVocabularyPayload(decoded)
              ..['server_version'] = latest.serverVersion;
            rpcResult = await client.rpc(
              'lexilearn_apply',
              params: {
                'p_entry': retryPayload,
                'p_expected_version': latest.serverVersion,
              },
            ) as Map<String, dynamic>;
          }

          if (rpcResult['conflict'] == true) {
            if (rpcResult['reason'] == 'duplicate_word' &&
                rpcResult['entry'] is Map<String, dynamic>) {
              final serverEntry = VocabularyEntry.fromCloudJson(
                rpcResult['entry'] as Map<String, dynamic>,
              );
              final merged = serverEntry.copyWith(
                translation: serverEntry.translation.isNotEmpty
                    ? serverEntry.translation
                    : (local?.translation ?? ''),
                example: serverEntry.example.isNotEmpty
                    ? serverEntry.example
                    : (local?.example ?? ''),
                notes: serverEntry.notes.isNotEmpty
                    ? serverEntry.notes
                    : (local?.notes ?? ''),
              );
              await _db.markSyncItemSucceeded(item.id, merged);
              if (local != null && local.id != merged.id) {
                await _db.upsertVocabulary(
                  local.copyWith(deleted: true, syncStatus: SyncStatus.synced),
                  enqueueSync: false,
                );
              }
              pushed++;
            } else {
              await _db.markSyncConflict(item.id, item.entityId);
              conflicts++;
            }
          } else if (rpcResult['entry'] is Map<String, dynamic>) {
            final serverEntry = VocabularyEntry.fromCloudJson(
              rpcResult['entry'] as Map<String, dynamic>,
            );
            await _db.markSyncItemSucceeded(item.id, serverEntry);
            pushed++;
          }
        } on PostgrestException catch (e) {
          final isMissingRpc = e.code == 'PGRST202' ||
              e.message.contains('lexilearn_apply');
          final message = isMissingRpc
              ? 'Database RPC lexilearn_apply is missing. Run mobile/backend-setup/001_lexilearn_sync_contract.sql in Supabase SQL Editor.'
              : e.message;
          await _db.markSyncItemFailed(item.id, item.entityId, message);
          if (isMissingRpc) {
            return SyncRunResult(
              state: CloudSyncState.syncFailed,
              pushedCount: pushed,
              pulledCount: pulled,
              errorMessage: message,
            );
          }
        } catch (e) {
          await _db.markSyncItemFailed(
            item.id,
            item.entityId,
            e.toString(),
          );
        }
      }

      // Push queued review logs and quiz/practice results (idempotent by UUID)
      if (logItems.isNotEmpty || resultItems.isNotEmpty) {
        await _pushLogsAndResults(
          client: client,
          logItems: logItems,
          resultItems: resultItems,
        );
      }

      final response = await client
          .from('vocabulary')
          .select()
          .order('id', ascending: true);

      final cloudEntries = (response as List<dynamic>)
          .map((row) => VocabularyEntry.fromCloudJson(row as Map<String, dynamic>))
          .toList();
      await _db.mergeCloudEntries(cloudEntries);
      pulled = cloudEntries.length;

      await _pullRemoteLogsAndResults(client);

      final remaining = (await _db.getPendingSyncQueue())
          .where(
            (i) =>
                i.operation == SyncOperation.upsert ||
                i.operation == SyncOperation.delete,
          )
          .toList();
      if (remaining.isNotEmpty || conflicts > 0) {
        final firstErr = remaining
            .map((r) => r.lastError)
            .whereType<String>()
            .firstWhere((s) => s.isNotEmpty, orElse: () => '');
        final msg = conflicts > 0
            ? '$conflicts conflict(s) detected. Local edits were preserved.'
            : (firstErr.isNotEmpty
                  ? firstErr
                  : '${remaining.length} item(s) could not be synchronized.');
        _lastError = msg;
        return SyncRunResult(
          state: CloudSyncState.syncFailed,
          pushedCount: pushed,
          pulledCount: pulled,
          errorMessage: msg,
        );
      }

      _lastError = null;
      final settings = await _db.getSettings();
      await _db.saveSettings(
        settings.copyWith(lastSyncedAt: DateTime.now().toUtc()),
      );

      return SyncRunResult(
        state: CloudSyncState.connected,
        pushedCount: pushed,
        pulledCount: pulled,
      );
    } catch (e) {
      _lastError = e.toString();
      return SyncRunResult(
        state: CloudSyncState.syncFailed,
        pushedCount: pushed,
        pulledCount: pulled,
        errorMessage: e.toString(),
      );
    }
  }

  Future<void> _pushLogsAndResults({
    required SupabaseClient client,
    required List<SyncQueueItem> logItems,
    required List<SyncQueueItem> resultItems,
  }) async {
    final logsPayload = <Map<String, dynamic>>[];
    for (final item in logItems) {
      try {
        logsPayload.add(
          sanitizeReviewLogPayload(
            jsonDecode(item.payload) as Map<String, dynamic>,
          ),
        );
      } catch (_) {}
    }
    final resultsPayload = <Map<String, dynamic>>[];
    for (final item in resultItems) {
      try {
        resultsPayload.add(
          sanitizeQuizResultPayload(
            jsonDecode(item.payload) as Map<String, dynamic>,
          ),
        );
      } catch (_) {}
    }

    try {
      await client.rpc(
        'lexilearn_sync_reviews',
        params: {
          'p_logs': logsPayload,
          'p_results': resultsPayload,
        },
      );
      for (final item in [...logItems, ...resultItems]) {
        await _db.deleteSyncItem(item.id);
      }
      return;
    } catch (_) {
      // Fallback to direct table insert if migration 005 RPC is not yet deployed.
    }

    for (final item in logItems) {
      try {
        final decoded = sanitizeReviewLogPayload(
          jsonDecode(item.payload) as Map<String, dynamic>,
        );
        await client.from('review_logs').insert({
          'id': decoded['id'],
          'vocabulary_id': decoded['vocabulary_id'],
          'rating': decoded['rating'],
          'reviewed_at': decoded['reviewed_at'],
          if (decoded['word'] != null) 'word': decoded['word'],
          if (decoded['language'] != null) 'language': decoded['language'],
          if (decoded['previous_interval'] != null)
            'previous_interval': decoded['previous_interval'],
          if (decoded['interval_days'] != null)
            'interval_days': decoded['interval_days'],
        });
        await _db.deleteSyncItem(item.id);
      } on PostgrestException catch (e) {
        // 23505 = unique_violation (already synced), 42501 = RLS policy when v5 not yet run
        if (e.code == '23505' || e.code == '42501') {
          await _db.deleteSyncItem(item.id);
        }
      } catch (_) {}
    }

    for (final item in resultItems) {
      try {
        final decoded = sanitizeQuizResultPayload(
          jsonDecode(item.payload) as Map<String, dynamic>,
        );
        final mode = decoded['mode'] == 'typing' ? 'typing' : 'quiz';
        await client.from('quiz_results').insert({
          'id': decoded['id'],
          'mode': mode,
          'language_filter': decoded['language_filter'],
          'total_questions': decoded['total_questions'],
          'correct_answers': decoded['correct_answers'],
          'completed_at': decoded['completed_at'],
        });
        await _db.deleteSyncItem(item.id);
      } on PostgrestException catch (e) {
        if (e.code == '23505' || e.code == '42501') {
          await _db.deleteSyncItem(item.id);
        }
      } catch (_) {}
    }
  }

  Future<void> _pullRemoteLogsAndResults(SupabaseClient client) async {
    try {
      final logsResp = await client
          .from('review_logs')
          .select()
          .order('reviewed_at', ascending: false)
          .limit(500);
      final remoteLogs = (logsResp as List<dynamic>)
          .map((r) => ReviewLog.fromCloudJson(r as Map<String, dynamic>))
          .toList();
      await _db.mergeCloudReviewLogs(remoteLogs);
    } catch (_) {}

    try {
      final resResp = await client
          .from('quiz_results')
          .select()
          .order('completed_at', ascending: false)
          .limit(100);
      final remoteResults = (resResp as List<dynamic>)
          .map((r) => QuizResult.fromCloudJson(r as Map<String, dynamic>))
          .toList();
      await _db.mergeCloudQuizResults(remoteResults);
    } catch (_) {}
  }
}
