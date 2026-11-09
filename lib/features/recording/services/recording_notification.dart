import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:vesper/core/services/background_work_keeper.dart';
import 'package:vesper/core/utils/duration_formatter.dart';

const String kRecordingToggleAction = 'rec_toggle';
const String kRecordingStopAction = 'rec_stop';
const String kRecordingDeleteAction = 'rec_delete';
const String kNotificationPressed = 'rec_notification_pressed';

@pragma('vm:entry-point')
void recordingTaskCallback() {
  FlutterForegroundTask.setTaskHandler(_RecordingTaskHandler());
}

class _RecordingTaskHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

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

void initRecordingForegroundTask() {
  FlutterForegroundTask.init(
    androidNotificationOptions: AndroidNotificationOptions(
      channelId: 'vesper_recording',
      channelName: 'Recording',
      channelDescription: 'Shown while holo is recording audio.',
      onlyAlertOnce: true,
    ),
    iosNotificationOptions: const IOSNotificationOptions(),
    foregroundTaskOptions: ForegroundTaskOptions(
      eventAction: ForegroundTaskEventAction.nothing(),
      allowWifiLock: true,
    ),
  );
}

List<NotificationButton> _notificationButtons(bool paused) => [
      NotificationButton(
        id: kRecordingToggleAction,
        text: paused ? 'Resume' : 'Pause',
      ),
      const NotificationButton(id: kRecordingStopAction, text: 'Stop'),
      const NotificationButton(id: kRecordingDeleteAction, text: 'Delete'),
    ];

// The title already says "Taking notes...", so the body carries the timer and
// only calls out the paused state.
String _notificationText(Duration elapsed, bool paused) {
  final timer = DurationFormat.clock(elapsed, padHours: true);
  return paused ? 'Paused  $timer' : timer;
}

Future<void> startRecordingNotification() async {
  if (await FlutterForegroundTask.checkNotificationPermission() !=
      NotificationPermission.granted) {
    await FlutterForegroundTask.requestNotificationPermission();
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
  await FlutterForegroundTask.startService(
    serviceId: 4521,
    serviceTypes: [ForegroundServiceTypes.microphone],
    notificationTitle: 'Taking notes...',
    notificationText: _notificationText(Duration.zero, false),
    notificationIcon: BackgroundWorkKeeper.notificationIcon,
    notificationButtons: _notificationButtons(false),
    notificationInitialRoute: '/record',
    callback: recordingTaskCallback,
  );
}

Future<void> updateRecordingNotification({
  required Duration elapsed,
  required bool paused,
}) async {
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
}
