import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode, visibleForTesting;
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/app_tuning.dart';
import '../../../core/config/pref_keys.dart';
import 'recording_pieces.dart';

/// Settings › Storage & backup › "Recording quality", read when a recording
/// starts. Existing files are never re-encoded. [id] is the saved value.
enum RecordingQuality {
  /// Mono, 64 kbps AAC: about 28 MB an hour (the default since E9).
  standard('standard'),

  /// Stereo, 128 kbps AAC: about 56 MB an hour (every recording before E9).
  high('high');

  const RecordingQuality(this.id);

  final String id;

  /// Channels and bitrate: `recording.qualities` in assets/config/app.json
  /// (mono 64 kbps if this quality's entry is missing).
  AudioFormat get _format => appTuning.recordingQualities[id] ?? (channels: 1, bitRate: 64000);
  int get numChannels => _format.channels;
  int get bitRate => _format.bitRate;

  static const fallback = RecordingQuality.standard;

  /// [fallback] for null or an unknown id.
  static RecordingQuality fromId(String? id) =>
      values.firstWhere((q) => q.id == id, orElse: () => fallback);

  /// AAC-LC at the same rate (44.1 kHz) for both: only channels and bitrate differ.
  RecordConfig get config => RecordConfig(
        encoder: AudioEncoder.aacLc,
        sampleRate: appTuning.recordingSampleRateHz,
        numChannels: numChannels,
        bitRate: bitRate,
      );
}

class AudioRecorderService {
  /// [createRecorder] is a test seam; the app uses the plugin's recorder.
  AudioRecorderService({AudioRecorder Function()? createRecorder})
      : _createRecorder = createRecorder ?? AudioRecorder.new {
    _amplitudeController = StreamController<double>.broadcast(
      onListen: _syncAmplitudePolling,
      onCancel: _syncAmplitudePolling,
    );
  }

  final AudioRecorder Function() _createRecorder;
  AudioRecorder? _recorder;
  late final StreamController<double> _amplitudeController;

  /// Asks the recorder for the mic level every 100 ms, only while someone
  /// listens to [amplitudeStream] (the recorder sheet) and a recording is
  /// running and not paused. The plugin's own `onAmplitudeChanged` stream is
  /// single-subscription, so it can't be dropped when the sheet closes and
  /// listened to again when it reopens.
  Timer? _amplitudeTimer;
  bool _recording = false;
  bool _paused = false;
  bool _sampling = false;
  double _smoothed = 0.0;

  static const amplitudeInterval = Duration(milliseconds: 100);

  Stream<double> get amplitudeStream => _amplitudeController.stream;

  /// Where the pieces after the first go (recording_pieces.dart), set before
  /// [start]; null records one file. Every [pieceLength] of recording time
  /// (pauses not counted) the recorder is stopped, which finishes its file,
  /// and a new one starts on the next piece.
  String? piecesDir;

  /// Tests shorten it; null is app.json `recording.pieceMinutes`.
  Duration? pieceLength;

  /// The microphone couldn't start the next piece: the recording has ended
  /// (the pieces so far are kept). The controller stops and saves it.
  void Function()? onPieceFailed;

  RecordConfig? _config;
  String? _firstPiece;
  final List<String> _pieces = [];

  /// The later pieces of the recording the last [stop] ended.
  List<String> _stoppedPieces = const [];

  /// A switch has stopped the first piece's recorder: whatever happens to
  /// the later ones, the recording is the first piece on.
  bool _switched = false;
  Timer? _pieceTimer;
  Duration _pieceRecorded = Duration.zero;
  bool _switching = false;

  /// Start, pause, resume, stop and the switch to a new piece run one at a
  /// time, so a Stop during a switch waits for the new piece to start.
  Future<void> _busy = Future.value();

  Future<T> _oneAtATime<T>(Future<T> Function() work) {
    final run = _busy.then((_) => work());
    _busy = run.then((_) {}, onError: (_) {
      // The caller gets this error from `run`; the queue only has to go on.
    });
    return run;
  }

  /// The pieces after the first of the recording the last [stop] ended, in
  /// order (empty for a one-file recording, and before any stop).
  List<String> get extraPieces => List.unmodifiable(_stoppedPieces);

  /// Whether the mic level is being polled right now (tests).
  bool get isPollingAmplitude => _amplitudeTimer != null;

  Future<bool> hasPermission() async {
    return await (_recorder ??= _createRecorder()).hasPermission();
  }

  /// The saved "Recording quality" ([RecordingQuality.fallback] when unset).
  static Future<RecordingQuality> savedQuality() async {
    final prefs = await SharedPreferences.getInstance();
    return RecordingQuality.fromId(prefs.getString(PrefKeys.recordingQuality));
  }

  Future<void> start(String path) => _oneAtATime(() => _start(path));

  Future<void> _start(String path) async {
    // Reusing an AudioRecorder instance after stop() can leave the native
    // recorder in a state where start() never resolves. Dispose any prior
    // instance and use a fresh one for every recording session.
    await _disposeRecorder();

    _smoothed = 0.0;
    final quality = await savedQuality();
    final recorder = _createRecorder();
    _recorder = recorder;

    await recorder.start(quality.config, path: path);

    _config = quality.config;
    _firstPiece = path;
    _pieces.clear();
    _stoppedPieces = const [];
    _switched = false;
    _pieceRecorded = Duration.zero;
    _recording = true;
    _paused = false;
    _syncAmplitudePolling();
    _pieceTimer?.cancel();
    if (piecesDir != null) _pieceTimer = Timer.periodic(pieceTick, (_) => _countPieceTime());
  }

  /// How often recording time is counted towards [pieceLength] (tests shorten it).
  @visibleForTesting
  Duration pieceTick = const Duration(seconds: 1);

  void _countPieceTime() {
    if (!_recording || _paused || _switching) return;
    _pieceRecorded += pieceTick;
    if (_pieceRecorded < (pieceLength ?? appTuning.recordingPieceLength)) return;
    _switching = true;
    unawaited(_oneAtATime(_nextPiece).whenComplete(() => _switching = false));
  }

  /// Finishes the current piece (the recorder's stop writes its index) and
  /// starts the next one with the same settings. A fresh recorder each time:
  /// one reused after stop() can hang (see [start]).
  Future<void> _nextPiece() async {
    final dir = piecesDir;
    final config = _config;
    if (!_recording || _paused || dir == null || config == null) return;
    _pieceRecorded = Duration.zero;
    final next = piecePath(dir, _pieces.length + 2);
    try {
      await Directory(dir).create(recursive: true);
    } catch (e) {
      // No folder for pieces: this piece just goes on (tried again next time).
      if (kDebugMode) debugPrint('[AudioRecorder] pieces folder not made: $e');
      return;
    }
    final old = _recorder;
    _switched = true;
    try {
      _recorder = null;
      await old?.stop();
    } catch (e) {
      // Kept anyway: the join at Stop leaves out a piece that isn't finished.
      if (kDebugMode) debugPrint('[AudioRecorder] piece not finished: $e');
    }
    // The old recorder is released only once the next one records: the
    // time between the two is audio that is lost.
    Future<void> release() async {
      try {
        await old?.dispose();
      } catch (_) {
        // Already stopped; nothing more to release.
      }
    }

    for (var attempt = 0; attempt < 2; attempt++) {
      final recorder = _createRecorder();
      try {
        await recorder.start(config, path: next);
        _recorder = recorder;
        _pieces.add(next);
        unawaited(release());
        return;
      } catch (e) {
        if (kDebugMode) debugPrint('[AudioRecorder] next piece didn\'t start: $e');
        try {
          await recorder.dispose();
        } catch (_) {
          // Nothing more to release.
        }
      }
    }
    // The microphone is gone: the recording ends with the pieces so far.
    await release();
    _recording = false;
    _syncAmplitudePolling();
    _pieceTimer?.cancel();
    _pieceTimer = null;
    onPieceFailed?.call();
  }

  Future<void> pause() => _oneAtATime(() async {
        _paused = true;
        _syncAmplitudePolling();
        await _recorder?.pause();
      });

  Future<void> resume() => _oneAtATime(() async {
        await _recorder?.resume();
        _paused = false;
        _syncAmplitudePolling();
      });

  /// Stops the recorder. Returns the first piece (the recording's own path),
  /// or null when nothing was recorded. The later pieces are [extraPieces].
  /// Recorded in pieces, the first is returned even when the recorder's
  /// stop (or a switch's) failed: the path a failed stop gives can be the
  /// last piece's. A second stop returns null and no pieces.
  Future<String?> stop() => _oneAtATime(() async {
        _recording = false;
        _pieceTimer?.cancel();
        _pieceTimer = null;
        _syncAmplitudePolling();
        final path = await _recorder?.stop();
        await _disposeRecorder();
        final first = _firstPiece;
        _firstPiece = null;
        final switched = _switched;
        _switched = false;
        _stoppedPieces = List.of(_pieces);
        _pieces.clear();
        return switched ? first : path;
      });

  void _syncAmplitudePolling() {
    final want = _recording && !_paused && _amplitudeController.hasListener;
    if (!want) {
      _amplitudeTimer?.cancel();
      _amplitudeTimer = null;
    } else {
      _amplitudeTimer ??= Timer.periodic(amplitudeInterval, (_) => _sampleAmplitude());
    }
  }

  Future<void> _sampleAmplitude() async {
    final recorder = _recorder;
    // One platform call at a time; a slow answer skips a tick.
    if (recorder == null || _sampling) return;
    _sampling = true;
    try {
      final amp = await recorder.getAmplitude();
      if (_amplitudeTimer == null || !identical(recorder, _recorder)) return;
      final normalized = _normalizeAmplitude(amp.current);
      if (!_amplitudeController.isClosed) {
        _amplitudeController.add(normalized);
      }
    } catch (_) {
      // A level read that fails just skips this sample.
    } finally {
      _sampling = false;
    }
  }

  Future<void> _disposeRecorder() async {
    _recording = false;
    _syncAmplitudePolling();
    await _recorder?.dispose();
    _recorder = null;
  }

  Future<void> dispose() async {
    _pieceTimer?.cancel();
    _pieceTimer = null;
    await _disposeRecorder();
    await _amplitudeController.close();
  }

  double _normalizeAmplitude(double dB) {
    // record package returns dB: -120 (silence) to 0 (max)
    // Map to 0.0–1.0 using a fixed range, then smooth
    final linear = ((dB + 60) / 60).clamp(0.0, 1.0);
    _smoothed = _smoothed * 0.3 + linear * 0.7;
    return _smoothed;
  }
}
