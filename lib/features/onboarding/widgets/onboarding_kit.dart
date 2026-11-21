// Shared pieces of the onboarding setup steps:
// page frame, title/lead, CTA buttons with the "•••" beat, notes.
// The drawn ✓ and the soft aura behind the primers live in
// onboarding_marks.dart (re-exported here).

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/holo_screen_background.dart';

import 'onboarding_marks.dart';

export 'onboarding_marks.dart';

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
