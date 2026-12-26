import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import '../config/app_text.dart';
import 'android_sdk.dart';
import 'ios_background_work.dart';
import 'recording_host.dart';

/// Keeps the Android foreground service alive while long-running jobs
/// (import, transcription, summarization, tagging, an answer) are queued or
/// in flight, and shows their progress in its notification. Every request to
/// a cloud text model holds it too, on Android (cloud_work.dart).
///
/// Without a foreground service Android throttles or suspends network access
/// for a backgrounded app (Doze / app standby) and, from Android 14, freezes a
/// cached process within seconds, which is what made hour-long transcriptions
/// "time out" as soon as the user left the app or the screen turned off. The
/// service itself does no work — everything still runs in the main isolate —
/// it keeps the process at foreground priority and shows a visible
/// notification.
///
/// The recording notification shares the same (single) foreground service.
/// While a recording is active this class stays hands-off; when the recording
/// stops it takes the notification over instead of letting the service die.
/// The recorder starts the service as microphone only, and flutter_foreground_task
/// can't change the type of a running service, so handed-over jobs run under
/// the microphone type until the queue drains; the next start is dataSync.
///
/// Notification updates are throttled to [minUpdateInterval]. When the last
/// job ends the service is stopped after [stopGrace], so a follow-on job
/// (auto-summary after a transcript, the next file of an import) can reuse it:
/// Android 14 refuses to START a foreground service from the background.
///
/// While any job is registered, MainActivity is also told to keep the
/// activity and engine alive ([RecordingHost.setBackgroundJobs]): the service
/// keeps the process, but Back at the root or a swipe from Recents would
/// still end the Flutter engine and every job in it (1.1.8 QA Bugs 1 and 2).
class BackgroundWorkKeeper {
  BackgroundWorkKeeper._();

  static const serviceId = 4521;
  static const title = 'holo';

  /// holo small icon (`@drawable/ic_stat_holo`), resolved through the
  /// `com.holo.assistant.NOTIFICATION_ICON` meta-data in AndroidManifest.xml. Also
  /// passed on hand-over so the recording notification's icon is replaced.
  static const notificationIcon =
      NotificationIcon(metaDataName: 'com.holo.assistant.NOTIFICATION_ICON');

  /// Platform calls; replaced in tests. On iPhone, iOS's own background task
  /// with its progress and stop button ([IosBackgroundWorkBackend]).
  @visibleForTesting
  static ForegroundServiceBackend backend =
      Platform.isIOS ? IosBackgroundWorkBackend() : const PluginForegroundServiceBackend();

  @visibleForTesting
  static Duration minUpdateInterval = const Duration(seconds: 1);

  @visibleForTesting
  static Duration stopGrace = const Duration(seconds: 3);

  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  static final Map<String, _Job> _jobs = {};
  static bool _recordingActive = false;
  static String? _shownText;
  static String? _shownRoute;
  static String? _shownStop;
  static bool _listening = false;

  /// A notification button's id for job [jobId]'s Stop ([stopButtonId]).
  static const stopButtonPrefix = 'work_stop:';
  static DateTime _lastPush = DateTime.fromMillisecondsSinceEpoch(0);
  static bool _startRefused = false;
  static Timer? _pendingPush;
  static Timer? _pendingStop;

  /// Service operations are serialized so a start can't race a stop.
  static Future<void> _chain = Future.value();

  static bool get hasActiveJobs => _jobs.isNotEmpty;

  /// Register a job. Registration happens synchronously so callers can rely on
  /// [hasActiveJobs] immediately after calling this (before awaiting). The
  /// first job starts the service at once (not throttled).
  ///
  /// [recordingId] lets a tap on the notification open that recording;
  /// [queued] marks a job that is only waiting its turn; [onDevice] a job
  /// that runs on the phone itself (phone AI, 1.1.8; see [hasOnDeviceJobs]).
  /// [onStop]: the job can be stopped: while the notification shows its
  /// text, it carries a "Stop transcribing" button ([stopLabel] names
  /// another job's: "Stop tagging") that calls it (until [clearStop]).
  /// [route]: where a tap goes for a job that isn't about one recording.
  static Future<void> begin(String jobId, String text,
      {String? recordingId,
      String? route,
      bool queued = false,
      bool onDevice = false,
      VoidCallback? onStop,
      String? stopLabel}) {
    _jobs[jobId] = _Job(text, recordingId, queued, route: route, onDevice: onDevice, onStop: onStop, stopLabel: stopLabel);
    if (onStop != null) _listenForButtons();
    _tellActivity();
    return _request();
  }

  /// One request to a cloud AI is on its way (until [end]): it keeps the
  /// service like a job, but the notification shows [text] only while no job
  /// is registered. A summary's or an answer's own text, count and Stop stay.
  static Future<void> beginRequest(String requestId, String text) {
    _jobs[requestId] = _Job(text, null, false, isRequest: true);
    _tellActivity();
    return _request();
  }

  /// The job can't be stopped any more (its transcript is saved; tags and
  /// the summary may still run under it): its button goes.
  static Future<void> clearStop(String jobId) {
    final job = _jobs[jobId];
    if (job == null || job.onStop == null) return Future.value();
    _jobs[jobId] = job.withStop(null, null);
    return _request();
  }

  /// The job can be stopped now (a long local tag job under a transcription
  /// whose Stop has gone): its notification gets a [label] button that
  /// calls [onStop], until [clearStop].
  static Future<void> setStop(String jobId, VoidCallback onStop, {required String label}) {
    final job = _jobs[jobId];
    if (job == null) return Future.value();
    _jobs[jobId] = job.withStop(onStop, label);
    _listenForButtons();
    return _request();
  }

  /// The notification button id that stops job [jobId].
  static String stopButtonId(String jobId) => '$stopButtonPrefix$jobId';

  /// A button press sent over from the service's task handler: a Stop runs
  /// its job's [begin] `onStop`. Other data (the recording notification's
  /// buttons) is left to its own listener.
  @visibleForTesting
  static void handleTaskData(Object data) {
    if (data is! String || !data.startsWith(stopButtonPrefix)) return;
    _jobs[data.substring(stopButtonPrefix.length)]?.onStop?.call();
  }

  /// iOS stopped holo's background task (the user tapped its stop button,
  /// or iOS ended it): every job that can be stopped stops through its
  /// [begin] `onStop`, as the notification's Stop does on Android, so each
  /// keeps what was there. iOS shows one task for all jobs, so all stop.
  static void handleSystemStop() {
    for (final job in _jobs.values.toList()) {
      job.onStop?.call();
    }
  }

  static void _listenForButtons() {
    if (_listening) return;
    _listening = true;
    FlutterForegroundTask.addTaskDataCallback(handleTaskData);
  }

  /// A job runs on the phone, so a service started now is typed
  /// mediaProcessing (Android 15+), which has its own time budget instead of
  /// dataSync's 6 h a day. A running service keeps its type.
  static bool get hasOnDeviceJobs => _jobs.values.any((j) => j.isOnDevice);

  /// Update the notification text for a job. Cheap when nothing changed.
  static Future<void> update(String jobId, String text, {bool? queued}) {
    final job = _jobs[jobId];
    if (job == null) return Future.value();
    final next = job.withText(text, queued: queued ?? job.queued);
    if (next == job) return Future.value();
    _jobs[jobId] = next;
    return _request();
  }

  static Future<void> end(String jobId) {
    if (_jobs.remove(jobId) == null) return Future.value();
    _tellActivity();
    return _request();
  }

  /// Called by the recording notification code when a recording starts/stops.
  /// On stop, either hands the service over to pending jobs or stops it.
  static Future<void> setRecordingActive(bool active) {
    _recordingActive = active;
    _pendingPush?.cancel();
    _pendingPush = null;
    _pendingStop?.cancel();
    _pendingStop = null;
    _shownText = null; // recording owned the notification; force a redraw
    _shownRoute = null;
    if (active) return Future.value();
    // The recording's notification must not linger: stop now if idle.
    return _jobs.isEmpty ? _enqueue(_stopIfIdle) : _enqueue(_push);
  }

  /// App start, after interrupted-job recovery: a foreground service that is
  /// running with no recording and no job in this process was left behind by
  /// a killed process (Android restarts the sticky service with its last
  /// "Transcribing…" frozen). Stops it, which clears the notification. Runs in
  /// the service queue and re-checks after asking Android, so a recording or
  /// job that starts meanwhile keeps its service.
  static Future<void> stopLeftoverService() => _enqueue(_stopIfIdle);

  /// What the notification says right now (null when it isn't ours).
  @visibleForTesting
  static String? get shownText => _shownText;

  @visibleForTesting
  static String? get shownRoute => _shownRoute;

  /// What the notification is about: the jobs, or with none the bare
  /// requests ([beginRequest]).
  static Map<String, _Job> get _told {
    final jobs = {
      for (final e in _jobs.entries)
        if (!e.value.isRequest) e.key: e.value,
    };
    return jobs.isEmpty ? _jobs : jobs;
  }

  /// Notification text for the current jobs:
  /// - one job: its own text;
  /// - only queued jobs: "N recordings in queue";
  /// - otherwise: the first running job's text, plus " · N more".
  @visibleForTesting
  static String composeText() {
    final jobs = _told.values.toList();
    if (jobs.length == 1 || jobs.first.isRequest) return jobs.first.text;
    final running = jobs.where((j) => !j.queued).toList();
    if (running.isEmpty) return '${jobs.length} recordings in queue';
    return '${running.first.text} · ${jobs.length - 1} more';
  }

  /// The job whose text [composeText] shows; null for "N recordings in
  /// queue".
  static String? _shownJobId() {
    final told = _told;
    if (told.length == 1) return told.keys.single;
    for (final e in told.entries) {
      if (!e.value.queued) return e.key;
    }
    return null;
  }

  /// The notification's buttons: "Stop transcribing" (or the job's own
  /// stop label) when the job it names can be stopped ([begin] `onStop`),
  /// else none. It stops only that job.
  static List<NotificationButton> composeButtons() {
    final id = _shownJobId();
    final job = id == null ? null : _jobs[id];
    if (job?.onStop == null) return const [];
    return [NotificationButton(id: stopButtonId(id!), text: job!.stopLabel ?? AppText.stopTranscribing)];
  }

  /// Where a tap goes: the recording (or [begin]'s `route`) when every job
  /// is about the same one, Home otherwise.
  @visibleForTesting
  static String composeRoute() {
    final routes = _told.values.map((j) => j.tapRoute).toSet();
    return routes.length == 1 ? routes.single ?? '/' : '/';
  }

  @visibleForTesting
  static Future<void> resetForTest() async {
    await _chain;
    _jobs.clear();
    _tellActivity();
    _recordingActive = false;
    _shownText = null;
    _shownRoute = null;
    _shownStop = null;
    _lastPush = DateTime.fromMillisecondsSinceEpoch(0);
    _startRefused = false;
    _pendingPush?.cancel();
    _pendingPush = null;
    _pendingStop?.cancel();
    _pendingStop = null;
  }

  /// Sent at once, not after [stopGrace]: follow-on work already starts
  /// before the job it follows ends, to keep the service (afterTranscript
  /// runs the tags and summary inside the transcription's job;
  /// stop_recording holds a hand-off job), so the count doesn't pass through
  /// zero between them.
  static void _tellActivity() => unawaited(RecordingHost.setBackgroundJobs(_jobs.isNotEmpty));

  static Future<void> _request() {
    if (_recordingActive) return Future.value(); // recording owns the service
    if (_jobs.isEmpty) {
      _pendingPush?.cancel();
      _pendingPush = null;
      _pendingStop ??= Timer(stopGrace, () {
        _pendingStop = null;
        _enqueue(_stopIfIdle);
      });
      return Future.value();
    }
    _pendingStop?.cancel();
    _pendingStop = null;
    final wait = minUpdateInterval - clock().difference(_lastPush);
    // Not showing yet: start at once (unless a start was just refused, so a
    // refused start isn't retried on every progress tick).
    if ((_shownText == null && !_startRefused) || wait <= Duration.zero) {
      _pendingPush?.cancel();
      _pendingPush = null;
      return _enqueue(_push);
    }
    _pendingPush ??= Timer(wait, () {
      _pendingPush = null;
      _enqueue(_push);
    });
    return Future.value();
  }

  static Future<void> _enqueue(Future<void> Function() op) {
    _chain = _chain.then((_) => op()).catchError((Object e) {
      if (kDebugMode) debugPrint('[BackgroundWorkKeeper] $e');
    });
    return _chain;
  }

  static Future<void> _push() async {
    if (_recordingActive || _jobs.isEmpty) return;
    final text = composeText();
    final route = composeRoute();
    final button = composeButtons().firstOrNull;
    final stop = button == null ? null : '${button.id}|${button.text}';
    if (text == _shownText && route == _shownRoute && stop == _shownStop) return;
    _lastPush = clock();
    if (await backend.isRunning) {
      await backend.update(title: title, text: text, route: route);
    } else {
      // Typically fails when Android refuses a foreground-service start from
      // the background. The job still runs in-process, just unprotected.
      if (!await backend.start(title: title, text: text, route: route)) {
        _startRefused = true;
        return;
      }
    }
    _startRefused = false;
    _shownText = text;
    _shownRoute = route;
    _shownStop = stop;
  }

  static Future<void> _stopIfIdle() async {
    if (_recordingActive || _jobs.isNotEmpty) return;
    if (await backend.isRunning) {
      // The recorder doesn't use this queue: it may have started meanwhile.
      if (_recordingActive || _jobs.isNotEmpty) return;
      await backend.stop();
    }
    _startRefused = false;
    _shownText = null;
    _shownRoute = null;
    _shownStop = null;
  }
}

@immutable
class _Job {
  final String text;
  final String? recordingId;
  final bool queued;
  final bool isOnDevice;

  /// The notification's Stop for this job ([BackgroundWorkKeeper.begin]).
  final VoidCallback? onStop;

  /// Its Stop button's text; null: "Stop transcribing".
  final String? stopLabel;

  /// [BackgroundWorkKeeper.begin]'s `route`.
  final String? route;

  /// One request, not a job ([BackgroundWorkKeeper.beginRequest]).
  final bool isRequest;
  const _Job(this.text, this.recordingId, this.queued,
      {bool onDevice = false, this.onStop, this.stopLabel, this.route, this.isRequest = false})
      : isOnDevice = onDevice;

  String? get tapRoute => route ?? (recordingId == null ? null : '/transcript/$recordingId');

  _Job withText(String text, {required bool queued}) => _Job(text, recordingId, queued,
      onDevice: isOnDevice, onStop: onStop, stopLabel: stopLabel, route: route, isRequest: isRequest);

  _Job withStop(VoidCallback? onStop, String? stopLabel) => _Job(text, recordingId, queued,
      onDevice: isOnDevice, onStop: onStop, stopLabel: stopLabel, route: route, isRequest: isRequest);

  @override
  bool operator ==(Object other) =>
      other is _Job &&
      other.text == text &&
      other.recordingId == recordingId &&
      other.queued == queued &&
      other.isOnDevice == isOnDevice &&
      other.onStop == onStop &&
      other.stopLabel == stopLabel &&
      other.route == route &&
      other.isRequest == isRequest;

  @override
  int get hashCode => Object.hash(text, recordingId, queued, isOnDevice, onStop, stopLabel, route, isRequest);
}

/// The foreground-service calls [BackgroundWorkKeeper] makes.
abstract class ForegroundServiceBackend {
  Future<bool> get isRunning;

  /// Starts the service; false when Android refused.
  Future<bool> start({required String title, required String text, required String route});
  Future<void> update({required String title, required String text, required String route});
  Future<void> stop();
}

/// flutter_foreground_task 9.x. `dataSync` is the Android 14+ type for
/// uploads/downloads and local file processing (manifest:
/// FOREGROUND_SERVICE_DATA_SYNC; the service is declared
/// `microphone|dataSync|mediaProcessing` so the recorder can share it as
/// microphone only). Phone AI jobs use `mediaProcessing` where Android has it.
class PluginForegroundServiceBackend implements ForegroundServiceBackend {
  const PluginForegroundServiceBackend();

  /// Android 15 (API 35) added the mediaProcessing service type.
  static const mediaProcessingFromApi = 35;

  @override
  Future<bool> get isRunning => FlutterForegroundTask.isRunningService;

  @override
  Future<bool> start({required String title, required String text, required String route}) async {
    // A phone AI job runs as mediaProcessing where Android has it (the
    // manifest declares it); everything else as dataSync, as before.
    final isMediaProcessing = BackgroundWorkKeeper.hasOnDeviceJobs &&
        (await AndroidSdk.version() ?? 0) >= mediaProcessingFromApi;
    final result = await FlutterForegroundTask.startService(
      serviceId: BackgroundWorkKeeper.serviceId,
      serviceTypes: [isMediaProcessing ? ForegroundServiceTypes.mediaProcessing : ForegroundServiceTypes.dataSync],
      notificationTitle: title,
      notificationText: text,
      notificationIcon: BackgroundWorkKeeper.notificationIcon,
      notificationButtons: BackgroundWorkKeeper.composeButtons(),
      // MainActivity.onNewIntent opens `/transcript/<id>` and `/ask`.
      notificationInitialRoute: route,
      callback: backgroundWorkTaskCallback,
    );
    if (result is ServiceRequestFailure) {
      if (kDebugMode) debugPrint('[BackgroundWorkKeeper] start failed: ${result.error}');
      return false;
    }
    return true;
  }

  @override
  Future<void> update({required String title, required String text, required String route}) async {
    await FlutterForegroundTask.updateService(
      notificationTitle: title,
      notificationText: text,
      notificationIcon: BackgroundWorkKeeper.notificationIcon,
      // Also clears the recording's Pause/Stop/Delete on hand-over.
      notificationButtons: BackgroundWorkKeeper.composeButtons(),
      notificationInitialRoute: route,
      callback: backgroundWorkTaskCallback,
    );
  }

  @override
  Future<void> stop() async {
    await FlutterForegroundTask.stopService();
  }
}

@pragma('vm:entry-point')
void backgroundWorkTaskCallback() {
  FlutterForegroundTask.setTaskHandler(_BackgroundWorkTaskHandler());
}

/// Whether a task handler should stop the service it runs in: Android
/// started it ([TaskStarter.system]), i.e. brought the sticky service back in
/// a new process after holo was killed. The recording or jobs it showed died
/// with the old process (all work runs in the app's main isolate), so it
/// would only show a frozen "Transcribing…" / "Taking notes..." until a later
/// job ended. Interrupted jobs come back as Retry when holo opens.
bool stopsOnStart(TaskStarter starter) => starter == TaskStarter.system;

/// Both task handlers' onStart (see [stopsOnStart]).
Future<void> stopIfRestartedBySystem(TaskStarter starter) async {
  if (!stopsOnStart(starter)) return;
  try {
    await FlutterForegroundTask.stopService();
  } catch (e) {
    if (kDebugMode) debugPrint('[BackgroundWorkKeeper] restarted service not stopped: $e');
  }
}

class _BackgroundWorkTaskHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) => stopIfRestartedBySystem(starter);

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}

  // A tap opens MainActivity through the notification's own intent, which
  // carries the route (see notificationInitialRoute); nothing to do here.
  @override
  void onNotificationPressed() {}

  // Stop transcribing: the job runs in the app's main isolate, which
  // listens ([BackgroundWorkKeeper.handleTaskData]).
  @override
  void onNotificationButtonPressed(String id) => FlutterForegroundTask.sendDataToMain(id);
}
