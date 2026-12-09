// Detect GPU on Settings › Local inference (HANDOFF 6.12 "Detect GPU"):
// "GPU" · "Checks if this phone’s GPU can run tags, gists and summaries." [Detect GPU]
// / [Detect again], and the result under it (checking, can run it, can't
// run it, no GPU). The saved result shows across restarts; "Checked just
// now" only after a check in this app run.

import 'package:flutter/material.dart';

import '../../../../core/config/phone_model_facts.dart';
import '../../../../core/services/local_llm_channel.dart' show GpuInfo;
import '../../../../core/theme/holo_theme_ext.dart';
import '../../../../core/widgets/holo_icon.dart';
import '../../../local_ai/providers/local_gpu.dart';
import '../../widgets/settings_kit.dart';

class GpuCheckCard extends StatelessWidget {
  const GpuCheckCard(
      {super.key, required this.state, required this.onDetect, this.detectKey, this.now, this.modelName});
  final GpuCheckState state;
  final VoidCallback onDetect;

  /// On the Detect GPU / Detect again button.
  final Key? detectKey;

  /// The time "Checked 3 min ago" counts from (tests); default the clock.
  final DateTime Function()? now;

  /// The local text model the GPU verdict is about (the Tags and gists
  /// pick's); default the default local text model's name.
  final String? modelName;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final info = state.info;
    final none = info?.noGpu ?? false;
    final checking = state.phase == GpuCheckPhase.checking;
    final done = state.phase == GpuCheckPhase.ok || state.phase == GpuCheckPhase.failed;
    String? meta;
    final at = state.checkedAt;
    if (state.checkedThisSession && at != null) {
      final min = (now ?? DateTime.now)().difference(at).inMinutes;
      meta = min < 1 ? 'Checked just now' : 'Checked $min min ago';
    }
    final small = rowHelpStyle(h);
    final model = modelName ?? phoneModelFacts.defaultTextPack?.name ?? 'the local model';

    Widget result(HoloIcons icon, Color color, String title, String detail) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(padding: const EdgeInsets.only(top: 1), child: HoloIcon(icon, size: 20, color: color)),
            const SizedBox(width: HoloSpace.s3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: h.textStyles.secondary.copyWith(color: h.text, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(detail, style: small.copyWith(color: h.textMuted)),
                  if (meta != null) ...[const SizedBox(height: 2), Text(meta, style: small)],
                ],
              ),
            ),
          ],
        );

    final Widget? shown;
    final String? said;
    if (checking) {
      said = 'Checking this phone’s GPU';
      shown = Row(
        children: [
          SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2, color: h.accentInk)),
          const SizedBox(width: HoloSpace.s3),
          Expanded(
            child: Text('Checking this phone’s GPU…', style: h.textStyles.secondary.copyWith(color: h.textMuted)),
          ),
        ],
      );
    } else if (state.phase == GpuCheckPhase.failed) {
      said = none
          ? 'No GPU found on this phone. Tags, gists and summaries run on the CPU'
          : 'This phone’s GPU can’t run $model. Tags, gists and summaries run on the CPU';
      shown = result(
        HoloIcons.info,
        h.warning,
        none ? 'No GPU found on this phone' : 'This phone’s GPU can’t run $model',
        none ? 'Tags, gists and summaries run on the CPU.' : 'Tags, gists and summaries run on the CPU instead.',
      );
    } else if (state.phase == GpuCheckPhase.ok) {
      said = 'GPU found: ${gpuDisplayName(info)}. Tags, gists and summaries can run on the GPU';
      shown = result(
        HoloIcons.checkCircle,
        h.success,
        gpuDisplayName(info),
        'Tags, gists and summaries can run on the GPU.',
      );
    } else {
      said = null;
      shown = null;
    }

    return Column(
      key: const ValueKey('local-gpu-card'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('GPU', style: h.textStyles.secondary.copyWith(color: h.text, fontWeight: FontWeight.w500)),
                  const SizedBox(height: 2),
                  Text('Checks if this phone’s GPU can run tags, gists and summaries.', style: small),
                ],
              ),
            ),
            const SizedBox(width: HoloSpace.s3),
            HoloButton(
              key: detectKey ?? const ValueKey('local-detect-gpu'),
              label: done ? 'Detect again' : 'Detect GPU',
              kind: HoloButtonKind.tonal,
              minHeight: HoloSpace.touchTargetMin,
              onTap: checking ? null : onDetect,
            ),
          ],
        ),
        if (shown != null)
          Semantics(
            liveRegion: true,
            label: said,
            child: Padding(
              padding: const EdgeInsets.only(top: HoloSpace.s3),
              child: ExcludeSemantics(
                child: Container(
                  padding: const EdgeInsets.all(HoloSpace.s3),
                  decoration: BoxDecoration(color: h.raised, borderRadius: BorderRadius.circular(14)),
                  child: shown,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// "Adreno 740 · OpenCL 3.0", "Adreno 740", or "This phone’s GPU".
String gpuDisplayName(GpuInfo? info) {
  final name = info?.renderer;
  if (name == null) return 'This phone’s GPU';
  final cl = info?.openClVersion;
  return cl == null ? name : '$name · $cl';
}
