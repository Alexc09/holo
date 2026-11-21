// Shared pieces of the onboarding setup steps:
// page frame, title/lead, CTA buttons with the "•••" beat, notes,
// the drawn ✓ and the soft aura behind the primers.

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/theme/holo_tokens.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/holo_screen_background.dart';

/// Height of the floating header (Back · progress · Skip), below the status bar.
const kObHeaderHeight = 64.0; // `.topbar`: 48 controls + 8 above and below

/// One setup page: its own full-bleed ground (pages slide over each other),
/// a scrolling body under the header and a pinned footer.
class ObPage extends StatelessWidget {
  const ObPage({super.key, required this.body, required this.footer, this.controller, this.wrapScroll});

  final List<Widget> body;
  final Widget footer;

  /// The body's scroll controller (the AI step scrolls it from its cue).
  final ScrollController? controller;

  /// Wraps the scrolling body, e.g. with a fade and a cue over its bottom edge.
  final Widget Function(Widget scroll)? wrapScroll;

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    // The footer rides on the keyboard, so the scrolling body (and anything
    // scrolled into view in it) always ends above the buttons and the keys.
    final kb = MediaQuery.viewInsetsOf(context).bottom;
    // A phone held sideways (~412 dp tall): the body gets the room the top
    // and bottom gaps would take (the content column there is narrower than
    // the screen, so text wraps more).
    final short = MediaQuery.sizeOf(context).height < 480;
    final scroll = SingleChildScrollView(
      controller: controller,
      padding: EdgeInsets.fromLTRB(HoloSpace.s5, short ? 0 : HoloSpace.s2, HoloSpace.s5, HoloSpace.s5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < body.length; i++) ...[
            if (i > 0) const SizedBox(height: HoloSpace.s5),
            body[i],
          ],
        ],
      ),
    );
    return HoloScreenBackground(
      child: Column(
        children: [
          SizedBox(height: pad.top + kObHeaderHeight),
          Expanded(child: wrapScroll?.call(scroll) ?? scroll),
          Padding(
            padding: EdgeInsets.fromLTRB(
                HoloSpace.s5, HoloSpace.s3, HoloSpace.s5, (short ? HoloSpace.s3 : HoloSpace.s6) + math.max(pad.bottom, kb)),
            child: footer,
          ),
        ],
      ),
    );
  }
}

/// `.ob-body h1`: Figtree 32/600/1.15, −2 % tracking. A heading for TalkBack.
class ObTitle extends StatelessWidget {
  const ObTitle(this.text, {super.key, this.center = false});
  final String text;
  final bool center;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return Semantics(
      header: true,
      child: Text(
        text,
        textAlign: center ? TextAlign.center : TextAlign.start,
        style: h.textStyles.screenTitleLarge.copyWith(
          fontSize: HoloFontSize.x3l,
          height: 1.15,
          letterSpacing: -0.02 * HoloFontSize.x3l,
          color: h.text,
        ),
      ),
    );
  }
}

/// `.lead`: body text in the second text tier.
class ObLead extends StatelessWidget {
  const ObLead(this.text, {super.key, this.center = false});
  final String text;
  final bool center;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return Text(
      text,
      textAlign: center ? TextAlign.center : TextAlign.start,
      style: h.textStyles.body.copyWith(color: h.textMuted),
    );
  }
}

/// `.ob-note`: an icon and a short line on a quiet surface.
class ObNote extends StatelessWidget {
  const ObNote({super.key, required this.icon, required this.child, this.live = false});
  final HoloIcons icon;
  final Widget child;

  /// Announce changes (the "One OpenAI key covers both" line).
  final bool live;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return Semantics(
      liveRegion: live,
      container: true,
      child: Container(
        padding: const EdgeInsets.all(HoloSpace.s4),
        decoration: BoxDecoration(color: h.surface, borderRadius: BorderRadius.circular(HoloRadius.control)),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(padding: const EdgeInsets.only(top: 1), child: HoloIcon(icon, size: 20, color: h.text)),
            const SizedBox(width: HoloSpace.s3),
            Expanded(
              child: DefaultTextStyle.merge(
                style: h.textStyles.secondary.copyWith(color: h.textMuted),
                child: child,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Text with **bold** runs, for notes and lists (`*x*` → strong, text ink).
Widget obRichText(BuildContext context, List<(String, bool)> runs, {TextStyle? style}) {
  final h = context.holo;
  final base = style ?? h.textStyles.secondary.copyWith(color: h.textMuted);
  return Text.rich(
    TextSpan(children: [
      for (final (t, strong) in runs)
        TextSpan(text: t, style: strong ? TextStyle(color: h.text, fontWeight: FontWeight.w600) : null),
    ]),
    style: base,
  );
}

/// `.ob-cta`: the big gradient pill. Pressing shows a short "•••" beat
/// (300 ms) before [onPressed] runs; [busy] keeps the dots while work runs;
/// [spinner] shows a ring instead (the finish button). Disabled = a quiet grey.
class ObPrimaryButton extends StatefulWidget {
  const ObPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.busy = false,
    this.spinner = false,
    this.beat = true,
    this.semanticLabel,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool busy;
  final bool spinner;
  final bool beat;
  final String? semanticLabel;

  @override
  State<ObPrimaryButton> createState() => _ObPrimaryButtonState();
}

class _ObPrimaryButtonState extends State<ObPrimaryButton> {
  bool _beating = false;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _tap() {
    final cb = widget.onPressed;
    if (cb == null || _beating || widget.busy || widget.spinner) return;
    if (!widget.beat || context.reduceMotion) {
      cb();
      return;
    }
    setState(() => _beating = true);
    _timer = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      setState(() => _beating = false);
      widget.onPressed?.call();
    });
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final enabled = widget.onPressed != null;
    final working = _beating || widget.busy;
    final ink = enabled ? h.onGradient : h.textSubtle;
    final Widget face;
    if (widget.spinner) {
      face = SizedBox(
        width: 16,
        height: 16,
        child: CircularProgressIndicator(strokeWidth: 2, color: ink),
      );
    } else if (working) {
      face = BeatDots(color: ink);
    } else {
      // One line, always (FIX_ROUND1): a long two-provider label shrinks to
      // fit instead of wrapping or overflowing.
      face = FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          widget.label,
          maxLines: 1,
          softWrap: false,
          textAlign: TextAlign.center,
          style: h.textStyles.button.copyWith(color: ink),
        ),
      );
    }
    return HoloPressable(
      onTap: enabled ? _tap : null,
      semanticLabel: working || widget.spinner ? '${widget.semanticLabel ?? widget.label}, working' : (widget.semanticLabel ?? widget.label),
      focusRadius: HoloRadius.pill,
      child: AnimatedContainer(
        duration: HoloMotion.s,
        curve: HoloMotion.out,
        constraints: const BoxConstraints(minHeight: 52),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s5, vertical: HoloSpace.s3),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(HoloRadius.pill),
          gradient: enabled ? h.accentGradient : null,
          color: enabled ? null : h.raisedHigh,
          boxShadow: enabled ? h.glowAccent : const [],
        ),
        child: AnimatedSwitcher(
          duration: HoloMotion.tabFade,
          switchInCurve: HoloMotion.out,
          switchOutCurve: const FlippedCurve(HoloMotion.out),
          child: KeyedSubtree(key: ValueKey('${widget.spinner}-$working'), child: face),
        ),
      ),
    );
  }
}

/// `.btn-outline` (Decline, Review again; Download all). With [beat],
/// pressing shows the "•••" beat (300 ms) before [onPressed] runs, as
/// [ObPrimaryButton] does.
class ObOutlineButton extends StatefulWidget {
  const ObOutlineButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.beat = false,
    this.minHeight = 52,
    this.onTapStart,
  });
  final String label;
  final VoidCallback? onPressed;

  /// Runs at the tap, before the beat (Download all ticks every box first).
  final VoidCallback? onTapStart;
  final bool beat;
  final double minHeight;

  @override
  State<ObOutlineButton> createState() => _ObOutlineButtonState();
}

class _ObOutlineButtonState extends State<ObOutlineButton> {
  static const _beatTime = Duration(milliseconds: 300);
  bool _beating = false;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _tap() {
    final onPressed = widget.onPressed;
    if (onPressed == null || _beating) return;
    widget.onTapStart?.call();
    if (!widget.beat || context.reduceMotion) {
      onPressed();
      return;
    }
    setState(() => _beating = true);
    _timer = Timer(_beatTime, () {
      if (!mounted) return;
      setState(() => _beating = false);
      widget.onPressed?.call();
    });
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return HoloPressable(
      onTap: widget.onPressed == null ? null : _tap,
      semanticLabel: _beating ? '${widget.label}, working' : widget.label,
      focusRadius: HoloRadius.pill,
      child: Container(
        constraints: BoxConstraints(minHeight: widget.minHeight),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s5, vertical: HoloSpace.s3),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(HoloRadius.pill),
          border: Border.all(color: h.lineStrong),
        ),
        child: _beating
            ? BeatDots(color: h.text)
            : Text(
                widget.label,
                textAlign: TextAlign.center,
                style: h.textStyles.button.copyWith(fontSize: HoloFontSize.sm, color: h.text),
              ),
      ),
    );
  }
}

/// `.btn-text` / `.ob-later` ("I'll add it later", "Not now", "Skip").
class ObTextButton extends StatelessWidget {
  const ObTextButton({super.key, required this.label, required this.onPressed, this.underline = false});
  final String label;
  final VoidCallback? onPressed;
  final bool underline;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    // `.ob-skip`: accent text nudged 25 % toward the text ink, ≥ 4.5:1 on
    // the aurora (plain accentText was 4.49:1 on Opal under the glow).
    final ink = Color.lerp(h.accentText, h.text, .25)!;
    return HoloPressable(
      onTap: onPressed,
      semanticLabel: label,
      focusRadius: HoloRadius.pill,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: HoloSpace.touchTargetMin, minWidth: 56),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: underline ? 0 : HoloSpace.s3),
          child: Align(
            widthFactor: 1,
            heightFactor: 1,
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: h.textStyles.button.copyWith(
                fontSize: HoloFontSize.sm,
                color: ink,
                decoration: underline ? TextDecoration.underline : null,
                decorationColor: ink,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// `.ob-btns`: two equal buttons side by side; stacked (primary on top)
/// when the labels no longer fit, e.g. at the largest font.
class ObButtonPair extends StatelessWidget {
  const ObButtonPair({
    super.key,
    required this.secondary,
    required this.primary,
    required this.secondaryLabel,
    required this.primaryLabel,
  });

  final Widget secondary;
  final Widget primary;

  /// Labels, only to decide whether the pair fits on one line.
  final String secondaryLabel;
  final String primaryLabel;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(builder: (context, c) {
      double width(String s, double size) {
        final tp = TextPainter(
          text: TextSpan(text: s, style: h.textStyles.button.copyWith(fontSize: size)),
          textDirection: Directionality.of(context),
          textScaler: scaler,
          maxLines: 1,
        )..layout();
        return tp.width + 2 * HoloSpace.s5;
      }

      final half = (c.maxWidth - HoloSpace.s3) / 2;
      final fits = width(secondaryLabel, HoloFontSize.sm) <= half && width(primaryLabel, HoloFontSize.md) <= half;
      if (fits) {
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(child: secondary),
            const SizedBox(width: HoloSpace.s3),
            Expanded(child: primary),
          ],
        );
      }
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [primary, const SizedBox(height: HoloSpace.s2), secondary],
      );
    });
  }
}

/// `.beat-dots`: three dots that rise in turn (900 ms loop, 120 ms apart).
/// Only while something is working; still under reduced motion.
class BeatDots extends StatefulWidget {
  const BeatDots({super.key, required this.color});
  final Color color;

  @override
  State<BeatDots> createState() => _BeatDotsState();
}

class _BeatDotsState extends State<BeatDots> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (context.reduceMotion) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = context.reduceMotion;
    return Semantics(
      label: 'Working',
      child: SizedBox(
        height: 16,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) => Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < 3; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                _dot(still ? null : ((_c.value * 900 - i * 120) % 900) / 900),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _dot(double? t) {
    // 0 → 40 %: rise 3 px, .35 → 1 opacity; 40 → 100 %: back.
    double k = 0;
    if (t != null) {
      k = t < .4 ? HoloMotion.inOut.transform(t / .4) : 1 - HoloMotion.inOut.transform((t - .4) / .6);
    }
    return Transform.translate(
      offset: Offset(0, -3 * k),
      child: Opacity(
        opacity: t == null ? .8 : .35 + .65 * k,
        child: Container(width: 7, height: 7, decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle)),
      ),
    );
  }
}

/// The ✓ that draws itself (`.ob-check`, 420 ms ease-out after 120 ms).
class DrawnCheck extends StatefulWidget {
  const DrawnCheck({super.key, required this.size, required this.color, this.strokeWidth = 2.4, this.animate = true});
  final double size;
  final Color color;
  final double strokeWidth;
  final bool animate;

  @override
  State<DrawnCheck> createState() => _DrawnCheckState();
}

class _DrawnCheckState extends State<DrawnCheck> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 540));

  @override
  void initState() {
    super.initState();
    if (widget.animate) {
      _c.forward();
    } else {
      _c.value = 1;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (context.reduceMotion) _c.value = 1;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = CurvedAnimation(parent: _c, curve: const Interval(120 / 540, 1, curve: HoloMotion.out));
    return CustomPaint(
      size: Size.square(widget.size),
      painter: _CheckPainter(t, widget.color, widget.strokeWidth),
    );
  }
}

class _CheckPainter extends CustomPainter {
  _CheckPainter(this.t, this.color, this.stroke) : super(repaint: t);
  final Animation<double> t;
  final Color color;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 24;
    final path = Path()
      ..moveTo(6.5 * k, 12.5 * k)
      ..relativeLineTo(3.6 * k, 3.6 * k)
      ..relativeLineTo(7.4 * k, -8 * k);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke * k
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final metric = path.computeMetrics().first;
    canvas.drawPath(metric.extractPath(0, metric.length * t.value.clamp(0.0, 1.0)), paint);
  }

  @override
  bool shouldRepaint(_CheckPainter old) => old.color != color || old.stroke != stroke || old.t != t;
}

/// `--glow-aura`: three soft colour pools (time-of-day tint over the theme's
/// clay colours) behind a primer disc or the Done mark. Static.
class AuraGlow extends StatelessWidget {
  const AuraGlow({super.key, required this.size});
  final Size size;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final hour = DateTime.now().hour;
    final tod = HoloShared.timeOfDayGlow[hour < 5
            ? 'night'
            : hour < 12
                ? 'morning'
                : hour < 17
                    ? 'afternoon'
                    : hour < 21
                        ? 'evening'
                        : 'night'] ??
        HoloShared.timeOfDayGlow.values.first;
    final blobs = h.palette.gradientRecordOrb;
    final amt = h.isDark ? .45 : .55;
    Color mix(int i) => Color.lerp(blobs[math.min(i, blobs.length - 1)], tod[i], amt)!;
    // `.pr-aura { border-radius: 50%; opacity: .85; filter: blur(6px) }`:
    // clipped to its circle, then softened.
    return IgnorePointer(
      child: Opacity(
        opacity: .85,
        child: ImageFiltered(
          imageFilter: ui.ImageFilter.blur(sigmaX: 6, sigmaY: 6),
          child: ClipOval(child: CustomPaint(size: size, painter: _AuraPainter([mix(0), mix(1), mix(2)]))),
        ),
      ),
    );
  }
}

class _AuraPainter extends CustomPainter {
  _AuraPainter(this.c);
  final List<Color> c;

  @override
  void paint(Canvas canvas, Size size) {
    // radial-gradient(W% H% at X% Y%, colour@a 0%, transparent fade%)
    void pool(double x, double y, double w, double hgt, Color color, double a, double fade) {
      final cx = x * size.width, cy = y * size.height, rx = w * size.width, ry = hgt * size.height;
      canvas.save();
      canvas.translate(cx, cy);
      canvas.scale(rx, ry);
      canvas.drawCircle(
        Offset.zero,
        1,
        Paint()
          ..shader = RadialGradient(
            colors: [color.withValues(alpha: a), color.withValues(alpha: 0)],
            stops: [0, fade],
          ).createShader(Rect.fromCircle(center: Offset.zero, radius: 1)),
      );
      canvas.restore();
    }

    pool(.50, .85, .70, .60, c[2], .40, .72);
    pool(.78, .24, .55, .50, c[1], .50, .70);
    pool(.22, .30, .60, .55, c[0], .60, .70);
  }

  @override
  bool shouldRepaint(_AuraPainter old) => old.c != c;
}
