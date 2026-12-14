import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/app_settings.dart';
import '../core/models/review_log.dart';
import '../core/providers/app_providers.dart';
import '../core/services/home_widget_service.dart';
import '../features/dashboard/dashboard_screen.dart';
import '../features/flashcards/flashcard_session_screen.dart';
import '../features/practice/practice_screen.dart';
import '../features/statistics/statistics_screen.dart';
import '../features/vocabulary/vocabulary_screen.dart';
import '../features/vocabulary/word_detail_screen.dart';
import '../features/vocabulary/word_form_sheet.dart';

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell>
    with WidgetsBindingObserver {
  static const MethodChannel _nativeChannel = MethodChannel('lexilearn/native');
  Timer? _syncTimer;

  static const List<Widget> _pages = [
    DashboardScreen(),
    VocabularyScreen(),
    PracticeScreen(),
    StatisticsScreen(),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _setupNativeTextCapture();
    Future.microtask(_triggerBackgroundSync);
    _syncTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _triggerBackgroundSync(),
    );
  }

  void _setupNativeTextCapture() {
    if (kIsWeb) return;
    _nativeChannel.setMethodCallHandler((call) async {
      if (call.method == 'onTextCaptured') {
        final text = (call.arguments as String?)?.trim();
        if (text != null && text.isNotEmpty) {
          _openCaptureSheet(text);
        }
      } else if (call.method == 'onWidgetAction') {
        final args = call.arguments;
        if (args is Map) {
          _handleWidgetAction(
            (args['action'] as String?)?.trim() ?? '',
            (args['wordId'] as String?)?.trim(),
          );
        }
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        final initialText = await _nativeChannel.invokeMethod<String>(
          'consumeCapturedText',
        );
        if (initialText != null && initialText.trim().isNotEmpty) {
          _openCaptureSheet(initialText.trim());
        }
      } catch (_) {}
      try {
        final widgetAction = await _nativeChannel.invokeMethod<Map>(
          'consumeWidgetAction',
        );
        if (widgetAction != null) {
          _handleWidgetAction(
            (widgetAction['action'] as String?)?.trim() ?? '',
            (widgetAction['wordId'] as String?)?.trim(),
          );
        }
      } catch (_) {}
      _pushHomeWidgetSnapshot();
    });
  }

  void _handleWidgetAction(String action, String? wordId) {
    if (!mounted || action.isEmpty) return;
    if (action == 'open_word' && wordId != null && wordId.isNotEmpty) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => WordDetailScreen(entryId: wordId),
        ),
      );
    } else if (action == 'start_session') {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => FlashcardSessionScreen(
            languageFilter: ref.read(selectedLanguageProvider),
          ),
        ),
      );
    }
  }

  void _pushHomeWidgetSnapshot() {
    if (!mounted || kIsWeb) return;
    final vocab = ref.read(vocabularyProvider).value;
    if (vocab == null) return;
    final logs = ref.read(reviewLogsProvider).value ?? const <ReviewLog>[];
    final settings = ref.read(settingsProvider).value ?? const AppSettings();
    final todayReviews = ref.read(todayReviewCountProvider).value ?? 0;
    final scheduler = ref.read(spacedRepetitionProvider);
    unawaited(
      HomeWidgetService.sync(
        allEntries: vocab,
        reviewLogs: logs,
        settings: settings,
        todayReviews: todayReviews,
        scheduler: scheduler,
      ),
    );
  }

  void _openCaptureSheet(String capturedText) {
    if (!mounted) return;
    WordFormSheet.show(
      context,
      initialWord: capturedText,
      initialLanguage: ref.read(selectedLanguageProvider),
    );
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _triggerBackgroundSync();
    }
  }

  void _triggerBackgroundSync() {
    if (!mounted) return;
    ref.read(syncStatusProvider.notifier).syncNow();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(vocabularyProvider, (_, _) => _pushHomeWidgetSnapshot());
    ref.listen(todayReviewCountProvider, (_, _) => _pushHomeWidgetSnapshot());
    ref.listen(reviewLogsProvider, (_, _) => _pushHomeWidgetSnapshot());
    ref.listen(settingsProvider, (_, _) => _pushHomeWidgetSnapshot());

    final rawIndex = ref.watch(navigationIndexProvider);
    final currentIndex = rawIndex.clamp(0, _pages.length - 1);
    final isWide = MediaQuery.sizeOf(context).width >= 720;

    if (isWide) {
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: currentIndex,
              onDestinationSelected: (idx) =>
                  ref.read(navigationIndexProvider.notifier).setIndex(idx),
              labelType: NavigationRailLabelType.all,
              leading: const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Icon(Icons.auto_stories_rounded, size: 28),
              ),
              destinations: const [
                NavigationRailDestination(
                  icon: Icon(Icons.home_outlined),
                  selectedIcon: Icon(Icons.home_rounded),
                  label: Text('Learn'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.menu_book_outlined),
                  selectedIcon: Icon(Icons.menu_book_rounded),
                  label: Text('Vocabulary'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.school_outlined),
                  selectedIcon: Icon(Icons.school_rounded),
                  label: Text('Practice'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.bar_chart_outlined),
                  selectedIcon: Icon(Icons.bar_chart_rounded),
                  label: Text('Mastery'),
                ),
              ],
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: IndexedStack(index: currentIndex, children: _pages),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      body: IndexedStack(index: currentIndex, children: _pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: currentIndex,
        onDestinationSelected: (idx) =>
            ref.read(navigationIndexProvider.notifier).setIndex(idx),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home_rounded),
            label: 'Learn',
          ),
          NavigationDestination(
            icon: Icon(Icons.menu_book_outlined),
            selectedIcon: Icon(Icons.menu_book_rounded),
            label: 'Vocabulary',
          ),
          NavigationDestination(
            icon: Icon(Icons.school_outlined),
            selectedIcon: Icon(Icons.school_rounded),
            label: 'Practice',
          ),
          NavigationDestination(
            icon: Icon(Icons.bar_chart_outlined),
            selectedIcon: Icon(Icons.bar_chart_rounded),
            label: 'Mastery',
          ),
        ],
      ),
    );
  }
}
