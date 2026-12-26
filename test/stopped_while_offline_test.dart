// A cloud transcription whose last try fails while its recording is deleted
// or data use is withdrawn: it ends as stopped on purpose. It never goes back
// in the line ("Waiting for a connection…") and never shows as failed.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/app_tuning.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/background_work_keeper.dart';
import 'package:holo/core/services/network_status.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';

import 'support/app_harness.dart';
import 'support/audio_tools_fakes.dart';
import 'support/fake_http.dart';
import 'support/fakes.dart';
import 'support/phone_ai_fakes.dart' show FakeServiceBackend;
import 'support/platform_mocks.dart';
import 'support/seed.dart';

/// Runs [duringCheck] while the phone is asked whether it is online.
class _Connectivity extends FakeConnectivity {
  Future<void> Function()? duringCheck;

  @override
  Future<bool> isOnline() async {
    await duringCheck?.call();
    return online;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();
  final appJson = File('assets/config/app.json').readAsStringSync();
  late AppDatabase db;
  late _Connectivity net;
  late Directory tmp;
  late FakeServiceBackend backend;
  late void Function() undoAudio;
  late ProviderContainer c;

  setUp(() async {
    db = memoryDb();
    net = _Connectivity();
    tmp = (await mockAppDirs('stopped_offline_')).$1;
    undoAudio = useAudioTools(FakeAudioTools());
    mockStorage(
      prefs: {
        PrefKeys.dataUseConsent: true,
        PrefKeys.defaultTranscriptionModel: AppConstants.transcriptionModelDeepgram,
        'auto_tag': false,
      },
      keys: {'deepgram_api_key': 'dg-test-key-0123456789'},
    );
    // One try, so a dropped connection ends the job at once.
    final tuning = jsonDecode(appJson) as Map<String, dynamic>;
    (tuning['transcription'] as Map<String, dynamic>)['retryMaxAttempts'] = 1;
    readAppTuning(jsonEncode(tuning));
    await BackgroundWorkKeeper.resetForTest();
    BackgroundWorkKeeper.backend = backend = FakeServiceBackend();
    BackgroundWorkKeeper.stopGrace = Duration.zero;
    final audio = File(p.join(tmp.path, 'a.m4a'))..writeAsBytesSync(List.filled(64, 7));
    await seedRecording(db, 'a', title: 'Standup', audioPath: audio.path, durationMs: 60000, fileSize: 64);
    c = dbContainer(db, [connectivitySourceProvider.overrideWithValue(net)]);
    c.listen(recordingsProvider, (_, _) {});
    c.listen(isOnlineProvider, (_, _) {});
  });

  tearDown(() async {
    undoAudio();
    readAppTuning(appJson);
    await pumpEventQueue();
    c.dispose();
    await net.close();
    await db.close();
    await BackgroundWorkKeeper.resetForTest();
    BackgroundWorkKeeper.backend = const PluginForegroundServiceBackend();
    tmp.deleteSync(recursive: true);
  });

  Future<void> withdraw() async =>
      (await SharedPreferences.getInstance()).setBool(PrefKeys.dataUseConsent, false);

  /// Transcribes "a"; [duringTry] runs while its request is out, which then
  /// fails with [status], or for lack of a network when null.
  Future<void> run({Future<void> Function()? duringTry, int? status}) async {
    http.reset((r) async {
      await duringTry?.call();
      if (status != null) return FakeReply.json(status, {'err_msg': 'Bad Request'});
      net.online = false;
      throw const SocketException('Network is unreachable');
    });
    final m = c.read(backgroundTranscriptionProvider.notifier);
    await m.startTranscription('a');
    await m.getTask('a')?.future.timeout(const Duration(seconds: 5));
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }

  Future<void> expectEnded() async {
    expect(http.requests, hasLength(1));
    expect(c.read(backgroundTranscriptionProvider), isEmpty);
    expect(c.read(transcriptionsWaitingForConnectionProvider), 0);
    expect(BackgroundWorkKeeper.hasActiveJobs, isFalse);
    expect(backend.running, isFalse, reason: 'the notification is gone');
    net.set(true);
    await pumpEventQueue();
    expect(http.requests, hasLength(1), reason: 'nothing is sent once the network is back');
  }

  test('deleted during the last try', () async {
    await run(duringTry: () => db.deleteRecording('a'));
    await expectEnded();
  });

  test('deleted while holo checks the connection', () async {
    await run(duringTry: () async => net.duringCheck = () => db.deleteRecording('a'));
    await expectEnded();
  });

  test('data use withdrawn while holo checks the connection: "Not transcribed" again', () async {
    await run(duringTry: () async => net.duringCheck = withdraw);
    await expectEnded();
    final row = (await db.getRecording('a'))!;
    expect((row.jobStatus, row.jobError), (JobStatus.idle, null));
  });

  test('deleted while the provider refuses the audio: no failure either', () async {
    await run(duringTry: () => db.deleteRecording('a'), status: 400);
    await expectEnded();
  });

  test('neither: it waits for the connection as before', () async {
    http.reset((r) {
      net.online = false;
      throw const SocketException('Network is unreachable');
    });
    final m = c.read(backgroundTranscriptionProvider.notifier);
    await m.startTranscription('a');
    for (var i = 0; i < 200 && !(m.getTask('a')?.isWaitingForNetwork ?? false); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(m.getTask('a')?.isWaitingForNetwork, isTrue);
    await m.cancelQueued('a');
  });
}
