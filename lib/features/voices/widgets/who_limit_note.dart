// A speech provider's limit on people in "Any known speakers?" (OpenAI: 4).
// Design: v2-voice.js vpPeopleStep / vpCapSay / A['vp-who-pick'], v2-voice.css
// .vp-who-cap and .vp-cap, HANDOFF §6.16, FOR_CODE_AGENT D3 notes 16–20.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/config/api_provider.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../settings/widgets/settings_kit.dart' show HoloButton, HoloButtonKind;

/// The notice's first line once [cap] people are ticked on [provider].
String whoLimitReachedTitle(ApiProvider provider, int cap) => 'That’s $cap, the most ${provider.label} allows.';

/// The notice's second line: the two ways forward.
const whoLimitReachedHelp = 'Untick someone to swap, or use another speech-to-text model.';

/// What a screen reader hears again on a tap past the limit.
String whoLimitReachedAnnouncement(ApiProvider provider, int cap) =>
    '${whoLimitReachedTitle(provider, cap)} $whoLimitReachedHelp';

/// How long the notice keeps its flash colour after a tap past the limit
/// (D3 note 20: with reduced motion and haptics off, the flash is all that
/// shows).
const kWhoLimitFlashHold = Duration(milliseconds: 900);

/// Under the chips while [provider] limits people to [cap]:
/// - under it, `.vp-who-cap`: a quiet line, "OpenAI takes up to 4 people ·
///   2 ticked" (no count with nobody ticked);
/// - at it, `.vp-cap`: a notice on a soft panel, read out when it appears,
///   with Change model ([onChangeModel] gets the button's GLOBAL rect to grow
///   the menu from). Each new [nudges] value (a tap past the limit) flashes
///   its colour for [kWhoLimitFlashHold].
class WhoLimitNote extends StatefulWidget {
  const WhoLimitNote({
    super.key,
    required this.provider,
    required this.cap,
    required this.ticked,
    this.nudges = 0,
    this.onChangeModel,
  });

  final ApiProvider provider;
  final int cap;
  final int ticked;
  final int nudges;
  final void Function(Rect anchor)? onChangeModel;

  @override
  State<WhoLimitNote> createState() => _WhoLimitNoteState();
}

class _WhoLimitNoteState extends State<WhoLimitNote> {
  bool _flashing = false;
  Timer? _flashEnd;

  @override
  void didUpdateWidget(WhoLimitNote old) {
    super.didUpdateWidget(old);
    if (widget.nudges != old.nudges) {
      _flashEnd?.cancel();
      _flashing = true;
      _flashEnd = Timer(kWhoLimitFlashHold, () {
        if (mounted) setState(() => _flashing = false);
      });
    }
  }

  @override
  void dispose() {
    _flashEnd?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final t = h.textStyles;
    final full = widget.ticked >= widget.cap;
    if (!full) {
      // `.vp-who-cap`: 14 text-3, an 18 dp info icon, gap s2, s3 above.
      final count = widget.ticked > 0 ? ' · ${widget.ticked} ticked' : '';
      return Padding(
        padding: const EdgeInsets.only(top: HoloSpace.s3),
        child: Row(
          children: [
            HoloIcon(HoloIcons.info, size: 18, color: h.textSubtle),
            const SizedBox(width: HoloSpace.s2),
            Expanded(
              child: Text(
                '${widget.provider.label} takes up to ${widget.cap} people$count',
                style: t.secondary.copyWith(color: h.textSubtle),
              ),
            ),
          ],
        ),
      );
    }
    // `.vp-cap`: surface panel, control radius, s3 × s4 padding; flashes to
    // accent-soft in 80 ms and fades back over dur-m (`.is-nudged`).
    final reduce = context.reduceMotion;
    final fade = reduce
        ? HoloMotion.tabFade
        : _flashing
            ? const Duration(milliseconds: 80)
            : HoloMotion.m;
    return Padding(
      padding: const EdgeInsets.only(top: HoloSpace.s3),
      child: AnimatedContainer(
        duration: fade,
        curve: HoloMotion.out,
        padding: const EdgeInsets.symmetric(vertical: HoloSpace.s3, horizontal: HoloSpace.s4),
        decoration: BoxDecoration(
          color: _flashing ? h.accentSoft : h.surface,
          borderRadius: BorderRadius.circular(HoloRadius.control),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // `.vp-cap-ic`: an 18 dp accent-ink icon centred in a 22 dp row
            // (the first line's height).
            SizedBox(
              height: 22,
              child: Center(child: HoloIcon(HoloIcons.info, size: 18, color: h.accentInk)),
            ),
            const SizedBox(width: HoloSpace.s3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // `.vp-cap-msg[role=status]`: 14/1.5; the title text 500,
                  // the help text-2.
                  Semantics(
                    liveRegion: true,
                    container: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          whoLimitReachedTitle(widget.provider, widget.cap),
                          style: t.secondary.copyWith(color: h.text, fontWeight: FontWeight.w500),
                        ),
                        Text(whoLimitReachedHelp, style: t.secondary.copyWith(color: h.textMuted)),
                      ],
                    ),
                  ),
                  const SizedBox(height: HoloSpace.s3),
                  // `.vp-cap-btn`: tonal, 44 dp tall.
                  Builder(
                    builder: (button) => HoloButton(
                      label: 'Change model',
                      kind: HoloButtonKind.tonal,
                      minHeight: HoloSpace.touchTargetMin,
                      onTap: widget.onChangeModel == null
                          ? null
                          : () {
                              final box = button.findRenderObject() as RenderBox?;
                              if (box == null || !box.hasSize) return;
                              widget.onChangeModel!(box.localToGlobal(Offset.zero) & box.size);
                            },
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
