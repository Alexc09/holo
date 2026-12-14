// The download engine of [LocalModelsNotifier] (local_models_provider.dart):
// a model's job, its fetch loop (the wait for Wi-Fi, the quiet retries
// after a dropped connection) and the end of a job. A part file, so the
// notifier's private state stays private.
part of 'local_models_provider.dart';

class _Job {
  _Job(this.pack);
  final PhoneModelPack pack;

  /// Paused or deleted by the user.
  bool cancelled = false;

  /// Left Wi-Fi mid-download without mobile data allowed: wait, then resume.
  bool offWifi = false;

  /// The running file's connection, closed by [LocalModelsNotifier._stop]
  /// so a pause or delete doesn't wait for the next bytes.
  HttpClient? client;
  final done = Completer<void>();
  Completer<void>? _wake;

  /// A future [wake] completes. Armed before checking, so a change between
  /// the check and the wait isn't missed.
  Future<void> arm() => (_wake = Completer<void>()).future;

  void wake() {
    final w = _wake;
    if (w != null && !w.isCompleted) w.complete();
  }
}

/// What a pending delete changed besides the files, put back by Undo.
class _PendingDelete {
  _PendingDelete(this.timer, {this.speechPick, this.stopped, this.wasPaused = false});
  final Timer timer;

  /// The download the delete stopped (Undo starts it again).
  final _Job? stopped;

  /// It was paused (Undo keeps it paused).
  final bool wasPaused;

  /// The Speech model pick before the delete moved it to the other model.
  final LocalAsrModel? speechPick;
}

mixin _LocalModelDownloads on StateNotifier<LocalModelsState> {
  // From the notifier.
  Future<LocalModelStore> Function() get _storeFor;
  WifiSource get _wifi;
  Duration get networkSettle;
  int get quietRetries;
  Duration get retryFirstDelay;
  Map<String, _Job> get _jobs;
  void _setJob(PhoneModelPack p, LocalModelStatus s);
  void _unwatchWifiWhenIdle();
  void _syncNotification();
  Future<void> _savePending();
  Future<void> refresh();

  Future<void> _run(_Job job) async {
    final p = job.pack;
    final total = p.downloadBytes;
    void show(LocalModelStatus s) => _setJob(p, s);
    bool isAllowed() => state.onWifi || state.useMobileData;

    String? error;
    var dropsLeft = quietRetries;
    var nextRetryDelay = retryFirstDelay;
    try {
      final store = await _storeFor();
      while (true) {
        if (job.cancelled || !mounted) throw const LocalDownloadCancelled();
        final wake = job.arm();
        final onWifi = await _wifi.onWifi();
        if (mounted && onWifi != state.onWifi) state = state.copyWith(onWifi: onWifi);
        if (!isAllowed()) {
          show(LocalModelStatus(
              phase: LocalModelPhase.waitingForWifi, doneBytes: state.partialBytes[p.id] ?? 0, totalBytes: total));
          await wake;
          continue;
        }
        job.offWifi = false;
        LocalModelStatus at(LocalModelPhase phase, int done) =>
            LocalModelStatus(phase: phase, doneBytes: done, totalBytes: total, onMobileData: !state.onWifi);
        show(at(LocalModelPhase.downloading, state.partialBytes[p.id] ?? 0));
        try {
          await store.download(
            p,
            (phase, done, _) => show(phase == 'Downloading'
                ? at(LocalModelPhase.downloading, done.clamp(0, total))
                : at(LocalModelPhase.checking, total)),
            cancelled: () => job.cancelled || job.offWifi || !mounted,
            onClient: (c) {
              job.client = c;
              if (job.cancelled || job.offWifi) c.close(force: true);
            },
            allowCellular: state.useMobileData,
          );
          break;
        } on LocalDownloadCancelled {
          if (job.cancelled || !mounted) rethrow;
          // Left Wi-Fi: wait for it (or "Use mobile data"), then resume.
          _rememberPartial(store, p);
        } on LocalModelException catch (e) {
          // A broken connection may be Wi-Fi going away: the socket can
          // break before the phone reports it, so give it [networkSettle]
          // first. Off Wi-Fi it waits like above; still on the same network
          // it is a dropped download: retried quietly, then the error.
          if (job.cancelled || !e.network) rethrow;
          if (networkSettle > Duration.zero) await Future<void>.delayed(networkSettle);
          if (job.cancelled || !mounted) throw const LocalDownloadCancelled();
          final stillAllowed = state.useMobileData || await _wifi.onWifi();
          if (stillAllowed && dropsLeft <= 0) rethrow;
          _rememberPartial(store, p);
          if (!stillAllowed) {
            if (mounted) state = state.copyWith(onWifi: false);
            continue;
          }
          dropsLeft--;
          if (kDebugMode) debugPrint('[LocalModels] ${p.id} dropped (${e.message}); trying again in $nextRetryDelay');
          await _waitOrWake(nextRetryDelay, job);
          nextRetryDelay *= 2;
        }
      }
      if (mounted) {
        state = state.copyWith(readyPacks: {...state.readyPacks, p.id}, outdatedPacks: {...state.outdatedPacks}..remove(p.id));
      }
    } on LocalDownloadCancelled {
      // Paused or deleted: the partial file stays (a delete removes it).
    } on LocalModelException catch (e) {
      error = e.message;
    } catch (e) {
      if (kDebugMode) debugPrint('[LocalModels] ${p.id} download failed: $e');
      error = 'Download failed. Try again.';
    } finally {
      await _finish(job, error: error);
    }
  }

  /// Waits [delay] before a quiet retry; a pause, delete or network change
  /// ends the wait early (the loop then looks at why).
  Future<void> _waitOrWake(Duration delay, _Job job) async {
    final wake = job.arm();
    if (delay <= Duration.zero) return;
    await Future.any([Future<void>.delayed(delay), wake]);
  }

  void _rememberPartial(LocalModelStore store, PhoneModelPack p) {
    if (mounted) state = state.copyWith(partialBytes: {...state.partialBytes, p.id: store.partialBytes(p)});
  }

  Future<void> _finish(_Job job, {String? error}) async {
    final p = job.pack;
    _jobs.remove(p.id);
    _unwatchWifiWhenIdle();
    // Gone with the app (tests): the tap stays remembered.
    if (!mounted) {
      if (!job.done.isCompleted) job.done.complete();
      return;
    }
    final errors = {...state.errors}..remove(p.id);
    if (error != null) errors[p.id] = error;
    state = state.copyWith(
      jobs: {...state.jobs}..remove(p.id),
      errors: errors,
      batch: _jobs.isEmpty ? const {} : null,
    );
    _syncNotification();
    await _savePending();
    await refresh();
    if (!job.done.isCompleted) job.done.complete();
  }
}
