// Morphing tray: one floating glass tray (inset 16, radius 32) over a 45 % dim
// that never leaves between the steps of a flow (summarize: model → prompt →
// cost → writing; rename; move to folder → new folder; tags; key verify …).
//
// Motion (one container, steps
// overlap):
// - Opens by growing out of the control that opened it (spring .4 / .08), or
//   rises from below on `trayOpen` (.32 / .12).
// - Between steps: the body height springs (.34 / .04, AnimatedSize with a
//   SpringCurve; a new step mid-morph starts from the current height), the
//   old step fades and slides 12 px away (180 ms), the new one comes in 80 ms
//   later from the other side (240 ms). Next sends the old step left; Back
//   reverses. The title cross-fades in place.
// - Drag the handle/header (or the body while scrolled to the top) down to
//   dismiss: 1:1, rubber band upward, projected release (> 40 % of the tray
//   height closes, with the flick's velocity), spring back .35 (bounce only
//   after a flick).
// - Closes into its origin (240 ms ease-out) when the control is still on
//   screen, else sinks on `trayClose` (.3 / 0).
// - Keyboard: the tray sits 16 dp above the
//   keyboard, `bottom = viewInsets.bottom + 16`, or the gesture inset + 16
//   when the keyboard is closed, and its max height shrinks by the same
//   amount so the title never goes under the status bar. It applies to every
//   tray, so every tray text field gets it (rename recording, New folder,
//   Rename folder, tags, API key, custom model). It rides the insets directly
//   (Android animates them frame by frame; no AnimatedPadding on top).
// - Reduced motion: opens/closes with a 150 ms fade; between steps the height
//   jumps and the content cross-fades over 120 ms.
//
// TRAP: any TextField inside a step must live in the step's own
// StatefulWidget that owns (and disposes) its controller. Never create a
// TextEditingController in the code that calls `MorphingTray.show`.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart' show Material, MaterialType;
import 'package:flutter/widgets.dart';

import '../motion/motion.dart';
import '../theme/holo_theme_ext.dart';
import 'content_column.dart';
import 'full_screen_overlay.dart' show HoloGrabHandle, HoloPanelSurface, HoloRoundButton;
import 'grow_from.dart';
import 'holo_icon.dart';
import 'spring_sheet.dart' show PullDownRelay;
import 'toast_host.dart' show ToastAnchor;

/// One step of a tray flow.
class TrayStep {
  TrayStep({required this.title, required this.builder, this.footer, this.closeGoesBack = false, Object? id})
      : id = id ?? Object();

  /// Shown centred in the tray header (cross-fades between steps).
  final String title;

  /// Builds the step body. Use `MorphingTray.of(context)` inside to move on
  /// ([MorphingTrayController.go]), go back or close with a result. Return a
  /// StatefulWidget when the step holds a text field (see the trap above).
  final WidgetBuilder builder;

  /// The step's action row (Cancel / Next …), pinned under the body: when the
  /// tray hits its max height only the body scrolls, the actions stay put.
  /// Builds inside the tray, so `MorphingTray.of(context)` works here too.
  final WidgetBuilder? footer;

  /// Identity of the step (its state is kept while it stays current).
  final Object id;

  /// The header's ✕ goes back a step instead of closing the tray (when there
  /// is one to go back to): a side trip opened from another step, like the
  /// key tray from the Summarize tray's Add key (QA2 N3).
  final bool closeGoesBack;
}

/// Controls the open tray; reach it with `MorphingTray.of(context)`.
abstract class MorphingTrayController {
  /// Morphs to [step]. Pushes the current step onto the history (so ← shows)
  /// unless [replace].
  void go(TrayStep step, {bool replace = false});

  /// Back one step (the previous step is rebuilt from its builder); closes
  /// when there is no history.
  void back();

  /// Plays the exit and completes `MorphingTray.show` with [result].
  void close([Object? result]);

  bool get canGoBack;
  TrayStep get step;
}

/// What the tray's bottom edge clears: the keyboard when it is up, else the
/// gesture inset. On a phone `padding.bottom` drops to 0 under the keyboard,
/// so this is `viewInsets.bottom` there.
double trayBottomInset(MediaQueryData mq) => math.max(mq.viewInsets.bottom, mq.padding.bottom);

abstract final class MorphingTray {
  /// The gap between the tray and the keyboard (or the gesture inset).
  static const double keyboardGap = HoloSpace.s4;

  /// Around a step's body; with a footer the footer carries the bottom padding.
  static EdgeInsets bodyPadding({bool footer = false}) =>
      EdgeInsets.fromLTRB(HoloSpace.s5, HoloSpace.s1, HoloSpace.s5, footer ? 0 : HoloSpace.s5);

  /// Opens a tray on [step]. Completes with the value passed to
  /// `close(result)` (null when dismissed).
  ///
  /// [origin]: the control that opened it (grows from / shrinks into it).
  /// If a tray is already open on top, it morphs to [step] instead (history
  /// cleared) and this returns that tray's result.
  static Future<T?> show<T>(
    BuildContext context, {
    required TrayStep step,
    BuildContext? origin,
    bool dismissible = true,
  }) async {
    final active = _TrayPageState._active;
    if (active != null && active.mounted && !active._closing && active.widget.route.isCurrent) {
      active._replaceAll(step);
      final r = await active.widget.route.popped;
      return r is T ? r : null;
    }
    unawaited(HoloHaptics.light());
    final r = await Navigator.of(context).push<Object?>(
      _TrayRoute(first: step, origin: origin, originRect: GrowFrom.rectOf(origin), dismissible: dismissible),
    );
    return r is T ? r : null;
  }

  static MorphingTrayController of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_TrayScope>();
    assert(scope != null, 'MorphingTray.of() called outside a tray');
    return scope!.controller;
  }

  static MorphingTrayController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_TrayScope>()?.controller;
}

class _TrayRoute extends HoloSelfAnimatedRoute<Object?> {
  _TrayRoute({required this.first, required this.origin, required this.originRect, required this.dismissible});
  final TrayStep first;
  final BuildContext? origin;
  final Rect? originRect;
  final bool dismissible;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) =>
      _TrayPage(route: this);
}

class _TrayScope extends InheritedWidget {
  const _TrayScope({required this.controller, required this.step, required this.historyLength, required super.child});
  final MorphingTrayController controller;
  final TrayStep step;
  final int historyLength;

  @override
  bool updateShouldNotify(_TrayScope old) => old.step != step || old.historyLength != historyLength;
}

class _TrayPage extends StatefulWidget {
  const _TrayPage({required this.route});
  final _TrayRoute route;

  @override
  State<_TrayPage> createState() => _TrayPageState();
}

class _TrayPageState extends State<_TrayPage> with TickerProviderStateMixin implements MorphingTrayController {
  static _TrayPageState? _active;

  static const _enterDelay = Duration(milliseconds: 80);
  static const _enterDuration = Duration(milliseconds: 240);
  static const _exitDuration = Duration(milliseconds: 180);
  static const _morphSpring = HoloSpring(0.34, 0.04);

  late final AnimationController _y = AnimationController.unbounded(vsync: this);
  late final AnimationController _grow = AnimationController.unbounded(vsync: this, value: 1);
  late final AnimationController _scrim = AnimationController(
    vsync: this,
    duration: HoloMotion.s,
    reverseDuration: HoloMotion.xs,
    animationBehavior: AnimationBehavior.preserve,
  );

  final GlobalKey _trayKey = GlobalKey();
  late TrayStep _step = widget.route.first;
  final List<TrayStep> _history = [];
  int _dir = 1; // 1 = forward, -1 = back
  Rect? _growOrigin;
  bool _measured = false;
  bool _closing = false;
  bool _shrinking = false;
  bool _dragging = false;
  double _dragRaw = 0;
  double _height = 0;
  Object? _result;

  @override
  TrayStep get step => _step;

  @override
  bool get canGoBack => _history.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _active = this;
    _growOrigin = widget.route.originRect;
    if (_growOrigin != null) _grow.value = 0;
    WidgetsBinding.instance.addPostFrameCallback((_) => _open());
  }

  @override
  void dispose() {
    if (_active == this) _active = null;
    _y.dispose();
    _grow.dispose();
    _scrim.dispose();
    super.dispose();
  }

  bool get _rm => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  double _measure() {
    final box = _trayKey.currentContext?.findRenderObject() as RenderBox?;
    return box?.hasSize == true ? box!.size.height : 320;
  }

  void _open() {
    if (!mounted || _closing) return;
    _height = _measure();
    final rm = _rm;
    if (rm) {
      _growOrigin = null;
      _grow.value = 1;
    } else if (_growOrigin == null) {
      _y.value = _height + 48;
    }
    setState(() => _measured = true);
    _scrim.forward();
    if (rm) return; // the scrim controller drives the tray fade too
    if (_growOrigin != null) {
      springController(_grow, 1, const HoloSpring(0.4, 0.08), distanceTolerance: 0.002);
    } else {
      springController(_y, 0, HoloMotion.trayOpen);
    }
  }

  // ── Controller ────────────────────────────────────────────────────────────

  @override
  void go(TrayStep next, {bool replace = false}) {
    if (_closing) return;
    setState(() {
      if (!replace) _history.add(_step);
      _dir = 1;
      _step = next;
    });
  }

  @override
  void back() {
    if (_closing) return;
    if (_history.isEmpty) {
      close();
      return;
    }
    setState(() {
      final prev = _history.removeLast();
      _dir = -1;
      // Rebuilt fresh (new identity).
      _step = TrayStep(title: prev.title, builder: prev.builder, footer: prev.footer, closeGoesBack: prev.closeGoesBack);
    });
  }

  void _replaceAll(TrayStep next) {
    setState(() {
      _history.clear();
      _dir = 1;
      _step = next;
    });
  }

  @override
  void close([Object? result]) => _close(result: result);

  Future<void> _close({Object? result, double velocity = 0}) async {
    if (_closing) return;
    _closing = true;
    _result = result;
    _height = _measure();
    setState(() {});
    final rm = _rm;
    final futures = <TickerFuture>[_scrim.reverse()];
    if (!rm) {
      final origin = widget.route.origin;
      final into = velocity == 0 && origin != null && origin.mounted ? GrowFrom.rectOf(origin) : null;
      final screen = Offset.zero & MediaQuery.sizeOf(context);
      if (into != null && into.overlaps(screen)) {
        _growOrigin = into;
        _shrinking = true;
        _y.stop();
        futures.add(
          _grow.animateTo(0, duration: HoloMotion.s + const Duration(milliseconds: 20), curve: HoloMotion.out),
        );
      } else {
        futures.add(springController(_y, _height + 48, HoloMotion.trayClose, velocity: velocity));
      }
    }
    try {
      await Future.wait(futures.map((f) => f.orCancel));
    } on TickerCanceled {
      return;
    }
    if (mounted) widget.route.finish(_result);
  }

  // ── Drag ──────────────────────────────────────────────────────────────────

  void _dragStart([Object? _]) {
    if (_closing) return;
    _y.stop();
    _dragRaw = math.max(0, _y.value);
    _height = _measure();
    setState(() => _dragging = true);
  }

  void _dragUpdate(double dy) {
    if (!_dragging) return;
    _dragRaw += dy;
    _y.value = _dragRaw >= 0 ? _dragRaw : rubberBand(_dragRaw, _height);
  }

  void _dragEnd(double v) {
    if (!_dragging) return;
    setState(() => _dragging = false);
    final y = _y.value;
    if (widget.route.dismissible && y > 0 && y + projectMomentum(v) > _height * 0.4) {
      _close(velocity: math.max(v, 300));
    } else if (_rm) {
      _y.animateTo(0, duration: const Duration(milliseconds: 120), curve: HoloMotion.out);
    } else {
      springController(_y, 0, releaseSpring(const HoloSpring(0.35), v), velocity: v);
    }
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final mq = MediaQuery.of(context);
    final rm = _rm;
    // The keyboard covers the gesture inset, so the larger of the two (not
    // their sum) is what the tray must clear.
    final lift = trayBottomInset(mq);
    final scrimColor = h.scrimStrong;
    // Wide screens: the tray spans the pages' content column, not the screen.
    final side = HoloSpace.s4 + HoloLayout.sideInset(mq.size.width);

    return Material(
      type: MaterialType.transparency,
      child: PopScope<Object?>(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) back();
        },
        child: Actions(
          actions: <Type, Action<Intent>>{
            DismissIntent: CallbackAction<DismissIntent>(
              onInvoke: (_) {
                back();
                return null;
              },
            ),
          },
          child: _TrayScope(
            controller: this,
            step: _step,
            historyLength: _history.length,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ExcludeSemantics(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.route.dismissible ? () => _close() : null,
                    child: FadeTransition(
                      opacity: CurvedAnimation(
                        parent: _scrim,
                        curve: HoloMotion.out,
                        reverseCurve: const FlippedCurve(HoloMotion.out),
                      ),
                      child: ColoredBox(color: scrimColor),
                    ),
                  ),
                ),
                Positioned(
                  left: side,
                  right: side,
                  bottom: lift + MorphingTray.keyboardGap,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: math.max(120, mq.size.height - mq.padding.top - 40 - lift),
                    ),
                    child: _animatedTray(h, rm),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _animatedTray(HoloTheme h, bool rm) {
    final tray = MorphingTrayPanel(
      key: _trayKey,
      child: Semantics(
        scopesRoute: true,
        namesRoute: true,
        explicitChildNodes: true,
        label: _step.title,
        child: AnimatedBuilder(
          animation: _grow,
          builder: (_, c) => Opacity(opacity: _growOrigin == null ? 1 : GrowFrom.contentOpacity(_grow.value), child: c),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(h, rm),
              Flexible(child: _body(rm)),
              _footer(rm),
            ],
          ),
        ),
      ),
    );

    // Toasts sit above the tray's resting top edge, solid. The anchor sits
    // outside the slide/grow transforms: the host reads its edge only when
    // anchors come and go, and this route's first frames are offstage, so
    // from inside it read the tray still below the screen and a toast that was
    // already showing stayed at the bottom, over the tray's buttons (QA1 B3).
    return ToastAnchor(
      solid: true,
      child: IgnorePointer(
        ignoring: _closing,
        child: AnimatedBuilder(
          animation: Listenable.merge([_y, _grow, _scrim]),
          builder: (context, child) {
            var opacity = 1.0;
            if (!_measured) {
              opacity = 0;
            } else if (rm) {
              opacity = _scrim.value;
            } else if (_shrinking) {
              opacity = (_grow.value / 0.06).clamp(0.0, 1.0);
            }
            Widget out = Transform.translate(offset: Offset(0, _y.value), child: child);
            if (_growOrigin != null) {
              final o = _growOrigin!;
              out = GrowFrom(
                origin: o,
                progress: _grow,
                originRadius: math.min(o.shortestSide / 2, 20),
                radius: HoloRadius.tray,
                child: out,
              );
            }
            return Opacity(opacity: opacity, child: out);
          },
          child: tray,
        ),
      ),
    );
  }

  Widget _header(HoloTheme h, bool rm) {
    final showBack = _history.isNotEmpty;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragStart: _dragStart,
      onVerticalDragUpdate: (d) => _dragUpdate(d.delta.dy),
      onVerticalDragEnd: (d) => _dragEnd(d.velocity.pixelsPerSecond.dy),
      onVerticalDragCancel: () => _dragEnd(0),
      child: MorphingTrayHeader(
        dragging: _dragging,
        back: AnimatedOpacity(
          opacity: showBack ? 1 : 0,
          duration: HoloMotion.xs,
          curve: HoloMotion.out,
          child: IgnorePointer(
            ignoring: !showBack,
            child: ExcludeSemantics(
              excluding: !showBack,
              child: HoloRoundButton(
                icon: HoloIcons.back,
                semanticLabel: 'Back',
                iconColor: h.text,
                onTap: showBack ? back : null,
              ),
            ),
          ),
        ),
        title: _title(h, rm),
        onClose: () => _step.closeGoesBack && _history.isNotEmpty ? back() : _close(),
      ),
    );
  }

  Widget _title(HoloTheme h, bool rm) {
    return AnimatedSwitcher(
      duration: rm ? Duration.zero : const Duration(milliseconds: 260),
      reverseDuration: rm ? Duration.zero : HoloMotion.xs,
      switchInCurve: const Interval(0.3, 1, curve: HoloMotion.out),
      switchOutCurve: const FlippedCurve(HoloMotion.out),
      layoutBuilder: (current, previous) => Stack(alignment: Alignment.center, children: [...previous, ?current]),
      child: Semantics(
        key: ValueKey<String>(_step.title),
        header: true,
        child: Text(
          _step.title,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: h.textStyles.barTitle.copyWith(height: 1.3),
        ),
      ),
    );
  }

  /// [TrayStep.footer], outside the body's scroll view. It cross-fades with
  /// the step (no slide: the buttons sit in the same place step to step).
  Widget _footer(bool rm) {
    final footer = _step.footer;
    return AnimatedSwitcher(
      duration: rm ? const Duration(milliseconds: 120) : _enterDelay + _enterDuration,
      reverseDuration: rm ? const Duration(milliseconds: 120) : _exitDuration,
      switchInCurve: HoloMotion.out,
      switchOutCurve: const FlippedCurve(HoloMotion.out),
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.bottomCenter,
        children: [
          for (final p in previous) IgnorePointer(child: ExcludeSemantics(child: p)),
          ?current,
        ],
      ),
      child: KeyedSubtree(
        key: ValueKey<Object>(_step.id),
        child: footer == null
            ? const SizedBox(width: double.infinity)
            : Padding(
                padding: const EdgeInsets.fromLTRB(HoloSpace.s5, HoloSpace.s4, HoloSpace.s5, HoloSpace.s5),
                child: Builder(builder: footer),
              ),
      ),
    );
  }

  Widget _body(bool rm) {
    final total = _enterDelay + _enterDuration;
    final delayFrac = _enterDelay.inMicroseconds / total.inMicroseconds;
    final sizeDuration = SpringCurve.recommendedDuration(_morphSpring);
    final sx = _dir < 0 ? 1.0 : -1.0;

    final switcher = AnimatedSwitcher(
      duration: rm ? const Duration(milliseconds: 120) : total,
      reverseDuration: rm ? const Duration(milliseconds: 120) : _exitDuration,
      layoutBuilder: (current, previous) => Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.topCenter,
        children: [
          for (final p in previous)
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: IgnorePointer(child: ExcludeSemantics(child: p)),
            ),
          ?current,
        ],
      ),
      transitionBuilder: (child, animation) {
        final incoming = child.key == ValueKey<Object>(_step.id);
        return AnimatedBuilder(
          animation: animation,
          child: child,
          builder: (_, c) {
            final a = animation.value;
            double opacity, dx;
            if (rm) {
              opacity = a;
              dx = 0;
            } else if (incoming) {
              final e = HoloMotion.out.transform(((a - delayFrac) / (1 - delayFrac)).clamp(0.0, 1.0));
              opacity = e;
              dx = -12 * sx * (1 - e);
            } else {
              final e = HoloMotion.out.transform(1 - a); // ease-out in time while leaving
              opacity = 1 - e;
              dx = 12 * sx * e;
            }
            return Opacity(
              opacity: opacity,
              child: Transform.translate(offset: Offset(dx, 0), child: c),
            );
          },
        );
      },
      child: KeyedSubtree(
        key: ValueKey<Object>(_step.id),
        child: Padding(
          padding: MorphingTray.bodyPadding(footer: _step.footer != null),
          child: Builder(builder: _step.builder),
        ),
      ),
    );

    return PullDownRelay(
      onStart: _dragStart,
      onUpdate: _dragUpdate,
      onEnd: _dragEnd,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(parent: ClampingScrollPhysics()),
        child: AnimatedSize(
          // Never Duration.zero: a zero-length controller completes synchronously
          // inside RenderAnimatedSize.performLayout and re-dirties it (assert).
          duration: rm ? const Duration(milliseconds: 1) : sizeDuration,
          curve: SpringCurve(_morphSpring, sizeDuration),
          alignment: Alignment.topCenter,
          child: switcher,
        ),
      ),
    );
  }
}

/// The tray's glass panel: radius 32, the strong glass fill and blur (the
/// background under Reduce transparency) and its shadow. The tray paints its
/// steps in it, and so does the Help demo, so both look the same.
class MorphingTrayPanel extends StatelessWidget {
  const MorphingTrayPanel({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return HoloPanelSurface(
      borderRadius: BorderRadius.circular(HoloRadius.tray),
      fill: h.solidGlass ? h.background : h.glass.fillStrong,
      blurSigma: h.solidGlass ? 0 : h.glass.blurStrong,
      shadow: [
        if (h.isDark)
          HoloTheme.cssShadow(0, 28, 56, -16, h.palette.shadowInk.withValues(alpha: .7))
        else
          HoloTheme.cssShadow(0, 24, 48, -16, h.text.withValues(alpha: .3)),
        ...h.glass.shadow,
      ],
      child: child,
    );
  }
}

/// The tray's header: the grab handle over a row with the [back] slot, the
/// centred [title] and ✕. The slot keeps its width when back is hidden, so
/// the title stays centred.
class MorphingTrayHeader extends StatelessWidget {
  const MorphingTrayHeader({
    super.key,
    required this.back,
    required this.title,
    required this.onClose,
    this.dragging = false,
  });
  final Widget back;
  final Widget title;
  final VoidCallback onClose;

  /// The handle darkens while the tray is dragged.
  final bool dragging;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        HoloGrabHandle(top: 10, active: dragging),
        Padding(
          padding: const EdgeInsets.fromLTRB(HoloSpace.s2, HoloSpace.s1, HoloSpace.s2, HoloSpace.s1),
          child: Row(
            children: [
              back,
              const SizedBox(width: HoloSpace.s1),
              Expanded(child: title),
              const SizedBox(width: HoloSpace.s1),
              HoloRoundButton(icon: HoloIcons.close, semanticLabel: 'Close', iconColor: h.textMuted, onTap: onClose),
            ],
          ),
        ),
      ],
    );
  }
}
