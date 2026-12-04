import 'dart:async';
import 'dart:io';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/audio/audio_tools.dart';
import '../../../core/database/app_database.dart';
import '../../home/providers/recordings_provider.dart';
import '../../home/services/recording_rename.dart';
import '../../widgets/services/widget_data_service.dart';
import '../providers/recording_provider.dart';
import '../widgets/recorder_format.dart';
import 'audio_recorder_service.dart';
import 'ios_recording_activity.dart';
import 'recording_host.dart';
import 'recording_journal.dart';
import 'recording_notification.dart';
import 'stop_recording.dart';
import '../../../core/services/recordings_folder.dart';

enum HeadlessRecordingStatus { idle, recording, paused }

/// How a recording ended: [saved] (with its row's [id] and [folder]),
/// [discarded] (Delete in the notification, Discard in the recorder) or
/// [failed] (nothing could be saved).
enum RecordingEndKind { saved, discarded, failed }

/// Carried by the idle state that follows a recording, so whoever watches
/// (the open recorder, after a stop from the notification or the widget)
/// knows the outcome instead of guessing it.
class RecordingEnd {
  const RecordingEnd(this.kind, {this.id, this.folder = 'Default', this.transcribing = false});
  final RecordingEndKind kind;

  /// The saved recording's id ([RecordingEndKind.saved] only).
  final String? id;
  final String folder;

  /// Its transcription is being queued ("Transcribe automatically").
  final bool transcribing;
}

class HeadlessRecordingState {
  final HeadlessRecordingStatus status;
  final Duration elapsed;
  final String? recordingPath;
  final String title;
  final String folder;

  /// How the last recording ended; set only on the idle state a stop or a
  /// discard leaves (null before any recording, and while one runs).
  final RecordingEnd? lastEnd;

  const HeadlessRecordingState({
    this.status = HeadlessRecordingStatus.idle,
    this.elapsed = Duration.zero,
    this.recordingPath,
    this.title = '',
    this.folder = 'Default',
    this.lastEnd,
  });

  bool get isActive => status != HeadlessRecordingStatus.idle;
  bool get isPaused => status == HeadlessRecordingStatus.paused;

  HeadlessRecordingState copyWith({
    HeadlessRecordingStatus? status,
    Duration? elapsed,
    String? recordingPath,
    String? title,
    String? folder,
  }) {
    return HeadlessRecordingState(
      status: status ?? this.status,
      elapsed: elapsed ?? this.elapsed,
      recordingPath: recordingPath ?? this.recordingPath,
      title: title ?? this.title,
      folder: folder ?? this.folder,
    );
  }
}

/// A recording that couldn't start; [message] is shown to the user as is.
class RecordingStartException implements Exception {
  const RecordingStartException(this.message);
  final String message;

  @override
  String toString() => message;
}

class HeadlessRecordingController extends StateNotifier<HeadlessRecordingState> {
  final AudioRecorderService _audioService;
  final AppDatabase _db;
  final WidgetDataService _widgetService;
  final Stopwatch _stopwatch = Stopwatch();
  Timer? _elapsedTimer;
  int _lastNotifiedSecond = -1;
  DateTime? _startedAt;

  HeadlessRecordingController(this._audioService, this._db, this._widgetService)
      : super(const HeadlessRecordingState()) {
    FlutterForegroundTask.addTaskDataCallback(_onNotificationAction);
    // iPhone: the Live Activity's buttons, same ids and paths as Android's
    // notification buttons.
    if (Platform.isIOS) IosRecordingActivity.onAction = _onNotificationAction;
  }

  void Function()? onNotificationPressed;

  /// The notification's Stop: [stopRecordingAndTranscribe], set by
  /// [headlessRecordingProvider] (so it auto-transcribes like every other
  /// stop). Unset (tests): a plain [stopRecording].
  Future<void> Function()? onStopRequested;

  void _onNotificationAction(Object data) {
    if (data == kRecordingToggleAction) {
      togglePause();
    } else if (data == kRecordingStopAction) {
      handleStopAction();
    } else if (data == kRecordingDeleteAction) {
      cancelRecording();
    } else if (data == kNotificationPressed) {
      onNotificationPressed?.call();
    }
  }

  /// The picked folder when holo can save there, else its own
  /// (recordings_folder.dart, shared with imports and restore).
  Future<String> _getStoragePath() => recordingsFolderPath();

  Future<bool> startRecording({String? title, String folder = 'Default'}) async {
    if (state.isActive) return false;

    final hasPermission = await _audioService.hasPermission();
    if (!hasPermission) return false;

    final storagePath = await _getStoragePath();
    final startedAt = DateTime.now();
    final recordingTitle = title ?? recorderDefaultTitle(startedAt);
    // "Recording Nov 11, 8_47 AM.m4a", "… (1).m4a" on a clash.
    final path = await freeAudioPath(storagePath, recordingTitle, '.m4a');

    // The microphone foreground service first, the microphone only after it:
    // without the service Android lets the recorder run unseen (no
    // notification) and freezes it with the app.
    if (!await startRecordingNotification()) {
      throw const RecordingStartException('Android didn’t allow the recording notification, so nothing was recorded.');
    }
    try {
      await _audioService.start(path);
    } catch (_) {
      await stopRecordingNotification();
      rethrow;
    }

    state = HeadlessRecordingState(
      status: HeadlessRecordingStatus.recording,
      elapsed: Duration.zero,
      recordingPath: path,
      title: recordingTitle,
      folder: folder,
    );

    // The safety net: noted until the row is saved, so a process that dies
    // mid-recording leaves audio the next start adds to the library.
    _startedAt = startedAt;
    await _note();

    _stopwatch.reset();
    _stopwatch.start();
    _lastNotifiedSecond = -1;
    _startElapsedTimer();

    _widgetService.syncRecordingState(true);
    return true;
  }

  Future<void> togglePause() async {
    if (!state.isActive) return;

    if (state.isPaused) {
      await _audioService.resume();
      _stopwatch.start();
      state = state.copyWith(status: HeadlessRecordingStatus.recording);
    } else {
      await _audioService.pause();
      _stopwatch.stop();
      state = state.copyWith(status: HeadlessRecordingStatus.paused);
    }
    await updateRecordingNotification(
      elapsed: state.elapsed,
      paused: state.isPaused,
    );
  }

  /// The notification's Stop button.
  Future<void> handleStopAction() async {
    final stop = onStopRequested;
    if (stop != null) {
      await stop();
    } else {
      await stopRecording();
    }
  }

  /// Stops and saves. [transcribing] only goes into the outcome
  /// ([RecordingEnd.transcribing]) for the open recorder's toast; callers
  /// queue the job ([stopRecordingAndTranscribe]).
  Future<String?> stopRecording({bool transcribing = false}) async {
    if (!state.isActive) return null;

    await stopRecordingNotification();
    _stopElapsedTimer();
    final elapsed = _stopwatch.elapsed;
    _stopwatch.stop();

    final path = await _audioService.stop();
    if (path == null) {
      state = const HeadlessRecordingState(lastEnd: RecordingEnd(RecordingEndKind.failed));
      return null;
    }

    final file = File(path);
    final fileSize = await file.exists() ? await file.length() : 0;

    var durationMs = elapsed.inMilliseconds;
    // Probe actual file duration (more accurate than stopwatch for display)
    final fileDuration = await _probeFileDuration(path);
    if (fileDuration > 0) {
      durationMs = fileDuration;
    }

    // The file follows a title changed while recording (same rule as a
    // rename: "Title (1).m4a" on a clash; kept as is if it can't move).
    final finalPath = await matchAudioFileToTitle(path, state.title) ?? path;
    if (finalPath != path) {
      await RecordingJournal.add(
        InProgressRecording(path: finalPath, title: state.title, folder: state.folder, startedAt: _startedAt ?? DateTime.now()),
      );
      await RecordingJournal.remove(path);
    }

    final id = const Uuid().v4();
    final folder = state.folder;
    try {
      await _db.insertRecording(RecordingsCompanion(
        id: Value(id),
        title: Value(state.title),
        folder: Value(folder),
        audioFilePath: Value(finalPath),
        durationMs: Value(durationMs),
        fileSize: Value(fileSize),
        isTranscribed: const Value(false),
        // When it started, like its default title (the row showed the stop time).
        createdAt: Value(_startedAt ?? DateTime.now()),
      ));
    } catch (_) {
      // The note stays: the next start adds the audio to the library.
      state = const HeadlessRecordingState(lastEnd: RecordingEnd(RecordingEndKind.failed));
      rethrow;
    }
    await RecordingJournal.remove(finalPath);

    state = HeadlessRecordingState(
      lastEnd: RecordingEnd(RecordingEndKind.saved, id: id, folder: folder, transcribing: transcribing),
    );
    _widgetService.syncAll(false);
    return id;
  }

  Future<void> cancelRecording() async {
    if (!state.isActive) return;

    await stopRecordingNotification();
    _stopElapsedTimer();
    _stopwatch.stop();

    await _audioService.stop();

    final path = state.recordingPath;
    if (path != null) {
      final file = File(path);
      if (await file.exists()) await file.delete();
      await RecordingJournal.remove(path);
    }

    state = const HeadlessRecordingState(lastEnd: RecordingEnd(RecordingEndKind.discarded));
    _widgetService.syncRecordingState(false);
  }

  void updateTitle(String title) {
    if (!state.isActive) return;
    state = state.copyWith(title: title);
    unawaited(_note());
  }

  void updateFolder(String folder) {
    if (!state.isActive) return;
    state = state.copyWith(folder: folder);
    unawaited(_note());
  }

  /// Notes (or re-notes) the running recording with its current title and
  /// folder, so one recovered after the process died keeps what the user
  /// typed or picked, not what it started with.
  Future<void> _note() async {
    final path = state.recordingPath;
    if (path == null) return;
    await RecordingJournal.add(
      InProgressRecording(path: path, title: state.title, folder: state.folder, startedAt: _startedAt ?? DateTime.now()),
    );
  }

  void _startElapsedTimer() {
    _elapsedTimer?.cancel();
    _elapsedTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (_stopwatch.isRunning) {
        state = state.copyWith(elapsed: _stopwatch.elapsed);
        _syncNotification();
      }
    });
  }

  void _stopElapsedTimer() {
    _elapsedTimer?.cancel();
    _elapsedTimer = null;
  }

  void _syncNotification() {
    final second = state.elapsed.inSeconds;
    if (second == _lastNotifiedSecond) return;
    _lastNotifiedSecond = second;
    updateRecordingNotification(
      elapsed: state.elapsed,
      paused: state.isPaused,
    );
  }

  Future<int> _probeFileDuration(String path) async {
    // Small delay to ensure native encoder flushes the file
    await Future.delayed(const Duration(milliseconds: 300));
    for (int attempt = 0; attempt < 3; attempt++) {
      final ms = await AudioTools.instance.durationMs(path, timeout: const Duration(seconds: 3));
      if (ms != null && ms > 0) return ms;
      if (attempt < 2) {
        await Future.delayed(Duration(milliseconds: 200 * (attempt + 1)));
      }
    }
    return 0;
  }

  @override
  void dispose() {
    _stopElapsedTimer();
    _stopwatch.stop();
    FlutterForegroundTask.removeTaskDataCallback(_onNotificationAction);
    if (Platform.isIOS) IosRecordingActivity.onAction = null;
    super.dispose();
  }
}

final headlessRecordingProvider =
    StateNotifierProvider<HeadlessRecordingController, HeadlessRecordingState>((ref) {
  final audioService = ref.read(audioRecorderServiceProvider);
  final db = ref.read(databaseProvider);
  final widgetService = ref.read(widgetDataServiceProvider);
  final controller = HeadlessRecordingController(audioService, db, widgetService)
    ..onStopRequested = () async {
      await stopRecordingAndTranscribe(ref.read);
    };
  // MainActivity keeps the recording alive through Back, finish() and a
  // swipe from Recents only while it knows one is running ([RecordingHost]).
  // Idle comes after the row is saved, so a stop is never cut short either.
  var active = false;
  controller.addListener((s) {
    if (s.isActive == active) return;
    active = s.isActive;
    RecordingHost.setActive(active);
  }, fireImmediately: false);
  return controller;
});
