// Full-screen action overlay plus the small surface helpers the other C2
// widgets share.
//
// Motion:
// - The page behind is NOT live-blurred. On open the page is snapshotted once
//   at 0.5× device pixel ratio, pre-blurred once (σ 18), and that image is
//   cross-faded in over the live page and scaled to .94 (origin 50 % / 40 %,
//   corners rounding to 32). Once open, the pages underneath go offstage
//   (frozen: no painting, no tickers) behind the opaque stand-in.
// - The card rises from below on spring .36 / .08 (or grows from its origin
//   on .36 / .06); the page behind rides the same response (.36 in, .32 out).
//   Rows arrive with the card (no stagger).
// - Close: 200-ish ms; the card sinks on .32 / 0 carrying a swipe's velocity,
//   or shrinks back into its origin (280 ms ease-out) when it has one.
// - Swipe down from the handle/header: 1:1, rubber-band upward, projected
//   release (> 160 px closes), spring back on .36 with bounce only after a
//   flick (≤ .15).
// - Reduced motion: snapshot + card fade in 150 ms, out 140 ms; no scale, no
//   rise; the swipe still tracks the finger.
// - Reduce transparency: no blur (sharp snapshot, dimmed), solid card.

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart' show Material, MaterialType;
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../motion/motion.dart';
import '../theme/holo_theme_ext.dart';
import 'content_column.dart';
import 'grow_from.dart';
import 'holo_icon.dart';
import 'toast_host.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Snapshot backdrop
// ─────────────────────────────────────────────────────────────────────────────

/// A one-time picture of the page under a surface, optionally pre-blurred,
/// so the surface can show "blurred page behind" without a live
/// `BackdropFilter`. Used by [FullScreenOverlay]; S2's
/// recorder sheet can hand one to `SpringSheet(backdrop:)`.
///
/// The owner must [dispose] it.
class BackdropSnapshot {
  BackdropSnapshot._(this.image, this.rect, this.blurred);

  /// The picture (GPU-resident; drawn stretched over [rect]).
  final ui.Image image;

  /// The captured area in global logical coordinates (normally the screen).
  final Rect rect;

  /// Whether [image] was pre-blurred.
  final bool blurred;

  void dispose() => image.dispose();

  /// Captures the page that [context] belongs to: the outermost
  /// `RenderRepaintBoundary` above [context] (a route's page boundary), at
  /// [scale] × device pixel ratio, then blurs it once with [blurSigma]
  /// (logical px; 0 = keep it sharp).
  ///
  /// Waits for the end of the current frame first so the page is fully
  /// painted. Returns null when nothing suitable can be captured (the caller
  /// then falls back to a live blur or a plain scrim).
  ///
  /// Note: a context inside a non-opaque route (e.g. the `/record` sheet)
  /// captures only that route, not the page under it.
  static Future<BackdropSnapshot?> capture(
    BuildContext context, {
    double blurSigma = HoloBlur.overlay,
    double scale = 0.5,
  }) async {
    RenderRepaintBoundary? boundary;
    RenderObject? node = context.findRenderObject();
    while (node != null) {
      if (node is RenderRepaintBoundary) boundary = node;
      node = node.parent;
    }
    if (boundary == null) return null;
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    await SchedulerBinding.instance.endOfFrame;
    if (!boundary.attached || !boundary.hasSize || boundary.size.isEmpty) return null;
    final pixelRatio = math.max(0.25, dpr * scale);
    final ui.Image raw;
    try {
      raw = boundary.toImageSync(pixelRatio: pixelRatio);
    } catch (_) {
      return null;
    }
    final rect = boundary.localToGlobal(Offset.zero) & boundary.size;
    if (blurSigma <= 0) return BackdropSnapshot._(raw, rect, false);
    final sigma = blurSigma * pixelRatio;
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawImage(
      raw,
      Offset.zero,
      Paint()
        ..filterQuality = FilterQuality.low
        ..imageFilter = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.clamp),
    );
    final picture = recorder.endRecording();
    final blurred = picture.toImageSync(raw.width, raw.height);
    picture.dispose();
    raw.dispose();
    return BackdropSnapshot._(blurred, rect, true);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Shared surface helpers (C2). Swap HoloPanelSurface for C1's GlassSurface
// once it lands if their looks match; the API here stays small on purpose.
// ─────────────────────────────────────────────────────────────────────────────

/// A rounded panel: fill + 1 px rim (glass line) + 1 px top highlight (glass
/// edge) + a shadow drawn only OUTSIDE the shape (CSS box-shadow semantics,
/// so it never darkens a translucent fill).
///
/// [blurSigma] > 0 adds a live `BackdropFilter` behind the fill; leave it 0
/// when the backdrop is already blurred (overlay snapshot) or the fill is
/// opaque (solid glass / dialogs).
class HoloPanelSurface extends StatelessWidget {
  const HoloPanelSurface({
    super.key,
    required this.borderRadius,
    required this.fill,
    required this.child,
    this.blurSigma = 0,
    this.shadow = const [],
    this.rim = true,
    this.ring = true,
  });

  final BorderRadius borderRadius;
  final Color fill;
  final double blurSigma;
  final List<BoxShadow> shadow;

  /// 1 px top highlight (glass edge).
  final bool rim;

  /// 1 px hairline ring (glass line) with the rim; dialogs turn it off.
  final bool ring;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    Widget body = CustomPaint(
      foregroundPainter: rim
          ? _RimPainter(borderRadius: borderRadius, line: ring ? h.glass.line : null, edge: h.glass.edge)
          : null,
      child: ColoredBox(color: fill, child: child),
    );
    // Always in the tree (just disabled), so switching blur on/off never
    // rebuilds the content underneath (a drag in progress would be lost).
    body = BackdropFilter(
      enabled: blurSigma > 0,
      filter: ui.ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
      child: body,
    );
    body = ClipRRect(borderRadius: borderRadius, child: body);
    if (shadow.isEmpty) return body;
    return CustomPaint(
      painter: _OutsetShadowPainter(borderRadius: borderRadius, shadows: shadow),
      child: body,
    );
  }
}

class _RimPainter extends CustomPainter {
  _RimPainter({required this.borderRadius, required this.line, required this.edge});
  final BorderRadius borderRadius;
  final Color? line;
  final Color edge;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = borderRadius.toRRect(Offset.zero & size);
    if (line != null) {
      canvas.drawRRect(
        rrect.deflate(0.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = line!,
      );
    }
    // Top highlight: a 1 px light line along the inside of the top edge that
    // fades out down the corners.
    final band = math.max(borderRadius.topLeft.y, borderRadius.topRight.y).clamp(2.0, size.height);
    canvas.save();
    canvas.clipRRect(rrect);
    canvas.drawRRect(
      rrect.shift(const Offset(0, 1)).deflate(0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = ui.Gradient.linear(Offset.zero, Offset(0, band), [edge, edge.withValues(alpha: 0)]),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RimPainter old) => old.borderRadius != borderRadius || old.line != line || old.edge != edge;
}

class _OutsetShadowPainter extends CustomPainter {
  _OutsetShadowPainter({required this.borderRadius, required this.shadows});
  final BorderRadius borderRadius;
  final List<BoxShadow> shadows;

  @override
  void paint(Canvas canvas, Size size) {
    final shape = borderRadius.toRRect(Offset.zero & size);
    canvas.save();
    final outside = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect((Offset.zero & size).inflate(200))
      ..addRRect(shape);
    canvas.clipPath(outside);
    for (final s in shadows) {
      // Not `s.toPaint()`: flutter_test sets `debugDisableShadows`, which
      // strips the blur and paints a hard band in screen renders. The device
      // always blurs, so paint the blur explicitly and the render matches it.
      final paint = Paint()
        ..color = s.color
        ..maskFilter = s.blurSigma > 0 ? MaskFilter.blur(BlurStyle.normal, s.blurSigma) : null;
      canvas.drawRRect(shape.shift(s.offset).inflate(s.spreadRadius), paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OutsetShadowPainter old) => old.borderRadius != borderRadius || !_listEq(old.shadows, shadows);
}

bool _listEq<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// A tappable for C2's buttons and rows: keyboard focusable (Enter/Space
/// activate, 2 px focus ring), press-scale feedback (`PressScale`, built on
/// `Listener`, so it never steals the gesture), and button (or tab)
/// semantics.
class HoloPressable extends StatefulWidget {
  const HoloPressable({
    super.key,
    required this.child,
    required this.onTap,
    this.semanticLabel,
    this.semanticValue,
    this.tab = false,
    this.selected,
    this.autofocus = false,
    this.focusNode,
    this.scale = HoloMotion.pressScale,
    this.focusRadius = HoloRadius.control,
    this.onKeyEvent,
    this.onLongPress,
    this.semanticHint,
  });

  final Widget child;

  /// Null disables it.
  final VoidCallback? onTap;

  /// Optional hold action (e.g. a speaker chip's voice preview, D24).
  final VoidCallback? onLongPress;

  /// Read after the label, e.g. "Long-press to hear this voice".
  final String? semanticHint;

  /// Replaces the child's own semantics when set.
  final String? semanticLabel;

  /// Read after the label (e.g. "2 of 5").
  final String? semanticValue;

  /// Tab semantics (inside a `SemanticsRole.tabBar`) instead of button.
  final bool tab;
  final bool? selected;
  final bool autofocus;
  final FocusNode? focusNode;
  final double scale;
  final double focusRadius;
  final FocusOnKeyEventCallback? onKeyEvent;

  @override
  State<HoloPressable> createState() => _HoloPressableState();
}

class _HoloPressableState extends State<HoloPressable> {
  bool _focusVisible = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    Widget child = PressScale(enabled: enabled, scale: widget.scale, child: widget.child);
    child = CustomPaint(
      foregroundPainter: _focusVisible
          ? _FocusRingPainter(color: context.holo.focus, radius: widget.focusRadius)
          : null,
      child: child,
    );
    child = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      excludeFromSemantics: true,
      child: child,
    );
    child = FocusableActionDetector(
      enabled: enabled,
      autofocus: widget.autofocus,
      focusNode: widget.focusNode,
      onShowFocusHighlight: (v) => setState(() => _focusVisible = v),
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onTap?.call();
            return null;
          },
        ),
      },
      child: child,
    );
    if (widget.onKeyEvent != null) {
      child = Focus(canRequestFocus: false, skipTraversal: true, onKeyEvent: widget.onKeyEvent, child: child);
    }
    return Semantics(
      container: true,
      button: widget.tab ? null : true,
      role: widget.tab ? SemanticsRole.tab : null,
      selected: widget.selected,
      enabled: enabled,
      label: widget.semanticLabel,
      value: widget.semanticValue,
      hint: widget.semanticHint,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      excludeSemantics: widget.semanticLabel != null,
      child: child,
    );
  }
}

class _FocusRingPainter extends CustomPainter {
  _FocusRingPainter({required this.color, required this.radius});
  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      RRect.fromRectAndRadius((Offset.zero & size).inflate(1), Radius.circular(radius + 1)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_FocusRingPainter old) => old.color != color || old.radius != radius;
}

/// A 40 dp round header button in a 44 dp slot (overlay ✕ / ✓ / 🗑, tray ← / ✕).
class HoloRoundButton extends StatelessWidget {
  const HoloRoundButton({
    super.key,
    required this.icon,
    required this.semanticLabel,
    required this.onTap,
    this.background,
    this.gradient,
    this.iconColor,
    this.shadow = const [],
    this.autofocus = false,
  });

  final HoloIcons icon;
  final String semanticLabel;
  final VoidCallback? onTap;
  final Color? background;
  final Gradient? gradient;
  final Color? iconColor;
  final List<BoxShadow> shadow;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: 44,
      child: HoloPressable(
        onTap: onTap,
        semanticLabel: semanticLabel,
        autofocus: autofocus,
        focusRadius: 20,
        child: Center(
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: gradient == null ? background : null,
              gradient: gradient,
              boxShadow: shadow,
            ),
            alignment: Alignment.center,
            child: HoloIcon(icon, size: 20, color: iconColor ?? context.holo.text),
          ),
        ),
      ),
    );
  }
}

/// The 36 × 4 grab handle at the top of the overlay card, tray and sheet.
class HoloGrabHandle extends StatelessWidget {
  const HoloGrabHandle({super.key, this.top = 8, this.active = false});
  final double top;

  /// Darker while dragging.
  final bool active;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return ExcludeSemantics(
      child: Padding(
        padding: EdgeInsets.only(top: top),
        child: Center(
          child: Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: active ? h.textSubtle : h.lineStrong,
              borderRadius: BorderRadius.circular(HoloRadius.pill),
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Overlay content model
// ─────────────────────────────────────────────────────────────────────────────

/// One rounded action row: label (+ optional sub) on the left, optional
/// trailing text, 20 dp icon in a 28 dp slot on the right. Danger rows are red.
class OverlayAction {
  const OverlayAction({
    required this.label,
    this.sub,
    this.icon,
    this.trailing,
    this.danger = false,
    this.enabled = true,
    this.onSelected,
  });

  final String label;
  final String? sub;
  final HoloIcons? icon;
  final String? trailing;
  final bool danger;
  final bool enabled;

  /// Called right after the overlay starts closing (so a tray or dialog it
  /// opens comes up while the overlay leaves). Rows that don't apply should be
  /// left out by the caller, not disabled.
  final VoidCallback? onSelected;
}

/// A section of the overlay. With more than one, the header shows them as a
/// segmented text control (e.g. Share · Organize · Actions).
class OverlaySection {
  const OverlaySection({required this.id, required this.label, this.actions = const [], this.builder, this.pinned});

  final String id;
  final String label;

  /// Rendered as rows below [builder]'s content.
  final List<OverlayAction> actions;

  /// Custom content above the rows (folder grid, search field, …). Use
  /// `FullScreenOverlay.of(context)` inside it to close or switch sections.
  final WidgetBuilder? builder;

  /// Content pinned under the header, above the scrolling body (a search
  /// field that stays put while the list scrolls, as CSS `position: sticky`).
  final WidgetBuilder? pinned;
}

/// Lets custom section content control the open overlay.
abstract class FullScreenOverlayHandle {
  /// Plays the exit, then removes the overlay.
  void close();

  /// Switches section (no-op for an unknown id).
  void setSection(String id);

  String get section;
}

// ─────────────────────────────────────────────────────────────────────────────
// FullScreenOverlay
// ─────────────────────────────────────────────────────────────────────────────

/// The action overlay: a floating card (radius 34, inset 10, above the
/// gesture bar) over a blurred, dimmed, scaled-back snapshot of the app.
abstract final class FullScreenOverlay {
  /// Opens the overlay. Completes when it has fully closed.
  ///
  /// Give either [sections] (≥ 1; more than one shows the segmented header)
  /// or a [title] with [actions] and/or [builder] (one implicit section, e.g.
  /// the ☰ menu).
  ///
  /// - [onDelete]: shows the round red 🗑 on the left; tapping it closes the
  ///   overlay, then calls it (the caller confirms with `showConfirmDialog`).
  /// - [onConfirm]: shows the round accent ✓ on the right instead of ✕;
  ///   called with the current section id after the overlay starts closing.
  /// - [origin]: the control that opened it; the card grows out of it and
  ///   shrinks back into it on close (when it is still on screen).
  /// - [pinned]: with [title], content that stays under the header while
  ///   [builder]'s content scrolls (see [OverlaySection.pinned]).
  static Future<void> show(
    BuildContext context, {
    String? title,
    List<OverlaySection> sections = const [],
    String? initialSection,
    List<OverlayAction> actions = const [],
    WidgetBuilder? builder,
    WidgetBuilder? pinned,
    VoidCallback? onDelete,
    ValueChanged<String>? onConfirm,
    BuildContext? origin,
  }) async {
    assert(sections.isNotEmpty || title != null || actions.isNotEmpty || builder != null);
    final list = sections.isNotEmpty
        ? sections
        : [OverlaySection(id: 'main', label: title ?? '', actions: actions, builder: builder, pinned: pinned)];
    final navigator = Navigator.of(context);
    final solid = context.holo.solidGlass;
    final originRect = GrowFrom.rectOf(origin);
    unawaited(HoloHaptics.light());
    final snapshot = await BackdropSnapshot.capture(
      context,
      blurSigma: solid ? 0 : HoloBlur.overlay,
      scale: solid ? 1 : 0.5,
    );
    if (!navigator.mounted) {
      snapshot?.dispose();
      return;
    }
    await navigator.push(
      _OverlayRoute(
        config: _OverlayConfig(
          title: title,
          sections: list,
          initialSection: initialSection,
          onDelete: onDelete,
          onConfirm: onConfirm,
          // Kept only to re-measure on close, behind an `origin.mounted` check.
          // ignore: use_build_context_synchronously
          origin: origin,
          originRect: originRect,
        ),
        snapshot: snapshot,
      ),
    );
  }

  /// The open overlay around [context] (inside section content), or null.
  static FullScreenOverlayHandle? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_OverlayScope>()?.handle;

  static FullScreenOverlayHandle of(BuildContext context) {
    final h = maybeOf(context);
    assert(h != null, 'FullScreenOverlay.of() called outside an overlay');
    return h!;
  }
}

class _OverlayConfig {
  const _OverlayConfig({
    required this.title,
    required this.sections,
    required this.initialSection,
    required this.onDelete,
    required this.onConfirm,
    required this.origin,
    required this.originRect,
  });
  final String? title;
  final List<OverlaySection> sections;
  final String? initialSection;
  final VoidCallback? onDelete;
  final ValueChanged<String>? onConfirm;
  final BuildContext? origin;
  final Rect? originRect;
}

class _OverlayRoute extends HoloSelfAnimatedRoute<void> {
  _OverlayRoute({required this.config, required this.snapshot});
  final _OverlayConfig config;
  final BackdropSnapshot? snapshot;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) =>
      _OverlayPage(route: this);

  @override
  void dispose() {
    snapshot?.dispose();
    super.dispose();
  }
}

class _OverlayScope extends InheritedWidget {
  const _OverlayScope({required this.handle, required this.section, required super.child});
  final FullScreenOverlayHandle handle;
  final String section;

  @override
  bool updateShouldNotify(_OverlayScope old) => old.section != section;
}

class _OverlayPage extends StatefulWidget {
  const _OverlayPage({required this.route});
  final _OverlayRoute route;

  @override
  State<_OverlayPage> createState() => _OverlayPageState();
}

class _OverlayPageState extends State<_OverlayPage> with TickerProviderStateMixin implements FullScreenOverlayHandle {
  static const _pageScale = HoloTheme.overlayPageScale; // .94
  static const _closeDistance = 160.0;

  /// 0..1 (springs past 1): page-behind progress (fade, scale, dim).
  late final AnimationController _p = AnimationController.unbounded(vsync: this);

  /// Card translation in px (0 = rest).
  late final AnimationController _y = AnimationController.unbounded(vsync: this);

  /// 0..1 grow-from-origin progress (1 = rest).
  late final AnimationController _grow = AnimationController.unbounded(vsync: this, value: 1);

  final GlobalKey _cardKey = GlobalKey();
  late String _section;
  bool _measured = false;
  bool _closing = false;
  bool _shrinking = false;
  bool _dragging = false;
  double _dragRaw = 0;
  double _cardHeight = 0;
  Rect? _growOrigin;
  int _sectionDir = 1;

  _OverlayConfig get _c => widget.route.config;

  @override
  String get section => _section;

  @override
  void initState() {
    super.initState();
    final ids = _c.sections.map((s) => s.id);
    _section = ids.contains(_c.initialSection) ? _c.initialSection! : _c.sections.first.id;
    _growOrigin = _c.originRect;
    if (_growOrigin != null) _grow.value = 0;
    WidgetsBinding.instance.addPostFrameCallback((_) => _open());
  }

  @override
  void dispose() {
    _p.dispose();
    _y.dispose();
    _grow.dispose();
    super.dispose();
  }

  bool get _rm => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  Future<void> _open() async {
    if (!mounted || _closing) return;
    final box = _cardKey.currentContext?.findRenderObject() as RenderBox?;
    _cardHeight = box?.hasSize == true ? box!.size.height : 400;
    final rm = _rm;
    if (rm) _growOrigin = null;
    if (!rm && _growOrigin == null) _y.value = _cardHeight + 48;
    if (rm) _grow.value = 1;
    setState(() => _measured = true);
    final TickerFuture done;
    if (rm) {
      done = _p.animateTo(1, duration: HoloMotion.reducedMotionFade, curve: HoloMotion.out);
    } else {
      done = springController(_p, 1, HoloMotion.overlayCardIn, distanceTolerance: 0.002);
      if (_growOrigin != null) {
        springController(_grow, 1, HoloMotion.overlayCardGrowFrom, distanceTolerance: 0.002);
      } else {
        springController(_y, 0, HoloMotion.overlayCardIn);
      }
    }
    try {
      await done.orCancel;
    } on TickerCanceled {
      return;
    }
    // Resting: the snapshot stands in for the app, so freeze what's under it.
    if (mounted && !_closing && widget.route.snapshot != null) widget.route.setCovering(true);
  }

  @override
  void close() => _close();

  Future<void> _close({double velocity = 0, VoidCallback? then}) async {
    if (_closing) {
      return;
    }
    _closing = true;
    widget.route.setCovering(false);
    setState(() {});
    final rm = _rm;
    final futures = <TickerFuture>[];
    if (rm) {
      futures.add(_p.animateTo(0, duration: const Duration(milliseconds: 140), curve: HoloMotion.out));
    } else {
      futures.add(springController(_p, 0, HoloMotion.overlayCardOut, distanceTolerance: 0.002));
      final origin = _c.origin;
      final into = velocity == 0 && origin != null && origin.mounted ? GrowFrom.rectOf(origin) : null;
      if (into != null && _onScreen(into)) {
        _growOrigin = into;
        _shrinking = true;
        _y.stop();
        futures.add(_grow.animateTo(0, duration: const Duration(milliseconds: 280), curve: HoloMotion.out));
      } else {
        futures.add(springController(_y, _cardHeight + 60, HoloMotion.overlayCardOut, velocity: velocity));
      }
    }
    then?.call();
    try {
      await Future.wait(futures.map((f) => f.orCancel));
    } on TickerCanceled {
      return;
    }
    if (mounted) widget.route.finish();
  }

  bool _onScreen(Rect r) {
    final size = MediaQuery.sizeOf(context);
    return r.overlaps(Offset.zero & size) && r.width > 0 && r.height > 0;
  }

  @override
  void setSection(String id) {
    if (_closing || id == _section || !_c.sections.any((s) => s.id == id)) return;
    final from = _c.sections.indexWhere((s) => s.id == _section);
    final to = _c.sections.indexWhere((s) => s.id == id);
    HoloHaptics.selection();
    setState(() {
      _sectionDir = to > from ? 1 : -1;
      _section = id;
    });
  }

  // ── Drag (handle / header) ────────────────────────────────────────────────

  void _dragStart(DragStartDetails d) {
    if (_closing) return;
    _y.stop();
    _dragging = true;
    _dragRaw = _y.value;
    setState(() {});
  }

  void _dragUpdate(DragUpdateDetails d) {
    if (!_dragging) return;
    _dragRaw += d.delta.dy;
    _y.value = _dragRaw >= 0 ? _dragRaw : rubberBand(_dragRaw, 80);
  }

  void _dragEnd(DragEndDetails d) {
    if (!_dragging) return;
    _dragging = false;
    setState(() {});
    final v = d.velocity.pixelsPerSecond.dy;
    if (_y.value + projectMomentum(v, 0.99) > _closeDistance) {
      _close(velocity: math.max(v, 400));
    } else if (_rm) {
      _y.animateTo(0, duration: const Duration(milliseconds: 120), curve: HoloMotion.out);
    } else {
      springController(_y, 0, releaseSpring(const HoloSpring(0.36), v), velocity: v);
    }
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final mq = MediaQuery.of(context);
    final snapshot = widget.route.snapshot;
    final band = Color.alphaBlend(h.overlayScrim, h.background);
    // Same test as Material's ThemeData.estimateBrightnessForColor.
    final lum = band.computeLuminance();
    final bandDark = (lum + 0.05) * (lum + 0.05) <= 0.15;
    final rm = _rm;

    final backdrop = CustomPaint(
      size: Size.infinite,
      painter: _BackdropPainter(
        progress: _p,
        cardY: _y,
        snapshot: snapshot,
        background: h.background,
        scrim: h.overlayScrim,
        scale: rm ? 1 : _pageScale,
      ),
    );

    final card = _buildCard(context, h, rm);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: HoloTheme.overlayStyleFor(dark: bandDark),
      child: Material(
        type: MaterialType.transparency,
        child: PopScope<void>(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _close();
          },
          child: Actions(
            actions: <Type, Action<Intent>>{
              DismissIntent: CallbackAction<DismissIntent>(
                onInvoke: (_) {
                  _close();
                  return null;
                },
              ),
            },
            child: _OverlayScope(
              handle: this,
              section: _section,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ExcludeSemantics(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _close,
                      child: RepaintBoundary(child: backdrop),
                    ),
                  ),
                  // Wide screens: the card spans the pages' content column.
                  Positioned(
                    left: 10 + HoloLayout.sideInset(mq.size.width),
                    right: 10 + HoloLayout.sideInset(mq.size.width),
                    bottom: mq.padding.bottom + 6,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: math.max(0, mq.size.height - mq.padding.top - mq.padding.bottom - 24),
                      ),
                      child: card,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCard(BuildContext context, HoloTheme h, bool rm) {
    final sections = _c.sections;
    final current = sections.firstWhere((s) => s.id == _section);
    final multi = sections.length > 1;
    final hasSnapshot = widget.route.snapshot != null;
    final radius = BorderRadius.circular(HoloRadius.overlay);
    final semanticsLabel = multi ? (_c.title ?? 'Actions') : (_c.title ?? current.label);

    final header = GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragStart: _dragStart,
      onVerticalDragUpdate: _dragUpdate,
      onVerticalDragEnd: _dragEnd,
      onVerticalDragCancel: () => _dragEnd(DragEndDetails()),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          HoloGrabHandle(top: 8, active: _dragging),
          Padding(
            padding: EdgeInsets.fromLTRB(HoloSpace.s3, multi ? HoloSpace.s2 : 2, HoloSpace.s3, HoloSpace.s2),
            child: Row(
              children: [
                if (_c.onDelete != null)
                  HoloRoundButton(
                    icon: HoloIcons.trash,
                    semanticLabel: 'Delete',
                    background: h.danger,
                    iconColor: h.onDanger,
                    onTap: _closing
                        ? null
                        : () {
                            HoloHaptics.medium();
                            _close(then: _c.onDelete);
                          },
                  )
                else
                  const SizedBox(width: 44),
                const SizedBox(width: HoloSpace.s2),
                Expanded(
                  child: multi
                      ? _Segments(
                          sections: sections,
                          selected: _section,
                          onSelect: setSection,
                          label: _c.title ?? 'Sections',
                        )
                      : Semantics(
                          header: true,
                          child: Text(
                            _c.title ?? current.label,
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: h.textStyles.barTitle.copyWith(fontSize: HoloFontSize.md),
                          ),
                        ),
                ),
                const SizedBox(width: HoloSpace.s2),
                if (_c.onConfirm != null)
                  HoloRoundButton(
                    icon: HoloIcons.check,
                    semanticLabel: 'Done',
                    gradient: h.accentGradient,
                    iconColor: h.onGradient,
                    shadow: [HoloTheme.cssShadow(0, 4, 12, -4, h.palette.gradientAccent[1].withValues(alpha: .6))],
                    onTap: _closing
                        ? null
                        : () {
                            HoloHaptics.success();
                            final id = _section;
                            _close(then: () => _c.onConfirm!(id));
                          },
                  )
                else
                  HoloRoundButton(
                    icon: HoloIcons.close,
                    semanticLabel: 'Close',
                    background: h.text.withValues(alpha: .07),
                    iconColor: h.textMuted,
                    autofocus: current.actions.isEmpty && !multi,
                    onTap: _closing ? null : _close,
                  ),
              ],
            ),
          ),
        ],
      ),
    );

    final sizeSpring = const HoloSpring(0.36);
    final sizeDuration = SpringCurve.recommendedDuration(sizeSpring);
    final body = Flexible(
      child: SingleChildScrollView(
        physics: const ClampingScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(HoloSpace.s3, HoloSpace.s1, HoloSpace.s3, HoloSpace.s3),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AnimatedSize(
              // Never Duration.zero: a zero-length controller completes synchronously
              // inside RenderAnimatedSize.performLayout and re-dirties it (assert).
              duration: rm ? const Duration(milliseconds: 1) : sizeDuration,
              curve: SpringCurve(sizeSpring, sizeDuration),
              alignment: Alignment.topCenter,
              child: AnimatedSwitcher(
                duration: HoloMotion.tabFade,
                switchInCurve: HoloMotion.out,
                switchOutCurve: const FlippedCurve(HoloMotion.out),
                layoutBuilder: _stackLayout,
                transitionBuilder: (child, animation) {
                  final incoming = child.key == ValueKey<String>(_section);
                  final dx = rm ? 0.0 : 8.0 * _sectionDir * (incoming ? 1 : -1);
                  return FadeTransition(
                    opacity: animation,
                    child: AnimatedBuilder(
                      animation: animation,
                      builder: (_, c) => Transform.translate(offset: Offset(dx * (1 - animation.value), 0), child: c),
                      child: child,
                    ),
                  );
                },
                child: KeyedSubtree(
                  key: ValueKey<String>(_section),
                  child: Semantics(
                    role: multi ? SemanticsRole.tabPanel : null,
                    container: multi,
                    child: _SectionBody(
                      section: current,
                      onAction: (a) {
                        HoloHaptics.light();
                        _close(then: a.onSelected);
                      },
                      autofocusFirst: !multi,
                    ),
                  ),
                ),
              ),
            ),
            // A card too tall for a toast above it keeps its toast at the
            // bottom; the last row can still scroll clear of it.
            const ToastRoom(),
          ],
        ),
      ),
    );

    Widget surface = HoloPanelSurface(
      key: _cardKey,
      borderRadius: radius,
      fill: h.solidGlass ? h.background : h.glass.fillStrong,
      // The snapshot is already blurred; only without one does the card blur live.
      blurSigma: h.solidGlass || hasSnapshot ? 0 : h.glass.blurStrong,
      shadow: h.shadowOverlayCard,
      child: AnimatedBuilder(
        animation: _grow,
        builder: (_, c) => Opacity(opacity: _growOrigin == null ? 1 : GrowFrom.contentOpacity(_grow.value), child: c),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            header,
            if (current.pinned != null)
              SizedBox(
                width: double.infinity,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(HoloSpace.s3, HoloSpace.s1, HoloSpace.s3, 0),
                  child: Builder(builder: current.pinned!),
                ),
              ),
            body,
          ],
        ),
      ),
    );

    surface = Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: semanticsLabel,
      // Toasts sit above the card's top edge, solid
      // (above an open sheet), instead of over its last rows.
      child: ToastAnchor(solid: true, child: surface),
    );

    return IgnorePointer(
      ignoring: _closing,
      child: AnimatedBuilder(
        animation: Listenable.merge([_y, _grow, _p]),
        builder: (context, child) {
          var opacity = 1.0;
          if (!_measured) {
            opacity = 0;
          } else if (rm) {
            opacity = _p.value.clamp(0.0, 1.0);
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
              radius: HoloRadius.overlay,
              child: out,
            );
          }
          return Opacity(opacity: opacity, child: out);
        },
        child: surface,
      ),
    );
  }
}

Widget _stackLayout(Widget? current, List<Widget> previous) {
  return Stack(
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
  );
}

class _BackdropPainter extends CustomPainter {
  _BackdropPainter({
    required this.progress,
    required this.cardY,
    required this.snapshot,
    required this.background,
    required this.scrim,
    required this.scale,
  }) : super(repaint: Listenable.merge([progress, cardY]));

  final Animation<double> progress;
  final Animation<double> cardY;
  final BackdropSnapshot? snapshot;
  final Color background;
  final Color scrim;
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    final p = progress.value;
    final a = p.clamp(0.0, 1.0);
    if (a <= 0) return;
    // A swipe down lightens the dim (clamp(1 − y/400, .3, 1)).
    final dim = (1 - math.max(0.0, cardY.value) / 400).clamp(0.3, 1.0);
    final screen = Offset.zero & size;
    final snap = snapshot;
    if (snap != null) {
      canvas.drawRect(screen, Paint()..color = background.withValues(alpha: a));
      final s = 1 - (1 - scale) * p;
      final pivot = Offset(size.width * 0.5, size.height * 0.4);
      canvas.save();
      canvas.translate(pivot.dx, pivot.dy);
      canvas.scale(s);
      canvas.translate(-pivot.dx, -pivot.dy);
      if (scale < 1) {
        canvas.clipRRect(RRect.fromRectAndRadius(snap.rect, Radius.circular(32 * a)));
      }
      final src = Rect.fromLTWH(0, 0, snap.image.width.toDouble(), snap.image.height.toDouble());
      canvas.drawImageRect(
        snap.image,
        src,
        snap.rect,
        Paint()
          ..filterQuality = FilterQuality.low
          ..color = Color.fromRGBO(0, 0, 0, a),
      );
      canvas.restore();
    }
    canvas.drawRect(screen, Paint()..color = scrim.withValues(alpha: scrim.a * a * dim));
  }

  @override
  bool shouldRepaint(_BackdropPainter old) =>
      old.snapshot != snapshot || old.background != background || old.scrim != scrim || old.scale != scale;
}

class _Segments extends StatelessWidget {
  const _Segments({required this.sections, required this.selected, required this.onSelect, required this.label});

  final List<OverlaySection> sections;
  final String selected;
  final ValueChanged<String> onSelect;
  final String label;

  KeyEventResult _onKey(int i, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final next = switch (e.logicalKey) {
      LogicalKeyboardKey.arrowRight => i + 1,
      LogicalKeyboardKey.arrowLeft => i - 1,
      _ => null,
    };
    if (next == null || next < 0 || next >= sections.length) return KeyEventResult.ignored;
    onSelect(sections[next].id);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final n = sections.length;
    return Semantics(
      role: SemanticsRole.tabBar,
      label: label,
      container: true,
      explicitChildNodes: true,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < n; i++)
              _SegmentTab(
                label: sections[i].label,
                active: sections[i].id == selected,
                semanticValue: '${i + 1} of $n',
                onTap: () => onSelect(sections[i].id),
                onKeyEvent: (_, e) => _onKey(i, e),
                style: h.textStyles.chip,
                activeColor: h.text,
                idleColor: h.textSubtle,
              ),
          ],
        ),
      ),
    );
  }
}

class _SegmentTab extends StatelessWidget {
  const _SegmentTab({
    required this.label,
    required this.active,
    required this.semanticValue,
    required this.onTap,
    required this.onKeyEvent,
    required this.style,
    required this.activeColor,
    required this.idleColor,
  });

  final String label;
  final bool active;
  final String semanticValue;
  final VoidCallback onTap;
  final FocusOnKeyEventCallback onKeyEvent;
  final TextStyle style;
  final Color activeColor;
  final Color idleColor;

  @override
  Widget build(BuildContext context) {
    return HoloPressable(
      onTap: onTap,
      tab: true,
      selected: active,
      autofocus: active,
      semanticLabel: label,
      semanticValue: semanticValue,
      focusRadius: 10,
      onKeyEvent: onKeyEvent,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Center(
            widthFactor: 1,
            child: AnimatedDefaultTextStyle(
              duration: HoloMotion.xs,
              curve: HoloMotion.out,
              style: style.copyWith(
                fontSize: 13,
                letterSpacing: 13 * 0.06,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: active ? activeColor : idleColor,
              ),
              child: Text(label.toUpperCase(), maxLines: 1, softWrap: false),
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionBody extends StatelessWidget {
  const _SectionBody({required this.section, required this.onAction, required this.autofocusFirst});
  final OverlaySection section;
  final ValueChanged<OverlayAction> onAction;
  final bool autofocusFirst;

  @override
  Widget build(BuildContext context) {
    final actions = section.actions;
    final n = actions.length;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (section.builder != null) Builder(builder: section.builder!),
        if (section.builder != null && n > 0) const SizedBox(height: HoloSpace.s2),
        for (var i = 0; i < n; i++) ...[
          if (i > 0) const SizedBox(height: HoloSpace.s2),
          OverlayActionRow(
            action: actions[i],
            semanticValue: n > 1 ? '${i + 1} of $n' : null,
            autofocus: autofocusFirst && i == 0 && section.builder == null,
            onTap: actions[i].enabled ? () => onAction(actions[i]) : null,
          ),
        ],
      ],
    );
  }
}

/// The overlay's rounded action row, public so section builders can reuse it
/// for their own lists (it does not close the overlay by itself).
class OverlayActionRow extends StatelessWidget {
  const OverlayActionRow({
    super.key,
    required this.action,
    required this.onTap,
    this.semanticValue,
    this.autofocus = false,
  });

  final OverlayAction action;
  final VoidCallback? onTap;
  final String? semanticValue;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final ink = action.danger ? h.danger : h.text;
    final label = action.sub == null ? action.label : '${action.label}, ${action.sub}';
    final lines = MediaQuery.textScalerOf(context).scale(16) > 16 ? 2 : 1;
    return Opacity(
      opacity: onTap == null ? 0.45 : 1,
      child: HoloPressable(
        onTap: onTap,
        autofocus: autofocus,
        semanticLabel: label,
        semanticValue: semanticValue,
        scale: 0.98,
        focusRadius: HoloRadius.panel,
        child: Container(
          constraints: BoxConstraints(minHeight: action.sub == null ? 52 : 60),
          padding: const EdgeInsets.fromLTRB(HoloSpace.s4, HoloSpace.s2, HoloSpace.s3, HoloSpace.s2),
          decoration: BoxDecoration(
            color: h.text.withValues(alpha: .06),
            borderRadius: BorderRadius.circular(HoloRadius.panel),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // One line (nowrap + ellipsis); with large
                    // text a second line before it ellipsizes.
                    Text(
                      action.label,
                      maxLines: lines,
                      overflow: TextOverflow.ellipsis,
                      style: h.textStyles.body.copyWith(color: ink, height: 1.3),
                    ),
                    if (action.sub != null)
                      Text(
                        action.sub!,
                        maxLines: lines,
                        overflow: TextOverflow.ellipsis,
                        style: h.textStyles.caption.copyWith(fontWeight: FontWeight.w400, height: 1.3),
                      ),
                  ],
                ),
              ),
              if (action.trailing != null) ...[
                const SizedBox(width: HoloSpace.s3),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 126),
                  child: Text(action.trailing!, maxLines: 1, overflow: TextOverflow.ellipsis, style: h.textStyles.meta),
                ),
              ],
              const SizedBox(width: HoloSpace.s3),
              SizedBox(
                width: 28,
                child: action.icon == null
                    ? null
                    : Center(child: HoloIcon(action.icon!, size: 20, color: action.danger ? h.danger : h.textMuted)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
