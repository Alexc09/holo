import 'dart:async';
import 'dart:io';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode, visibleForTesting;
import 'package:flutter/widgets.dart' show AppLifecycleListener, AppLifecycleState, WidgetsBinding;
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../../core/audio/audio_tools.dart';
import '../../../core/config/app_text.dart';
import '../../../core/database/app_database.dart';
import '../../../core/services/folder_moves.dart';
import '../../../core/widgets/glass_toasts.dart';
import '../../home/providers/recordings_provider.dart';
import '../../home/services/recording_rename.dart';
import '../../widgets/services/widget_data_service.dart';
import '../providers/recorder_sheet_provider.dart';
import '../providers/recording_provider.dart';
import '../widgets/recorder_format.dart';
import 'audio_recorder_service.dart';
import 'ios_recording_activity.dart';
import 'recording_host.dart';
import 'recording_journal.dart';
import 'recording_notification.dart';
import 'recording_pieces.dart';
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
  const RecordingEnd(this.kind,
      {this.id,
      this.folder = 'Default',
      this.transcribing = false,
      this.piecesKept = false,
      this.freeUpBytes,
      this.nothingRecorded = false});
  final RecordingEndKind kind;

  /// [RecordingEndKind.failed] only: the audio was recorded, but its pieces
  /// couldn't be joined; they are kept and joined at the next start.
  final bool piecesKept;

  /// With [piecesKept]: the phone lacked this much space for the join.
  final int? freeUpBytes;

  /// [RecordingEndKind.failed] only: the microphone left no audio at all.
  final bool nothingRecorded;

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

  /// Paused because the phone gives the recording no sound (a call); it goes
  /// on by itself.
  final bool isWaitingForSound;

  /// How the last recording ended; set only on the idle state a stop or a
  /// discard leaves (null before any recording, and while one runs).
  final RecordingEnd? lastEnd;

  const HeadlessRecordingState({
    this.status = HeadlessRecordingStatus.idle,
    this.elapsed = Duration.zero,
    this.recordingPath,
    this.title = '',
    this.folder = 'Default',
    this.isWaitingForSound = false,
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
    bool? isWaitingForSound,
  }) {
    return HeadlessRecordingState(
      status: status ?? this.status,
      elapsed: elapsed ?? this.elapsed,
      recordingPath: recordingPath ?? this.recordingPath,
      title: title ?? this.title,
      folder: folder ?? this.folder,
      isWaitingForSound: isWaitingForSound ?? this.isWaitingForSound,
    );
  }
}

/// A recording whose pieces couldn't be joined at Stop; [message] (shown as
/// is) says they are kept for the next start.
class RecordingPiecesKeptException implements Exception {
  const RecordingPiecesKeptException(this.message);
  final String message;

  @override
  String toString() => message;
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

  /// This recording's later pieces (recording_pieces.dart); null: one file.
  String? _piecesDir;

  /// The Stop running now: a second Stop (notification, widget, the
  /// recorder, a failed piece) during a long join gets its result instead
  /// of joining the same pieces again.
  Future<String?>? _stopping;

  /// The start running now, until the microphone records (or refused): a
  /// second start gets its result. Never the wait for the microphone
  /// permission: Android may drop that dialog without an answer.
  Future<bool>? _starting;

  /// Starts so far, so a permission answered late doesn't start one more.
  int _startCount = 0;

  /// The folder the next start ([_starting], or one waiting for the
  /// microphone permission) will record into.
  String _startingFolder = 'Default';

  /// The notification is up before the microphone records. A Stop or Discard
  /// tapped on it in between (the first one counts) runs once it does.
  Future<void> Function()? _endOnceStarted;

  /// The pause is holo's own, because the phone gave the recording no sound:
  /// it ends when the sound is back. A pause the user made never does.
  bool _isPausedForSound = false;

  /// A Stop or Discard has begun: nothing pauses or resumes any more.
  bool _isEnding = false;

  /// Pauses and resumes, from the user and from interruptions, one at a time.
  Future<void> _pauseWork = Future.value();

  /// The waits before a refused resume is tried again: iOS can refuse one
  /// while holo is off screen. After the last one, coming back to holo tries
  /// again ([_front]). Tests shorten them.
  @visibleForTesting
  List<Duration> resumeRetries = const [Duration(seconds: 1), Duration(seconds: 3), Duration(seconds: 8)];
  int _resumeTries = 0;
  Timer? _resumeRetry;
  late final AppLifecycleListener _front;

  HeadlessRecordingController(this._audioService, this._db, this._widgetService)
      : super(const HeadlessRecordingState()) {
    // The microphone wouldn't start the next piece: save what was recorded.
    _audioService.onPieceFailed = () => unawaited(handleStopAction());
    _audioService.onSoundLost = _onSoundLost;
    _front = AppLifecycleListener(onResume: () {
      if (!_isPausedForSound) return;
      _resumeTries = 0;
      _resumeForSound();
    });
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

  /// A start is on its way: the notification may be up, the microphone
  /// doesn't record yet.
  bool get isStarting => _starting != null;

  /// Runs [end] as soon as the running start is through, unless another tap
  /// asked for an end before. Completes after it; a start that fails has
  /// nothing to end, and tells its own caller.
  Future<void> _endAfterStart(Future<void> Function() end) async {
    _endOnceStarted ??= end;
    try {
      await _starting;
    } catch (_) {
      // The caller of startRecording gets this error.
    }
  }

  /// Completes once the microphone records, and after a Stop or Discard
  /// tapped meanwhile was carried out (then nothing is recording any more).
  Future<bool> startRecording({String? title, String folder = 'Default'}) async {
    if (_starting == null && !state.isActive) {
      _startingFolder = folder;
      final startsBefore = _startCount;
      if (!await _audioService.hasPermission()) return false;
      // Another tap started one meanwhile: this tap is that recording's.
      if (_startCount != startsBefore) return await (_starting ?? Future.value(true));
    }
    final running = _starting;
    if (running != null) return running;
    if (state.isActive) return false;
    _startCount++;
    return _starting = _startRecording(title: title);
  }

  Future<bool> _startRecording({String? title}) async {
    final bool started;
    final Future<void> Function()? end;
    try {
      started = await _startMicrophone(title: title);
    } finally {
      _starting = null;
      end = _endOnceStarted;
      _endOnceStarted = null;
    }
    if (started && end != null) {
      try {
        await end();
      } catch (e) {
        // The start itself worked. How it ended is in [RecordingEnd], and
        // audio that couldn't be saved keeps its note for the next start.
        if (kDebugMode) debugPrint('[Recording] ended right after its start: $e');
      }
    }
    return started;
  }

  Future<bool> _startMicrophone({String? title}) async {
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
      _piecesDir = recordsInPieces() ? await newPiecesDir(startedAt) : null;
      _audioService.piecesDir = _piecesDir;
      _isPausedForSound = false;
      _isEnding = false;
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
      folder: _startingFolder,
    );

    _startedAt = startedAt;
    _stopwatch.reset();
    _stopwatch.start();
    _lastNotifiedSecond = -1;
    _startElapsedTimer();

    // The safety net: noted until the row is saved, so a process that dies
    // mid-recording leaves audio the next start adds to the library.
    await _note();

    _widgetService.syncRecordingState(true);
    // Started during a call: told before there was a recording to pause.
    if (_audioService.isSoundLost) _onSoundLost(true);
    return true;
  }

  /// The user's Pause or Resume: what the button said when it was tapped.
  Future<void> togglePause() => _queuePause(!state.isPaused, byUser: true);

  void _onSoundLost(bool lost) {
    _resumeRetry?.cancel();
    _resumeTries = 0;
    unawaited(_queuePause(lost, byUser: false).catchError((Object e) {
      if (kDebugMode) debugPrint('[Recording] interruption: $e');
    }));
  }

  void _resumeForSound() {
    _resumeRetry?.cancel();
    unawaited(_queuePause(false, byUser: false).catchError((Object e) {
      if (kDebugMode) debugPrint('[Recording] resume: $e');
    }));
  }

  /// A resume was refused: holo goes on trying, unless the sound is still
  /// gone (its return tries again) or every try failed with holo in front.
  /// Then only the user's Resume is left, and the screen says so.
  void _onResumeRefused() {
    _isPausedForSound = true;
    if (!_audioService.isSoundLost) {
      if (_resumeTries < resumeRetries.length) {
        _resumeRetry?.cancel();
        _resumeRetry = Timer(resumeRetries[_resumeTries++], _resumeForSound);
      } else {
        final app = WidgetsBinding.instance.lifecycleState;
        _isPausedForSound = app != null && app != AppLifecycleState.resumed;
      }
    }
    state = state.copyWith(isWaitingForSound: _isPausedForSound);
  }

  Future<void> _queuePause(bool pause, {required bool byUser}) {
    final work = _pauseWork.then((_) => _setPaused(pause, byUser: byUser));
    _pauseWork = work.then((_) {}, onError: (_) {
      // The caller gets this error from `work`; the next ones only have to run.
    });
    return work;
  }

  Future<void> _setPaused(bool pause, {required bool byUser}) async {
    if (!state.isActive || _isEnding) return;
    if (!byUser && !pause && !_isPausedForSound) return;
    if (byUser) {
      _isPausedForSound = false;
      _resumeRetry?.cancel();
      _resumeTries = 0;
    }
    if (state.isPaused == pause) {
      if (byUser) state = state.copyWith(isWaitingForSound: false);
      return;
    }
    try {
      await (pause ? _audioService.pause() : _audioService.resume());
    } catch (e) {
      // Shown as it is: still paused (or still recording).
      if (!pause && state.isActive && !_isEnding) _onResumeRefused();
      if (kDebugMode) debugPrint('[Recording] ${pause ? 'pause' : 'resume'} failed: $e');
      return;
    }
    if (!state.isActive || _isEnding) return;
    if (pause) {
      _stopwatch.stop();
      if (!byUser) _isPausedForSound = true;
    } else {
      _stopwatch.start();
      _isPausedForSound = false;
    }
    state = state.copyWith(
      status: pause ? HeadlessRecordingStatus.paused : HeadlessRecordingStatus.recording,
      isWaitingForSound: _isPausedForSound,
    );
    await updateRecordingNotification(
      elapsed: state.elapsed,
      paused: state.isPaused,
    );
  }

  /// The notification's Stop button.
  Future<void> handleStopAction() async {
    if (isStarting) return _endAfterStart(handleStopAction);
    final stop = onStopRequested;
    if (stop != null) {
      await stop();
    } else {
      await stopRecording();
    }
  }

  /// Stops and saves. [transcribing] only goes into the outcome
  /// ([RecordingEnd.transcribing]) for the open recorder's toast; callers
  /// queue the job ([stopRecordingAndTranscribe]). One Stop at a time: a
  /// Stop while one runs returns that one's result.
  Future<String?> stopRecording({bool transcribing = false}) {
    final running = _stopping;
    if (running != null) return running;
    if (!state.isActive) return Future.value(null);
    _isEnding = true;
    final stop = _stopRecording(transcribing: transcribing);
    _stopping = stop;
    stop.whenComplete(() => _stopping = null).ignore();
    return stop;
  }

  Future<String?> _stopRecording({required bool transcribing}) async {

    await stopRecordingNotification();
    _stopElapsedTimer();
    final elapsed = _stopwatch.elapsed;
    _stopwatch.stop();

    final first = await _audioService.stop();
    if (first == null) {
      final noted = state.recordingPath;
      if (noted == null || await _audioBytes(noted) == 0) return _endWithNothing(noted);
      // There is audio all the same: the note stays, the next start adds it.
      state = const HeadlessRecordingState(lastEnd: RecordingEnd(RecordingEndKind.failed));
      _widgetService.syncRecordingState(false);
      return null;
    }

    // Recorded in pieces: the finished ones (a piece whose stop failed has
    // no index and can't be joined) are joined into one file (no
    // re-encoding) that takes the recording's name, next to the first
    // piece, never in the pieces folder (deleted after the join). Not
    // joined: every piece and the note stay, and the next start tries again
    // (RecordingJournal).
    var path = first;
    final pieces = _audioService.extraPieces;
    final all = [first, ...pieces];
    final parts = pieces.isEmpty ? all : all.where(pieceIsComplete).toList();
    final joinedPieces = parts.length > 1 ? parts.length : 0;
    final piecesDir = _piecesDir ?? (pieces.isEmpty ? null : p.dirname(pieces.first));
    if (parts.isNotEmpty && !(parts.length == 1 && parts.single == first)) {
      final joined = await joinRecordingPieces(
        pieces: parts,
        piecesDir: piecesDir!,
        outputDir: p.dirname(state.recordingPath ?? first),
        title: state.title,
        beforeJoin: (out) => _note(joining: out),
        afterJoin: (out) async {
          await RecordingJournal.add(
            InProgressRecording(path: out, title: state.title, folder: state.folder, startedAt: _startedAt ?? DateTime.now()),
          );
          await RecordingJournal.remove(first);
        },
      );
      final joinedPath = joined.path;
      if (joinedPath == null) {
        state = HeadlessRecordingState(
            lastEnd: RecordingEnd(RecordingEndKind.failed, piecesKept: true, freeUpBytes: joined.freeUpBytes));
        _widgetService.syncRecordingState(false);
        throw RecordingPiecesKeptException(piecesKeptLine(joined.freeUpBytes));
      }
      path = joinedPath;
    }
    if (pieces.isNotEmpty) {
      // What's left: a piece that wasn't finished (it can't be played).
      for (final f in all) {
        if (f != path && await File(f).exists()) await File(f).delete();
      }
      await deletePiecesDir(piecesDir);
    }

    final fileSize = await _audioBytes(path);
    if (fileSize == 0) return _endWithNothing(path);

    var durationMs = elapsed.inMilliseconds;
    // Probe actual file duration (more accurate than stopwatch for display)
    final fileDuration = await _probeFileDuration(path);
    if (kDebugMode && joinedPieces > 0) {
      debugPrint('[Recording] $joinedPieces pieces joined: audio ${fileDuration}ms, '
          'stopwatch ${elapsed.inMilliseconds}ms, missing ${elapsed.inMilliseconds - fileDuration}ms');
    }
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
        fileSize: Value(fileSize ?? 0),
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

  /// The size of the audio at [path]: 0 when the file is surely missing or
  /// still empty after the encoder had time to write it, null when that
  /// couldn't be checked (then it counts as audio, never as nothing).
  Future<int?> _audioBytes(String path) async {
    final file = File(path);
    Future<int> size() async => await file.exists() ? await file.length() : 0;
    try {
      final bytes = await size();
      if (bytes > 0) return bytes;
      await Future<void>.delayed(_encoderFlush);
      return await size();
    } on FileSystemException catch (e) {
      if (kDebugMode) debugPrint('[Recording] size not read: ${e.osError?.message ?? e.message}');
      return null;
    }
  }

  /// A Stop with no audio (tapped before the microphone gave any): no row,
  /// no note, and no empty file at [path] left behind.
  Future<String?> _endWithNothing(String? path) async {
    if (path != null) {
      try {
        final file = File(path);
        if (await file.exists() && await file.length() == 0) await file.delete();
      } on FileSystemException catch (e) {
        // Only an empty file stays behind.
        if (kDebugMode) debugPrint('[Recording] empty file not deleted: ${e.osError?.message ?? e.message}');
      }
    }
    for (final noted in {?path, ?state.recordingPath}) {
      await RecordingJournal.remove(noted);
    }
    // Not const: each end is its own object, so a caller can tell it from
    // the one before.
    state = HeadlessRecordingState(lastEnd: RecordingEnd(RecordingEndKind.failed, nothingRecorded: true));
    _widgetService.syncRecordingState(false);
    return null;
  }

  Future<void> cancelRecording() async {
    if (isStarting) return _endAfterStart(cancelRecording);
    // Never while a Stop is saving it.
    if (!state.isActive || _stopping != null) return;
    _isEnding = true;

    await stopRecordingNotification();
    _stopElapsedTimer();
    _stopwatch.stop();

    await _audioService.stop();

    final path = state.recordingPath;
    if (path != null) {
      final file = File(path);
      if (await file.exists()) await file.delete();
      await deletePiecesDir(_piecesDir);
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

  /// The folder [from] was renamed to [to], or deleted ([to] is Default):
  /// the recording that goes into it follows, and so do the notes.
  void folderMoved(String from, String to) {
    if (_startingFolder == from) _startingFolder = to;
    if (state.isActive && state.folder == from) state = state.copyWith(folder: to);
    unawaited(RecordingJournal.moveFolder(from, to));
  }

  /// Notes (or re-notes) the running recording with its current title and
  /// folder, so one recovered after the process died keeps what the user
  /// typed or picked, not what it started with.
  /// [joining]: the file the pieces are being joined into at Stop.
  Future<void> _note({String? joining}) async {
    final path = state.recordingPath;
    if (path == null) return;
    await RecordingJournal.add(InProgressRecording(
      path: path,
      title: state.title,
      folder: state.folder,
      startedAt: _startedAt ?? DateTime.now(),
      piecesDir: _piecesDir,
      joining: joining,
    ));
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

  /// How long after its stop the native encoder may still write the file.
  static const _encoderFlush = Duration(milliseconds: 300);

  Future<int> _probeFileDuration(String path) async {
    // Small delay to ensure native encoder flushes the file
    await Future.delayed(_encoderFlush);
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
    _front.dispose();
    _resumeRetry?.cancel();
    _stopElapsedTimer();
    _stopwatch.stop();
    _audioService.onSoundLost = null;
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
  ref.listen(folderMoveProvider, (_, move) {
    if (move != null) controller.folderMoved(move.from, move.to);
  });
  // MainActivity keeps the recording alive through Back, finish() and a
  // swipe from Recents only while it knows one is running ([RecordingHost]).
  // Idle comes after the row is saved, so a stop is never cut short either.
  var active = false;
  controller.addListener((s) {
    if (s.isActive == active) return;
    active = s.isActive;
    RecordingHost.setActive(active);
    // The recorder says how its recording ended. Ended with no recorder on
    // screen (the notification, the widget, a Stop during the start), an
    // empty one would just be gone.
    final isSaidByRecorder = ref.read(recorderSheetOpenProvider) || ref.read(recorderFinishingProvider);
    if ((s.lastEnd?.nothingRecorded ?? false) && !isSaidByRecorder) {
      ref.read(glassToastsProvider).show(AppText.recordingNotSaved, kind: ToastKind.error, sub: AppText.nothingRecorded);
    }
  }, fireImmediately: false);
  return controller;
});
