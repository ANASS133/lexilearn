import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'core/database/app_database.dart';
import 'core/services/supabase_sync_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  ErrorWidget.builder = (FlutterErrorDetails details) {
    return Material(
      color: const Color(0xFF0F172A),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'LexiLearn encountered an error:\n${details.exceptionAsString()}',
            style: const TextStyle(color: Color(0xFFF1F5F9), fontSize: 14),
            textAlign: TextAlign.center,
          ),
        ),
      ),
    );
  };

  try {
    final settings = await AppDatabase.instance.getSettings();
    await SupabaseSyncService.initialize(
      url: settings.supabaseUrl,
      key: settings.supabaseKey,
    );
  } catch (_) {
    // Never block app launch; user can configure cloud sync in Settings.
  }

  runApp(
    const ProviderScope(
      child: LexiLearnApp(),
    ),
  );
}
