import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/content_direction.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/utils/sentence_end.dart';
import '../../../core/widgets/clearable_selection_area.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/holo_logo.dart';
import '../services/answer_wait.dart';
import 'answer_markdown.dart';
import 'answer_wait_view.dart';
import 'citation_layout.dart';

/// The line under the last message that used an older transcript (Transcribe
/// again keeps the chat): "Transcribed again · Nov 21", and under it that the
/// answers above aren't sent with new questions. [date] is when the next
/// transcript was made; null while it is still being made. Read as one
/// heading.
class TranscribedAgainLine extends StatelessWidget {
  const TranscribedAgainLine({super.key, required this.date});

  final DateTime? date;

  static const note = 'Answers above used the old transcript. New questions won’t see them.';

  /// "Transcribed again · Nov 21" ("Nov 21, 2025" in another year).
  static String label(DateTime? date, {DateTime? now}) {
    if (date == null) return 'Transcribed again';
    final sameYear = date.year == (now ?? DateTime.now()).year;
    return 'Transcribed again · ${DateFormat(sameYear ? 'MMM d' : 'MMM d, y', 'en_US').format(date)}';
  }

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    final line = label(date);
    Widget rule() => Expanded(child: Container(height: 1, color: holo.line));
    return Semantics(
      header: true,
      container: true,
      label: '${line.replaceFirst(' · ', ', ')}. $note',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: HoloSpace.s2),
        child: Column(
          children: [
            // The label wraps (large text) between rules that keep a stub.
            LayoutBuilder(
              builder: (context, box) => Row(
                children: [
                  rule(),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: box.maxWidth * .8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3),
                      child: Text(line, textAlign: TextAlign.center, style: t.secondary),
                    ),
                  ),
                  rule(),
                ],
              ),
            ),
            const SizedBox(height: HoloSpace.s1),
            Text(note, textAlign: TextAlign.center, style: t.caption),
          ],
        ),
      ),
    );
  }
}

/// The user's question: right-aligned, neutral (`raised`, D-R12), radius
/// 20/20/4/20, max 84 % of the width.
class UserBubble extends StatelessWidget {
  const UserBubble({super.key, required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    return Align(
      alignment: Alignment.centerRight,
      child: FractionallySizedBox(
        widthFactor: .84,
        alignment: Alignment.centerRight,
        child: Align(
          alignment: Alignment.centerRight,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4, vertical: HoloSpace.s3),
            decoration: BoxDecoration(
              color: holo.raised,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(20),
                topRight: Radius.circular(20),
                bottomLeft: Radius.circular(20),
                bottomRight: Radius.circular(4),
              ),
            ),
            child: SelectableText(text, textDirection: contentDirection(text), style: holo.textStyles.body.copyWith(height: 1.5)),
          ),
        ),
      ),
    );
  }
}

/// An answer: 28 dp gradient circle with the Voice-bars mark, plain text
/// (no bubble), numbered citation markers after the lines they support, a
/// Sources list, and the "model · stopped · $0.01" line. While streaming the
/// mark thinks, a caret blinks and there are no markers; until the first word
/// it says "Thinking · 24 s" and what the model is thinking ([wait]).
class AiAnswer extends StatelessWidget {
  const AiAnswer({
    super.key,
    required this.text,
    required this.sources,
    required this.onCite,
    this.model,
    this.costUsd,
    this.costUnknown = false,
    this.stopped = false,
    this.streaming = false,
    this.wait,
    this.speakerColors = const {},
    this.onReport,
    this.note,
  });

  final String text;
  final List<CitedLine> sources;
  final ValueChanged<CitedLine> onCite;
  final String? model;
  final double? costUsd;

  /// The model has no price (an OpenAI-compatible model saved without one):
  /// the line says "cost unknown" instead of leaving the cost out.
  final bool costUnknown;
  final bool stopped;
  final bool streaming;

  /// While [streaming]: since when, and the model's thinking.
  final AnswerWait? wait;

  /// Speaker id → colour in order of first appearance (design: Emma blue, Daniel red…).
  final Map<String, Color> speakerColors;

  /// Report this answer ("Report this AI reply"). Shown under a finished,
  /// non-empty answer when given.
  final ValueChanged<BuildContext>? onReport;

  /// A caption under a finished answer, above its sources (Ask across
  /// recordings: "Looked in 3 of 48 recordings").
  final String? note;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    // Stopped before the first word: a quiet "Stopped" instead of the text.
    final empty = !streaming && stopped && text.trim().isEmpty;
    final meta = <String>[
      if (model != null && model!.isNotEmpty) model!,
      if (stopped && !empty) 'stopped',
      if ((costUsd ?? 0) > 0) ApiPricing.formatCost(costUsd!) else if (costUnknown && !streaming) 'cost unknown',
    ].join(' · ');

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 28,
          height: 28,
          margin: const EdgeInsets.only(top: 2),
          decoration: BoxDecoration(gradient: holo.accentGradient, shape: BoxShape.circle),
          alignment: Alignment.center,
          child: HoloLogo(size: 16, color: holo.onGradient, thinking: streaming),
        ),
        const SizedBox(width: HoloSpace.s3),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (streaming)
                _StreamingText(text: text, wait: wait)
              else if (empty)
                Text('Stopped', style: t.secondary.copyWith(color: holo.textSubtle, fontStyle: FontStyle.italic, height: 1.6))
              else
                _CitedText(text: text, sources: sources, onCite: onCite),
              if (!streaming && !empty && note != null) ...[
                const SizedBox(height: HoloSpace.s2),
                Text.rich(HoloType.tabularDigits(note!, t.caption)),
              ],
              if (!streaming && sources.isNotEmpty) ...[
                const SizedBox(height: HoloSpace.s3),
                SourcesList(sources: sources, onCite: onCite, speakerColors: speakerColors),
              ],
              if (!streaming && (meta.isNotEmpty || (onReport != null && !empty))) ...[
                const SizedBox(height: HoloSpace.s1),
                Row(
                  children: [
                    Expanded(child: Text.rich(HoloType.tabularDigits(meta, t.caption))),
                    if (onReport != null && !empty) _ReportLink(onTap: onReport!),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// "Report" under an answer: caption-sized, in a 44 dp target.
class _ReportLink extends StatelessWidget {
  const _ReportLink({required this.onTap});
  final ValueChanged<BuildContext> onTap;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    return Builder(
      builder: (origin) => HoloPressable(
        onTap: () => onTap(origin),
        semanticLabel: 'Report this AI reply',
        focusRadius: HoloRadius.control,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                HoloIcon(HoloIcons.alert, size: 14, color: holo.textSubtle),
                const SizedBox(width: 4),
                Text('Report', style: holo.textStyles.caption.copyWith(color: holo.textSubtle)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StreamingText extends StatefulWidget {
  const _StreamingText({required this.text, required this.wait});
  final String text;
  final AnswerWait? wait;

  @override
  State<_StreamingText> createState() => _StreamingTextState();
}

class _StreamingTextState extends State<_StreamingText> with SingleTickerProviderStateMixin {
  late final AnimationController _blink = AnimationController(vsync: this, duration: const Duration(seconds: 1));

  @override
  void initState() {
    super.initState();
    _blink.repeat();
  }

  @override
  void dispose() {
    _blink.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final style = holo.textStyles.body.copyWith(height: 1.6);
    final reduce = context.reduceMotion;
    final caret = WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      child: AnimatedBuilder(
        animation: _blink,
        builder: (context, _) => Opacity(
          opacity: reduce ? 1 : (_blink.value < .5 ? 1 : 0),
          child: Container(
            width: 2,
            height: 18,
            margin: const EdgeInsets.only(left: 2),
            color: holo.accentInk,
          ),
        ),
      ),
    );
    final isWaiting = widget.text.isEmpty;
    final lines = widget.text.split('\n');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          container: true,
          liveRegion: true,
          child: isWaiting
              ? ThinkingTime(wait: widget.wait, style: style, trailing: caret)
              : AnswerMarkdown(
                  lines: lines,
                  style: style,
                  trailing: (j) => j == lines.length - 1 ? [caret] : const [],
                ),
        ),
        // Outside the live region: a reader hears it only when it goes there.
        if (widget.wait case final wait?) ThinkingText(wait: wait, isShown: isWaiting),
      ],
    );
  }
}

/// The answer's light markdown, one widget per line, with the markers as
/// WidgetSpans after the lines they support (no TapGestureRecognizers to
/// dispose). Selectable, as the plain answer was; Back or a tap outside
/// only clears a selection (QA T8, as on the Summary tab).
class _CitedText extends StatelessWidget {
  const _CitedText({required this.text, required this.sources, required this.onCite});
  final String text;
  final List<CitedLine> sources;
  final ValueChanged<CitedLine> onCite;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final style = holo.textStyles.body.copyWith(height: 1.6);
    final layout = CitationLayout.build(text, sources);
    final byNumber = {for (final s in sources) s.number: s};
    return ClearableSelectionArea(
      child: AnswerMarkdown(
        lines: layout.lines,
        style: style,
        trailing: (j) => [
          for (final n in layout.markersByLine[j] ?? const <int>[])
            if (byNumber[n] case final s?)
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: CitationMarker(source: s, onTap: () => onCite(s)),
              ),
        ],
      ),
    );
  }
}

/// Numbered accent marker: an 18 dp circle (pill past one digit), 3 dp from
/// the word before it, inside a 24 dp hit area.
class CitationMarker extends StatelessWidget {
  const CitationMarker({super.key, required this.source, required this.onTap});
  final CitedLine source;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    return HoloPressable(
      onTap: source.deleted ? null : onTap,
      semanticLabel: source.deleted
          ? 'Source ${source.number}: recording deleted'
          : 'Source ${source.number}: ${source.time}, ${asSentence(source.speaker)} Open in the transcript',
      focusRadius: 12,
      child: SizedBox(
        height: 24,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          // widthFactor 1: content width (a centring Container would fill the line).
          child: Align(
            widthFactor: 1,
            child: Container(
              constraints: const BoxConstraints(minWidth: 18),
              height: 18,
              padding: const EdgeInsets.symmetric(horizontal: 5),
              decoration: BoxDecoration(
                color: holo.accent.withValues(alpha: .16),
                borderRadius: BorderRadius.circular(HoloRadius.pill),
              ),
              child: Align(
                widthFactor: 1,
                child: Text(
                  '${source.number}',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: HoloFonts.body,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: holo.citeInk,
                    fontFeatures: HoloFonts.tabular,
                    height: 1,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Sources" cards: "1 · 1:14 · Daniel" + a one-line quote + the speaker's
/// colour bar. Each card opens the transcript at that line.
class SourcesList extends StatelessWidget {
  const SourcesList({super.key, required this.sources, required this.onCite, this.speakerColors = const {}});
  final Map<String, Color> speakerColors;
  final List<CitedLine> sources;
  final ValueChanged<CitedLine> onCite;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('SOURCES', style: t.sectionLabel),
        const SizedBox(height: HoloSpace.s1),
        for (final s in sources)
          Padding(
            padding: const EdgeInsets.only(bottom: HoloSpace.s1),
            child: _SourceCard(
              source: s,
              onTap: () => onCite(s),
              // Next colour in the order rule for a speaker the map doesn't know (F1).
              color: s.deleted
                  ? context.holo.line
                  : speakerColors[s.colorKey] ?? context.holo.speakerColorAt(speakerColors.length),
            ),
          ),
      ],
    );
  }
}

class _SourceCard extends StatelessWidget {
  const _SourceCard({required this.source, required this.onTap, required this.color});
  final Color color;
  final CitedLine source;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    final color = this.color;
    final title = source.recordingTitle == null ? null : (source.recordingTitle!.trim().isEmpty ? 'Untitled' : source.recordingTitle!);
    // Across recordings: "Weekly sync · 3:59 · Ben"; a deleted one says so.
    final head = source.deleted
        ? 'Recording deleted'
        : [?title, source.time, source.speaker].join(' · ');
    return HoloPressable(
      onTap: source.deleted ? null : onTap,
      semanticLabel: source.deleted
          ? 'Source ${source.number}: recording deleted'
          : 'Source ${source.number}: ${title == null ? '' : '$title, '}${source.time}, ${source.speaker}: ${asSentence(source.text)} Open in the transcript',
      scale: HoloMotionFixes.rowPressScale,
      focusRadius: HoloRadius.control,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(HoloRadius.control),
        child: Container(
          constraints: const BoxConstraints(minHeight: HoloSpace.touchTargetMin),
          padding: const EdgeInsets.fromLTRB(HoloSpace.s3 + 3, HoloSpace.s2, HoloSpace.s3, HoloSpace.s2),
          decoration: BoxDecoration(
            color: holo.surface,
            border: Border(left: BorderSide(color: color, width: 3)),
          ),
          child: Row(
            children: [
              Container(
                constraints: const BoxConstraints(minWidth: 20),
                height: 20,
                padding: const EdgeInsets.symmetric(horizontal: 5),
                decoration: BoxDecoration(
                  color: holo.accent.withValues(alpha: .16),
                  borderRadius: BorderRadius.circular(HoloRadius.pill),
                ),
                alignment: Alignment.center,
                child: Text(
                  '${source.number}',
                  style: TextStyle(fontFamily: HoloFonts.body, fontSize: 11, fontWeight: FontWeight.w700, color: holo.citeInk, height: 1),
                ),
              ),
              const SizedBox(width: HoloSpace.s3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text.rich(
                      HoloType.tabularDigits(head, t.caption.copyWith(color: holo.textMuted, fontWeight: FontWeight.w600)),
                      // 2 lines: at large text the time and speaker wrap
                      // under a long title instead of being cut off.
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (!source.deleted)
                      Text('“${source.text.trim()}”', style: t.secondary.copyWith(color: holo.text), maxLines: 1, overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A new message rises once (12 px over 300 ms) when it is first shown.
class RiseIn extends StatefulWidget {
  const RiseIn({super.key, required this.child, this.enabled = true});
  final Widget child;
  final bool enabled;

  @override
  State<RiseIn> createState() => _RiseInState();
}

class _RiseInState extends State<RiseIn> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: HoloMotion.m);

  @override
  void initState() {
    super.initState();
    if (widget.enabled) {
      _c.forward();
    } else {
      _c.value = 1;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (context.reduceMotion) return widget.child;
    final a = CurvedAnimation(parent: _c, curve: HoloMotion.out);
    return FadeTransition(
      opacity: a,
      child: AnimatedBuilder(
        animation: a,
        builder: (context, child) => Transform.translate(offset: Offset(0, 12 * (1 - a.value)), child: child),
        child: widget.child,
      ),
    );
  }
}
