import 'package:material_ui/material_ui.dart';

/// Persisted local application preferences.
class AppSettings {
  static const String defaultSupabaseUrl =
      'https://jmrmeeybsfjvwlpwzknb.supabase.co';
  static const String defaultSupabaseKey =
      'sb_publishable_YAahQmRPMP1Cm3AdrRYaFw_4Ho3tmOA';

  const AppSettings({
    this.themeMode = ThemeMode.dark,
    this.defaultLearningLanguage = 'en',
    this.preferredTranslationLanguage = 'ar',
    this.dailyGoal = 20,
    this.speechRate = 0.52,
    this.autoPlayPronunciation = true,
    this.lastSyncedAt,
    this.supabaseUrl = defaultSupabaseUrl,
    this.supabaseKey = defaultSupabaseKey,
  });

  final ThemeMode themeMode;
  final String defaultLearningLanguage;
  final String preferredTranslationLanguage;
  final int dailyGoal;
  final double speechRate;
  final bool autoPlayPronunciation;
  final DateTime? lastSyncedAt;
  final String supabaseUrl;
  final String supabaseKey;

  AppSettings copyWith({
    ThemeMode? themeMode,
    String? defaultLearningLanguage,
    String? preferredTranslationLanguage,
    int? dailyGoal,
    double? speechRate,
    bool? autoPlayPronunciation,
    DateTime? lastSyncedAt,
    String? supabaseUrl,
    String? supabaseKey,
  }) {
    return AppSettings(
      themeMode: themeMode ?? this.themeMode,
      defaultLearningLanguage:
          defaultLearningLanguage ?? this.defaultLearningLanguage,
      preferredTranslationLanguage:
          preferredTranslationLanguage ?? this.preferredTranslationLanguage,
      dailyGoal: dailyGoal ?? this.dailyGoal,
      speechRate: speechRate ?? this.speechRate,
      autoPlayPronunciation:
          autoPlayPronunciation ?? this.autoPlayPronunciation,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      supabaseUrl: supabaseUrl ?? this.supabaseUrl,
      supabaseKey: supabaseKey ?? this.supabaseKey,
    );
  }
}
