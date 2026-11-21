// "Any known speakers?" when the transcription runs on this phone (1.1.8,
// V2_PORT_PLAN P2b, HANDOFF §6.15 and §6.16): the cost line says "Matched on
// this phone · free" and OpenAI's limit of 4 people isn't shown, though
// OpenAI is still the speech pick a cloud job would use. Only while the job
// runs on the phone: in the cloud (who_openai_limit_test.dart) and for a
// run on a chosen cloud model it is the cloud's wording and limit (Phone
// and cloud's Re-transcribe in the cloud, a Retry of one). On the phone
// with Detect speakers off, or its models missing, nobody can be named, so
// the question isn't asked at all and the job starts with nobody.
import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart' show BuildContext;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/local_ai/local_ai_settings.dart';
import 'package:holo/core/local_ai/local_model_store.dart';
import 'package:holo/core/local_ai/local_transcription_client.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/transcription/providers/phone_ai_view.dart' show cloudSpeechModelProvider;
import 'package:holo/features/transcription/screens/phone_ai_actions.dart';
import 'package:holo/features/transcription/services/phone_transcription_queue.dart';
import 'package:holo/features/voices/voice_limits.dart' show maxVoicePeopleFor;
import 'package:holo/core/widgets/full_screen_overlay.dart' show HoloPressable;
import 'package:holo/features/local_ai/providers/ai_place.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/voices/services/voice_repository.dart';
import 'package:holo/features/voices/widgets/who_is_in.dart';
import 'package:holo/features/voices/widgets/who_limit_note.dart';

import 'screens/harness.dart';

const _names = ['Sarah', 'Mike', 'Emily', 'David', 'Chris'];
const _phoneLine = 'Matched on this phone · free.';

final _openai = AppConstants.transcriptionModels.firstWhere((m) => m.apiProvider == ApiProvider.openai).id;
const _gemini = AppConstants.transcriptionModelGemini;
const _local = AppConstants.transcriptionModelLocal;

/// Where each job runs with AI on this phone and its models downloaded.
const _onPhone = AiRouting(
  place: AiPlace.phone,
  speech: JobPlace.phone,
  tags: JobPlace.phone,
  summaries: JobPlace.none,
  lock: CloudAiLock.needsKey,
);

/// Phone and cloud with the phone's models downloaded: speech runs on the
/// phone, a re-transcribe in the cloud runs the cloud pick.
const _both = AiRouting(
  place: AiPlace.both,
  speech: JobPlace.phone,
  tags: JobPlace.phone,
  summaries: JobPlace.cloud,
  lock: CloudAiLock.open,
);

void main() {
  group('whoIsInSpeechModel', () {
    const cloudPick = SettingsState(defaultTranscriptionModel: _gemini);
    const phonePick = SettingsState(defaultTranscriptionModel: _local);

    test('speech on the phone: the phone, whatever cloud model was picked', () {
      for (final place in [JobPlace.phone, JobPlace.none]) {
        expect(whoIsInSpeechModel(cloudPick, speechPlace: place), (model: _local, provider: ApiProvider.local));
      }
    });

    test('a run on a chosen cloud model (Re-transcribe in the cloud) is that model, even with AI on the phone', () {
      expect(whoIsInSpeechModel(phonePick, speechPlace: JobPlace.phone, model: _openai),
          (model: _openai, provider: ApiProvider.openai));
    });

    test('in the cloud: the picked model; in Phone and cloud without the phone models, the remembered cloud pick', () {
      expect(whoIsInSpeechModel(cloudPick, speechPlace: JobPlace.cloud), (model: _gemini, provider: ApiProvider.gemini));
      expect(whoIsInSpeechModel(phonePick, speechPlace: JobPlace.cloud, cloudPick: _openai),
          (model: _openai, provider: ApiProvider.openai));
    });

    test('only the phone is free and has no limit on people', () {
      expect(whoIsInCostLine(picked: const [], recordingSec: 600, model: _local, provider: ApiProvider.local),
          _phoneLine);
      expect(maxVoicePeopleFor(ApiProvider.local), isNull);
      expect(maxVoicePeopleFor(ApiProvider.openai), 4);
    });
  });

  late Directory models;
  setUp(() => models = Directory.systemTemp.createTempSync('who_models'));
  tearDown(() => models.deleteSync(recursive: true));

  /// What a phone job runs with: speaker detection [speakersOn], its models
  /// downloaded when [speakerModels].
  Override phoneSetup({bool speakersOn = true, bool speakerModels = true}) {
    final store = LocalModelStore(models);
    if (speakerModels) {
      for (final id in [segmentationPackId, speakerEmbeddingPackId]) {
        File('${store.dirOf(phonePack(id)).path}/.ok').createSync(recursive: true);
      }
    }
    return phoneSpeechSetupProvider.overrideWithValue(() async => PhoneSpeechSetup(
          store: store,
          settings: LocalAiSettings(speakersOn: speakersOn),
          workDir: models,
          threads: 1,
          turnLimits: phoneTurnLimits,
        ));
  }

  /// The app with five saved people, four of them ticked last time, on
  /// OpenAI's speech model (the demo default) as the cloud pick.
  Future<(ScreenHarness, String)> open(WidgetTester tester, List<Override> overrides) async {
    await loadAppFonts();
    late String recId;
    final h = await ScreenHarness.pump(
      tester,
      theme: HoloThemeId.light,
      online: false,
      overrides: overrides,
      seedExtra: (db) async {
        final repo = VoiceProfileRepository(db);
        final ids = [for (final n in _names) (await repo.createPerson(n)).id];
        recId = (await db.getAllRecordings()).first.id;
        await db.setVoicePick(recId, ids.take(4).toList());
      },
    );
    expect(h.container.read(settingsProvider).valueOrNull?.defaultTranscriptionModel, _openai,
        reason: 'OpenAI is the speech pick a cloud job would use');
    return (h, recId);
  }

  BuildContext navContext(ScreenHarness h) => h.router.routerDelegate.navigatorKey.currentContext!;

  /// A WidgetRef in the app (any Consumer element), for the page's actions.
  WidgetRef someRef(WidgetTester tester) =>
      tester.element(find.byElementPredicate((e) => e is WidgetRef).first) as WidgetRef;

  testWidgets('on the phone: “Matched on this phone · free”, no OpenAI limit, a 5th person can be ticked',
      (tester) async {
    try {
      final (h, recId) = await open(tester, [aiRoutingProvider.overrideWithValue(_onPhone), phoneSetup()]);
      unawaited(showWhoWasSpeakingSheet(navContext(h), recordingId: recId));
      await h.settle(900);

      expect(find.text('Any known speakers?'), findsOneWidget);
      expect(find.text(_phoneLine), findsOneWidget);
      expect(find.byType(WhoLimitNote), findsNothing);
      expect(find.textContaining('OpenAI'), findsNothing);

      Finder chip(String name) => find.ancestor(of: find.text(name), matching: find.byType(HoloPressable)).first;
      await h.tap(chip('Chris'), settleMs: 300);
      expect([for (final n in _names) tester.widget<HoloPressable>(chip(n)).selected], everyElement(isTrue));
      expect(find.textContaining('OpenAI'), findsNothing);
    } finally {
      await ScreenHarness.finish(tester);
    }
  });

  testWidgets('Phone and cloud, Re-transcribe in the cloud: the cloud model’s wording and OpenAI’s limit', (tester) async {
    try {
      final (h, recId) = await open(tester, [
        aiRoutingProvider.overrideWithValue(_both),
        cloudSpeechModelProvider.overrideWith((ref) async => _openai),
        phoneSetup(),
      ]);
      await h.container.read(cloudSpeechModelProvider.future);
      await h.container.read(settingsProvider.notifier).saveApiKey(ApiProvider.openai.secureStorageKey, 'sk-who-test');
      final recording = (await h.db.getRecording(recId))!;
      unawaited(PhoneAiActions(navContext(h), someRef(tester), recId).transcribeInCloud(recording));
      await h.settle(600);
      await h.tap(find.text('Re-transcribe'), settleMs: 900);

      expect(find.text('Any known speakers?'), findsOneWidget);
      expect(find.text('That’s 4, the most OpenAI allows.'), findsOneWidget);
      expect(find.text(_phoneLine), findsNothing);
    } finally {
      await ScreenHarness.finish(tester);
    }
  });

  for (final (what, setup) in [
    ('Detect speakers off', () => phoneSetup(speakersOn: false)),
    ('the speaker models missing', () => phoneSetup(speakerModels: false)),
  ]) {
    testWidgets('on the phone with $what: never asks, starts with nobody', (tester) async {
      try {
        final (h, recId) = await open(tester, [aiRoutingProvider.overrideWithValue(_onPhone), setup()]);
        final asked = Completer<List<String>?>();
        unawaited(askWhoIsIn(navContext(h), someRef(tester), recordingId: recId).then(asked.complete));
        await h.settle(600);
        expect(find.text('Any known speakers?'), findsNothing);
        expect(await asked.future, isEmpty);

        // After a stop: no sheet either.
        unawaited(showWhoWasSpeakingSheet(navContext(h), recordingId: recId));
        await h.settle(600);
        expect(find.text('Any known speakers?'), findsNothing);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });
  }

  testWidgets('a cloud re-transcribe still asks with Detect speakers off on the phone', (tester) async {
    try {
      final (h, recId) = await open(tester, [aiRoutingProvider.overrideWithValue(_both), phoneSetup(speakersOn: false)]);
      unawaited(askWhoIsIn(navContext(h), someRef(tester), recordingId: recId, model: _openai));
      await h.settle(900);
      expect(find.text('Any known speakers?'), findsOneWidget);
      expect(find.text('That’s 4, the most OpenAI allows.'), findsOneWidget);
    } finally {
      await ScreenHarness.finish(tester);
    }
  });
}
