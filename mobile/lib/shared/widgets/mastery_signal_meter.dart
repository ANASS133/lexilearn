import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/models/vocabulary_entry.dart';
import '../../core/services/lexical_enrichment_service.dart';

/// 4-bar visual signal meter representing a word's evidence-based memory stage:
/// - 1 bar: New
/// - 2 bars: Learning
/// - 3 bars: Reviewing
/// - 4 glowing emerald bars: Mature
class MasterySignalMeter extends StatelessWidget {
  const MasterySignalMeter({
    super.key,
    required this.state,
    this.isDifficult = false,
    this.showLabel = true,
  });

  final WordMasteryState state;
  final bool isDifficult;
  final bool showLabel;

  int get _activeBars => switch (state) {
    WordMasteryState.newWord => 1,
    WordMasteryState.learning => 2,
    WordMasteryState.reviewing => 3,
    WordMasteryState.mature => 4,
  };

  Color _colorFor(ColorScheme scheme) {
    if (isDifficult) return const Color(0xFFFB923C);
    return switch (state) {
      WordMasteryState.newWord => scheme.onSurfaceVariant,
      WordMasteryState.learning => scheme.tertiary,
      WordMasteryState.reviewing => scheme.primary,
      WordMasteryState.mature => scheme.secondary,
    };
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final activeColor = _colorFor(scheme);
    final inactiveColor = scheme.outline.withValues(alpha: 0.35);
    final bars = _activeBars;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: activeColor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: activeColor.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: List.generate(4, (idx) {
              final isLit = idx < bars;
              final height = 5.0 + (idx * 2.5);
              return Container(
                width: 3,
                height: height,
                margin: const EdgeInsets.only(right: 2),
                decoration: BoxDecoration(
                  color: isLit ? activeColor : inactiveColor,
                  borderRadius: BorderRadius.circular(2),
                ),
              );
            }),
          ),
          if (showLabel) ...[
            const SizedBox(width: 5),
            Text(
              isDifficult ? 'Weak' : state.label,
              style: TextStyle(
                color: activeColor,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Adaptive word or sentence display block:
/// - Single words / short phrases render in bold display typography.
/// - Long sentences (4+ words or 38+ chars) render in an Editorial Quote Card
///   with a language-colored accent bar on the left.
class EditorialWordDisplay extends StatelessWidget {
  const EditorialWordDisplay({
    super.key,
    required this.text,
    required this.language,
    this.centered = true,
  });

  final String text;
  final String language;
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = LexiTheme.languageAccent(language, isDark: isDark);
    final isSentence = LexiTheme.isSentenceEntry(text);

    if (!isSentence) {
      return Text(
        text,
        textAlign: centered ? TextAlign.center : TextAlign.start,
        style: theme.textTheme.headlineLarge?.copyWith(
          fontWeight: FontWeight.w800,
          letterSpacing: -0.6,
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border(
          left: BorderSide(color: accent, width: 4),
        ),
      ),
      child: Text(
        text,
        textAlign: TextAlign.start,
        style: theme.textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w700,
          height: 1.45,
          letterSpacing: -0.2,
        ),
      ),
    );
  }
}

/// Polished Arabic translation text with clear calligraphic line-height
/// and larger readable script sizing.
class ArabicTranslationText extends StatelessWidget {
  const ArabicTranslationText({
    super.key,
    required this.text,
    this.large = true,
    this.centered = true,
  });

  final String text;
  final bool large;
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hasText = text.trim().isNotEmpty;

    return Text(
      hasText ? text : 'No Arabic translation saved yet',
      textDirection: TextDirection.rtl,
      textAlign: centered ? TextAlign.center : TextAlign.start,
      style: (large
              ? theme.textTheme.headlineSmall
              : theme.textTheme.titleMedium)
          ?.copyWith(
            color: hasText ? scheme.secondary : scheme.onSurfaceVariant,
            fontWeight: FontWeight.w700,
            height: 1.55,
          ),
    );
  }
}

/// Interactive speaker button that pulses while speaking and displays a
/// `0.7x` slow-articulation badge when tapped twice within 4 seconds.
class PulsingSpeakerButton extends StatefulWidget {
  const PulsingSpeakerButton({
    super.key,
    required this.onSpeak,
    this.compact = false,
  });

  final Future<bool> Function() onSpeak;
  final bool compact;

  @override
  State<PulsingSpeakerButton> createState() => _PulsingSpeakerButtonState();
}

class _PulsingSpeakerButtonState extends State<PulsingSpeakerButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _usedSlow = false;
  bool _active = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _trigger() async {
    HapticFeedback.selectionClick();
    setState(() => _active = true);
    _controller.repeat(reverse: true);
    try {
      final slow = await widget.onSpeak();
      if (mounted) {
        setState(() => _usedSlow = slow);
      }
      await Future<void>.delayed(const Duration(milliseconds: 650));
    } finally {
      if (mounted) {
        _controller.stop();
        _controller.reset();
        setState(() => _active = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ScaleTransition(
          scale: Tween<double>(begin: 1.0, end: 1.14).animate(
            CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
          ),
          child: widget.compact
              ? IconButton(
                  tooltip: 'Pronounce (tap twice for slow 0.7x)',
                  onPressed: _trigger,
                  icon: Icon(
                    _active
                        ? Icons.graphic_eq_rounded
                        : Icons.volume_up_rounded,
                    color: _active ? scheme.primary : null,
                  ),
                )
              : IconButton.filledTonal(
                  tooltip: 'Pronounce (tap twice for slow 0.7x)',
                  onPressed: _trigger,
                  icon: Icon(
                    _active
                        ? Icons.graphic_eq_rounded
                        : Icons.volume_up_rounded,
                  ),
                ),
        ),
        if (_usedSlow)
          Container(
            margin: const EdgeInsets.only(left: 4),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: scheme.tertiary.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              '0.7x',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: scheme.tertiary,
              ),
            ),
          ),
      ],
    );
  }
}

/// Automatically fetches and renders IPA phonetic transcription, grammatical
/// gender/article badge (`der/die/das`, `le/la`), part-of-speech tag, and a
/// `Human Audio` indicator for a word.
class LexicalInsightsStrip extends StatefulWidget {
  const LexicalInsightsStrip({
    super.key,
    required this.word,
    required this.language,
    this.centered = true,
  });

  final String word;
  final String language;
  final bool centered;

  @override
  State<LexicalInsightsStrip> createState() => _LexicalInsightsStripState();
}

class _LexicalInsightsStripState extends State<LexicalInsightsStrip> {
  Future<LexicalInsights>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant LexicalInsightsStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.word != widget.word ||
        oldWidget.language != widget.language) {
      _load();
    }
  }

  void _load() {
    _future = LexicalEnrichmentService.instance.fetchInsights(
      widget.word,
      widget.language,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FutureBuilder<LexicalInsights>(
      future: _future,
      builder: (context, snapshot) {
        final data = snapshot.data;
        if (data == null || !data.hasAnyData) {
          return const SizedBox.shrink();
        }
        final chips = <Widget>[];
        if (data.ipa != null && data.ipa!.isNotEmpty) {
          chips.add(
            _InsightPill(
              label: data.ipa!,
              color: scheme.primary,
              icon: Icons.record_voice_over_rounded,
            ),
          );
        }
        if (data.genderOrArticle != null && data.genderOrArticle!.isNotEmpty) {
          chips.add(
            _InsightPill(
              label: data.genderOrArticle!,
              color: scheme.tertiary,
              icon: Icons.label_outline_rounded,
            ),
          );
        }
        if (data.partOfSpeech != null && data.partOfSpeech!.isNotEmpty) {
          chips.add(
            _InsightPill(
              label: data.partOfSpeech!,
              color: scheme.onSurfaceVariant,
            ),
          );
        }
        if (data.humanAudioUrl != null && data.humanAudioUrl!.isNotEmpty) {
          chips.add(
            _InsightPill(
              label: 'Human Audio',
              color: scheme.secondary,
              icon: Icons.verified_rounded,
            ),
          );
        }
        if (chips.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            alignment: widget.centered
                ? WrapAlignment.center
                : WrapAlignment.start,
            children: chips,
          ),
        );
      },
    );
  }
}

class _InsightPill extends StatelessWidget {
  const _InsightPill({
    required this.label,
    required this.color,
    this.icon,
  });

  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}
