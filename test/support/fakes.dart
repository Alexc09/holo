// Test kit: fakes for the app's own seams (recorder, key check, connectivity,
// permissions). Shared by the screen harness and plain widget/unit tests.
import 'dart:async';
import 'dart:math' as math;

import 'package:permission_handler/permission_handler.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/key_verifier.dart';
import 'package:holo/core/services/network_status.dart';
import 'package:holo/features/onboarding/providers/onboarding_provider.dart';
import 'package:holo/features/recording/services/audio_recorder_service.dart';
import 'package:holo/features/recording/services/headless_recording_controller.dart';
import 'package:holo/features/widgets/services/widget_data_service.dart';

/// The recorder's state machine without the microphone, files or the
/// foreground service.
/// No microphone: feeds the ring a steady stream of mid-level samples so the
/// bars look like speech instead of rest dots.
class FakeAudioRecorderService extends AudioRecorderService {
  Timer? _timer;
  int _i = 0;
  late final StreamController<double> _ctl = StreamController<double>.broadcast(
    onListen: () => _timer ??= Timer.periodic(const Duration(milliseconds: 80), (_) {
      _i++;
      // 0.25–0.75, two beating sines: varied but deterministic.
      _ctl.add(0.5 + 0.18 * math.sin(_i * 0.9) + 0.09 * math.sin(_i * 2.3));
    }),
    onCancel: () {
      _timer?.cancel();
      _timer = null;
    },
  );

  @override
  Stream<double> get amplitudeStream => _ctl.stream;
}

class FakeRecorder extends HeadlessRecordingController {
  FakeRecorder(AppDatabase db, FakeAudioRecorderService audio) : super(audio, db, WidgetDataService(db));

  void seed(HeadlessRecordingState s) => state = s;

  @override
  Future<bool> startRecording({String? title, String folder = 'Default'}) async {
    // The real controller awaits the platform first; mutating state inside
    // the screen's initState is a Riverpod error.
    await Future<void>.delayed(Duration.zero);
    state = HeadlessRecordingState(
      status: HeadlessRecordingStatus.recording,
      title: title ?? 'Recording',
      folder: folder,
      elapsed: const Duration(seconds: 2),
    );
    return true;
  }

  @override
  Future<void> togglePause() async {
    state = state.copyWith(status: state.isPaused ? HeadlessRecordingStatus.recording : HeadlessRecordingStatus.paused);
  }

  @override
  Future<String?> stopRecording({bool transcribing = false}) async {
    state = const HeadlessRecordingState();
    return null;
  }

  @override
  Future<void> cancelRecording() async {
    state = const HeadlessRecordingState();
  }
}

/// Answers verifies with a queued result (default: never completes, so the
/// "checking" state holds).
class FakeVerifier extends KeyVerifier {
  KeyCheckResult Function(ApiProvider p)? answer;

  @override
  Future<KeyCheckResult> verify(ApiProvider provider, String key, {String? region}) async {
    final a = answer;
    if (a == null) return Completer<KeyCheckResult>().future;
    await Future<void>.delayed(const Duration(milliseconds: 30));
    return a(provider);
  }
}

/// Replaces connectivity_plus (no plugin in a widget test). Flip [online]
/// to drive the manager's "Waiting for a connection" state.
class FakeConnectivity implements ConnectivitySource {
  FakeConnectivity({bool online = true}) : _online = online; // ignore: prefer_initializing_formals
  bool _online;
  final _changes = StreamController<bool>.broadcast();

  bool get online => _online;
  set online(bool v) {
    if (v == _online) return;
    _online = v;
    _changes.add(v);
  }

  /// Sets the state and always reports it, even when it did not change.
  void set(bool value) {
    _online = value;
    _changes.add(value);
  }

  Future<void> close() => _changes.close();

  @override
  Future<bool> isOnline() async => _online;
  @override
  Stream<bool> get onlineChanges => _changes.stream;
}

class FakePerms implements OnboardingPermissions {
  PermissionStatus mic = PermissionStatus.denied;
  PermissionStatus notif = PermissionStatus.denied;

  @override
  Future<PermissionStatus> status(Permission p) async => p == Permission.microphone ? mic : notif;
  @override
  Future<PermissionStatus> request(Permission p) async => PermissionStatus.granted;
  @override
  Future<bool> openSettings() async => true;
}
