import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../motion/motion.dart';
import '../theme/holo_theme_ext.dart';
import 'holo_icon.dart';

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
