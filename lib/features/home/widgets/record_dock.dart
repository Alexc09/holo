import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/glass_surface.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/toast_host.dart';

/// Fires one soft beckon ring around the Record pill (empty state).
class BeckonController extends ChangeNotifier {
  int _n = 0;
  int get token => _n;
  void pulse() {
    _n++;
    notifyListeners();
  }
}

/// The docked bottom chrome: the gradient Record pill, which morphs into the
/// selection bar (Move · Rename · Tag · Delete) in selection mode. Toasts grow
/// out of the pill (`ToastAnchor(origin: true)`). [bar] (the slim "Recording ·
/// Open" bar) sits above the pill when a recording runs with the sheet closed.
class RecordDock extends StatelessWidget {
  const RecordDock({
    super.key,
    required this.onRecord,
    required this.hidden,
    required this.selection,
    this.bar,
    this.beckon,
  });

  /// Gets the pill's context: the recorder sheet grows out of its rect.
  final void Function(BuildContext origin) onRecord;
  /// While the recorder sheet is open the pill is gone (opacity 0, scale .92).
  final bool hidden;
  /// Non-null = selection mode.
  final SelectionBarActions? selection;
  final Widget? bar;
  final BeckonController? beckon;

  /// The Record pill's flowing fill (a [CustomPaint] whose painter is a
  /// [RecordPillFlowPainter]); for tests.
  @visibleForTesting
  static const flowKey = ValueKey('record-pill-flow');

  /// One seamless loop of the pill's flowing gradient.
  static const flowPeriod = Duration(seconds: 8);

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final dur = context.motionDuration(HoloMotion.m);
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: AnimatedSize(
        duration: dur,
        curve: HoloMotion.out,
        alignment: Alignment.bottomCenter,
        child: AnimatedSwitcher(
          duration: dur,
          switchInCurve: HoloMotion.out,
          switchOutCurve: const FlippedCurve(HoloMotion.out),
          transitionBuilder: (child, anim) => FadeTransition(
            opacity: anim,
            child: ScaleTransition(scale: Tween(begin: .96, end: 1.0).animate(anim), child: child),
          ),
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.bottomCenter,
            children: [...previous, ?current],
          ),
          child: selection != null
              ? SelectionBar(key: const ValueKey('selbar'), actions: selection!)
              : Padding(
                  key: const ValueKey('pill'),
                  padding: const EdgeInsets.fromLTRB(HoloSpace.s4, HoloSpace.s3, HoloSpace.s4, HoloSpace.s5),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AnimatedSwitcher(
                        duration: dur,
                        switchInCurve: HoloMotion.out,
                        switchOutCurve: const FlippedCurve(HoloMotion.out),
                        transitionBuilder: (child, anim) => FadeTransition(
                          opacity: anim,
                          child: SlideTransition(
                            position: Tween(begin: const Offset(0, .15), end: Offset.zero).animate(anim),
                            child: child,
                          ),
                        ),
                        child: bar ?? const SizedBox.shrink(),
                      ),
                      Center(
                        child: ToastAnchor(
                          origin: true,
                          child: _RecordPill(onTap: onRecord, hidden: hidden, beckon: beckon),
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

class _RecordPill extends StatefulWidget {
  const _RecordPill({required this.onTap, required this.hidden, required this.beckon});
  final void Function(BuildContext origin) onTap;
  final bool hidden;
  final BeckonController? beckon;

  @override
  State<_RecordPill> createState() => _RecordPillState();
}

class _RecordPillState extends State<_RecordPill> with TickerProviderStateMixin {
  late final AnimationController _beckon =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));
  // Drives only the fill's repaint (no rebuilds). Runs while the pill can be
  // seen: not under reduced motion, not hidden behind the recorder sheet, not
  // muted (route covered / offstage tab) and not with the app backgrounded.
  late final AnimationController _flow = AnimationController(vsync: this, duration: RecordDock.flowPeriod);
  late final AppLifecycleListener _lifecycle;
  bool _foreground = true;
  int _seen = 0;

  @override
  void initState() {
    super.initState();
    _seen = widget.beckon?.token ?? 0;
    widget.beckon?.addListener(_onBeckon);
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;
    _lifecycle = AppLifecycleListener(onStateChange: (state) {
      _foreground = state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;
      _syncFlow();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncFlow();
  }

  @override
  void didUpdateWidget(_RecordPill old) {
    super.didUpdateWidget(old);
    if (old.beckon != widget.beckon) {
      old.beckon?.removeListener(_onBeckon);
      widget.beckon?.addListener(_onBeckon);
    }
    if (old.hidden != widget.hidden) _syncFlow();
  }

  void _syncFlow() {
    if (!mounted) return;
    final reduce = context.reduceMotion;
    final run = !reduce && !widget.hidden && _foreground && TickerMode.valuesOf(context).enabled;
    if (run) {
      if (!_flow.isAnimating) _flow.repeat();
    } else {
      _flow.stop();
      // Reduced motion shows the static design gradient (phase 0).
      if (reduce) _flow.value = 0;
    }
  }

  void _onBeckon() {
    final t = widget.beckon?.token ?? 0;
    if (t != _seen) {
      _seen = t;
      if (!context.reduceMotion && mounted && !widget.hidden) _beckon.forward(from: 0);
    }
  }

  @override
  void dispose() {
    widget.beckon?.removeListener(_onBeckon);
    _lifecycle.dispose();
    _beckon.dispose();
    _flow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final pill = RecordPillBody(phase: _flow);

    return AnimatedOpacity(
      duration: context.motionDuration(HoloMotion.s),
      curve: HoloMotion.out,
      opacity: widget.hidden ? 0 : 1,
      child: AnimatedScale(
        duration: context.motionDuration(HoloMotion.m),
        curve: HoloMotion.out,
        scale: widget.hidden ? .92 : 1,
        child: IgnorePointer(
          ignoring: widget.hidden,
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              // Beckon ring: one pulse (opacity .5→.95→.55, scale 1→1.18→1), never a loop.
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedBuilder(
                    animation: _beckon,
                    builder: (_, _) {
                      final t = _beckon.value;
                      if (!_beckon.isAnimating) return const SizedBox.shrink();
                      final k = t < .35 ? HoloMotion.out.transform(t / .35) : 1 - HoloMotion.out.transform((t - .35) / .65);
                      return Transform.scale(
                        scale: 1 + .18 * k,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(HoloRadius.pill),
                            border: Border.all(color: h.accent.withValues(alpha: .45 * k + .1), width: 2),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              RecordPillOrigin(
                child: Builder(
                  builder: (pillContext) => HoloPressable(
                    semanticLabel: 'Record',
                    onTap: () {
                      HoloHaptics.light();
                      widget.onTap(pillContext);
                    },
                    scale: .96,
                    focusRadius: HoloRadius.pill,
                    child: pill,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The Record pill's look (`_RecordPill`'s box): the accent gradient that
/// flows with [phase] (one loop per [RecordDock.flowPeriod]; reduced motion:
/// the static design gradient), the glow, the sheen and the face. The Help
/// demos draw the same pill with their own clock as [phase].
class RecordPillBody extends StatelessWidget {
  const RecordPillBody({super.key, required this.phase});

  final Animation<double> phase;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final reduce = context.reduceMotion;
    final radius = BorderRadius.circular(HoloRadius.pill);
    return Container(
      constraints: const BoxConstraints(minHeight: 56),
      decoration: BoxDecoration(
        // Reduced motion: the design's static gradient, painted as before.
        gradient: reduce ? h.accentGradient : null,
        borderRadius: radius,
        boxShadow: h.glowAccent,
      ),
      foregroundDecoration: RecordPillFace.sheen(h),
      child: Stack(
        // The Row gets the box's constraints as before (min height 56).
        fit: StackFit.passthrough,
        children: [
          // Only this layer repaints per frame.
          Positioned.fill(
            child: RepaintBoundary(
              child: CustomPaint(
                key: RecordDock.flowKey,
                painter: RecordPillFlowPainter(
                  phase: phase,
                  colors: h.palette.gradientAccent,
                  radius: radius,
                  enabled: !reduce,
                ),
              ),
            ),
          ),
          const RecordPillFace.label(),
        ],
      ),
    );
  }
}

/// Marks the Record pill as the origin of a recorder open (see
/// `openRecorderSheet`): the ghost then starts with the pill's face.
class RecordPillOrigin extends StatelessWidget {
  const RecordPillOrigin({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// The Record pill's face: the red dot and "Record" label in their padding
/// ([RecordPillFace.label]), and, as a whole, with the pill's top sheen and
/// hairline border over it. The recorder ghost draws the whole face over its
/// first frames, so the pill never shows as a blank capsule while it turns
/// into the sheet.
class RecordPillFace extends StatelessWidget {
  /// Dot, label and the sheen + border on top (the ghost's copy).
  const RecordPillFace({super.key}) : _labelOnly = false;

  /// Just the padded dot + label (the pill itself, under its own sheen).
  const RecordPillFace.label({super.key}) : _labelOnly = true;

  final bool _labelOnly;

  /// The top sheen and hairline border painted over the pill.
  static BoxDecoration sheen(HoloTheme h) => BoxDecoration(
        borderRadius: BorderRadius.circular(HoloRadius.pill),
        border: Border.all(color: h.onGradient.withValues(alpha: .10)),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.center,
          colors: [Colors.white.withValues(alpha: .22), Colors.white.withValues(alpha: 0)],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final label = Padding(
      padding: const EdgeInsets.fromLTRB(HoloSpace.s6, 0, HoloSpace.s8, 0),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              color: h.record,
              shape: BoxShape.circle,
              border: Border.all(color: h.onGradient, width: 2),
            ),
          ),
          const SizedBox(width: 10),
          Text('Record', style: h.textStyles.barTitle.copyWith(color: h.onGradient)),
        ],
      ),
    );
    if (_labelOnly) return label;
    return DecoratedBox(position: DecorationPosition.foreground, decoration: sheen(h), child: label);
  }
}

/// The Record pill's fill: the design's accent gradient (`--grad-accent`,
/// 135°, stops 0 / 55 / 100 %) with its colours drifting like liquid light.
/// The middle stop and the angle sway, and three soft pools, one per colour,
/// sway in their own lanes on wavy paths. Every term is periodic in [phase]
/// (0 → 1 is one loop), so the loop point never shows. [enabled] false paints
/// nothing (the static gradient is then the box decoration).
@visibleForTesting
class RecordPillFlowPainter extends CustomPainter {
  RecordPillFlowPainter({required this.phase, required this.colors, required this.radius, required this.enabled})
      : super(repaint: phase);

  final Animation<double> phase;
  final List<Color> colors;
  final BorderRadius radius;
  final bool enabled;

  static final Paint _paint = Paint();

  @override
  void paint(Canvas canvas, Size size) {
    if (!enabled || size.isEmpty || colors.length < 3) return;
    final rect = Offset.zero & size;
    final rrect = radius.toRRect(rect);
    final a = 2 * math.pi * phase.value;
    final w = size.width, h = size.height;

    _paint.shader = HoloTheme.cssLinearGradient(colors, 135 + 8 * math.sin(2 * a), [0, .55 + .12 * math.sin(a), 1])
        .createShader(rect);
    canvas.drawRRect(rrect, _paint);

    // One soft pool per colour, each swaying in its own lane on a wavy path.
    // The end colours never meet: mixing them directly (blue + peach) goes
    // grey, so the middle colour's pool is drawn last and owns the centre.
    final r = h * .95;
    void pool(Color c, double x, double y) {
      _paint.shader = ui.Gradient.radial(Offset(x, y), r, [c.withValues(alpha: .5), c.withValues(alpha: 0)]);
      canvas.drawRRect(rrect, _paint);
    }

    pool(colors.first, w * (.16 + .14 * math.sin(a)), h * (.5 + .4 * math.sin(2 * a + .9)));
    pool(colors.last, w * (.84 + .14 * math.sin(a + 2.6)), h * (.5 + .4 * math.sin(2 * a + 3.8)));
    pool(colors[1], w * (.5 + .2 * math.sin(a + 4.4)), h * (.5 + .4 * math.sin(2 * a + 2.2)));
    _paint.shader = null;
  }

  @override
  bool shouldRepaint(RecordPillFlowPainter old) =>
      old.phase != phase || old.enabled != enabled || old.radius != radius || !listEquals(old.colors, colors);
}

class SelectionBarActions {
  const SelectionBarActions({
    required this.count,
    required this.onMove,
    required this.onRename,
    required this.onTag,
    required this.onDelete,
  });
  final int count;
  final VoidCallback onMove;
  final VoidCallback onRename;
  final VoidCallback onTag;
  final VoidCallback onDelete;
}

/// Strong-glass bar with four equal buttons; Rename only with one selection.
class SelectionBar extends StatelessWidget {
  const SelectionBar({super.key, required this.actions});
  final SelectionBarActions actions;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final n = actions.count;
    return ToastAnchor(
      solid: true,
      child: GlassSurface(
        strong: true,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(HoloRadius.sheet)),
        padding: const EdgeInsets.fromLTRB(HoloSpace.s3, HoloSpace.s2, HoloSpace.s3, HoloSpace.s3),
        child: Row(
          children: [
            _SelButton(icon: HoloIcons.folderMove, label: 'Move', enabled: n > 0, onTap: actions.onMove),
            _SelButton(icon: HoloIcons.rename, label: 'Rename', enabled: n == 1, onTap: actions.onRename),
            _SelButton(icon: HoloIcons.tag, label: 'Tag', enabled: n > 0, onTap: actions.onTag),
            _SelButton(
                icon: HoloIcons.trash, label: 'Delete', enabled: n > 0, danger: true, onTap: actions.onDelete, color: h.danger),
          ],
        ),
      ),
    );
  }
}

class _SelButton extends StatelessWidget {
  const _SelButton({
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onTap,
    this.danger = false,
    this.color,
  });
  final HoloIcons icon;
  final String label;
  final bool enabled;
  final VoidCallback onTap;
  final bool danger;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final ink = color ?? h.text;
    return Expanded(
      child: Opacity(
        opacity: enabled ? 1 : .4,
        child: HoloPressable(
          semanticLabel: label,
          onTap: enabled ? onTap : null,
          scale: .96,
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(vertical: HoloSpace.s2),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                HoloIcon(icon, size: 22, color: ink),
                const SizedBox(height: 2),
                Text(label, style: h.textStyles.caption.copyWith(color: ink)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
