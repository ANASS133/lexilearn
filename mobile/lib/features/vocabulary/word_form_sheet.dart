import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/languages.dart';
import '../../core/models/vocabulary_entry.dart';
import '../../core/providers/app_providers.dart';
import '../../core/utils/text_normalizer.dart';

/// Modal sheet for creating or editing a vocabulary entry with duplicate detection.
class WordFormSheet extends ConsumerStatefulWidget {
  const WordFormSheet({
    super.key,
    this.initialEntry,
    this.initialLanguage,
    this.initialWord,
  });

  final VocabularyEntry? initialEntry;
  final String? initialLanguage;
  final String? initialWord;

  static Future<VocabularyEntry?> show(
    BuildContext context, {
    VocabularyEntry? entry,
    String? initialLanguage,
    String? initialWord,
  }) {
    return showModalBottomSheet<VocabularyEntry>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => WordFormSheet(
        initialEntry: entry,
        initialLanguage: initialLanguage,
        initialWord: initialWord,
      ),
    );
  }

  @override
  ConsumerState<WordFormSheet> createState() => _WordFormSheetState();
}

class _WordFormSheetState extends ConsumerState<WordFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _wordController;
  late final TextEditingController _translationController;
  late final TextEditingController _exampleController;
  late final TextEditingController _notesController;
  late final TextEditingController _sourceUrlController;
  late final TextEditingController _sourceTitleController;

  late VocabularyEntry? _editingEntry;
  late String _language;
  late String _translationLanguage;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _editingEntry = widget.initialEntry;
    final settings = ref.read(settingsProvider).value;

    _language = _editingEntry?.language ??
        widget.initialLanguage ??
        settings?.defaultLearningLanguage ??
        'en';
    _translationLanguage = _editingEntry?.translationLanguage ?? 'ar';

    _wordController = TextEditingController(
      text: _editingEntry?.word ?? widget.initialWord ?? '',
    );
    _translationController =
        TextEditingController(text: _editingEntry?.translation ?? '');
    _exampleController =
        TextEditingController(text: _editingEntry?.example ?? '');
    _notesController = TextEditingController(text: _editingEntry?.notes ?? '');
    _sourceUrlController =
        TextEditingController(text: _editingEntry?.sourceUrl ?? '');
    _sourceTitleController =
        TextEditingController(text: _editingEntry?.sourceTitle ?? '');
  }

  @override
  void dispose() {
    _wordController.dispose();
    _translationController.dispose();
    _exampleController.dispose();
    _notesController.dispose();
    _sourceUrlController.dispose();
    _sourceTitleController.dispose();
    super.dispose();
  }

  void _loadExistingForEdit(VocabularyEntry existing) {
    setState(() {
      _editingEntry = existing;
      _language = existing.language;
      _translationLanguage = existing.translationLanguage;
      _wordController.text = existing.word;
      _translationController.text = existing.translation;
      _exampleController.text = existing.example;
      _notesController.text = existing.notes;
      _sourceUrlController.text = existing.sourceUrl;
      _sourceTitleController.text = existing.sourceTitle;
    });
  }

  static const Set<String> _frWords = {
    'bonjour', 'bonsoir', 'salut', 'merci', 'pardon', 'oui', 'non',
    'cependant', 'néanmoins', 'beaucoup', 'toujours', 'jamais', 'pourquoi',
    'comment', 'quand', 'avec', 'sans', 'dans', 'pour', 'mais', 'donc',
    'alors', 'encore', 'aussi', 'bien', 'très', 'petit', 'grand', 'beau',
    'belle', 'nouveau', 'maison', 'temps', 'monde', 'livre', 'ami', 'amie',
    'eau', 'jour', 'nuit', 'parler', 'manger', 'aller', 'faire', 'savoir',
    'pouvoir', 'vouloir', 'prendre', 'voir', 'venir', 'être', 'avoir',
  };

  static const Set<String> _deWords = {
    'hallo', 'danke', 'bitte', 'entscheidung', 'trotzdem', 'guten', 'morgen',
    'abend', 'nacht', 'schön', 'sehr', 'nicht', 'auch', 'aber', 'oder',
    'und', 'der', 'die', 'das', 'ein', 'eine', 'ich', 'wir', 'haben',
    'sein', 'werden', 'lernen', 'arbeit', 'zeit', 'welt', 'haus', 'buch',
    'freund', 'wasser',
  };

  static const Set<String> _enWords = {
    'hello', 'thanks', 'please', 'however', 'nevertheless', 'although',
    'because', 'through', 'thought', 'would', 'could', 'should', 'about',
    'their', 'there', 'where', 'which', 'while', 'beautiful', 'lasting',
    'knowledge', 'world', 'water', 'house', 'book', 'friend', 'time', 'work',
    'learn', 'speak', 'understand', 'always', 'never', 'very', 'good',
    'great', 'small', 'large', 'the', 'and', 'with', 'this', 'that', 'from',
    'have',
  };

  ({String language, bool confident}) _detectFallbackLanguage(
    String word,
    String fallback,
  ) {
    final lower = word.toLowerCase();
    final tokens = lower
        .split(RegExp(r'[^a-zàâçéèêëîïôùûüœæäöß]+'))
        .where((t) => t.isNotEmpty)
        .toList();

    final scores = <String, int>{'en': 0, 'fr': 0, 'de': 0};

    if (RegExp(r'[äöüß]').hasMatch(lower)) scores['de'] = scores['de']! + 5;
    if (RegExp(r'[éèêëàâçîïôùûüœæ]').hasMatch(lower)) {
      scores['fr'] = scores['fr']! + 5;
    }
    if (RegExp(r"^(l'|d'|qu'|j'|n'|s'|c'|m'|t')").hasMatch(lower)) {
      scores['fr'] = scores['fr']! + 4;
    }

    for (final t in tokens) {
      if (_frWords.contains(t)) scores['fr'] = scores['fr']! + 4;
      if (_deWords.contains(t)) scores['de'] = scores['de']! + 4;
      if (_enWords.contains(t)) scores['en'] = scores['en']! + 4;

      if (RegExp(r'(ung|heit|keit|schaft|chen|lein|lich|isch|ieren)$')
          .hasMatch(t)) {
        scores['de'] = scores['de']! + 3;
      }
      if (RegExp(
              r'(ment|tion|sion|eux|euse|oir|oire|eau|eaux|ette|ique|isme|iste|age|ier|ière)$')
          .hasMatch(t)) {
        scores['fr'] = scores['fr']! + 2;
      }
      if (RegExp(r'(ing|ness|less|ful)$').hasMatch(t)) {
        scores['en'] = scores['en']! + 2;
      }
    }

    if (lower.contains('th') ||
        lower.contains('wh') ||
        lower.contains('igh') ||
        lower.contains('ough')) {
      scores['en'] = scores['en']! + 2;
    }

    final ranked = scores.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final best = ranked[0];
    final second = ranked[1];
    if (best.value > 0 && best.value > second.value) {
      return (language: best.key, confident: true);
    }

    final safeFallback =
        SupportedLanguages.isLearningLanguage(fallback) ? fallback : 'en';
    return (language: safeFallback, confident: false);
  }

  Future<void> _submit() async {
    if (_isSaving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() => _isSaving = true);
    try {
      final isEditing = _editingEntry != null;
      final cleanedWord = TextNormalizer.cleanWord(_wordController.text);
      String effectiveLanguage = _language;
      String effectiveTranslation = _translationController.text.trim();
      String effectiveTranslationLang = _translationLanguage;
      String effectiveExample = _exampleController.text.trim();
      String effectiveNotes = _notesController.text.trim();
      bool translatedWithGemini = false;
      bool languageUncertain = false;
      String? geminiError;

      if (!isEditing) {
        effectiveTranslation = '';
        effectiveTranslationLang = 'ar';
        effectiveExample = '';
        effectiveNotes = '';

        final result =
            await ref.read(syncServiceProvider).translateWordDetailed(cleanedWord);
        if (result.isSuccess && result.data != null) {
          final enriched = result.data!;
          effectiveLanguage = enriched.language;
          effectiveTranslation = enriched.translation;
          effectiveTranslationLang = 'ar';
          effectiveExample = enriched.example;
          effectiveNotes = enriched.exampleAr;
          translatedWithGemini = true;
        } else {
          final fallback = _detectFallbackLanguage(
            cleanedWord,
            widget.initialLanguage ?? _language,
          );
          effectiveLanguage = fallback.language;
          languageUncertain = !fallback.confident;
          geminiError = result.errorMessage ?? 'Gemini translation failed.';
        }
      }

      final notifier = ref.read(vocabularyProvider.notifier);
      final duplicate = await notifier.findDuplicate(
        cleanedWord,
        effectiveLanguage,
        excludeId: _editingEntry?.id,
      );

      if (duplicate != null && mounted) {
        setState(() => _isSaving = false);
        final shouldEdit = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Duplicate word detected'),
            content: Text(
              '"${duplicate.word}" (${SupportedLanguages.byCode(duplicate.language).name}) '
              'is already in your vocabulary.\n\nWould you like to edit the existing entry instead?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Edit Existing'),
              ),
            ],
          ),
        );
        if (shouldEdit == true) {
          _loadExistingForEdit(duplicate);
        }
        return;
      }

      final saved = await notifier.saveWord(
        existing: _editingEntry,
        word: cleanedWord,
        language: effectiveLanguage,
        translation: effectiveTranslation,
        translationLanguage: effectiveTranslationLang,
        example: effectiveExample,
        notes: effectiveNotes,
        sourceUrl: isEditing ? _sourceUrlController.text : '',
        sourceTitle: isEditing ? _sourceTitleController.text : '',
      );

      if (mounted) {
        final messenger = ScaffoldMessenger.of(context);
        Navigator.of(context).pop(saved);
        final String message;
        if (isEditing) {
          message = 'Updated "${saved.word}".';
        } else if (translatedWithGemini) {
          final langName = SupportedLanguages.byCode(saved.language).name;
          message = 'Added "${saved.word}" ($langName → ${saved.translation})';
        } else if (languageUncertain) {
          message =
              'Saved "${saved.word}" as draft (language uncertain) — $geminiError Edit entry to verify.';
        } else {
          final langName = SupportedLanguages.byCode(saved.language).name;
          message =
              'Saved "${saved.word}" as draft ($langName) — $geminiError';
        }
        messenger.showSnackBar(SnackBar(content: Text(message)));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save word: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = _editingEntry != null;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, bottomInset + 20),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            key: ValueKey(_editingEntry?.id ?? 'new'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                isEditing ? 'Edit Vocabulary Word' : 'Add Vocabulary Word',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _wordController,
                autofocus: !isEditing,
                enabled: !_isSaving,
                textInputAction:
                    isEditing ? TextInputAction.next : TextInputAction.done,
                onFieldSubmitted: isEditing ? null : (_) => _submit(),
                decoration: InputDecoration(
                  labelText: isEditing
                      ? 'Word or expression *'
                      : 'Word or expression',
                  hintText:
                      isEditing ? 'e.g. Nevertheless' : 'e.g. Entscheidung',
                ),
                validator: TextNormalizer.validateWord,
              ),
              if (isEditing) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: _language,
                        isExpanded: true,
                        decoration:
                            const InputDecoration(labelText: 'Language'),
                        items: SupportedLanguages.learning
                            .map(
                              (l) => DropdownMenuItem(
                                value: l.code,
                                child: Text('${l.name} (${l.code.toUpperCase()})'),
                              ),
                            )
                            .toList(),
                        onChanged: (value) {
                          if (value != null) setState(() => _language = value);
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: _translationLanguage,
                        isExpanded: true,
                        decoration:
                            const InputDecoration(labelText: 'Translate to'),
                        items: SupportedLanguages.translationTargets
                            .map(
                              (l) => DropdownMenuItem(
                                value: l.code,
                                child: Text('${l.name} (${l.code.toUpperCase()})'),
                              ),
                            )
                            .toList(),
                        onChanged: (value) {
                          if (value != null) {
                            setState(() => _translationLanguage = value);
                          }
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _translationController,
                  textInputAction: TextInputAction.next,
                  maxLength: 2000,
                  decoration: const InputDecoration(
                    labelText: 'Translation',
                    hintText: 'e.g. Néanmoins',
                    counterText: '',
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _exampleController,
                  maxLines: 2,
                  maxLength: 5000,
                  decoration: const InputDecoration(
                    labelText: 'Example sentence',
                    hintText: 'Context sentence where you encountered this word',
                    counterText: '',
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _notesController,
                  maxLines: 2,
                  maxLength: 5000,
                  decoration: const InputDecoration(
                    labelText: 'Arabic example translation / Notes',
                    hintText: 'Arabic translation of the example sentence',
                    counterText: '',
                  ),
                ),
              ],
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _isSaving ? null : _submit,
                icon: _isSaving
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Theme.of(context).colorScheme.onPrimary,
                        ),
                      )
                    : Icon(
                        isEditing ? Icons.check_rounded : Icons.add_rounded,
                      ),
                label: Text(
                  _isSaving
                      ? (isEditing ? 'Saving...' : 'Adding...')
                      : (isEditing ? 'Save Changes' : 'Add to Vocabulary'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
