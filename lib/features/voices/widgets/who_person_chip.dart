// A saved person's chip in "Any known speakers?" (who_is_in.dart), and the
// shake when it is tapped past a speech provider's limit. Design:
// v2-voice.css .vp-chip, v2-voice.js A['vp-who-pick'], HANDOFF §6.16.

import 'package:flutter/material.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/holo_icon.dart';
import '../../transcription/widgets/recording_trays.dart' show SpeakerAvatar;
import '../models/voice_models.dart';

/// `.chip.vp-chip`: a 36 dp pill in a 44 dp target, 6 dp before a 28 dp
/// avatar; ticked = `text` fill with `bg` ink and a check. Past OpenAI's
/// limit ([available] false) it is at 60 % and read as unavailable, but
/// still takes a tap (`aria-disabled`): that tap explains the limit.
class WhoPersonChip extends StatelessWidget {
  const WhoPersonChip({super.key, required this.person, required this.on, required this.available, required this.onTap});
  final VoicePerson person;
  final bool on;
  final bool available;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final spk = h.speakerColorAt(person.profile.colorIndex);
    final ink = on ? h.onPill : h.textMuted;
    final dur = context.reduceMotion ? Duration.zero : const Duration(milliseconds: 120);
    final chip = Opacity(
      opacity: available ? 1 : .6,
      child: HoloPressable(
        semanticLabel: person.name,
        // As the folder chips: the flag plus a spoken "selected" (QA2: the
        // flag alone may not be read out by TalkBack).
        semanticValue: on ? 'selected' : null,
        selected: on,
        onTap: onTap,
        scale: .96,
        focusRadius: HoloRadius.pill,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: AnimatedContainer(
            duration: dur,
            curve: HoloMotion.out,
            constraints: const BoxConstraints(minHeight: 36, maxWidth: 240),
            padding: const EdgeInsets.fromLTRB(6, 4, HoloSpace.s4, 4),
            decoration: BoxDecoration(
              color: on ? h.pill : h.surface,
              borderRadius: BorderRadius.circular(HoloRadius.pill),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ExcludeSemantics(
                  child: Container(
                    width: 28,
                    height: 28,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      // `[aria-pressed] .avatar`: the colour at 30 % over bg.
                      color: on ? Color.lerp(h.background, spk, .30) : h.speakerTint(spk),
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      SpeakerAvatar.initialOf(person.name),
                      style: TextStyle(
                        fontFamily: HoloFonts.body,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: h.speakerInk(spk),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    person.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: h.textStyles.secondary.copyWith(color: ink, fontWeight: FontWeight.w500),
                  ),
                ),
                if (on) ...[
                  const SizedBox(width: 6),
                  HoloIcon(HoloIcons.check, size: 18, color: ink),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    if (available) return chip;
    // Read as unavailable, yet a double tap still runs [onTap].
    return Semantics(
      container: true,
      button: true,
      enabled: false,
      selected: on,
      label: person.name,
      onTap: onTap,
      excludeSemantics: true,
      child: chip,
    );
  }
}

/// Shakes [child] once sideways (`translate` 0, −4, 4, −2, 0 over 200 ms,
/// ease-out) each time [nudge] changes to a new non-null value: a chip
/// tapped past the limit. Nothing moves with reduced motion.
class WhoChipShake extends StatefulWidget {
  const WhoChipShake({super.key, required this.nudge, required this.child});

  final int? nudge;
  final Widget child;

  @override
  State<WhoChipShake> createState() => _WhoChipShakeState();
}

class _WhoChipShakeState extends State<WhoChipShake> with SingleTickerProviderStateMixin {
  static const _duration = Duration(milliseconds: 200);
  late final AnimationController _shake = AnimationController(vsync: this, duration: _duration);
  static final _offset = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 0, end: -4), weight: 1),
    TweenSequenceItem(tween: Tween(begin: -4, end: 4), weight: 1),
    TweenSequenceItem(tween: Tween(begin: 4, end: -2), weight: 1),
    TweenSequenceItem(tween: Tween(begin: -2, end: 0), weight: 1),
  ]).chain(CurveTween(curve: Curves.easeOut));

  @override
  void didUpdateWidget(WhoChipShake old) {
    super.didUpdateWidget(old);
    if (widget.nudge != null && widget.nudge != old.nudge && !context.reduceMotion) {
      _shake.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _shake.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _shake,
        child: widget.child,
        builder: (context, child) => Transform.translate(
          offset: Offset(_shake.isAnimating ? _offset.evaluate(_shake) : 0, 0),
          child: child,
        ),
      );
}
