import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/holo_icon.dart';

/// Row swipes on Home (D34):
/// swipe toward the start (left in LTR) → **Delete**, revealed at the end
/// edge in `dangerStrong`; swipe toward the end (right in LTR) → **Rename**,
/// revealed at the start edge in `accent`. RTL mirrors the sides.
///
/// The reveal is a flat full-bleed rectangle:
/// one plain colour block, no border, outline, radius, glass or
/// shadow, filling the gap from the row's moving edge to the screen edge at
/// the row's full height. While swiped the row is opaque (`surface`) and
/// flat (its press scale lets go, [RowSwipeActive]). Icon (24 dp) + label
/// (12/600) sit centred in the gap: the icon fades in from 28 dp, the label
/// once it fits (gap ≥ label + 16, over 12 dp) while the icon rises to make
/// room. ≥ 40 % (at least 104 dp) is locked: the block deepens one step
/// (10 % black, 120 ms colour fade) + one haptic; no pop.
/// Release: < 72 dp springs closed; 72 dp – 40 % stays open on an 88 dp
/// block (the tap target); ≥ 40 % acts (Rename → [RowSwipe.onRename] at once
/// while the row springs home; Delete → the row slides off, then
/// [RowSwipe.onDelete]). Reduced motion: the row follows the finger, the
/// block has no transitions, open / close / commit snap.
///
/// The axis is decided after 8 dp (horizontal only if |dx| > 1.2·|dy|), so a
/// vertical scroll never becomes a swipe and a horizontal move beats the
/// row's hold. One row is open at a time ([RowSwipeGroup]).
abstract final class RowSwipeSpec {
  /// Below this the row springs closed.
  static const double revealMin = 72;

  /// The open row's block width.
  static const double openWidth = 88;

  /// Lock (commit) point: 40 % of the row width…
  static const double lockFraction = .4;

  /// …but never less than [revealMin] + 32.
  static const double lockMinExtra = 32;

  /// Movement before the axis is decided.
  static const double axisSlop = 8;

  /// Horizontal only if |dx| > this × |dy|.
  static const double axisRatio = 1.2;

  /// The settle: ~220 ms, critically damped, interruptible.
  static const HoloSpring spring = HoloSpring(0.2);

  /// A press elsewhere that closed an open row swallows a row tap this long.
  static const Duration swallow = Duration(milliseconds: 500);

  /// The locked block: `color-mix(base 90 %, black)`.
  static const double lockDarken = .10;

  /// The lock's colour change (none under reduced motion).
  static const Duration lockFade = Duration(milliseconds: 120);

  static const double iconSize = 24;

  /// Icon → label gap (`.hm-sw-c` gap 2).
  static const double labelGap = 2;

  /// The icon fades in from this gap width, over [iconFadeOver].
  static const double iconFadeFrom = 28;
  static const double iconFadeOver = 16;

  /// The label fades in once the gap is the label + this, over [labelFadeOver].
  static const double labelRoom = 16;
  static const double labelFadeOver = 12;

  static double lockPx(double width) => math.max(revealMin + lockMinExtra, width * lockFraction);

  /// The block's locked colour for [base].
  static Color lockColor(Color base) => Color.alphaBlend(Colors.black.withValues(alpha: lockDarken), base);

  /// Icon opacity for a gap [d] dp wide.
  static double iconOpacity(double d) => ((d - iconFadeFrom) / iconFadeOver).clamp(0.0, 1.0);

  /// Label opacity for a gap [d] dp wide and a label [labelWidth] wide.
  static double labelOpacity(double d, double labelWidth) =>
      ((d - labelWidth - labelRoom) / labelFadeOver).clamp(0.0, 1.0);

  /// Soft stop past the row edge.
  static double rubber(double d, double dim, [double c = .3]) => (1 - 1 / (d * c / dim + 1)) * dim;
}

/// Which action a row offset reveals.
enum SwipeSide { rename, delete }

/// [x] is the row's physical offset (+ = moved right). Delete is the move
/// toward the start edge (left in LTR, right in RTL).
SwipeSide swipeSideFor(double x, {required bool rtl}) => (x < 0) != rtl ? SwipeSide.delete : SwipeSide.rename;

/// True below a [RowSwipe] whose row is being swiped or rests off its place:
/// the row's press scale lets go so it stays flat and full size.
class RowSwipeActive extends InheritedWidget {
  const RowSwipeActive({super.key, required this.active, required super.child});

  final bool active;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RowSwipeActive>()?.active ?? false;

  @override
  bool updateShouldNotify(RowSwipeActive oldWidget) => oldWidget.active != active;
}

/// Keeps one row open at a time, closes it on a press elsewhere or a scroll,
/// and swallows the tap of the press that closed it.
class RowSwipeGroup extends ChangeNotifier {
  RowSwipeState? _open;
  RowSwipeState? _active;
  DateTime _swallowUntil = DateTime.fromMillisecondsSinceEpoch(0);

  /// The id of the row that is open (resting on its block), if any.
  String? get openId => _open?.widget.id;

  /// A finger is swiping a row right now.
  bool get swiping => _active != null;

  bool isOpen(String id) => _open?.widget.id == id;

  /// Closes the open row (springs it shut).
  void close() {
    final s = _open;
    if (s == null) return;
    _setOpen(null);
    if (s.mounted) s._close();
  }

  /// A pointer went down somewhere on Home: outside the open row, it closes
  /// that row and the next row tap within [RowSwipeSpec.swallow] does nothing.
  void pointerDown(Offset global) {
    final s = _open;
    if (s == null || !s.mounted) return;
    if (s._contains(global)) return;
    close();
    _swallowUntil = DateTime.now().add(RowSwipeSpec.swallow);
  }

  /// True (once) if a row tap should be ignored: the press closed a row.
  bool takeSwallowedTap() {
    if (DateTime.now().isBefore(_swallowUntil)) {
      _swallowUntil = DateTime.fromMillisecondsSinceEpoch(0);
      return true;
    }
    return false;
  }

  void _setOpen(RowSwipeState? s) {
    if (_open == s) return;
    _open = s;
    notifyListeners();
  }

  void _starting(RowSwipeState s) {
    _active = s;
    if (_open != null && _open != s) close();
    if (_open == s) _setOpen(null);
  }

  void _ended(RowSwipeState s) {
    if (_active == s) _active = null;
  }

  /// [s] stops being open or active. [quiet]: no notification (called while
  /// the tree builds or a row is disposed; Home rebuilds anyway).
  void _gone(RowSwipeState s, {bool quiet = false}) {
    if (_active == s) _active = null;
    if (_open == s) {
      _open = null;
      if (!quiet) notifyListeners();
    }
  }
}

/// Wraps one Home row with the swipe gesture, the colour block behind it
/// and the open block's button.
class RowSwipe extends StatefulWidget {
  const RowSwipe({
    super.key,
    required this.id,
    required this.title,
    required this.group,
    required this.onRename,
    required this.onDelete,
    required this.child,
    this.enabled = true,
  });

  final String id;

  /// The recording title, for the open block's label ("Rename “Weekly sync”").
  final String title;
  final RowSwipeGroup group;

  /// Runs at once on a full swipe (or the open block's tap) while the row
  /// springs home behind it.
  final VoidCallback onRename;

  /// Runs once the row has slid off (or at once under reduced motion); the
  /// row stays slid off, so the caller dissolves it. The argument is true
  /// when the row went off to the left (the dust then follows it leftward).
  final ValueChanged<bool> onDelete;
  final Widget child;

  /// False in select mode, search, or while a row is being dragged.
  final bool enabled;

  @override
  State<RowSwipe> createState() => RowSwipeState();
}

class RowSwipeState extends State<RowSwipe> with SingleTickerProviderStateMixin {
  late final AnimationController _x = AnimationController.unbounded(vsync: this);
  double _width = 0;
  double _base = 0;
  double _dx = 0;
  bool _dragging = false;
  bool _open = false;
  bool _locked = false;
  bool _committed = false;

  /// The row's physical offset (+ = moved right).
  double get offset => _x.value;

  @override
  void didUpdateWidget(RowSwipe oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled && !_committed && _x.value != 0) {
      widget.group._gone(this, quiet: true);
      _open = false;
      _settle(0);
    }
  }

  @override
  void dispose() {
    widget.group._gone(this, quiet: true);
    _x.dispose();
    super.dispose();
  }

  bool _contains(Offset global) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || !box.hasSize) return false;
    return (box.localToGlobal(Offset.zero) & box.size).contains(global);
  }

  double get _lockPx => RowSwipeSpec.lockPx(_width);

  bool get _rtl => Directionality.of(context) == TextDirection.rtl;

  Future<void> _settle(double to) {
    if (context.reduceMotion) {
      _x.value = to;
      return Future.value();
    }
    return _x.animateWith(SpringSimulation(RowSwipeSpec.spring.description, _x.value, to, 0, snapToEnd: true));
  }

  void _close() {
    _open = false;
    _locked = false;
    _settle(0);
  }

  // --- the gesture ---------------------------------------------------------

  void _onStart(DragStartDetails d) {
    if (_committed) return;
    _x.stop();
    widget.group._starting(this);
    _base = _x.value;
    _dx = 0;
    _open = false;
    _locked = _base.abs() >= _lockPx;
    setState(() => _dragging = true);
  }

  void _onUpdate(DragUpdateDetails d) {
    if (_committed) return;
    _dx += d.delta.dx;
    var x = _base + _dx;
    final w = _width;
    if (w > 0 && x.abs() > w) x = x.sign * (w + RowSwipeSpec.rubber(x.abs() - w, w));
    _x.value = x;
    final locked = x.abs() >= _lockPx;
    if (locked != _locked) {
      _locked = locked;
      // The one haptic of the swipe.
      if (locked) HoloHaptics.medium();
    }
  }

  void _onEnd([DragEndDetails? _]) {
    widget.group._ended(this);
    if (_committed) return;
    setState(() => _dragging = false);
    final x = _x.value;
    final d = x.abs();
    if (d < RowSwipeSpec.revealMin) {
      _locked = false;
      _settle(0);
      return;
    }
    if (d < _lockPx) {
      _open = true;
      widget.group._setOpen(this);
      setState(() {});
      _settle(x.sign * RowSwipeSpec.openWidth);
      return;
    }
    commit(swipeSideFor(x, rtl: _rtl));
  }

  void _onCancel() {
    widget.group._ended(this);
    if (_dragging) setState(() => _dragging = false);
    if (_committed || _open || _x.value == 0) return;
    _locked = false;
    _settle(0);
  }

  /// Runs [side]'s action as a full swipe (also the open block's tap).
  Future<void> commit(SwipeSide side) async {
    if (_committed) return;
    widget.group._gone(this);
    if (side == SwipeSide.rename) {
      // The tray opens straight away (title selected) while the row springs
      // home behind the dim.
      _open = false;
      _locked = false;
      setState(() {});
      _settle(0);
      widget.onRename();
      return;
    }
    // Delete: the row slides the rest of the way off, then the caller
    // dissolves the red row. Under reduced motion it goes at once.
    _committed = true;
    _open = true;
    setState(() {});
    final dir = _x.value == 0 ? (_rtl ? 1.0 : -1.0) : _x.value.sign;
    if (!context.reduceMotion) await _settle(dir * _width);
    if (mounted) widget.onDelete(dir < 0);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      _width = constraints.maxWidth;
      return RawGestureDetector(
        behavior: HitTestBehavior.translucent,
        gestures: <Type, GestureRecognizerFactory>{
          if (widget.enabled)
            _SwipeRecognizer: GestureRecognizerFactoryWithHandlers<_SwipeRecognizer>(
              () => _SwipeRecognizer(debugOwner: this),
              (r) => r
                ..onStart = _onStart
                ..onUpdate = _onUpdate
                ..onEnd = _onEnd
                ..onCancel = _onCancel,
            ),
        },
        child: AnimatedBuilder(
          animation: _x,
          child: widget.child,
          builder: (context, child) {
            final x = _x.value;
            return RowSwipeFrame(
              offset: x,
              full: x.abs() >= _lockPx,
              title: widget.title,
              onTap: _open ? () => commit(swipeSideFor(x, rtl: _rtl)) : null,
              child: RowSwipeActive(active: _dragging || x.abs() >= .5, child: child!),
            );
          },
        ),
      );
    });
  }
}

/// A row moved [offset] sideways (physical, + = right) over its
/// [SwipeActionLayer]; clipped to the row while moved. The row is opaque
/// (`surface`) while it is off its rest place, so only the gap shows colour.
/// [RowSwipe] paints with it, and so does the Help demo.
class RowSwipeFrame extends StatelessWidget {
  const RowSwipeFrame({
    super.key,
    required this.offset,
    required this.full,
    this.title = '',
    this.onTap,
    required this.child,
  });

  final double offset;

  /// Locked: the block's deeper colour.
  final bool full;

  final String title;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final x = offset;
    final shown = x.abs() >= .5;
    return ClipRect(
      clipBehavior: shown ? Clip.hardEdge : Clip.none,
      child: Stack(
        children: [
          Positioned.fill(
            child: shown
                ? LayoutBuilder(
                    builder: (context, c) => SwipeActionLayer(
                      offset: x,
                      width: c.maxWidth,
                      rtl: rtl,
                      locked: full,
                      title: title,
                      onTap: onTap,
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          Transform.translate(
            offset: Offset(x, 0),
            child: ColoredBox(color: shown ? h.surface : Colors.transparent, child: child),
          ),
        ],
      ),
    );
  }
}

/// The flat colour block behind a swiped row, painted for a row [offset]
/// (physical, + = moved right) on a row [width] wide. Used by [RowSwipe] and
/// by the Help demo, so both look the same.
class SwipeActionLayer extends StatelessWidget {
  const SwipeActionLayer({
    super.key,
    required this.offset,
    required this.width,
    required this.rtl,
    required this.locked,
    this.title = '',
    this.onTap,
  });

  final double offset;
  final double width;
  final bool rtl;

  /// Past the lock: one step deeper.
  final bool locked;
  final String title;

  /// The open block's tap (null while the row is not resting open).
  final VoidCallback? onTap;

  static const _labels = ['Rename', 'Delete'];

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final x = offset;
    final d = math.min(x.abs(), width);
    if (d < .5 || width <= 0) return const SizedBox.shrink();
    final side = swipeSideFor(x, rtl: rtl);
    final del = side == SwipeSide.delete;
    final base = del ? h.dangerStrong : h.accent;
    final ink = del ? h.onDanger : h.onAccent;
    final color = locked ? RowSwipeSpec.lockColor(base) : base;
    final label = del ? 'Delete' : 'Rename';
    final style = h.textStyles.caption.copyWith(color: ink, fontWeight: FontWeight.w600, height: 1.5);

    // The wider label decides when labels show.
    final scaler = MediaQuery.textScalerOf(context);
    var lw = 0.0, lh = 0.0;
    for (final l in _labels) {
      final tp = TextPainter(
        text: TextSpan(text: l, style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      lw = math.max(lw, tp.width);
      lh = math.max(lh, tp.height);
      tp.dispose();
    }
    final lo = RowSwipeSpec.labelOpacity(d, lw);
    // Icon alone = centred; it rises as the label comes in.
    final rise = (lh + RowSwipeSpec.labelGap) / 2 * (1 - lo);

    final fromLeft = x > 0;
    final reduce = context.reduceMotion;
    // The content is an 88 dp column centred in the gap; resting open it is
    // exactly the block at the screen edge (the tap target).
    final centre = fromLeft ? d / 2 : width - d / 2;

    final content = SizedBox(
      width: RowSwipeSpec.openWidth,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Transform.translate(
            offset: Offset(0, rise),
            child: Opacity(
              opacity: RowSwipeSpec.iconOpacity(d),
              child: HoloIcon(del ? HoloIcons.trash : HoloIcons.rename, size: RowSwipeSpec.iconSize, color: ink),
            ),
          ),
          const SizedBox(height: RowSwipeSpec.labelGap),
          Opacity(
            opacity: lo,
            child: Text(label, maxLines: 1, softWrap: false, overflow: TextOverflow.clip, style: style),
          ),
        ],
      ),
    );

    return Stack(
      children: [
        Positioned(
          top: 0,
          bottom: 0,
          left: fromLeft ? 0 : width - d,
          width: d,
          // Keyed per side: crossing from one side to the other is a new
          // block, not a colour fade.
          child: TweenAnimationBuilder<Color?>(
            key: ValueKey(side),
            tween: ColorTween(end: color),
            duration: reduce ? Duration.zero : RowSwipeSpec.lockFade,
            curve: HoloMotion.out,
            builder: (context, c, _) => ColoredBox(color: c ?? color),
          ),
        ),
        Positioned(
          top: 0,
          bottom: 0,
          left: centre - RowSwipeSpec.openWidth / 2,
          width: RowSwipeSpec.openWidth,
          child: onTap == null
              ? ExcludeSemantics(child: IgnorePointer(child: content))
              : Semantics(
                  button: true,
                  label: '$label “$title”',
                  excludeSemantics: true,
                  child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: content),
                ),
        ),
      ],
    );
  }
}

/// A horizontal drag that only claims the pointer when the first 8 dp of
/// movement are mostly sideways (|dx| > 1.2·|dy|). Anything else gives the
/// pointer up at once, so the list's vertical scroll (and pull-to-search)
/// keeps it. Claiming at 8 dp also beats the row's hold (400 ms).
class _SwipeRecognizer extends HorizontalDragGestureRecognizer {
  _SwipeRecognizer({super.debugOwner});

  Offset? _down;
  bool _decided = false;
  bool _horizontal = false;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _down = event.position;
    _decided = false;
    _horizontal = false;
    super.addAllowedPointer(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent && !_decided && _down != null) {
      final d = event.position - _down!;
      if (d.distance > RowSwipeSpec.axisSlop) {
        _decided = true;
        _horizontal = d.dx.abs() > RowSwipeSpec.axisRatio * d.dy.abs();
        if (!_horizontal) {
          resolve(GestureDisposition.rejected);
          stopTrackingPointer(event.pointer);
          return;
        }
      }
    }
    super.handleEvent(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(PointerDeviceKind pointerDeviceKind, double? deviceTouchSlop) =>
      _decided && _horizontal;

  @override
  String get debugDescription => 'row swipe';
}
