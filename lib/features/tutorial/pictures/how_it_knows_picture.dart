// Help picture under Name speakers › "How it knows who’s who" (D3, HANDOFF
// §6.16, the design's HELP_FIGS.how): Sarah’s and Mike’s short clips and
// the recording go in, "AI listens", and the transcript comes back named:
// Sarah, Mike, and Speaker A (someone not saved). No model names, no gaps
// between clips, nothing per provider: it's true for every provider. A
// still, in theme colours; the speaker colours are the demos' (Mike 0,
// Sarah 1, the third voice 2).
//
// A picture, like a demo: its text doesn't grow with the system text size
// (the tip above it carries the words), and screen readers hear [semantics].

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/holo_logo.dart';
import '../../transcription/widgets/recording_trays.dart' show SpeakerAvatar;

class HowItKnowsPicture extends StatelessWidget {
  const HowItKnowsPicture({super.key});

  static const semantics =
      'Picture: Sarah’s and Mike’s short voice clips go to the AI along with the recording. The AI listens to '
      'both and names the lines Sarah and Mike. Someone you haven’t saved stays Speaker A.';

  static const _mike = 0, _sarah = 1, _other = 2;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final arrow = Transform.flip(
      flipX: Directionality.of(context) == TextDirection.rtl,
      child: CustomPaint(size: const Size.square(14), painter: _ArrowPainter(h.textSubtle)),
    );
    return Semantics(
      image: true,
      label: semantics,
      child: ExcludeSemantics(
        child: MediaQuery.withNoTextScaling(
          child: Container(
            padding: const EdgeInsets.all(HoloSpace.s2),
            decoration: BoxDecoration(color: h.surface, borderRadius: BorderRadius.circular(HoloRadius.panel)),
            child: Row(
              spacing: HoloSpace.s1,
              children: [
                Expanded(
                  child: _Column(children: [
                    _Card(who: _Who.person('Sarah', h.speakerColorAt(_sarah)), below: _Wave(bars: 9, seed: 2, color: h.speakerColorAt(_sarah))),
                    _Card(who: _Who.person('Mike', h.speakerColorAt(_mike)), below: _Wave(bars: 9, seed: 5, color: h.speakerColorAt(_mike))),
                    _Card(who: const _Who.recording(), below: _Wave(bars: 17, seed: 9, color: h.textSubtle)),
                  ]),
                ),
                arrow,
                const _AiListens(),
                arrow,
                Expanded(
                  child: _Column(children: [
                    _Card(who: _Who.person('Sarah', h.speakerColorAt(_sarah)), below: const _TextLines(width: .9)),
                    _Card(who: _Who.person('Mike', h.speakerColorAt(_mike)), below: const _TextLines(width: .7)),
                    // An unnamed speaker's avatar shows its letter, as in the transcript.
                    _Card(who: _Who.person('Speaker A', h.speakerColorAt(_other), initial: 'A'), below: const _TextLines(width: .8)),
                  ]),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// `.hf-col`: cards 6 apart.
class _Column extends StatelessWidget {
  const _Column({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) =>
      Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 6, children: children);
}

/// `.hf-card`: the page background, 6 padding, [who] over [below] (4 apart).
class _Card extends StatelessWidget {
  const _Card({required this.who, required this.below});
  final _Who who;
  final Widget below;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(color: h.background, borderRadius: BorderRadius.circular(HoloRadius.control)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 4, children: [who, below]),
    );
  }
}

/// `.hf-who`: an 18 dp avatar (or the mic, for the recording) and a 12/600
/// name in the speaker's ink.
class _Who extends StatelessWidget {
  const _Who.person(String this.name, Color this.color, {this.initial});
  const _Who.recording()
      : name = null,
        color = null,
        initial = null;

  final String? name;
  final Color? color;

  /// What the avatar shows, when not [name]'s initials.
  final String? initial;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final c = color;
    final lead = c == null
        ? SizedBox.square(dimension: 18, child: Center(child: HoloIcon(HoloIcons.mic, size: 16, color: h.textMuted)))
        : SpeakerAvatar(name: initial ?? name!, color: c, size: 18);
    return Row(
      spacing: 5,
      children: [
        lead,
        Flexible(
          child: Text(
            name ?? 'Recording',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: h.textStyles.caption.copyWith(fontWeight: FontWeight.w600, color: c == null ? h.text : h.speakerInk(c)),
          ),
        ),
      ],
    );
  }
}

/// `.hf-wave`: [bars] bars at most 4 wide, 2 apart, 14 tall at most, in a
/// fixed made-up shape.
class _Wave extends StatelessWidget {
  const _Wave({required this.bars, required this.seed, required this.color});
  final int bars, seed;
  final Color color;

  @override
  Widget build(BuildContext context) =>
      SizedBox(height: 14, width: double.infinity, child: CustomPaint(painter: _WavePainter(bars, seed, color)));
}

class _WavePainter extends CustomPainter {
  _WavePainter(this.bars, this.seed, this.color);
  final int bars, seed;
  final Color color;

  static const _gap = 2.0, _maxBar = 4.0, _min = 3.0, _rise = 11.0;

  @override
  void paint(Canvas canvas, Size size) {
    final w = math.min(_maxBar, (size.width - _gap * (bars - 1)) / bars);
    if (w <= 0) return;
    final paint = Paint()..color = color;
    for (var i = 0; i < bars; i++) {
      final k = i + seed;
      final height = _min + (math.sin(k * 1.9) * math.cos(k * .7)).abs() * _rise;
      final rect = Rect.fromLTWH(i * (w + _gap), (size.height - height) / 2, w, height);
      canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(1)), paint);
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) => old.bars != bars || old.seed != seed || old.color != color;
}

/// `.hf-text`: two 4 dp lines standing for a transcript line's words,
/// [width] and [width] − .3 of the card.
class _TextLines extends StatelessWidget {
  const _TextLines({required this.width});
  final double width;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    Widget line(double f) => FractionallySizedBox(
          alignment: AlignmentDirectional.centerStart,
          widthFactor: f,
          child: Container(height: 4, decoration: BoxDecoration(color: h.lineStrong, borderRadius: BorderRadius.circular(HoloRadius.pill))),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 4, children: [line(width), line(width - .3)]);
  }
}

/// `.hf-ai`: holo's mark on a 40 dp page-background circle over "AI listens".
class _AiListens extends StatelessWidget {
  const _AiListens();

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return SizedBox(
      width: 52,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: h.background, shape: BoxShape.circle),
            alignment: Alignment.center,
            child: const HoloLogo(size: 24, gradient: true),
          ),
          Text(
            'AI listens',
            textAlign: TextAlign.center,
            style: h.textStyles.caption.copyWith(fontWeight: FontWeight.w600, color: h.textMuted, height: 1.2),
          ),
        ],
      ),
    );
  }
}

/// `.hf-arrow`: a 14 dp right arrow (the design's 20 × 16 path).
class _ArrowPainter extends CustomPainter {
  _ArrowPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 20, sy = size.height / 16;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.75 * sx
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path()
      ..moveTo(2 * sx, 8 * sy)
      ..lineTo(17 * sx, 8 * sy)
      ..moveTo(12 * sx, 3 * sy)
      ..lineTo(17 * sx, 8 * sy)
      ..lineTo(12 * sx, 13 * sy);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_ArrowPainter old) => old.color != color;
}
