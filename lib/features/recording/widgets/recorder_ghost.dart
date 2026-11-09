import 'package:flutter/widgets.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';

/// The accent-gradient "ghost" that carries the Record pill into the sheet
/// and back. A plain decorated box whose rect
/// and corners lerp on [progress] (no blur, no scaled content).
///
/// - open: pill rect → sheet rect, 400 ms, geometry on `out`. The ghost is
///   the only thing moving: the sheet sits at rest, fades in under the ghost
///   ([sheetReveal]) as it lands, the ghost crossfades away, and the sheet's
///   content fades in last ([contentReveal]), so nothing shows under a
///   growing ghost.
/// - close (Stop): sheet rect → pill rect, 300 ms `out`, fading as it lands.
class RecorderGhost extends StatelessWidget {
  const RecorderGhost({
    super.key,
    required this.progress,
    required this.from,
    required this.to,
    required this.closing,
    this.pillRadius = 28,
    this.sheetRadius = HoloRadius.sheet,
    this.originFace,
  });

  /// 0 → 1 (linear time; the curves are applied here).
  final Animation<double> progress;
  final Rect from;
  final Rect to;
  final bool closing;

  /// Corner radius at the pill end (half the pill's height).
  final double pillRadius;

  /// Top corner radius at the sheet end (bottom corners are square there).
  final double sheetRadius;

  /// Opening: drawn over [from] on the first frames (the Record pill's dot
  /// and label) and faded out by [faceOpacityAt], so the ghost's first frame
  /// looks exactly like the pill it replaces. Never a blank capsule.
  final Widget? originFace;

  /// [originFace] opacity at linear [progress]: 1 on the first frame, gone by
  /// 12 % (while the box is still small).
  static double faceOpacityAt(double progress) => (1 - progress / 0.12).clamp(0.0, 1.0);

  static const Duration openDuration = HoloMotion.l; // 400 ms
  static const Duration closeDuration = HoloMotion.m; // 300 ms

  /// Open: the sheet (glass, backdrop, scrim) fades in under the ghost from
  /// 12 % to 32 % of the time (the ghost is most of the way there), so it is
  /// whole before the ghost starts to fade and Home never shows through.
  static const Curve sheetReveal = Interval(0.12, 0.32);

  /// Open: the sheet's content fades in from 40 % to 85 %, as the ghost
  /// crossfades away.
  static const Curve contentReveal = Interval(0.4, 0.85, curve: HoloMotion.out);

  /// Ghost opacity at linear [progress]. Open: opaque until 32 %, then gone
  /// by 75 %. Close: fades as it lands (eased).
  static double opacityAt(double progress, {required bool closing}) {
    final p = progress.clamp(0.0, 1.0);
    if (closing) return 1 - HoloMotion.out.transform(p);
    return ((0.75 - p) / 0.43).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final gradient = context.holo.accentGradient;
    final pill = BorderRadius.circular(pillRadius);
    final sheet = BorderRadius.vertical(top: Radius.circular(sheetRadius));
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: progress,
        builder: (context, _) {
          final p = progress.value.clamp(0.0, 1.0);
          final t = HoloMotion.out.transform(p);
          final o = opacityAt(p, closing: closing);
          if (o <= 0) return const SizedBox.shrink();
          final r = Rect.lerp(from, to, t)!;
          final radius = closing ? BorderRadius.lerp(sheet, pill, t)! : BorderRadius.lerp(pill, sheet, t)!;
          final face = originFace;
          final faceOpacity = face == null || closing ? 0.0 : faceOpacityAt(p);
          return Stack(
            children: [
              Positioned.fromRect(
                rect: r,
                child: Opacity(
                  opacity: o,
                  child: DecoratedBox(decoration: BoxDecoration(gradient: gradient, borderRadius: radius)),
                ),
              ),
              if (faceOpacity > 0)
                Positioned.fromRect(rect: from, child: Opacity(opacity: faceOpacity, child: face)),
            ],
          );
        },
      ),
    );
  }
}
