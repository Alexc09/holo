import 'dart:async';
import 'package:record/record.dart';

class AudioRecorderService {
  AudioRecorder? _recorder;
  final StreamController<double> _amplitudeController =
      StreamController<double>.broadcast();
  StreamSubscription? _amplitudeSubscription;
  double _smoothed = 0.0;

  Stream<double> get amplitudeStream => _amplitudeController.stream;

  Future<bool> hasPermission() async {
    return await (_recorder ??= AudioRecorder()).hasPermission();
  }

  Future<void> start(String path) async {
    // Reusing an AudioRecorder instance after stop() can leave the native
    // recorder in a state where start() never resolves. Dispose any prior
    // instance and use a fresh one for every recording session.
    await _disposeRecorder();

    _smoothed = 0.0;
    final recorder = AudioRecorder();
    _recorder = recorder;

    await recorder.start(
      const RecordConfig(
        encoder: AudioEncoder.aacLc,
        sampleRate: 44100,
        bitRate: 128000,
      ),
      path: path,
    );

    _amplitudeSubscription = recorder
        .onAmplitudeChanged(const Duration(milliseconds: 100))
        .listen((amp) {
      final normalized = _normalizeAmplitude(amp.current);
      if (!_amplitudeController.isClosed) {
        _amplitudeController.add(normalized);
      }
    });
  }

  Future<void> pause() async {
    await _recorder?.pause();
  }

  Future<void> resume() async {
    await _recorder?.resume();
  }

  Future<String?> stop() async {
    await _amplitudeSubscription?.cancel();
    _amplitudeSubscription = null;
    final path = await _recorder?.stop();
    await _disposeRecorder();
    return path;
  }

  Future<void> _disposeRecorder() async {
    await _amplitudeSubscription?.cancel();
    _amplitudeSubscription = null;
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
