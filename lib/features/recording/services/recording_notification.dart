import 'dart:io' show Platform;

import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:holo/core/services/background_work_keeper.dart';
import 'package:holo/core/utils/duration_formatter.dart';

import 'ios_recording_activity.dart';

const String kRecordingToggleAction = 'rec_toggle';
const String kRecordingStopAction = 'rec_stop';
const String kRecordingDeleteAction = 'rec_delete';
const String kNotificationPressed = 'rec_notification_pressed';

@pragma('vm:entry-point')
void recordingTaskCallback() {
  FlutterForegroundTask.setTaskHandler(_RecordingTaskHandler());
}

class _RecordingTaskHandler extends TaskHandler {
  // Brought back by Android after holo was killed: the recorder died with
  // the old process, so its Pause/Stop would do nothing. Stop it.
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) => stopIfRestartedBySystem(starter);

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}

  @override
  void onNotificationButtonPressed(String id) {
    FlutterForegroundTask.sendDataToMain(id);
  }

  @override
  void onNotificationPressed() {
    FlutterForegroundTask.launchApp('/record');
    FlutterForegroundTask.sendDataToMain(kNotificationPressed);
  }
}

/// [iosShowNotification]: iPhone only, false while the Live Activity
/// carries the recording's controls (no second, plain notification).
void initRecordingForegroundTask({bool iosShowNotification = true}) {
  FlutterForegroundTask.init(
    androidNotificationOptions: AndroidNotificationOptions(
      channelId: 'holo_recording',
      channelName: 'Recording',
      channelDescription: 'Shown while holo is recording audio.',
      onlyAlertOnce: true,
    ),
    iosNotificationOptions: IOSNotificationOptions(showNotification: iosShowNotification),
    foregroundTaskOptions: ForegroundTaskOptions(
      eventAction: ForegroundTaskEventAction.nothing(),
      allowWifiLock: true,
      // No restart alarm after the service ends without a stop (e.g. the
      // dataSync time limit): a restarted service has no work to show. It
      // stays START_STICKY (the plugin only drops that with stopWithTask,
      // which would end a recording when holo is swiped from Recents); a
      // sticky restart stops itself (stopIfRestartedBySystem).
      allowAutoRestart: false,
    ),
  );
}

List<NotificationButton> _notificationButtons(bool paused) => [
      NotificationButton(
        id: kRecordingToggleAction,
        text: paused ? 'Resume' : 'Pause',
      ),
      const NotificationButton(id: kRecordingStopAction, text: 'Stop'),
      const NotificationButton(id: kRecordingDeleteAction, text: 'Discard'),
    ];

// The title already says "Taking notes...", so the body carries the timer and
// only calls out the paused state.
String _notificationText(Duration elapsed, bool paused) {
  final timer = DurationFormat.clock(elapsed, padHours: true);
  return paused ? 'Paused  $timer' : timer;
}

/// Starts the microphone foreground service. Returns true only once Android
/// has accepted it (the plugin waits until `startForeground` succeeded). On
/// false nothing may record: Android refuses a microphone service started
/// from the background, and a recorder running without it is silent to the
/// user and gets frozen with the app.
Future<bool> startRecordingNotification() async {
  if (await FlutterForegroundTask.checkNotificationPermission() !=
      NotificationPermission.granted) {
    await FlutterForegroundTask.requestNotificationPermission();
  }
  // iPhone: the Live Activity (lock screen, Dynamic Island) has the
  // notification's timer and buttons; the plain notification only shows
  // when Live Activities are off for holo.
  if (Platform.isIOS) {
    initRecordingForegroundTask(iosShowNotification: !await IosRecordingActivity.start());
  }
  // BackgroundWorkKeeper may already hold the service for a running
  // transcription. Recording needs the microphone type, which can't be added
  // to a running service, so restart it. Microphone only: Android 15 caps
  // dataSync at 6 h per 24 h and its timeout would stop the whole service
  // mid-recording. The keeper still takes the service over when the
  // recording stops (updateService keeps the running service and its type).
  await BackgroundWorkKeeper.setRecordingActive(true);
  if (await FlutterForegroundTask.isRunningService) {
    await FlutterForegroundTask.stopService();
  }
  final result = await FlutterForegroundTask.startService(
    serviceId: 4521,
    serviceTypes: [ForegroundServiceTypes.microphone],
    notificationTitle: 'Taking notes...',
    notificationText: _notificationText(Duration.zero, false),
    notificationIcon: BackgroundWorkKeeper.notificationIcon,
    notificationButtons: _notificationButtons(false),
    notificationInitialRoute: '/record',
    callback: recordingTaskCallback,
  );
  if (result is ServiceRequestSuccess) return true;
  // Give the service back to any background jobs (or stop it).
  await BackgroundWorkKeeper.setRecordingActive(false);
  if (Platform.isIOS) await IosRecordingActivity.end();
  return false;
}

Future<void> updateRecordingNotification({
  required Duration elapsed,
  required bool paused,
}) async {
  if (Platform.isIOS) await IosRecordingActivity.update(elapsed, paused);
  if (!await FlutterForegroundTask.isRunningService) return;
  await FlutterForegroundTask.updateService(
    notificationTitle: 'Taking notes...',
    notificationText: _notificationText(elapsed, paused),
    notificationIcon: BackgroundWorkKeeper.notificationIcon,
    notificationButtons: _notificationButtons(paused),
  );
}

Future<void> stopRecordingNotification() async {
  // Hands the service over to any in-flight background jobs (transcription,
  // summary) or stops it if there are none.
  await BackgroundWorkKeeper.setRecordingActive(false);
  // iPhone: jobs use iOS's own background task (BackgroundWorkKeeper), so
  // the recorder's service is only the recording's: end it with its Live
  // Activity.
  if (Platform.isIOS) {
    await IosRecordingActivity.end();
    if (await FlutterForegroundTask.isRunningService) await FlutterForegroundTask.stopService();
  }
}
