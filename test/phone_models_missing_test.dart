// Both with the phone speech pick but its speaker models not on the phone
// (LESSONS › Surprising behaviour rules 3 and 6): a transcription never runs
// on the remembered cloud model instead, sending the audio to the cloud.
// A first Transcribe says why with Download, exactly as Transcribe again
// does; an automatic one (after recording, an import) doesn't start, and
// the recording waits for the models (JobPlace.none: "Download" on its
// Transcript tab and Home row). Fake network and phone.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:holo/core/config/app_text.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/local_ai/local_model_store.dart';
import 'package:holo/core/services/network_status.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/core/widgets/toast_host.dart' show ToastHost;
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/local_ai/providers/ai_place.dart';
import 'package:holo/features/local_ai/providers/local_models_provider.dart';
import 'package:holo/features/settings/providers/ai_place_settings.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/transcription/screens/phone_ai_actions.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';

import 'support/app_harness.dart';
import 'support/fake_http.dart';
import 'support/fakes.dart';
import 'support/phone_ai_fakes.dart';
import 'support/platform_mocks.dart';
import 'support/seed.dart';

class _Wifi implements WifiSource {
  @override
  Future<bool> onWifi() async => true;

  @override
  Stream<bool> get changes => const Stream.empty();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();
  final ai = PhoneAi.use();

  late AppDatabase db;
  late Directory tmp;

  setUp(() {
    http.reset();
    // X-ASR and voice detection, but neither speaker pack.
    ai.ready([vadPackId, 'xasr']);
    mockStorage(prefs: {
      PrefKeys.dataUseConsent: true,
      PrefKeys.aiPlace: 'both',
      PrefKeys.defaultTranscriptionModel: AppConstants.transcriptionModelLocal,
      PrefKeys.cloudTranscriptionModel: AppConstants.transcriptionModelGemini,
      'auto_tag': false,
    }, keys: {'gemini_api_key': 'AIza-test-key-0123456789012345678901'});
    db = memoryDb();
    tmp = Directory.systemTemp.createTempSync('phone_missing');
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  Future<void> seedPlain() async {
    final audio = File(p.join(tmp.path, 'a.m4a'))..writeAsBytesSync(List.filled(2048, 7));
    await seedRecording(db, 'a', title: 'Call with Megan', audioPath: audio.path, durationMs: 3000, fileSize: 2048);
  }

  test('an automatic transcription (after recording, an import) doesn’t start: nothing sent, no failure row', () async {
    final net = FakeConnectivity();
    final c = dbContainer(db, [connectivitySourceProvider.overrideWithValue(net), ...ai.overrides]);
    addTearDown(() async {
      c.dispose();
      await net.close();
      await db.close();
    });
    await seedPlain();
    final m = c.read(backgroundTranscriptionProvider.notifier);

    await m.startTranscription('a');
    await pumpEventQueue();

    expect(m.getTask('a'), isNull);
    expect(http.requests, isEmpty, reason: 'it used to send the audio to Gemini');
    expect(ai.engine.runs, 0);
    final r = (await db.getRecording('a'))!;
    expect((r.isTranscribed, r.jobStatus, r.jobError), (false, JobStatus.idle, null));
  });

  testWidgets('a first Transcribe says what is missing with Download, as Transcribe again does; nothing is sent',
      (tester) async {
    final toasts = GlassToasts();
    final c = ProviderContainer(overrides: [
      primedAiPlaceProvider.overrideWithValue(AiPlace.both),
      databaseProvider.overrideWithValue(db),
      localModelsProvider.overrideWith((ref) => LocalModelsNotifier(store: () async => ai.store, wifi: _Wifi())),
      ...aiPlaceSettingsOverrides,
    ]);
    await tester.runAsync(() => c.read(settingsProvider.future));
    late BuildContext context;
    late WidgetRef ref;
    await tester.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        builder: (context, child) => ToastHost(controller: toasts, child: child!),
        home: Scaffold(body: Consumer(builder: (ctx, r, _) {
          context = ctx;
          ref = r;
          return const SizedBox();
        })),
      ),
    ));
    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    for (var i = 0; i < 20 && !c.read(localModelsProvider).loaded; i++) {
      await settle();
    }
    expect(c.read(aiRoutingProvider).speech, JobPlace.none, reason: 'the recording waits for the phone models');

    ({bool onPhone})? gate = (onPhone: true);
    unawaited(PhoneAiActions(context, ref, 'a').speechGate().then((g) => gate = g));
    await settle();
    expect(gate, isNull, reason: 'nothing starts (it used to go to the cloud model)');
    final first = [...toasts.toasts, ...toasts.queued].single;
    expect((first.message, first.sub, first.action?.label),
        (phoneSpeechMissingToast, 'X-ASR · ${AppText.phoneSpeakersFirst}', 'Download'));

    // Transcribe again's check says the same.
    toasts.toasts.toList().forEach((t) => toasts.dismiss(t.id));
    await settle();
    expect(PhoneAiActions(context, ref, 'a').phoneSpeechReady(), isFalse);
    await settle();
    final again = [...toasts.toasts, ...toasts.queued].last;
    expect((again.message, again.sub, again.action?.label), (first.message, first.sub, first.action?.label));
    expect(http.requests, isEmpty);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
    await tester.runAsync(db.close);
    c.dispose();
  });
}
