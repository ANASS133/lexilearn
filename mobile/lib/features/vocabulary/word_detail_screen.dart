import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/languages.dart';
import '../../core/models/vocabulary_entry.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/lexical_enrichment_service.dart';
import '../../shared/widgets/language_badge.dart';
import '../../shared/widgets/mastery_signal_meter.dart';
import 'word_form_sheet.dart';

class WordDetailScreen extends ConsumerStatefulWidget {
  const WordDetailScreen({
    super.key,
    required this.entryId,
  });

  final String entryId;

  @override
  ConsumerState<WordDetailScreen> createState() => _WordDetailScreenState();
}

class _WordDetailScreenState extends ConsumerState<WordDetailScreen> {
  bool _isTranslating = false;

  Future<bool> _pronounce(
    BuildContext context,
    String text,
    String langCode,
  ) async {
    final result = await ref.read(ttsServiceProvider).speak(text, langCode);
    if (!result.success && context.mounted && result.message != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result.message!)),
      );
    }
    return result.usedSlow;
  }

  Future<void> _translateWithGemini(VocabularyEntry entry) async {
    if (_isTranslating) return;
    setState(() => _isTranslating = true);
    try {
      final result =
          await ref.read(syncServiceProvider).translateWordDetailed(entry.word);
      if (!mounted) return;
      if (result.isSuccess && result.data != null) {
        final enriched = result.data!;
        final dup = await ref.read(vocabularyProvider.notifier).findDuplicate(
              entry.word,
              enriched.language,
              excludeId: entry.id,
            );
        if (!mounted) return;
        if (dup != null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                '"${entry.word}" already exists in ${SupportedLanguages.byCode(enriched.language).name}.',
              ),
            ),
          );
          return;
        }
        await ref.read(vocabularyProvider.notifier).saveWord(
              existing: entry,
              word: entry.word,
              language: enriched.language,
              translation: enriched.translation,
              translationLanguage: 'ar',
              example: entry.example.isEmpty ? enriched.example : entry.example,
              notes: entry.notes.isEmpty ? enriched.exampleAr : entry.notes,
              sourceUrl: entry.sourceUrl,
              sourceTitle: entry.sourceTitle,
            );
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Translated (${SupportedLanguages.byCode(enriched.language).name} → ${enriched.translation})',
              ),
            ),
          );
        }
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              result.errorMessage ?? 'Gemini translation unavailable.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isTranslating = false);
      }
    }
  }

  Future<void> _confirmDelete(
    BuildContext context,
    VocabularyEntry entry,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete word?'),
        content: Text(
          'Remove "${entry.word}" from your vocabulary? This will also queue the deletion for cloud sync.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true && context.mounted) {
      await ref.read(vocabularyProvider.notifier).deleteWord(entry.id);
      if (context.mounted) {
        Navigator.of(context).pop();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final vocabAsync = ref.watch(vocabularyProvider);
    final entry = vocabAsync.value?.cast<VocabularyEntry?>().firstWhere(
          (e) => e?.id == widget.entryId,
          orElse: () => null,
        );

    if (entry == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Word Details')),
        body: const Center(child: Text('Word not found.')),
      );
    }

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Word Details'),
        actions: [
          IconButton(
            tooltip: 'Edit',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => WordFormSheet.show(context, entry: entry),
          ),
          IconButton(
            tooltip: 'Delete',
            icon: const Icon(Icons.delete_outline_rounded),
            onPressed: () => _confirmDelete(context, entry),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      LanguageBadge(code: entry.language),
                      const SizedBox(width: 8),
                      MasterySignalMeter(
                        state: entry.masteryState,
                        isDifficult: entry.isDifficult,
                      ),
                      const Spacer(),
                      PulsingSpeakerButton(
                        onSpeak: () => _pronounce(
                          context,
                          entry.word,
                          entry.language,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  EditorialWordDisplay(
                    text: entry.word,
                    language: entry.language,
                    centered: false,
                  ),
                  LexicalInsightsStrip(
                    word: entry.word,
                    language: entry.language,
                    centered: false,
                  ),
                  const SizedBox(height: 12),
                  ArabicTranslationText(
                    text: entry.translation,
                    centered: false,
                  ),
                  if (entry.translation.trim().isEmpty) ...[
                    const SizedBox(height: 14),
                    OutlinedButton.icon(
                      onPressed: _isTranslating
                          ? null
                          : () => _translateWithGemini(entry),
                      icon: _isTranslating
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.auto_awesome_rounded, size: 18),
                      label: Text(
                        _isTranslating
                            ? 'Translating...'
                            : 'Translate with Gemini',
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (entry.example.isNotEmpty || entry.notes.isNotEmpty) ...[
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          'Example in Context',
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: scheme.onSurfaceVariant,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const Spacer(),
                        if (entry.example.isNotEmpty)
                          PulsingSpeakerButton(
                            compact: true,
                            onSpeak: () => _pronounce(
                              context,
                              entry.example,
                              entry.language,
                            ),
                          ),
                      ],
                    ),
                    if (entry.example.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        '“${entry.example}”',
                        style: theme.textTheme.bodyLarge?.copyWith(
                          fontStyle: FontStyle.italic,
                          height: 1.45,
                        ),
                      ),
                    ],
                    if (entry.notes.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(
                        entry.notes,
                        textDirection: TextDirection.rtl,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                          height: 1.5,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
          FutureBuilder<LexicalInsights>(
            future: LexicalEnrichmentService.instance.fetchInsights(
              entry.word,
              entry.language,
            ),
            builder: (context, snapshot) {
              final insights = snapshot.data;
              if (insights == null) return const SizedBox.shrink();

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (insights.alternativePronunciations.length > 1) ...[
                    const SizedBox(height: 16),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Alternative Pronunciations',
                              style: theme.textTheme.labelLarge?.copyWith(
                                color: scheme.onSurfaceVariant,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final alt
                                    in insights.alternativePronunciations)
                                  ActionChip(
                                    avatar: Icon(
                                      Icons.volume_up_rounded,
                                      size: 16,
                                      color: scheme.primary,
                                    ),
                                    label: Text(
                                      alt.ipa != null
                                          ? '${alt.label} (${alt.ipa})'
                                          : alt.label,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    onPressed: () async {
                                      final ok = await ref
                                          .read(ttsServiceProvider)
                                          .playAudioUrl(alt.url);
                                      if (!ok && context.mounted) {
                                        _pronounce(
                                          context,
                                          entry.word,
                                          entry.language,
                                        );
                                      }
                                    },
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  if (insights.meanings.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Meanings & Examples',
                              style: theme.textTheme.labelLarge?.copyWith(
                                color: scheme.onSurfaceVariant,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 12),
                            for (final meaning in insights.meanings) ...[
                              if (meaning.partOfSpeech.isNotEmpty)
                                Container(
                                  margin: const EdgeInsets.only(bottom: 8),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: scheme.primary.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    meaning.partOfSpeech.toUpperCase(),
                                    style: TextStyle(
                                      color: scheme.primary,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.6,
                                    ),
                                  ),
                                ),
                              for (int i = 0;
                                  i < meaning.definitions.length;
                                  i++) ...[
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '${i + 1}. ${meaning.definitions[i].definition}',
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                              fontWeight: FontWeight.w600,
                                              height: 1.4,
                                            ),
                                      ),
                                      if (meaning.definitions[i].example !=
                                          null) ...[
                                        const SizedBox(height: 4),
                                        Text(
                                          '“${meaning.definitions[i].example!}”',
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: scheme.onSurfaceVariant,
                                                fontStyle: FontStyle.italic,
                                              ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                              if (meaning != insights.meanings.last)
                                Divider(
                                  height: 18,
                                  color: scheme.outlineVariant,
                                ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                  if (insights.synonyms.isNotEmpty ||
                      insights.antonyms.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (insights.synonyms.isNotEmpty) ...[
                              Text(
                                'Synonyms (tap to add)',
                                style: theme.textTheme.labelLarge?.copyWith(
                                  color: scheme.secondary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final syn in insights.synonyms)
                                    ActionChip(
                                      label: Text(syn),
                                      onPressed: () => WordFormSheet.show(
                                        context,
                                        initialWord: syn,
                                        initialLanguage: entry.language,
                                      ),
                                    ),
                                ],
                              ),
                            ],
                            if (insights.synonyms.isNotEmpty &&
                                insights.antonyms.isNotEmpty)
                              const SizedBox(height: 14),
                            if (insights.antonyms.isNotEmpty) ...[
                              Text(
                                'Antonyms (tap to add)',
                                style: theme.textTheme.labelLarge?.copyWith(
                                  color: scheme.tertiary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final ant in insights.antonyms)
                                    ActionChip(
                                      label: Text(ant),
                                      onPressed: () => WordFormSheet.show(
                                        context,
                                        initialWord: ant,
                                        initialLanguage: entry.language,
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                  if (insights.tatoebaExamples.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'More Sentences (Tatoeba Corpus)',
                              style: theme.textTheme.labelLarge?.copyWith(
                                color: scheme.onSurfaceVariant,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 10),
                            for (final ex in insights.tatoebaExamples) ...[
                              Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            '“${ex.sentence}”',
                                            style: theme.textTheme.bodyMedium
                                                ?.copyWith(
                                                  fontStyle: FontStyle.italic,
                                                ),
                                          ),
                                        ),
                                        PulsingSpeakerButton(
                                          compact: true,
                                          onSpeak: () => _pronounce(
                                            context,
                                            ex.sentence,
                                            entry.language,
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (ex.arabic != null &&
                                        ex.arabic!.isNotEmpty) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        ex.arabic!,
                                        textDirection: TextDirection.rtl,
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                              color: scheme.secondary,
                                              fontWeight: FontWeight.w600,
                                            ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
