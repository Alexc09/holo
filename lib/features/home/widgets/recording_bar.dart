import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/glass_surface.dart';
import '../../../core/widgets/rolling_ticker.dart';
import '../../recording/services/headless_recording_controller.dart';
import 'home_formatting.dart';

/// The slim "Recording 12:03 · Open" bar (plan D-H6 B) that sits above the
/// Record pill while a recording runs with the sheet closed: after Android
/// back on the half sheet, or when the home-screen widget started it. The
/// whole bar opens the recorder; [onOpen] gets the bar's context so the sheet
/// can grow out of it.
class RecordingBar extends ConsumerWidget {
  const RecordingBar({super.key, required this.onOpen});

  final void Function(BuildContext origin) onOpen;

  static const double height = 44;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = context.holo;
    final type = h.textStyles;
    final (elapsed, paused) = ref.watch(headlessRecordingProvider.select((s) => (s.elapsed, s.isPaused)));
    final time = formatDuration(elapsed.inMilliseconds);
    final status = paused ? 'Paused' : 'Recording';
    final spoken = '$status, ${elapsed.inMinutes} minutes ${elapsed.inSeconds % 60} seconds';

    return Padding(
      padding: const EdgeInsets.fromLTRB(HoloSpace.s4, 0, HoloSpace.s4, HoloSpace.s2),
      child: Builder(
        builder: (barContext) => HoloPressable(
          semanticLabel: '$spoken. Open the recorder',
          onTap: () {
            HoloHaptics.light();
            onOpen(barContext);
          },
          scale: .98,
          focusRadius: HoloRadius.pill,
          child: GlassSurface(
            strong: true,
            borderRadius: BorderRadius.circular(HoloRadius.pill),
            padding: const EdgeInsets.fromLTRB(HoloSpace.s4, 0, HoloSpace.s4, 0),
            child: SizedBox(
              height: height,
              child: Row(
                children: [
                  AnimatedOpacity(
                    duration: context.motionDuration(HoloMotion.s),
                    opacity: paused ? .45 : 1,
                    child: Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(color: h.record, shape: BoxShape.circle),
                    ),
                  ),
                  const SizedBox(width: HoloSpace.s2),
                  Flexible(
                    child: Text(
                      status,
                      style: type.secondary.copyWith(color: h.text, fontWeight: FontWeight.w600),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: HoloSpace.s2),
                  ExcludeSemantics(
                    child: RollingTicker(time, style: HoloType.tabular(type.secondary.copyWith(color: h.textMuted))),
                  ),
                  const Spacer(),
                  Text('Open', style: type.secondary.copyWith(color: h.accentText, fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
