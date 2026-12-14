// A recording's local tag job (its Suggest tags / Retag, or auto-tag after
// transcription) while it runs: how many of its requests are done, and its
// Stop. A long recording is tagged in parts (TagService), so the recording
// page shows "Tagging part 3 of 20" with Stop tagging, and the
// background-work notification says the same with the same Stop (1.1.9, M8).
// A recording tagged in one request keeps today's look: no part line, no
// Stop, no notification of its own. One job per recording at a time (the
// page, auto-tag and Settings › Tags › Re-tag all all run through here), and
// deleting a recording stops its job. While a job works its recording is
// noted (markPhoneJob), so an app kill shows "Tagging stopped because holo
// was closed" on it at the next start.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_text.dart';
import '../../../core/config/phone_model_facts.dart' show LongRecordingMerge;
import '../../../core/services/background_work_keeper.dart';
import '../../../core/services/job_notifications.dart';
import '../../home/providers/recordings_provider.dart' show databaseProvider;
import '../../local_ai/providers/local_notes.dart' show LocalNote, localNotesProvider;
import '../../local_ai/services/local_ai.dart' show localTextPackOrDefault;
import '../services/interrupted_phone_jobs.dart';
import '../services/tag_service.dart' show LocalJobStop;

/// Whether the local tag model [model] combines a long recording's parts
/// in a merge request (the fine-tuned Qwen's learned merge). LFM's vote
/// runs no request, so it shows no "Combining the parts".
bool localTagMergeRequest(String model) =>
    localTextPackOrDefault(model)?.longRecordings == LongRecordingMerge.learned;

/// One running local tag job: [done] of [total] parts (or 0 of 1 for a
/// recording tagged in one request); [stopping] after Stop tagging, until
/// the job has ended. [mergeRequest]: once every part is done a merge
/// request runs ([localTagMergeRequest]).
@immutable
class LocalTagProgress {
  const LocalTagProgress(this.done, this.total, {this.stopping = false, this.mergeRequest = true});
  final int done;
  final int total;
  final bool stopping;
  final bool mergeRequest;

  /// In parts: show the part and Stop.
  bool get long => total > 1;

  /// The part running now, from 1.
  int get part => done < total ? done + 1 : total;

  /// Every part is done and the merge request runs ("Combining the parts").
  /// A vote model stays on its last part line until the job ends.
  bool get merging => long && mergeRequest && done >= total;

  /// After Stop: the model finishes reading the request it is on first.
  String get stoppingLine => long ? AppText.taggingStoppingParts : AppText.taggingStoppingWhole;
}

/// One job's own Stop and notification, so a job that ends never removes a
/// newer one's.
class _Job {
  _Job(this.noticeId);
  final String noticeId;
  final stop = LocalJobStop();
  final ended = Completer<void>();
  bool shown = false;
}

/// Running local tag jobs by recording id, one per recording.
class LocalTagJobs extends StateNotifier<Map<String, LocalTagProgress>> {
  /// [onJobStart]: a job starts for a recording (its "Tagging stopped
  /// because holo was closed" note goes).
  LocalTagJobs({this.onJobStart}) : super(const {});

  final void Function(String recordingId)? onJobStart;

  final _jobs = <String, _Job>{};

  /// Whether a job runs for [recordingId].
  bool isRunning(String recordingId) => _jobs.containsKey(recordingId);

  /// Runs [job] for [recordingId] (titled [title]), handing it the progress
  /// callback and the Stop to pass to `TaggingAction.run`. Once it turns out
  /// long, the notification shows the part and a Stop tagging button: on
  /// background-work job [keeperJobId] when one already keeps holo alive
  /// (auto-tag after a transcription), else on a job of its own that also
  /// keeps the long job alive; with [notify] false (Re-tag all, whose own
  /// notification says it) none. After Stop the notification shows the
  /// stopping line and loses its button. [mergeRequest]: the tag model
  /// combines the parts in a request ([localTagMergeRequest]); false (a
  /// vote) shows no combining step. A stopped job throws `LocalLlmCancelled`.
  ///
  /// One job per recording: a job already running for it is waited for, or
  /// with [replace] (a new transcript: its tags are what count) stopped at
  /// once, saving nothing, and this one starts without waiting (the old
  /// one's next request may wait in the phone's job lane this caller holds).
  Future<T> run<T>(
    String recordingId, {
    required String title,
    String? keeperJobId,
    bool notify = true,
    bool replace = false,
    bool mergeRequest = true,
    required Future<T> Function(
      void Function(int done, int total) onProgress,
      LocalJobStop stop,
    )
    job,
  }) async {
    for (var old = _jobs[recordingId]; old != null; old = _jobs[recordingId]) {
      if (replace) {
        _jobs.remove(recordingId);
        await old.stop.stop();
        break;
      }
      await old.ended.future;
    }
    final ownJob = keeperJobId == null;
    final me = _Job(keeperJobId ?? 'tag:$recordingId');
    _jobs[recordingId] = me;
    final quoted = JobNotifications.quote(title);
    _set(recordingId, LocalTagProgress(0, 1, mergeRequest: mergeRequest));
    void onProgress(int done, int total) {
      if (_jobs[recordingId] != me) return;
      final p = LocalTagProgress(
        done,
        total,
        stopping: state[recordingId]?.stopping ?? false,
        mergeRequest: mergeRequest,
      );
      _set(recordingId, p);
      if (!p.long || !notify) return;
      // Stopping: the notification keeps the stopping line, no button
      // comes back, and a job not shown yet shows nothing.
      if (p.stopping) {
        if (me.shown) unawaited(BackgroundWorkKeeper.update(me.noticeId, p.stoppingLine));
        return;
      }
      final text = p.merging
          ? AppText.taggingMergingNotice(quoted)
          : AppText.taggingPartNotice(quoted, p.part, p.total);
      void onStop() => unawaited(stop(recordingId));
      if (!me.shown) {
        me.shown = true;
        if (ownJob) {
          unawaited(
            BackgroundWorkKeeper.begin(
              me.noticeId,
              text,
              recordingId: recordingId,
              onDevice: true,
              onStop: onStop,
              stopLabel: AppText.stopTagging,
            ),
          );
        } else {
          unawaited(BackgroundWorkKeeper.update(me.noticeId, text));
          unawaited(
            BackgroundWorkKeeper.setStop(
              me.noticeId,
              onStop,
              label: AppText.stopTagging,
            ),
          );
        }
      } else {
        unawaited(BackgroundWorkKeeper.update(me.noticeId, text));
      }
    }

    try {
      onJobStart?.call(recordingId);
      // Noted before the model starts: a kill from here on is told at the
      // next start.
      await markPhoneJob(PhoneJobKind.tags, recordingId, running: true);
      // Stopped while the note was written: [stop] may have cleared it first.
      if (me.stop.isStopped && _jobs[recordingId] == me) {
        await markPhoneJob(PhoneJobKind.tags, recordingId, running: false);
      }
      return await job(onProgress, me.stop);
    } finally {
      me.ended.complete();
      if (_jobs[recordingId] == me) {
        _jobs.remove(recordingId);
        if (mounted) state = {...state}..remove(recordingId);
      }
      // Ended (finished, stopped or failed); a newer job for it (replace)
      // keeps the note.
      if (!_jobs.containsKey(recordingId)) unawaited(markPhoneJob(PhoneJobKind.tags, recordingId, running: false));
      // A newer job showing on the same notification keeps it.
      final next = _jobs[recordingId];
      if (me.shown && !(next != null && next.shown && next.noticeId == me.noticeId)) {
        unawaited(ownJob ? BackgroundWorkKeeper.end(me.noticeId) : BackgroundWorkKeeper.clearStop(me.noticeId));
      }
    }
  }

  /// Stop tagging: the request running ends and no other starts; the
  /// recording keeps its tags and gist. False when nothing runs for it.
  Future<bool> stop(String recordingId) async {
    final s = _jobs[recordingId]?.stop;
    final p = state[recordingId];
    if (s == null || s.isStopped) return false;
    // The user stopped it: an app kill while it is "Stopping…" is no
    // interruption to tell at the next start.
    unawaited(markPhoneJob(PhoneJobKind.tags, recordingId, running: false));
    if (p != null) {
      final now = LocalTagProgress(p.done, p.total, stopping: true, mergeRequest: p.mergeRequest);
      _set(recordingId, now);
      // Its Stop button would do nothing more: it goes.
      final job = _jobs[recordingId]!;
      if (job.shown) {
        unawaited(BackgroundWorkKeeper.clearStop(job.noticeId));
        unawaited(BackgroundWorkKeeper.update(job.noticeId, now.stoppingLine));
      }
    }
    await s.stop();
    return true;
  }

  void _set(String recordingId, LocalTagProgress p) {
    if (mounted) state = {...state, recordingId: p};
  }
}

/// A deleted recording's job stops (from every delete path): the phone stops
/// working on it and nothing is saved for it.
final localTagJobsProvider =
    StateNotifierProvider<LocalTagJobs, Map<String, LocalTagProgress>>((ref) {
      final jobs = LocalTagJobs(
        onJobStart: (id) => unawaited(ref.read(localNotesProvider.notifier).set(id, LocalNote.tagsInterrupted, false)),
      );
      final deleted = ref.read(databaseProvider).deletedRecordings.listen((id) => unawaited(jobs.stop(id)));
      ref.onDispose(deleted.cancel);
      return jobs;
    });
