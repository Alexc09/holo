import 'package:flutter/widgets.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/orb_ring_painter.dart';

/// One evenly spaced row of three controls, each caption directly under its
/// disc: Discard (56, surface) · Pause/Resume (76, record
/// fill, live level ring) · Stop & save (56, accent gradient).
class RecorderControls extends StatelessWidget {
  const RecorderControls({
    super.key,
    required this.level,
    required this.paused,
    required this.enabled,
    required this.onDiscard,
    required this.onPause,
    required this.onStop,
  });

  final RecorderLevel level;
  final bool paused;

  /// False until the recording has started, and while finishing.
  final bool enabled;
  final VoidCallback onDiscard;
  final VoidCallback onPause;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: _RecorderButton(
            label: 'Discard',
            semanticLabel: 'Discard recording',
            onTap: enabled ? onDiscard : null,
            disc: _Disc(
              size: 56,
              color: h.surface,
              child: HoloIcon(HoloIcons.trash, size: 24, color: h.text),
            ),
          ),
        ),
        Expanded(
          child: _RecorderButton(
            label: paused ? 'Resume' : 'Pause',
            semanticLabel: paused ? 'Resume recording' : 'Pause recording',
            onTap: enabled ? onPause : null,
            disc: _PauseDisc(level: level, paused: paused),
          ),
        ),
        Expanded(
          child: _RecorderButton(
            label: 'Stop & save',
            semanticLabel: 'Stop and save recording',
            onTap: enabled ? onStop : null,
            disc: _Disc(
              size: 56,
              gradient: h.accentGradient,
              child: HoloIcon(HoloIcons.stopFill, size: 24, color: h.onGradient),
            ),
          ),
        ),
      ],
    );
  }
}

class _RecorderButton extends StatelessWidget {
  const _RecorderButton({required this.label, required this.semanticLabel, required this.onTap, required this.disc});

  final String label;
  final String semanticLabel;
  final VoidCallback? onTap;
  final Widget disc;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 88),
        child: HoloPressable(
          onTap: onTap == null
              ? null
              : () {
                  HoloHaptics.light();
                  onTap!();
                },
          semanticLabel: semanticLabel,
          focusRadius: 28,
          child: Opacity(
            opacity: onTap == null ? 0.5 : 1,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(height: 84, child: Center(child: disc)),
                const SizedBox(height: HoloSpace.s2),
                Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: h.textStyles.caption.copyWith(color: h.text, fontWeight: FontWeight.w600, height: 1.3),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Disc extends StatelessWidget {
  const _Disc({required this.size, this.color, this.gradient, this.shadow, required this.child});

  final double size;
  final Color? color;
  final Gradient? gradient;
  final List<BoxShadow>? shadow;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(shape: BoxShape.circle, color: color, gradient: gradient, boxShadow: shadow),
      child: child,
    );
  }
}

/// The main disc, with a 2 px ring 5 dp outside it that swells with the input
/// level (1 → 1.16) from the same smoothed value as the bars and the orb.
/// Paused: the ring dims to 30 % and stops; reduced motion: it stays still.
class _PauseDisc extends StatelessWidget {
  const _PauseDisc({required this.level, required this.paused});

  final RecorderLevel level;
  final bool paused;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final reduce = context.reduceMotion;
    final ring = AnimatedOpacity(
      opacity: paused ? 0.3 : 1,
      duration: reduce ? HoloMotion.reducedMotionFade : HoloMotion.m,
      curve: HoloMotion.out,
      child: AnimatedBuilder(
        animation: level,
        builder: (context, child) => Transform.scale(
          scale: RecorderLevel.pauseRingScale(level.value, paused: paused, reduceMotion: reduce),
          child: child,
        ),
        child: Container(
          width: 86,
          height: 86,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: h.record.withValues(alpha: 0.42), width: 2),
          ),
        ),
      ),
    );
    return SizedBox.square(
      dimension: 86,
      child: Stack(
        alignment: Alignment.center,
        children: [
          RepaintBoundary(child: ring),
          _Disc(
            size: 76,
            color: h.record,
            shadow: [HoloTheme.cssShadow(0, 8, 22, 0, h.record.withValues(alpha: 0.32))],
            child: AnimatedSwitcher(
              duration: reduce ? Duration.zero : HoloMotion.xs,
              switchInCurve: HoloMotion.out,
              switchOutCurve: const FlippedCurve(HoloMotion.out),
              child: HoloIcon(
                paused ? HoloIcons.mic : HoloIcons.pause,
                key: ValueKey(paused),
                size: 30,
                color: h.onRecord,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
