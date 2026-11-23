// Regression QA 1.1.2: Stop in the notification never auto-transcribed (the
// in-app Stop and the home-screen widget did). Every stop now goes through
// stopRecordingAndTranscribe, which queues the job through the transcription
// manager (consent and key checks stay there).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/local_ai/local_model_store.dart' show vadPackId;
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/recording/services/audio_recorder_service.dart';
import 'package:holo/features/recording/services/headless_recording_controller.dart';
import 'package:holo/features/recording/services/stop_recording.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';
import 'package:holo/features/widgets/services/widget_data_service.dart';
import 'support/phone_ai_fakes.dart';
import 'support/platform_mocks.dart';
import 'support/app_harness.dart';
import 'support/seed.dart';

/// The real controller's stop without the microphone or the foreground
/// service: saves a row and leaves the same outcome.
class _SavingRecorder extends HeadlessRecordingController {
  _SavingRecorder(this.db) : super(AudioRecorderService(), db, WidgetDataService(db));
  final AppDatabase db;

  void seed(HeadlessRecordingState s) => state = s;

  @override
  Future<String?> stopRecording({bool transcribing = false}) async {
    if (!state.isActive) return null;
    await seedRecording(db, 'rec-1',
        title: state.title, audioPath: '/missing/rec-1.m4a', durationMs: 55000,
        createdAt: DateTime.now().subtract(const Duration(seconds: 55)));
    state = HeadlessRecordingState(
      lastEnd: RecordingEnd(RecordingEndKind.saved, id: 'rec-1', folder: state.folder, transcribing: transcribing),
    );
    return 'rec-1';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late ProviderContainer container;
  late _SavingRecorder recorder;

  Future<void> setUpWith({required bool auto, bool consent = true, String? aiPlace, List<Override> extra = const []}) async {
    mockStorage(prefs: {
      PrefKeys.dataUseConsent: consent,
      PrefKeys.autoTranscribe: auto,
      'auto_tag': false,
      PrefKeys.aiPlace: ?aiPlace,
    }); // no keys: a queued job can't send anything
    db = memoryDb();
    recorder = _SavingRecorder(db)
      ..seed(const HeadlessRecordingState(
        status: HeadlessRecordingStatus.recording,
        elapsed: Duration(seconds: 55),
        title: 'Recording Nov 13, 12:39 AM',
        folder: 'Work',
      ));
    container = dbContainer(db, [
      // As headlessRecordingProvider wires it in the app.
      headlessRecordingProvider.overrideWith(
        (ref) => recorder..onStopRequested = () async => stopRecordingAndTranscribe(ref.read),
      ),
      ...extra,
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

  group('On this phone only (1.1.8)', () {
    final ai = PhoneAi.use();
    test('notification Stop without data-use consent still transcribes: the phone sends nothing', () async {
      ai.ready(speechPackIds);
      await setUpWith(auto: true, consent: false, aiPlace: 'phone', extra: ai.overrides);
      await notificationStop();
      expect(queued(), isTrue);
      expect(recorder.state.lastEnd?.transcribing, isTrue);
    });
  });

  group('Both with the phone speech pick (1.1.8)', () {
    final ai = PhoneAi.use();
    test('without the speaker models: saved, nothing queued or sent; the row waits for them', () async {
      ai.ready([vadPackId, 'xasr']);
      await setUpWith(auto: true, aiPlace: 'both', extra: ai.overrides);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(PrefKeys.defaultTranscriptionModel, AppConstants.transcriptionModelLocal);
      await prefs.setString(PrefKeys.cloudTranscriptionModel, AppConstants.transcriptionModelGemini);
      await notificationStop();
      expect(await db.getRecording('rec-1'), isNotNull);
      expect(queued(), isFalse, reason: 'it used to run on the cloud model quietly');
      expect(recorder.state.lastEnd?.transcribing, isFalse);
    });
  });

  group('wiring', () {
    test('the app\'s controller sends the notification Stop through the shared stop', () async {
      SharedPreferences.setMockInitialValues({});
      db = memoryDb();
      container = dbContainer(db);
      expect(container.read(headlessRecordingProvider.notifier).onStopRequested, isNotNull);
    });
  });
}
