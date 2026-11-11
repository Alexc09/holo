import 'dart:async';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/utils/filename_sanitizer.dart';
import 'dart:io';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:just_audio/just_audio.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../home/providers/recordings_provider.dart';
import '../../widgets/services/widget_data_service.dart';
import '../providers/recording_provider.dart';
import '../widgets/recorder_format.dart';
import 'audio_recorder_service.dart';
import 'recording_notification.dart';

enum HeadlessRecordingStatus { idle, recording, paused }

class HeadlessRecordingState {
  final HeadlessRecordingStatus status;
  final Duration elapsed;
  final String? recordingPath;
  final String title;
  final String folder;

  const HeadlessRecordingState({
    this.status = HeadlessRecordingStatus.idle,
    this.elapsed = Duration.zero,
    this.recordingPath,
    this.title = '',
    this.folder = 'Default',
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
  }

  void Function()? onNotificationPressed;

  void _onNotificationAction(Object data) {
    if (data == kRecordingToggleAction) {
      togglePause();
    } else if (data == kRecordingStopAction) {
      stopRecording();
    } else if (data == kRecordingDeleteAction) {
      cancelRecording();
    } else if (data == kNotificationPressed) {
      onNotificationPressed?.call();
    }
  }

  Future<String> _getStoragePath() async {
    final prefs = await SharedPreferences.getInstance();
    final customPath = prefs.getString(PrefKeys.storageFolder);
    if (customPath != null && customPath.isNotEmpty) {
      try {
        final dir = Directory(customPath);
        if (!await dir.exists()) await dir.create(recursive: true);
        final testFile = File('${dir.path}/.write_test');
        await testFile.writeAsString('');
        await testFile.delete();
        return customPath;
      } catch (_) {}
    }
    final docsDir = await getApplicationDocumentsDirectory();
    final storageDir = Directory('${docsDir.path}/holo');
    if (!await storageDir.exists()) await storageDir.create(recursive: true);
    return storageDir.path;
  }

  Future<bool> startRecording({String? title, String folder = 'Default'}) async {
    if (state.isActive) return false;

    final hasPermission = await _audioService.hasPermission();
    if (!hasPermission) return false;

    final storagePath = await _getStoragePath();
    final startedAt = DateTime.now();
    final recordingTitle = title ?? recorderDefaultTitle(startedAt);
    final sanitized = sanitizeFilename(recordingTitle);
    var fileName = '$sanitized.m4a';
    if (await File('$storagePath/$fileName').exists()) {
      fileName = '${sanitized}_${DateTime.now().millisecondsSinceEpoch}.m4a';
    }
    final path = '$storagePath/$fileName';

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

    _startedAt = startedAt;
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

  Future<String?> stopRecording() async {
    if (!state.isActive) return null;

    await stopRecordingNotification();
    _stopElapsedTimer();
    final elapsed = _stopwatch.elapsed;
    _stopwatch.stop();

    final path = await _audioService.stop();
    if (path == null) {
      state = const HeadlessRecordingState();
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

    // Rename file to match final title if it changed during recording
    var finalPath = path;
    final sanitized = sanitizeFilename(state.title);
    final expectedName = '$sanitized.m4a';
    final currentName = path.split('/').last;
    if (currentName != expectedName && file.existsSync()) {
      final dir = file.parent.path;
      var newPath = '$dir/$expectedName';
      if (await File(newPath).exists()) {
        newPath = '$dir/${sanitized}_${DateTime.now().millisecondsSinceEpoch}.m4a';
      }
      try {
        await file.rename(newPath);
        finalPath = newPath;
      } catch (_) {}
    }

    final id = const Uuid().v4();
    await _db.insertRecording(RecordingsCompanion(
      id: Value(id),
      title: Value(state.title),
      folder: Value(state.folder),
      audioFilePath: Value(finalPath),
      durationMs: Value(durationMs),
      fileSize: Value(fileSize),
      isTranscribed: const Value(false),
      // When it started, like its default title (the row showed the stop time).
      createdAt: Value(_startedAt ?? DateTime.now()),
    ));

    state = const HeadlessRecordingState();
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
    }

    state = const HeadlessRecordingState();
    _widgetService.syncRecordingState(false);
  }

  void updateTitle(String title) {
    if (!state.isActive) return;
    state = state.copyWith(title: title);
  }

  void updateFolder(String folder) {
    if (!state.isActive) return;
    state = state.copyWith(folder: folder);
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
      try {
        final player = AudioPlayer();
        final d = await player.setFilePath(path).timeout(
          const Duration(seconds: 3),
          onTimeout: () => null,
        );
        await player.dispose();
        if (d != null && d.inMilliseconds > 0) {
          return d.inMilliseconds;
        }
      } catch (_) {}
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
    super.dispose();
  }
}

final headlessRecordingProvider =
    StateNotifierProvider<HeadlessRecordingController, HeadlessRecordingState>((ref) {
  final audioService = ref.read(audioRecorderServiceProvider);
  final db = ref.read(databaseProvider);
  final widgetService = ref.read(widgetDataServiceProvider);
  return HeadlessRecordingController(audioService, db, widgetService);
});
