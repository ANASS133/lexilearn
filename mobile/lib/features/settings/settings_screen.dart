import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/languages.dart';
import '../../core/models/app_settings.dart';
import '../../core/providers/app_providers.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  Future<void> _showCustomGoalDialog(
    BuildContext context,
    WidgetRef ref,
    int currentGoal,
  ) async {
    final controller = TextEditingController(text: '$currentGoal');
    final result = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Custom Daily Goal'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Reviews per day',
            hintText: 'e.g. 25',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final parsed = int.tryParse(controller.text.trim());
              if (parsed != null && parsed > 0) {
                Navigator.of(ctx).pop(parsed);
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result != null) {
      await ref.read(settingsProvider.notifier).setDailyGoal(result);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider).value ?? const AppSettings();
    final vocabList = ref.watch(vocabularyProvider).value ?? [];
    final vocabCount = vocabList.length;

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _SectionHeader(title: 'Appearance'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Theme',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 10),
                  SegmentedButton<ThemeMode>(
                    segments: const [
                      ButtonSegment(
                        value: ThemeMode.dark,
                        label: Text('Dark'),
                        icon: Icon(Icons.dark_mode_rounded),
                      ),
                      ButtonSegment(
                        value: ThemeMode.light,
                        label: Text('Light'),
                        icon: Icon(Icons.light_mode_rounded),
                      ),
                      ButtonSegment(
                        value: ThemeMode.system,
                        label: Text('System'),
                        icon: Icon(Icons.brightness_auto_rounded),
                      ),
                    ],
                    selected: {settings.themeMode},
                    onSelectionChanged: (sel) {
                      ref
                          .read(settingsProvider.notifier)
                          .setThemeMode(sel.first);
                    },
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),
          _SectionHeader(title: 'Learning & Daily Goal'),
          Card(
            child: Column(
              children: [
                ListTile(
                  title: const Text('Default learning language'),
                  trailing: DropdownButton<String>(
                    value: settings.defaultLearningLanguage,
                    underline: const SizedBox.shrink(),
                    items: SupportedLanguages.learning
                        .map(
                          (l) => DropdownMenuItem(
                            value: l.code,
                            child: Text(l.name),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) {
                        ref
                            .read(settingsProvider.notifier)
                            .setDefaultLearningLanguage(v);
                      }
                    },
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  title: const Text('Preferred translation language'),
                  trailing: DropdownButton<String>(
                    value: settings.preferredTranslationLanguage,
                    underline: const SizedBox.shrink(),
                    items: SupportedLanguages.translationTargets
                        .map(
                          (l) => DropdownMenuItem(
                            value: l.code,
                            child: Text(l.name),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) {
                        ref
                            .read(settingsProvider.notifier)
                            .setPreferredTranslationLanguage(v);
                      }
                    },
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Daily review target',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                          Text(
                            '${settings.dailyGoal} words',
                            style: TextStyle(
                              color: scheme.primary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final preset in [10, 20, 30])
                            ChoiceChip(
                              label: Text('$preset'),
                              selected: settings.dailyGoal == preset,
                              onSelected: (_) => ref
                                  .read(settingsProvider.notifier)
                                  .setDailyGoal(preset),
                            ),
                          ActionChip(
                            label: const Text('Custom'),
                            onPressed: () => _showCustomGoalDialog(
                              context,
                              ref,
                              settings.dailyGoal,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          _SectionHeader(title: 'Pronunciation'),
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  title: const Text('Auto-play on flashcards'),
                  subtitle: const Text(
                    'Pronounce the word automatically when a new card appears',
                  ),
                  value: settings.autoPlayPronunciation,
                  onChanged: (val) => ref
                      .read(settingsProvider.notifier)
                      .setAutoPlayPronunciation(val),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('Speech rate'),
                          Text(settings.speechRate.toStringAsFixed(2)),
                        ],
                      ),
                      Slider(
                        value: settings.speechRate,
                        min: 0.25,
                        max: 0.85,
                        divisions: 12,
                        onChanged: (v) => ref
                            .read(settingsProvider.notifier)
                            .setSpeechRate(v),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          _SectionHeader(title: 'Storage & About'),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.storage_rounded),
                  title: const Text('Local vocabulary entries'),
                  trailing: Text(
                    '$vocabCount',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                const Divider(height: 1),
                const ListTile(
                  leading: Icon(Icons.info_outline_rounded),
                  title: Text('LexiLearn Mobile'),
                  subtitle: Text('v1.0.1 • Offline-first SQLite + SM-2'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.w700,
            ),
      ),
    );
  }
}
