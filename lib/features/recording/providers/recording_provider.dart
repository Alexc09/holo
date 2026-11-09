import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../services/audio_recorder_service.dart';

enum RecordingStatus { idle, recording, paused }

class RecordingState {
  final RecordingStatus status;
  final Duration elapsed;
  final List<double> amplitudes;

  const RecordingState({
    this.status = RecordingStatus.idle,
    this.elapsed = Duration.zero,
    this.amplitudes = const [],
  });

  bool get isRecording => status == RecordingStatus.recording;
  bool get isPaused => status == RecordingStatus.paused;

  RecordingState copyWith({
    RecordingStatus? status,
    Duration? elapsed,
    List<double>? amplitudes,
  }) {
    return RecordingState(
      status: status ?? this.status,
      elapsed: elapsed ?? this.elapsed,
      amplitudes: amplitudes ?? this.amplitudes,
    );
  }
}

class RecordingNotifier extends StateNotifier<RecordingState> {
  final AudioRecorderService _recorderService;
  Timer? _timer;
  StreamSubscription<double>? _amplitudeSubscription;
  final Stopwatch _stopwatch = Stopwatch();

  RecordingNotifier(this._recorderService) : super(const RecordingState());

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (_stopwatch.isRunning) {
        state = state.copyWith(elapsed: _stopwatch.elapsed);
      }
    });
  }

  void listenToAmplitudes() {
    _amplitudeSubscription?.cancel();
    _amplitudeSubscription = _recorderService.amplitudeStream.listen((amp) {
      final updated = List<double>.from(state.amplitudes);
      if (updated.length >= 60) updated.removeAt(0);
      updated.add(amp);
      state = state.copyWith(amplitudes: updated);
    });
  }

  void setRecording() {
    _stopwatch.reset();
    _stopwatch.start();
    state = state.copyWith(status: RecordingStatus.recording, elapsed: Duration.zero);
    _startTimer();
    listenToAmplitudes();
  }

  void setPaused() {
    _stopwatch.stop();
    state = state.copyWith(status: RecordingStatus.paused);
  }

  void setResumed() {
    _stopwatch.start();
    state = state.copyWith(status: RecordingStatus.recording);
  }

  void reset() {
    _timer?.cancel();
    _stopwatch.stop();
    _stopwatch.reset();
    _amplitudeSubscription?.cancel();
    state = const RecordingState();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _stopwatch.stop();
    _amplitudeSubscription?.cancel();
    super.dispose();
  }
}

final audioRecorderServiceProvider = Provider<AudioRecorderService>((ref) {
  final service = AudioRecorderService();
  ref.onDispose(() => service.dispose());
  return service;
});

final recordingProvider =
    StateNotifierProvider<RecordingNotifier, RecordingState>((ref) {
  final service = ref.read(audioRecorderServiceProvider);
  return RecordingNotifier(service);
});
