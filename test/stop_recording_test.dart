// Regression QA 1.1.2: Stop in the notification never auto-transcribed (the
// in-app Stop and the home-screen widget did). Every stop now goes through
// stopRecordingAndTranscribe, which queues the job through the transcription
// manager (consent and key checks stay there).
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/recording/services/audio_recorder_service.dart';
import 'package:holo/features/recording/services/headless_recording_controller.dart';
import 'package:holo/features/recording/services/stop_recording.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';
import 'package:holo/features/widgets/services/widget_data_service.dart';

/// The real controller's stop without the microphone or the foreground
/// service: saves a row and leaves the same outcome.
class _SavingRecorder extends HeadlessRecordingController {
  _SavingRecorder(this.db) : super(AudioRecorderService(), db, WidgetDataService(db));
  final AppDatabase db;

  void seed(HeadlessRecordingState s) => state = s;

  @override
  Future<String?> stopRecording({bool transcribing = false}) async {
    if (!state.isActive) return null;
    await db.insertRecording(RecordingsCompanion.insert(
      id: 'rec-1',
      title: state.title,
      audioFilePath: '/missing/rec-1.m4a',
      durationMs: const Value(55000),
      createdAt: Value(DateTime.now().subtract(const Duration(seconds: 55))),
    ));
    state = HeadlessRecordingState(
      lastEnd: RecordingEnd(RecordingEndKind.saved, id: 'rec-1', folder: state.folder, transcribing: transcribing),
    );
    return 'rec-1';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late AppDatabase db;
  late ProviderContainer container;
  late _SavingRecorder recorder;

  Future<void> setUpWith({required bool auto, bool consent = true}) async {
    SharedPreferences.setMockInitialValues({
      PrefKeys.dataUseConsent: consent,
      PrefKeys.autoTranscribe: auto,
      'auto_tag': false,
    });
    FlutterSecureStorage.setMockInitialValues({}); // no keys: a queued job can't send anything
    KeyHealth.resetForTest();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    recorder = _SavingRecorder(db)
      ..seed(const HeadlessRecordingState(
        status: HeadlessRecordingStatus.recording,
        elapsed: Duration(seconds: 55),
        title: 'Recording Nov 13, 12:39 AM',
        folder: 'Work',
      ));
    container = ProviderContainer(overrides: [
      databaseProvider.overrideWithValue(db),
      // As headlessRecordingProvider wires it in the app.
      headlessRecordingProvider.overrideWith(
        (ref) => recorder..onStopRequested = () async => stopRecordingAndTranscribe(ref.read),
      ),
    ]);
  }

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  /// The notification's Stop button.
  Future<void> notificationStop() => container.read(headlessRecordingProvider.notifier).handleStopAction();
  bool queued() => container.read(backgroundTranscriptionProvider).containsKey('rec-1');

  test('notification Stop with "Transcribe automatically" on queues the transcription', () async {
    await setUpWith(auto: true);
    await notificationStop();
    expect(await db.getRecording('rec-1'), isNotNull);
    expect(queued(), isTrue);
    expect(recorder.state.lastEnd?.transcribing, isTrue, reason: 'the open recorder says "· transcribing"');
  });

  test('notification Stop with it off: saved, no transcription', () async {
    await setUpWith(auto: false);
    await notificationStop();
    expect(await db.getRecording('rec-1'), isNotNull);
    expect(queued(), isFalse);
    expect(recorder.state.lastEnd?.transcribing, isFalse);
  });

  test('notification Stop with data use withdrawn: saved, nothing queued or sent', () async {
    await setUpWith(auto: true, consent: false);
    await notificationStop();
    expect(await db.getRecording('rec-1'), isNotNull);
    expect(queued(), isFalse);
    expect(recorder.state.lastEnd?.transcribing, isFalse);
  });

  test('the shared stop reports the id and whether it is transcribing (in-app Stop and widget use it too)', () async {
    await setUpWith(auto: true);
    final r = await stopRecordingAndTranscribe(container.read);
    expect(r.id, 'rec-1');
    expect(r.transcribing, isTrue);
    expect(queued(), isTrue);
  });

  group('wiring', () {
    test('the app\'s controller sends the notification Stop through the shared stop', () async {
      SharedPreferences.setMockInitialValues({});
      db = AppDatabase.forTesting(NativeDatabase.memory());
      container = ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);
      expect(container.read(headlessRecordingProvider.notifier).onStopRequested, isNotNull);
    });
  });
}
