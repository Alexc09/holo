import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/holo_icon.dart';

/// Pull down at the top of Home's list to open search (D17).
///
/// Only a real finger drag counts: the drag must START at the list's top,
/// either resting there or still springing back from an earlier pull (the
/// finger catches the list and keeps pulling; a quick retry must work), and
/// search opens when that finger is lifted [threshold] dp or more past the
/// top. A drag that starts down the list never counts, and overscroll from a
/// fling or any other momentum never shows the cue or opens search. Feed it
/// the list's scroll notifications with [onNotification].
class PullToSearch {
  PullToSearch({required this.canStart, required this.onOpen});

  /// How far the list must be pulled past its top (list travel, not finger
  /// travel: Bouncing physics damps it, so this is ~130 dp of finger travel,
  /// about Android's pull-to-refresh). 80 needed ~170-200 dp, which slow,
  /// deliberate pulls often fell short of (user report 2026-11-10).
  static const double threshold = 64;

  /// Back under this disarms, so a finger resting on the line can't buzz.
  static const double _disarmAt = threshold - 6;

  /// Whether a pull may start now (not searching or selecting).
  final bool Function() canStart;
  final VoidCallback onOpen;

  /// How far the list is pulled past its top while the cue is live, else 0.
  /// The cue follows it through the drag and the spring back.
  final ValueNotifier<double> distance = ValueNotifier(0);

  /// Past the threshold under the finger: "Release to search".
  final ValueNotifier<bool> armed = ValueNotifier(false);

  bool _dragging = false;
  bool _following = false;

  bool onNotification(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    final m = n.metrics;
    final pulled = math.max(0.0, m.minScrollExtent - m.pixels);
    if (n is ScrollStartNotification) {
      // A drag (dragDetails) from the top: resting there, or caught while
      // springing back above it. Ballistic and programmatic starts, and drags
      // that start down the list, don't count.
      final atTop = m.pixels <= m.minScrollExtent + 0.5;
      _dragging = n.dragDetails != null && atTop && canStart();
      if (_dragging) _following = true;
      if (!_following) _reset();
    } else if (n is ScrollUpdateNotification) {
      if (_dragging && n.dragDetails == null) {
        _release(); // The finger lifted; the list is springing back.
      } else if (_dragging && m.pixels > m.minScrollExtent + 0.5) {
        _dragging = _following = false; // Scrolled into the list instead.
        _reset();
        return false;
      }
      if (!_following) return false;
      distance.value = pulled;
      if (_dragging) {
        if (!armed.value && pulled >= threshold) {
          armed.value = true;
          HoloHaptics.light();
        } else if (armed.value && pulled < _disarmAt) {
          armed.value = false;
        }
      }
      if (!_dragging && pulled <= 0) {
        _following = false;
        _reset();
      }
    } else if (n is ScrollEndNotification) {
      if (_dragging) _release();
      _following = false;
      _reset();
    }
    return false;
  }

  void _release() {
    _dragging = false;
    final open = armed.value && canStart();
    armed.value = false;
    if (open) {
      _following = false;
      _reset();
      onOpen();
    }
  }

  void _reset() {
    distance.value = 0;
    armed.value = false;
  }

  void dispose() {
    distance.dispose();
    armed.dispose();
  }
}

/// The cue that rises from under the top bar as the list is pulled (the
/// direction/progress cues of common pull gestures):
/// a 36 dp disc inside a thin progress ring, and "Pull to search".
///
/// While pulling, the disc holds a down arrow whose tail stretches with the
/// pull, the ring fills clockwise toward the threshold, and ring + arrow go
/// from `text-2` to the accent. The whole cue fades and grows (.8 → 1). At the
/// threshold the ring completes, the disc fills with the accent gradient, the
/// arrow turns into the search icon (with a pop) and the label reads "Release
/// to search"; pulling back reverses it. Reduced motion: no stretch, scale,
/// turn or pop; the ring and colours still track the pull and the icons
/// crossfade.
///
/// Sized to the revealed gap: place it in a box that starts at the bar's
/// bottom edge. Nothing is painted (and no semantics) while not pulled.
class PullSearchCue extends StatefulWidget {
  const PullSearchCue({super.key, required this.pull});
  final PullToSearch pull;

  /// The cue's row is centred in this slot; its bottom rides on the list.
  static const double slot = 72;

  /// The disc and its ring.
  static const double disc = 36;
  static const double ring = 44;

  @override
  State<PullSearchCue> createState() => _PullSearchCueState();
}

class _PullSearchCueState extends State<PullSearchCue> with TickerProviderStateMixin {
  static const _pop = HoloSpring(0.32, 0.35);
  // Created in initState, not lazily: a first touch in dispose() would make a
  // ticker on a deactivated element.
  late final AnimationController _arm;
  late final Animation<double> _morph;
  late final AnimationController _popT;
  late final Animation<double> _popScale;
  PullCuePainter? _painter;

  @override
  void initState() {
    super.initState();
    _arm = AnimationController(vsync: this, duration: HoloMotion.xs);
    _morph = CurvedAnimation(parent: _arm, curve: HoloMotion.out, reverseCurve: HoloMotion.out.flipped);
    _popT = AnimationController(vsync: this, duration: SpringCurve.recommendedDuration(_pop), value: 1);
    _popScale =
        Tween<double>(begin: .86, end: 1).animate(CurvedAnimation(parent: _popT, curve: SpringCurve(_pop, _popT.duration!)));
    widget.pull.armed.addListener(_onArmed);
  }

  @override
  void didUpdateWidget(PullSearchCue old) {
    super.didUpdateWidget(old);
    if (old.pull != widget.pull) {
      old.pull.armed.removeListener(_onArmed);
      widget.pull.armed.addListener(_onArmed);
      _painter = null;
    }
  }

  void _onArmed() {
    final armed = widget.pull.armed.value;
    _arm.duration = context.motionDuration(HoloMotion.xs);
    if (armed) {
      _arm.forward();
      if (!context.reduceMotion) _popT.forward(from: 0);
    } else {
      _arm.reverse();
    }
  }

  @override
  void dispose() {
    widget.pull.armed.removeListener(_onArmed);
    _arm.dispose();
    _popT.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final reduce = context.reduceMotion;
    // One painter per theme / motion setting; it repaints from the pull and
    // the morph directly, without a rebuild.
    final old = _painter;
    final painter = old != null && old.theme == h && old.reduceMotion == reduce
        ? old
        : _painter = PullCuePainter(distance: widget.pull.distance, morph: _morph, theme: h, reduceMotion: reduce);
    return ValueListenableBuilder<double>(
      valueListenable: widget.pull.distance,
      builder: (context, d, _) {
        if (d <= 0) return const SizedBox.shrink();
        final p = math.min(1.0, d / PullToSearch.threshold);
        final armed = widget.pull.armed.value;
        final label = armed ? 'Release to search' : 'Pull to search';
        return ClipRect(
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              PositionedDirectional(
                start: 0,
                end: 0,
                top: d - PullSearchCue.slot,
                height: PullSearchCue.slot,
                child: Semantics(
                  container: true,
                  label: label,
                  child: ExcludeSemantics(
                    child: Opacity(
                      opacity: p,
                      child: Transform.scale(
                        scale: reduce ? 1 : .8 + .2 * p,
                        child: AnimatedBuilder(
                          animation: Listenable.merge([_arm, _popT]),
                          builder: (context, _) => _row(h, p, label, painter, reduce),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _row(HoloTheme h, double p, String label, PullCuePainter painter, bool reduce) {
    final a = _morph.value;
    final tint = Color.lerp(h.raised, h.accentSoft, p)!;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: HoloSpace.homeSide),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Transform.scale(
            scale: _popScale.value,
            child: SizedBox.square(
              dimension: PullSearchCue.ring,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  SizedBox.square(
                    dimension: PullSearchCue.disc,
                    child: DecoratedBox(decoration: BoxDecoration(color: tint, shape: BoxShape.circle)),
                  ),
                  if (a > 0)
                    SizedBox.square(
                      dimension: PullSearchCue.disc,
                      child: Opacity(
                        opacity: a,
                        child: DecoratedBox(
                          decoration: BoxDecoration(gradient: h.accentGradient, shape: BoxShape.circle),
                        ),
                      ),
                    ),
                  // Ring + arrow: one painter, its own layer.
                  Positioned.fill(child: RepaintBoundary(child: CustomPaint(painter: painter))),
                  if (a > 0)
                    Opacity(
                      opacity: a,
                      child: Transform.scale(
                        scale: reduce ? 1 : .6 + .4 * a,
                        child: HoloIcon(HoloIcons.search, size: 18, color: h.onGradient),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: HoloSpace.s2),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: h.textStyles.secondary.copyWith(
                fontWeight: FontWeight.w500,
                height: 1.2,
                color: Color.lerp(h.textMuted, h.text, a),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The progress ring and the stretching down arrow of [PullSearchCue].
/// Reads the pull and the arrow → search morph at paint time (they are its
/// repaint listenables), so a pull frame repaints without a rebuild. Paints
/// are reused; the arrow path is the only per-frame allocation.
class PullCuePainter extends CustomPainter {
  PullCuePainter({required this.distance, required this.morph, required this.theme, required this.reduceMotion})
      : super(repaint: Listenable.merge([distance, morph]));

  final ValueListenable<double> distance;

  /// 0 = arrow, 1 = search icon (armed).
  final Animation<double> morph;
  final HoloTheme theme;
  final bool reduceMotion;

  static const double stroke = 2;

  final Paint _track = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = stroke;
  final Paint _ink = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  /// Pull toward the threshold, 0 → 1.
  double get pull => (distance.value / PullToSearch.threshold).clamp(0.0, 1.0);

  /// Ring fill, 0 → 1: the pull, completed while armed.
  double get progress => pull + (1 - pull) * morph.value;

  /// The arrow's tail + head length: stretches 6 → 14 dp with the pull
  /// (fixed under reduced motion).
  double get arrowLength => reduceMotion ? 11 : 6 + 8 * pull;

  /// The arrow turns toward the magnifier's handle (down-right) as it hands
  /// over to the search icon; none under reduced motion.
  double get arrowTurn => reduceMotion ? 0 : -math.pi / 4 * morph.value;

  /// Arrow opacity: it crossfades with the search icon.
  double get arrowOpacity => 1 - morph.value;

  /// Ring and arrow colour: `text-2` → accent with the pull.
  Color get inkColor => Color.lerp(theme.textMuted, theme.accentInk, pull)!;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = (math.min(size.width, size.height) - stroke) / 2;
    final ink = inkColor;
    _track.color = theme.line;
    canvas.drawCircle(c, r, _track);
    final sweep = progress;
    if (sweep > 0) {
      _ink.color = ink;
      // Clockwise from 12 o'clock.
      canvas.drawArc(Rect.fromCircle(center: c, radius: r), -math.pi / 2, 2 * math.pi * sweep, false, _ink);
    }
    final o = arrowOpacity;
    if (o <= 0) return;
    final len = arrowLength;
    final head = math.min(4.5, len * .5);
    final path = Path()
      ..moveTo(0, -len / 2)
      ..lineTo(0, len / 2)
      ..moveTo(-head, len / 2 - head)
      ..lineTo(0, len / 2)
      ..lineTo(head, len / 2 - head);
    _ink.color = ink.withValues(alpha: ink.a * o);
    canvas.save();
    canvas.translate(c.dx, c.dy);
    if (arrowTurn != 0) canvas.rotate(arrowTurn);
    canvas.drawPath(path, _ink);
    canvas.restore();
  }

  @override
  bool shouldRepaint(PullCuePainter old) =>
      old.distance != distance || old.morph != morph || old.theme != theme || old.reduceMotion != reduceMotion;
}
