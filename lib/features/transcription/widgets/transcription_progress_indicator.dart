import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/config/app_text.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/transcript_context.dart';
import '../../../core/widgets/hairline_progress.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/holo_logo.dart';
import '../../../core/widgets/rolling_ticker.dart';
import '../services/transcription_service.dart';
import 'transcript_states.dart' show HoloPrimaryButton;

/// The job card on the recording page while transcribing:
/// phase, rolling %, a bar at the same %, elapsed time and
/// the chunk counter. The Voice-bars mark thinks; nothing breathes.
class TranscriptionProgressIndicator extends StatefulWidget {
  const TranscriptionProgressIndicator({
    super.key,
    this.progress,
    this.elapsed,
    this.stopwatch,
    this.percent,
    this.waitTitle,
    this.onStop,
    this.stopping = false,
  });

  /// Stop transcribing, where the Transcribe button was; null: none.
  final VoidCallback? onStop;

  /// Stop was tapped and the job hasn't ended yet: "Stopping…", greyed.
  final bool stopping;

  /// Set while the job waits its turn ("Waiting · next in line"): a clock
  /// instead of the thinking mark, and no percent, bar or elapsed time.
  final String? waitTitle;

  final TranscriptionProgress? progress;
  final Duration? elapsed;
  final Stopwatch? stopwatch;

  /// D2's monotonic percent when available; falls back to [progress].
  final int? percent;

  /// A job on this phone (1.1.8): no upload, no server.
  static const phoneLabel = 'Transcribing on this phone';

  @override
  State<TranscriptionProgressIndicator> createState() =>
      _TranscriptionProgressIndicatorState();
}

class _TranscriptionProgressIndicatorState
    extends State<TranscriptionProgressIndicator> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  String get _elapsed => TranscriptContext.timestamp(
    (widget.stopwatch?.elapsed ?? widget.elapsed ?? Duration.zero)
        .inMilliseconds,
  );

  static String phaseLabel(TranscriptionPhase? phase) => switch (phase) {
    TranscriptionPhase.splitting => 'Splitting audio',
    TranscriptionPhase.uploading => 'Uploading',
    TranscriptionPhase.processing => 'Transcribing',
    TranscriptionPhase.merging => 'Merging',
    null => 'Preparing audio',
  };

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    final p = widget.progress;
    // One number drives both the ticker and the bar (design: "31%" + a 31% bar).
    final percent =
        (widget.percent ?? ((p?.overallFraction ?? 0.0) * 100).floor()).clamp(
          0,
          100,
        );
    final awaitingServer = p?.isAwaitingServer ?? false;
    final waiting = widget.waitTitle;
    final phase =
        waiting ??
        (p?.rateLimited ?? false
            ? TranscriptionProgress.rateLimitLabel
            : p?.isWaitingForStopped ?? false
            ? AppText.finishingStoppedTranscription
            : p?.onDevice ?? false
                ? TranscriptionProgressIndicator.phoneLabel
                : (p == null && percent > 0 ? 'Transcribing' : phaseLabel(p?.phase)));

    return Container(
      padding: const EdgeInsets.all(HoloSpace.s5),
      decoration: BoxDecoration(
        color: holo.surface,
        borderRadius: BorderRadius.circular(HoloRadius.panel),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (waiting != null)
                HoloIcon(HoloIcons.clock, size: 24, color: holo.textMuted)
              else
                const HoloLogo(gradient: true, thinking: true, size: 28),
              const SizedBox(width: HoloSpace.s3),
              Expanded(
                child: Text(
                  phase,
                  style: t.rowTitle,
                  // Two lines: "Waiting for Gemini (rate limit)…" at 320 dp.
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (waiting == null)
                RollingTicker(
                  '$percent%',
                  style: t.dialogTitle,
                  semanticsLabel: '$percent percent',
                ),
            ],
          ),
          if (waiting != null) ...[
            const SizedBox(height: HoloSpace.s2),
            Text(
              'Starts by itself when the one before it finishes.',
              style: t.caption,
            ),
          ] else ...[
            const SizedBox(height: HoloSpace.s3),
            HairlineProgress(
              value: awaitingServer && percent == 0 ? null : percent / 100,
              height: 6,
              color: holo.accentInk,
              trackColor: holo.raisedHigh,
              semanticsLabel: '$percent%',
            ),
            const SizedBox(height: HoloSpace.s3),
            Row(
              children: [
                Text('Elapsed $_elapsed', style: HoloType.tabular(t.caption)),
                if (p != null && p.totalChunks > 1) ...[
                  const SizedBox(width: HoloSpace.s3),
                  // Expanded, not Spacer + Flexible: those split the free
                  // width in half and cut "parts done" off.
                  Expanded(
                    child: Text(
                      '${p.completedChunks}/${p.totalChunks} parts done',
                      style: HoloType.tabular(t.caption),
                      textAlign: TextAlign.end,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ],
            ),
          ],
          if (widget.onStop != null) ...[
            const SizedBox(height: HoloSpace.s4),
            Center(child: StopTranscribingButton(onStop: widget.onStop!, stopping: widget.stopping)),
          ],
        ],
      ),
    );
  }
}

/// The Transcribe button's place while this recording is being
/// transcribed: the same button, with a stop icon. [stopping]: tapped, and
/// the job hasn't ended yet.
class StopTranscribingButton extends StatelessWidget {
  const StopTranscribingButton({super.key, required this.onStop, this.stopping = false});
  final VoidCallback onStop;
  final bool stopping;

  @override
  Widget build(BuildContext context) => HoloPrimaryButton(
        key: const ValueKey('stop-transcribing'),
        label: stopping ? AppText.stoppingTranscription : AppText.stopTranscribing,
        icon: HoloIcons.stop,
        enabled: !stopping,
        onTap: onStop,
      );
}
