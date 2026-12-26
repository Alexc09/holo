import 'dart:async';
import 'dart:math' as math;

import '../../../core/services/job_notifications.dart';
import 'background_transcription_manager.dart' show TranscriptionTask;
import 'transcription_service.dart';

/// A running job's [TranscriptionTask.fraction]: never moves backwards and
/// stays under 1 until the job is done. While the server works there are no
/// progress events (one file after its upload, or a part that takes
/// minutes), so between events it eases ([ProgressEase]) toward the next
/// milestone, stepped once a second, instead of freezing.
class JobProgress {
  JobProgress(
    this.task, {
    required int audioSeconds,
    required this.onEased,
    double tauPerAudioSecond = 0.6,
    double minTauSeconds = 20,
  }) : _ease = ProgressEase(
         audioSeconds: audioSeconds,
         tauPerAudioSecond: tauPerAudioSecond,
         minTauSeconds: minTauSeconds,
       );

  final TranscriptionTask task;

  /// The eased step changed the job's percentage.
  final void Function() onEased;

  final ProgressEase _ease;
  Timer? _timer;

  void _set(double value) {
    if (value <= task.fraction) return;
    task.fraction = math.min(value, 0.99);
    // Not persisted: the in-memory task is the live source, and a job from
    // a dead process is failed by the start-up recovery.
  }

  /// Call on every progress event.
  void onProgress(TranscriptionProgress p) {
    _set(p.overallFraction);
    _ease.onProgress(p, task.fraction, DateTime.now());
    if (_ease.isActive && _timer == null) {
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (task.isComplete) return;
        final v = _ease.valueAt(DateTime.now());
        if (v == null) return;
        final before = task.percent;
        _set(v);
        if (task.percent != before) onEased();
      });
    } else if (!_ease.isActive) {
      stop();
    }
  }

  /// Stops the eased steps (the job ended or left the line).
  void stop() {
    _timer?.cancel();
    _timer = null;
  }
}

/// Moves a job's fraction by time alone while the server works: from where
/// it stands when the pending work changes, exponentially toward
/// [TranscriptionProgress.easeCeiling]. The time constant is
/// [tauPerAudioSecond] (60 %) of one part's audio length (a whole file counts
/// as one part), at least [minTauSeconds] (20 s); a faster provider passes
/// its own (`SpeechTraits.easeSecondsPerAudioSecond`).
class ProgressEase {
  ProgressEase({required this.audioSeconds, this.tauPerAudioSecond = 0.6, this.minTauSeconds = 20});

  final int audioSeconds;
  final double tauPerAudioSecond;
  final double minTauSeconds;
  double tauSeconds = 20;
  double? _ceiling;
  double _base = 0;
  DateTime _since = DateTime.fromMillisecondsSinceEpoch(0);

  bool get isActive => _ceiling != null;

  /// Call on every progress event with the job's fraction after the event.
  /// Restarts the ease when the pending work changes or a real event got
  /// ahead of the eased value.
  void onProgress(TranscriptionProgress p, double current, DateTime now) {
    final c = p.easeCeiling;
    final eased = valueAt(now);
    if (c == _ceiling && (eased == null || current <= eased)) return;
    _ceiling = c;
    _base = current;
    _since = now;
    tauSeconds = math.max(minTauSeconds, audioSeconds / math.max(1, p.totalChunks) * tauPerAudioSecond);
  }

  /// The eased fraction at [now]; null when nothing is pending.
  double? valueAt(DateTime now) {
    final c = _ceiling;
    if (c == null || c <= _base) return null;
    final t = now.difference(_since).inMilliseconds / 1000;
    return _base + (c - _base) * (1 - math.exp(-t / tauSeconds));
  }
}

/// Foreground-notification text for a transcription in progress:
/// "Uploading “Weekly sync” · 31%", "Transcribing “Weekly sync” · 42% · 2/8
/// parts". [percent] is the job's overall (eased) percentage, as in the app.
String transcriptionNotificationText(String title, TranscriptionProgress p, {int? percent}) {
  final q = JobNotifications.quote(title);
  final pct = (p.progress.clamp(0.0, 1.0) * 100).round();
  final overall = percent == null ? '' : ' · $percent%';
  if (p.isWaitingForStopped) return 'Waiting to transcribe $q on this phone';
  // A phone job uploads nothing (1.1.8).
  if (p.onDevice) return 'Transcribing $q on this phone$overall';
  final chunked = p.totalChunks > 1;
  if (p.rateLimited) {
    return chunked
        ? '${TranscriptionProgress.rateLimitLabel} $q$overall · ${p.completedChunks}/${p.totalChunks} parts'
        : '${TranscriptionProgress.rateLimitLabel} $q';
  }
  return switch (p.phase) {
    TranscriptionPhase.splitting => 'Preparing $q…',
    TranscriptionPhase.uploading when chunked =>
      'Transcribing $q$overall · ${p.completedChunks}/${p.totalChunks} parts',
    TranscriptionPhase.uploading => 'Uploading $q · $pct%',
    TranscriptionPhase.processing when chunked =>
      'Transcribing $q$overall · ${p.completedChunks}/${p.totalChunks} parts',
    TranscriptionPhase.processing => percent == null ? 'Transcribing $q…' : 'Transcribing $q$overall',
    TranscriptionPhase.merging => 'Finishing $q…',
  };
}
