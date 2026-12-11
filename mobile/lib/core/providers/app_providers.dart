import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../database/app_database.dart';
import '../models/app_settings.dart';
import '../models/quiz_result.dart';
import '../models/review_log.dart';
import '../models/vocabulary_entry.dart';
import '../services/gemini_exercise_service.dart';
import '../services/gemini_translation_service.dart';
import '../services/spaced_repetition_service.dart';
import '../services/speech_recognition_service.dart';
import '../services/supabase_sync_service.dart';
import '../services/tts_service.dart';
import '../utils/text_normalizer.dart';

final databaseProvider = Provider<AppDatabase>((ref) => AppDatabase.instance);

final spacedRepetitionProvider = Provider<SpacedRepetitionService>(
  (ref) => const SpacedRepetitionService(),
);

final ttsServiceProvider = Provider<TtsService>((ref) {
  final service = TtsService();
  ref.onDispose(service.dispose);
  return service;
});

final speechRecognitionProvider = Provider<SpeechRecognitionService>((ref) {
  final service = SpeechRecognitionService();
  ref.onDispose(() {
    service.clearCallbacks();
    service.stopListening();
  });
  return service;
});

final syncServiceProvider = Provider<SupabaseSyncService>((ref) {
  return SupabaseSyncService(ref.watch(databaseProvider));
});

final geminiServiceProvider = Provider<GeminiTranslationService>(
  (ref) => GeminiTranslationService(),
);

final geminiExerciseServiceProvider = Provider<GeminiExerciseService>(
  (ref) => GeminiExerciseService(ref.watch(geminiServiceProvider)),
);

/// Selected language filter on the Home Dashboard (`null` means All).
class SelectedLanguageNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String? code) => state = code;
}

final selectedLanguageProvider =
    NotifierProvider<SelectedLanguageNotifier, String?>(
  SelectedLanguageNotifier.new,
);

/// Current navigation tab index in the main shell.
class NavigationIndexNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void setIndex(int index) => state = index;
}

final navigationIndexProvider = NotifierProvider<NavigationIndexNotifier, int>(
  NavigationIndexNotifier.new,
);

/// Persisted application settings.
class SettingsNotifier extends AsyncNotifier<AppSettings> {
  @override
  Future<AppSettings> build() async {
    final db = ref.watch(databaseProvider);
    final settings = await db.getSettings();
    await ref.read(ttsServiceProvider).setSpeechRate(settings.speechRate);
    return settings;
  }

  Future<void> updateSettings(AppSettings updated) async {
    state = AsyncData(updated);
    await ref.read(databaseProvider).saveSettings(updated);
    await ref.read(ttsServiceProvider).setSpeechRate(updated.speechRate);
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    final current = state.value ?? const AppSettings();
    await updateSettings(current.copyWith(themeMode: mode));
  }

  Future<void> setDefaultLearningLanguage(String code) async {
    final current = state.value ?? const AppSettings();
    await updateSettings(current.copyWith(defaultLearningLanguage: code));
  }

  Future<void> setPreferredTranslationLanguage(String code) async {
    final current = state.value ?? const AppSettings();
    await updateSettings(current.copyWith(preferredTranslationLanguage: code));
  }

  Future<void> setDailyGoal(int goal) async {
    final current = state.value ?? const AppSettings();
    await updateSettings(current.copyWith(dailyGoal: goal.clamp(1, 500)));
  }

  Future<void> setSpeechRate(double rate) async {
    final current = state.value ?? const AppSettings();
    await updateSettings(current.copyWith(speechRate: rate.clamp(0.2, 1.0)));
  }

  Future<void> setAutoPlayPronunciation(bool enabled) async {
    final current = state.value ?? const AppSettings();
    await updateSettings(current.copyWith(autoPlayPronunciation: enabled));
  }

  Future<void> setSupabaseConfig(String url, String key) async {
    final cleanedUrl = url.trim();
    final cleanedKey = key.trim();
    SupabaseSyncService.validateConfig(cleanedUrl, cleanedKey);
    await SupabaseSyncService.initialize(url: cleanedUrl, key: cleanedKey);
    final current = state.value ?? const AppSettings();
    await updateSettings(
      current.copyWith(supabaseUrl: cleanedUrl, supabaseKey: cleanedKey),
    );
    ref.invalidate(syncStatusProvider);
  }
}

final settingsProvider = AsyncNotifierProvider<SettingsNotifier, AppSettings>(
  SettingsNotifier.new,
);

/// Main vocabulary list backed by local SQLite (or WebStore on web).
class VocabularyNotifier extends AsyncNotifier<List<VocabularyEntry>> {
  static const Uuid _uuid = Uuid();

  @override
  Future<List<VocabularyEntry>> build() async {
    return ref.watch(databaseProvider).getAllVocabulary();
  }

  Future<void> refresh() async {
    state = await AsyncValue.guard(
      () => ref.read(databaseProvider).getAllVocabulary(),
    );
  }

  Future<VocabularyEntry?> findDuplicate(
    String word,
    String language, {
    String? excludeId,
  }) {
    return ref.read(databaseProvider).findDuplicate(
          word,
          language,
          excludeId: excludeId,
        );
  }

  void _scheduleBackgroundSync() {
    final syncNotifier = ref.read(syncStatusProvider.notifier);
    if (ref.read(syncServiceProvider).isConfigured) {
      unawaited(syncNotifier.syncNow());
    } else {
      unawaited(syncNotifier.refreshStatus());
    }
  }

  Future<VocabularyEntry> saveWord({
    VocabularyEntry? existing,
    required String word,
    required String language,
    required String translation,
    required String translationLanguage,
    String example = '',
    String notes = '',
    String sourceUrl = '',
    String sourceTitle = '',
  }) async {
    final now = DateTime.now().toUtc();
    final cleanedWord = TextNormalizer.cleanWord(word);
    final userId = ref.read(syncServiceProvider).currentUser?.id;

    final entry = existing != null
        ? existing.copyWith(
            word: cleanedWord,
            language: language,
            translation: translation.trim(),
            translationLanguage: translationLanguage,
            example: example.trim(),
            notes: notes.trim(),
            sourceUrl: sourceUrl.trim(),
            sourceTitle: sourceTitle.trim(),
            updatedAt: now,
            syncStatus: SyncStatus.pending,
          )
        : VocabularyEntry(
            id: _uuid.v4(),
            word: cleanedWord,
            language: language,
            translation: translation.trim(),
            translationLanguage: translationLanguage,
            example: example.trim(),
            notes: notes.trim(),
            sourceUrl: sourceUrl.trim(),
            sourceTitle: sourceTitle.trim(),
            createdAt: now,
            updatedAt: now,
            nextReviewAt: now,
            syncStatus: SyncStatus.pending,
            userId: userId,
          );

    await ref.read(databaseProvider).upsertVocabulary(entry, enqueueSync: true);
    await refresh();
    _scheduleBackgroundSync();
    return entry;
  }

  Future<void> deleteWord(String id) async {
    await ref.read(databaseProvider).softDeleteVocabulary(id);
    await refresh();
    _scheduleBackgroundSync();
  }

  Future<VocabularyEntry> recordReview(
    VocabularyEntry entry,
    ReviewRating rating, {
    String? stage,
  }) async {
    final scheduler = ref.read(spacedRepetitionProvider);
    final updated = scheduler.schedule(entry, rating);
    await ref.read(databaseProvider).recordReview(
          updatedEntry: updated,
          rating: rating.name,
          previousInterval: entry.intervalDays,
          stage: stage,
        );
    await refresh();
    ref.invalidate(todayReviewCountProvider);
    ref.invalidate(reviewLogsProvider);
    _scheduleBackgroundSync();
    return updated;
  }
}

final vocabularyProvider =
    AsyncNotifierProvider<VocabularyNotifier, List<VocabularyEntry>>(
  VocabularyNotifier.new,
);

final todayReviewCountProvider = FutureProvider<int>((ref) async {
  return ref.watch(databaseProvider).getTodayReviewCount();
});

final reviewLogsProvider = FutureProvider<List<ReviewLog>>((ref) async {
  return ref.watch(databaseProvider).getReviewLogs();
});

final quizResultsProvider = FutureProvider<List<QuizResult>>((ref) async {
  return ref.watch(databaseProvider).getQuizResults();
});

/// Holds the most recent Supabase synchronization error (if any) so the UI
/// can display an explicit error banner and diagnostic details.
class LastSyncErrorNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void setError(String? message) => state = message;
}

final lastSyncErrorProvider = NotifierProvider<LastSyncErrorNotifier, String?>(
  LastSyncErrorNotifier.new,
);

/// Sync status & manual synchronization controller.
class SyncStatusNotifier extends AsyncNotifier<CloudSyncState> {
  bool _initialSyncTriggered = false;
  Future<SyncRunResult>? _inFlightSync;
  Timer? _realtimeDebounce;

  @override
  Future<CloudSyncState> build() async {
    final service = ref.watch(syncServiceProvider);
    if (!service.isConfigured) {
      final settings = await ref.watch(settingsProvider.future);
      try {
        await SupabaseSyncService.initialize(
          url: settings.supabaseUrl,
          key: settings.supabaseKey,
        );
      } catch (e) {
        ref.read(lastSyncErrorProvider.notifier).setError(e.toString());
      }
    }
    if (service.lastError != null && service.lastError!.isNotEmpty) {
      ref.read(lastSyncErrorProvider.notifier).setError(service.lastError);
    }
    if (service.isConfigured) {
      service.subscribeRealtime(() {
        _realtimeDebounce?.cancel();
        _realtimeDebounce = Timer(
          const Duration(milliseconds: 500),
          () => unawaited(syncNow()),
        );
      });
    }
    final status = await service.computeStatus();
    if (service.isConfigured && !_initialSyncTriggered) {
      _initialSyncTriggered = true;
      Future.microtask(syncNow);
    }
    return status;
  }

  Future<SyncRunResult> syncNow() {
    final inFlight = _inFlightSync;
    if (inFlight != null) return inFlight;

    final future = _runSync();
    _inFlightSync = future;
    future.whenComplete(() {
      if (identical(_inFlightSync, future)) {
        _inFlightSync = null;
      }
    });
    return future;
  }

  Future<SyncRunResult> _runSync() async {
    final service = ref.read(syncServiceProvider);
    if (!service.isConfigured) {
      final settings = await ref.read(settingsProvider.future);
      try {
        await SupabaseSyncService.initialize(
          url: settings.supabaseUrl,
          key: settings.supabaseKey,
        );
      } catch (e) {
        ref.read(lastSyncErrorProvider.notifier).setError(e.toString());
      }
    }
    if (!service.isConfigured) {
      final err = service.lastError ?? 'Cloud sync is not configured.';
      ref.read(lastSyncErrorProvider.notifier).setError(err);
      state = const AsyncData(CloudSyncState.localOnly);
      return SyncRunResult(
        state: CloudSyncState.localOnly,
        errorMessage: err,
      );
    }

    service.subscribeRealtime(() {
      _realtimeDebounce?.cancel();
      _realtimeDebounce = Timer(
        const Duration(milliseconds: 500),
        () => unawaited(syncNow()),
      );
    });

    state = const AsyncData(CloudSyncState.syncing);
    try {
      final result = await service.synchronize();
      state = AsyncData(result.state);
      ref
          .read(lastSyncErrorProvider.notifier)
          .setError(result.errorMessage ?? service.lastError);
      await ref.read(vocabularyProvider.notifier).refresh();
      ref.invalidate(reviewLogsProvider);
      ref.invalidate(todayReviewCountProvider);
      ref.invalidate(quizResultsProvider);
      if (result.state == CloudSyncState.connected) {
        ref.read(lastSyncErrorProvider.notifier).setError(null);
        ref.invalidate(settingsProvider);
      }
      return result;
    } catch (e) {
      ref.read(lastSyncErrorProvider.notifier).setError(e.toString());
      state = const AsyncData(CloudSyncState.syncFailed);
      return SyncRunResult(
        state: CloudSyncState.syncFailed,
        errorMessage: e.toString(),
      );
    }
  }

  Future<void> refreshStatus() async {
    final service = ref.read(syncServiceProvider);
    ref.read(lastSyncErrorProvider.notifier).setError(service.lastError);
    state = AsyncData(await service.computeStatus());
  }
}

final syncStatusProvider =
    AsyncNotifierProvider<SyncStatusNotifier, CloudSyncState>(
  SyncStatusNotifier.new,
);
