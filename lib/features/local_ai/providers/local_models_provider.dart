// The phone model downloads (1.1.8, from holo v2): the notifier setup's
// Download step, Settings › Local inference, the Home notice and the model
// menus watch. One row per model (phone_models.json): each is downloaded,
// paused and deleted on its own, into `<app support>/local_models/<pack id>/`
// (LocalModelStore, the same path as holo v2).
//
// Rules (user, 2026-11-15 and 2026-11-21):
// - Nothing downloads without a tap on Download: [LocalModelsNotifier.download]
//   is the one entry point, and nothing calls it on its own.
// - Wi-Fi only, unless the lasting "Use mobile data" switch is on
//   ([LocalModelsNotifier.setUseMobileData]). Off Wi-Fi a download waits
//   ("Waiting for Wi-Fi") until Wi-Fi is back or the switch goes on; leaving
//   Wi-Fi mid-download pauses it the same way and it resumes from its
//   partial file. Turning the switch off doesn't stop a running download.
// - A dropped connection (Wi-Fi still there) is retried quietly
//   `phoneAi.downloads.quietRetries` times, waiting `retryFirstDelay`,
//   doubling (app.json); each try resumes the partial file with an HTTP
//   Range request. Then the row shows the error and Download again. A
//   damaged file (SHA-256 mismatch) or a full phone fails at once.
// - The tap is remembered (PrefKeys.localModelDownloads) until the download
//   is done, paused, deleted or failed: it resumes on its own when Wi-Fi
//   comes back while the app is alive, or the next time the app opens. A
//   pause is remembered too (PrefKeys.localModelsPaused).
// - It keeps going in the background: the provider lives as long as the app
//   (created at start in app.dart), and the background-work notification
//   keeps the app alive and shows the progress, only while bytes are being
//   fetched or checked (not while waiting for Wi-Fi: Android 15 caps that
//   kind of background work at 6 hours a day).
// - Delete has an Undo window: the row reads "Not downloaded" at once, the
//   files go when the window ends ([LocalModelsNotifier.undoDelete] puts it
//   back as it was). Model folders are never deleted any other way.
// Every model asked for downloads at the same time, each on its own
// connection (user, 2026-11-16: no cap).
import 'dart:async';
import 'dart:io' show HttpClient;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/app_tuning.dart';
import '../../../core/config/phone_model_facts.dart';
import '../../../core/config/pref_keys.dart';
import '../../../core/local_ai/local_model_store.dart';
import '../../../core/services/background_work_keeper.dart';
import '../../../core/services/recording_host.dart';
import '../services/local_ai.dart' show localModelStoreProvider;
import 'local_ai_settings_provider.dart';
import 'local_models_state.dart';
import 'wifi_source.dart';

export 'local_models_state.dart';
export 'wifi_source.dart';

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

class LocalModelsNotifier extends StateNotifier<LocalModelsState> {
  LocalModelsNotifier({
    required Future<LocalModelStore> Function() store,
    WifiSource? wifi,
    List<PhoneModelPack>? packs,
    this.settings,
    DateTime Function()? clock,
    this.networkSettle = const Duration(seconds: 3),
    int? quietRetries,
    Duration? retryFirstDelay,
  })  : _clock = clock ?? DateTime.now,
        _storeFor = store,
        _wifi = wifi ?? PluginWifiSource(),
        quietRetries = quietRetries ?? appTuning.phoneAi.downloads.quietRetries,
        retryFirstDelay = retryFirstDelay ?? appTuning.phoneAi.downloads.retryFirstDelay,
        super(LocalModelsState(catalog: packs ?? phoneModelFacts.packs)) {
    unawaited(_start());
  }

  final Future<LocalModelStore> Function() _storeFor;
  final WifiSource _wifi;

  /// How long a broken connection waits before asking whether Wi-Fi is
  /// still there.
  final Duration networkSettle;

  /// Quiet tries after a dropped connection, and the wait before the first
  /// (doubling each time).
  final int quietRetries;
  final Duration retryFirstDelay;

  /// The Speech model pick a delete may move (null in tests).
  final LocalAiSettingsNotifier Function()? settings;

  List<PhoneModelPack> get packs => state.catalog;
  final _jobs = <String, _Job>{};
  final _pendingDeletes = <String, _PendingDelete>{};

  /// What the background-work notification says (null: not shown).
  String? _shown;
  static const _keeperId = 'local-models';
  final DateTime Function() _clock;

  /// Bytes fetched by every download since the notification came up (only
  /// grows), for [_speed].
  int _fetched = 0;
  final _speed = DownloadSpeedMeter();
  StreamSubscription<bool>? _wifiSub;
  AppLifecycleListener? _lifecycle;

  Future<void> _start() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (mounted) {
        state = state.copyWith(
          useMobileData: prefs.getBool(PrefKeys.localUseMobileData) ?? false,
          paused: {...?prefs.getStringList(PrefKeys.localModelsPaused)},
        );
      }
    } catch (e) {
      // Unreadable prefs: Wi-Fi only and nothing paused, the safe defaults.
      if (kDebugMode) debugPrint('[LocalModels] prefs unreadable: $e');
    }
    final wifi = await _wifi.onWifi();
    if (!mounted) return;
    state = state.copyWith(onWifi: wifi);
    await refresh();
    if (mounted) await _restore();
  }

  /// Network changes are only watched while a download is asked for (no
  /// connectivity stream when nothing downloads; CODING_BEST_PRACTICES §7).
  void _watchWifi() {
    if (_wifiSub != null || !mounted) return;
    _wifiSub = _wifi.changes.listen(_onWifiChange, onError: (Object e) {
      // A broken stream: the app-resume check below and each retry ask again.
      if (kDebugMode) debugPrint('[LocalModels] Wi-Fi stream: $e');
    });
    // Frozen in the background (Android's cached-app freezer), a change of
    // network can be missed: back in front, look again, so a download that
    // waits for Wi-Fi goes on as soon as holo opens.
    try {
      _lifecycle ??= AppLifecycleListener(onResume: () => unawaited(_recheckWifi()));
    } catch (e) {
      // No Flutter binding (plain unit tests): only the stream is watched.
      if (kDebugMode) debugPrint('[LocalModels] no lifecycle: $e');
    }
  }

  void _unwatchWifiWhenIdle() {
    if (_jobs.isNotEmpty) return;
    unawaited(_wifiSub?.cancel());
    _wifiSub = null;
    _lifecycle?.dispose();
    _lifecycle = null;
  }

  Future<void> _recheckWifi() async {
    final on = await _wifi.onWifi();
    if (mounted && _jobs.isNotEmpty) _onWifiChange(on);
  }

  void _onWifiChange(bool on) {
    if (!mounted) return;
    state = state.copyWith(onWifi: on);
    for (final job in _jobs.values) {
      if (!on && !state.useMobileData) {
        job.offWifi = true;
        job.client?.close(force: true);
      }
      job.wake();
    }
  }

  /// Reads which models are on the phone.
  Future<void> refresh() async {
    final LocalModelStore store;
    try {
      store = await _storeFor();
      await store.migrate();
    } catch (e) {
      // No app folder (widget tests): nothing is downloaded.
      if (kDebugMode) debugPrint('[LocalModels] no model folder: $e');
      if (mounted) state = state.copyWith(loaded: true);
      return;
    }
    if (!mounted) return;
    final ready = {
      for (final p in packs)
        if (store.isReady(p)) p.id,
    };
    state = state.copyWith(
      loaded: true,
      readyPacks: ready,
      partialBytes: {for (final p in packs) p.id: store.partialBytes(p)},
      paused: state.paused.difference(ready),
    );
  }

  /// Ids saved by older holo v2 builds: bundles, and the old two-model
  /// speaker pack (a phone that ran holo v2 never shares prefs with holo,
  /// but the rule costs nothing and keeps v2's tests).
  static const _legacyIds = {
    'phone_basics': ['vad', 'xasr', 'diar', 'campplus'],
    'lfm': ['lfm25_12b'],
    'phone_default': ['vad', 'xasr', 'diar', 'campplus', 'lfm25_12b'],
    'sensevoice': ['vad', 'sensevoice_2024'],
    'diar': ['diar', 'campplus'],
  };

  /// Downloads tapped before the app closed: started again, all at once
  /// (waiting for Wi-Fi when off it).
  Future<void> _restore() async {
    final List<String> saved;
    try {
      saved = (await SharedPreferences.getInstance()).getStringList(PrefKeys.localModelDownloads) ?? const [];
    } catch (e) {
      // Unreadable: nothing resumes; the rows still offer Download.
      if (kDebugMode) debugPrint('[LocalModels] saved downloads unreadable: $e');
      return;
    }
    if (!mounted) return;
    final ids = {for (final id in saved) ...(_legacyIds[id] ?? [id])};
    final todo = packs.where((p) => ids.contains(p.id) && !state.isReady(p) && !_jobs.containsKey(p.id));
    for (final p in todo) {
      if (mounted) _enqueue(p);
    }
    unawaited(_savePending());
  }

  Future<void> _savePending() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // A paused or deleted download still closing isn't one to resume.
      await prefs.setStringList(PrefKeys.localModelDownloads, [
        for (final j in _jobs.values)
          if (!j.cancelled) j.pack.id,
      ]);
      await prefs.setStringList(PrefKeys.localModelsPaused, state.paused.toList());
    } catch (e) {
      // Not saved: a restart then doesn't resume by itself; Download does.
      if (kDebugMode) debugPrint('[LocalModels] save failed: $e');
    }
  }

  @override
  void dispose() {
    unawaited(_wifiSub?.cancel());
    _lifecycle?.dispose();
    if (_shown != null) {
      unawaited(BackgroundWorkKeeper.end(_keeperId));
      unawaited(RecordingHost.hold(_keeperId, false));
    }
    for (final job in _jobs.values) {
      job.wake();
    }
    for (final d in _pendingDeletes.values) {
      d.timer.cancel();
    }
    super.dispose();
  }

  void _setJob(PhoneModelPack p, LocalModelStatus s) {
    if (mounted && _jobs.containsKey(p.id)) {
      final before = state.jobs[p.id];
      if (before != null &&
          before.phase == LocalModelPhase.downloading &&
          s.phase == LocalModelPhase.downloading &&
          s.doneBytes > before.doneBytes) {
        _fetched += s.doneBytes - before.doneBytes;
        _speed.add(_clock(), _fetched);
      }
      state = state.copyWith(jobs: {...state.jobs, p.id: s});
    }
    _syncNotification();
  }

  /// One notification for every model being fetched or checked (not the
  /// ones waiting for Wi-Fi), [localDownloadNotice]: one model's own bytes,
  /// or several over [LocalModelsState.downloadProgress] (so the % only goes
  /// up), and the speed over every running download. BackgroundWorkKeeper
  /// pushes it at most once a second. While it shows, the Flutter engine
  /// outlives the activity ([RecordingHost.hold]), so a swipe from Recents
  /// doesn't stop the downloads. Gone when none is.
  void _syncNotification() {
    if (!mounted) return;
    final fetching = [
      for (final p in packs)
        if (state.jobs[p.id] case final s?
            when _jobs.containsKey(p.id) &&
                (s.phase == LocalModelPhase.downloading || s.phase == LocalModelPhase.checking))
          (p, s),
    ];
    if (fetching.isEmpty) {
      if (_shown != null) {
        _shown = null;
        _fetched = 0;
        _speed.reset();
        unawaited(BackgroundWorkKeeper.end(_keeperId));
        unawaited(RecordingHost.hold(_keeperId, false));
      }
      return;
    }
    final isDownloading = fetching.any((e) => e.$2.phase == LocalModelPhase.downloading);
    final speed = isDownloading ? _speed.bytesPerSecond(_clock()) : null;
    final String text;
    if (fetching.length == 1) {
      final (p, s) = fetching.single;
      text = localDownloadNotice(
        names: [p.name],
        doneBytes: s.doneBytes,
        totalBytes: s.totalBytes,
        checking: s.phase == LocalModelPhase.checking,
        bytesPerSecond: speed,
      );
    } else {
      final all = state.downloadProgress;
      text = localDownloadNotice(
        names: [for (final e in fetching) e.$1.name],
        doneBytes: all.doneBytes,
        totalBytes: all.totalBytes,
        bytesPerSecond: speed,
      );
    }
    if (_shown == null) {
      _shown = text;
      unawaited(BackgroundWorkKeeper.begin(_keeperId, text));
      unawaited(RecordingHost.hold(_keeperId, true));
    } else if (text != _shown) {
      _shown = text;
      unawaited(BackgroundWorkKeeper.update(_keeperId, text));
    }
  }

  /// The one entry point: downloads [models] (the ones not on the phone yet;
  /// a paused one resumes, a failed one starts again, one inside a delete's
  /// Undo window is just kept), all at once. Call it only from a tap.
  /// Completes when every one of them ended (done, paused or failed: watch
  /// the state for which). The free space is checked first for these
  /// together with the downloads already running: when it doesn't fit, none
  /// of these starts and each fails with how much is needed.
  Future<void> download(Iterable<PhoneModelPack> models) async {
    final want = {for (final p in models) p.id};
    final fresh = packs
        .where((p) =>
            want.contains(p.id) &&
            !_jobs.containsKey(p.id) &&
            !_pendingDeletes.containsKey(p.id) &&
            !(state.loaded && state.isReady(p)))
        .toList();
    if (fresh.isNotEmpty) {
      String? problem;
      try {
        problem = await (await _storeFor()).spaceProblem([
          ...fresh,
          for (final j in _jobs.values)
            if (!j.cancelled) j.pack,
        ]);
      } catch (e) {
        // No model folder (tests) or no free-space reading: each model
        // checks again before its own download.
        if (kDebugMode) debugPrint('[LocalModels] space check skipped: $e');
      }
      if (problem != null) {
        if (mounted) {
          state = state.copyWith(
            errors: {...state.errors, for (final p in fresh) p.id: problem},
            paused: state.paused.difference({for (final p in fresh) p.id}),
          );
          unawaited(_savePending());
        }
        return;
      }
    }
    if (!mounted) return;
    final waits = <Future<void>>[];
    var changed = false;
    for (final p in packs.where((p) => want.contains(p.id))) {
      if (_pendingDeletes.containsKey(p.id)) undoDelete(p);
      final existing = _jobs[p.id];
      if (existing != null) {
        waits.add(existing.done.future);
        continue;
      }
      if (state.loaded && state.isReady(p)) continue;
      waits.add(_enqueue(p).done.future);
      changed = true;
    }
    if (changed) unawaited(_savePending());
    await Future.wait(waits);
  }

  _Job _enqueue(PhoneModelPack p) {
    final job = _Job(p);
    _jobs[p.id] = job;
    _watchWifi();
    state = state.copyWith(
      jobs: {
        ...state.jobs,
        p.id: LocalModelStatus(
            phase: state.onWifi || state.useMobileData ? LocalModelPhase.downloading : LocalModelPhase.waitingForWifi,
            doneBytes: state.partialBytes[p.id] ?? 0,
            totalBytes: p.downloadBytes),
      },
      paused: {...state.paused}..remove(p.id),
      errors: {...state.errors}..remove(p.id),
      batch: {...state.batch, p.id},
    );
    unawaited(_run(job));
    return job;
  }

  /// The lasting "Use mobile data" switch. On: downloads waiting for Wi-Fi
  /// start. Off: new downloads wait for Wi-Fi; a running one isn't stopped.
  Future<void> setUseMobileData(bool on) async {
    if (!mounted) return;
    state = state.copyWith(useMobileData: on);
    if (on) {
      for (final job in _jobs.values) {
        job.offWifi = false;
        job.wake();
      }
    }
    try {
      await (await SharedPreferences.getInstance()).setBool(PrefKeys.localUseMobileData, on);
    } catch (e) {
      // Not saved: the switch holds for this run and reads off next time
      // (the safe side: Wi-Fi only).
      if (kDebugMode) debugPrint('[LocalModels] mobile data switch not saved: $e');
    }
  }

  /// Stops [p]'s download (or its wait for Wi-Fi); the partial file stays
  /// and Resume ([resume]) carries on from it. Remembered across a restart.
  void pause(PhoneModelPack p) => pauseAll([p]);

  void pauseAll(Iterable<PhoneModelPack> models) {
    final ids = <String>{};
    for (final p in models) {
      final job = _jobs[p.id];
      if (job == null) continue;
      ids.add(p.id);
      _stop(job);
    }
    if (ids.isEmpty || !mounted) return;
    state = state.copyWith(paused: {...state.paused, ...ids});
    unawaited(_savePending());
  }

  void _stop(_Job job) {
    job.cancelled = true;
    job.client?.close(force: true);
    job.wake();
  }

  /// Carries on a paused download ([pause]).
  void resume(PhoneModelPack p) => resumeAll([p]);

  void resumeAll(Iterable<PhoneModelPack> models) => unawaited(download([
        for (final p in models)
          if (!_jobs.containsKey(p.id)) p,
      ]));

  /// Deletes [p]: its row reads "Not downloaded" at once (and jobs stop
  /// using it), its files go when [undoWindow] ends ([undoDelete] puts it
  /// back as it was). A running or paused download of it stops and its
  /// partial file goes too. Deleting the picked speech model moves the
  /// Speech model to the other one when that one is on the phone, so
  /// transcripts keep working, and returns it for the toast to say (Undo
  /// moves it back). Otherwise the pick stays and shows "Not downloaded".
  LocalAsrModel? delete(PhoneModelPack p, {Duration undoWindow = const Duration(seconds: 5)}) {
    if (!mounted || _pendingDeletes.containsKey(p.id)) return null;
    final job = _jobs[p.id];
    final wasPaused = job == null && state.paused.contains(p.id);
    if (job != null) _stop(job);
    LocalAsrModel? speechPick, movedTo;
    final s = settings?.call();
    final picked = s?.state?.asrModel ?? LocalAsrModel.xasr;
    if (s != null && speechPackIdOf(picked) == p.id) {
      final other = LocalAsrModel.values.firstWhere((m) => m != picked);
      if (state.isReadyId(speechPackIdOf(other))) {
        speechPick = picked;
        movedTo = other;
        unawaited(s.update((x) => x.copyWith(asrModel: other)));
      }
    }
    _pendingDeletes[p.id] = _PendingDelete(Timer(undoWindow, () => unawaited(_commit(p))),
        speechPick: speechPick, stopped: job, wasPaused: wasPaused);
    state = state.copyWith(
      pendingDelete: {...state.pendingDelete, p.id},
      paused: {...state.paused}..remove(p.id),
      errors: {...state.errors}..remove(p.id),
    );
    unawaited(_savePending());
    return movedTo;
  }

  /// Undo of [delete] inside its window: back as it was (ready; paused; a
  /// download it stopped starts again from its partial file), the Speech
  /// model pick too.
  void undoDelete(PhoneModelPack p) {
    final d = _pendingDeletes.remove(p.id);
    if (d == null || !mounted) return;
    d.timer.cancel();
    final pick = d.speechPick;
    if (pick != null) unawaited(settings?.call().update((x) => x.copyWith(asrModel: pick)));
    state = state.copyWith(
      pendingDelete: {...state.pendingDelete}..remove(p.id),
      paused: d.wasPaused ? {...state.paused, p.id} : null,
    );
    if (d.wasPaused) unawaited(_savePending());
    final stopped = d.stopped;
    if (stopped != null) {
      // Once the stopped one has closed its file.
      unawaited(stopped.done.future.then((_) {
        if (mounted && !_pendingDeletes.containsKey(p.id)) unawaited(download([p]));
      }));
    }
  }

  /// Ends every delete's Undo window now (the files go).
  Future<void> commitDeletes() async {
    final ids = _pendingDeletes.keys.toList();
    for (final id in ids) {
      _pendingDeletes[id]?.timer.cancel();
    }
    await Future.wait([
      for (final p in packs)
        if (ids.contains(p.id)) _commit(p),
    ]);
  }

  Future<void> _commit(PhoneModelPack p) async {
    if (_pendingDeletes.remove(p.id) == null) return;
    // A download stopped by the delete may still be closing its file.
    await _jobs[p.id]?.done.future;
    try {
      await (await _storeFor()).delete(p);
    } catch (e) {
      // The folder stays; refresh below shows what is really there.
      if (kDebugMode) debugPrint('[LocalModels] delete ${p.id} failed: $e');
    }
    if (!mounted) return;
    state = state.copyWith(pendingDelete: {...state.pendingDelete}..remove(p.id));
    await refresh();
  }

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
      if (mounted) state = state.copyWith(readyPacks: {...state.readyPacks, p.id});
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

/// The phone model downloads. App-wide and kept alive: a download runs on
/// while the user is elsewhere (app.dart creates it at start on a phone
/// that can run phone AI, so a tapped download resumes).
final localModelsProvider = StateNotifierProvider<LocalModelsNotifier, LocalModelsState>(
  (ref) => LocalModelsNotifier(
    store: () => ref.read(localModelStoreProvider.future),
    settings: () => ref.read(localAiSettingsProvider.notifier),
  ),
);
