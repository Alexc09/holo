// "Before you save": the one-time reminder before the first voice clip is
// saved (and before the first import). Design: v2-voice.js vpStepConsent,
// v2-voice.css .vp-consent.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/pref_keys.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/morphing_tray.dart';
import '../../local_ai/providers/ai_place.dart' show AiPlace, aiPlaceProvider;
import '../../transcription/widgets/transcript_states.dart' show HoloPrimaryButton, HoloTonalButton;

/// Whether the reminder was accepted on this phone (pref
/// [PrefKeys.voiceConsentSeen], never in backups).
abstract final class VoiceConsent {
  static Future<bool> seen() async => (await SharedPreferences.getInstance()).getBool(PrefKeys.voiceConsentSeen) ?? false;

  static Future<void> markSeen() async =>
      (await SharedPreferences.getInstance()).setBool(PrefKeys.voiceConsentSeen, true);
}

/// The reminder as a tray step. "I understand" records it
/// ([VoiceConsent.markSeen]) and then calls [onAccept]; Back steps back (or
/// closes the tray when it is the first step).
TrayStep voiceConsentStep({required VoidCallback onAccept}) => TrayStep(
      title: 'Before you save',
      builder: (context) => const _ConsentBody(),
      footer: (context) {
        final tray = MorphingTray.of(context);
        return _Footer(
          left: HoloTonalButton(label: 'Back', expand: true, onTap: () => tray.canGoBack ? tray.back() : tray.close()),
          right: HoloPrimaryButton(
            label: 'I understand',
            expand: true,
            onTap: () async {
              await VoiceConsent.markSeen();
              onAccept();
            },
          ),
        );
      },
    );

class _ConsentBody extends ConsumerWidget {
  const _ConsentBody();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = context.holo;
    // Who hears the clips follows Where AI runs (QA 1.1.8 Bug 6; Help › Name speakers).
    final whereSent = switch (ref.watch(aiPlaceProvider)) {
      AiPlace.cloud => 'They go to your speech-to-text provider only when a transcription uses them.',
      AiPlace.phone => 'holo matches them on this phone: nothing is sent.',
      AiPlace.both =>
        'A cloud transcription sends them only to your speech-to-text provider; on this phone, nothing is sent.',
    };
    // `.vp-consent`: centred, gap s3, s2 above and below; 56 dp accent-soft
    // circle with a 28 dp shield; the line 16/500 text, at most ~30ch.
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: HoloSpace.s2),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(color: h.accentSoft, shape: BoxShape.circle),
              alignment: Alignment.center,
              child: HoloIcon(HoloIcons.shield, size: 28, color: h.accentInk),
            ),
          ),
          const SizedBox(height: HoloSpace.s3),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 280),
            child: Text(
              'A voice can identify someone. Only save people who’ve agreed.',
              textAlign: TextAlign.center,
              style: h.textStyles.body.copyWith(fontWeight: FontWeight.w500, color: h.text),
            ),
          ),
          const SizedBox(height: HoloSpace.s3),
          // `.legal`: 12 text-3, line-height 1.6.
          Text(
            'Clips stay on this phone and in your backups. $whereSent',
            textAlign: TextAlign.center,
            style: h.textStyles.caption.copyWith(fontWeight: FontWeight.w400, height: 1.6),
          ),
        ],
      ),
    );
  }
}

/// `.tray-actions`: two equal halves, gap s2; the primary keeps its label on
/// one line when it needs more than half.
class _Footer extends StatelessWidget {
  const _Footer({required this.left, required this.right});
  final Widget left;
  final Widget right;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final half = (c.maxWidth - HoloSpace.s2) / 2;
        return Row(
          children: [
            Expanded(child: left),
            const SizedBox(width: HoloSpace.s2),
            ConstrainedBox(
              constraints: BoxConstraints(minWidth: half, maxWidth: math.max(half, c.maxWidth - HoloSpace.s2 - 104)),
              child: IntrinsicWidth(child: right),
            ),
          ],
        );
      });
}
