import 'dart:async';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/app_tuning.dart';
import '../../../core/config/pref_keys.dart';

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

  Future<void> start(String path) async {
    // Reusing an AudioRecorder instance after stop() can leave the native
    // recorder in a state where start() never resolves. Dispose any prior
    // instance and use a fresh one for every recording session.
    await _disposeRecorder();

    _smoothed = 0.0;
    final quality = await savedQuality();
    final recorder = _createRecorder();
    _recorder = recorder;

    await recorder.start(quality.config, path: path);

    _recording = true;
    _paused = false;
    _syncAmplitudePolling();
  }

  Future<void> pause() async {
    _paused = true;
    _syncAmplitudePolling();
    await _recorder?.pause();
  }

  Future<void> resume() async {
    await _recorder?.resume();
    _paused = false;
    _syncAmplitudePolling();
  }

  Future<String?> stop() async {
    _recording = false;
    _syncAmplitudePolling();
    final path = await _recorder?.stop();
    await _disposeRecorder();
    return path;
  }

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
