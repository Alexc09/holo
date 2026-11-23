// Where AI runs with free per-job picks (1.1.8 phone test, user decisions
// 2026-11-22): every pick goes through pickJobModel. In Both a cloud tags
// pick keeps the phone speech pick (it used to flip speech back to the
// cloud); a pick the mode doesn't allow first asks "Switch to Both?" (only
// Switch to Both widens the mode and saves the pick, Cancel changes
// nothing; it was a toast with Undo); and on this phone only with a key saved, the chat / Ask / Summary lock says where AI
// runs (it said "needs a cloud key") and Switch to Both opens them.
import 'dart:async';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/app_text.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/local_ai/local_ai_settings.dart';
import 'package:holo/core/local_ai/local_model_store.dart';
import 'package:holo/core/local_ai/phone_ai_support.dart';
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
import 'package:holo/features/settings/services/model_pick.dart';
import 'package:holo/features/transcription/widgets/cloud_lock.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_harness.dart' show memoryDb;
import 'support/platform_mocks.dart' show installChannelMocks, mockStorage;

class _Wifi implements WifiSource {
  @override
  Future<bool> onWifi() async => true;

  @override
  Stream<bool> get changes => const Stream.empty();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a pick widens the mode only when it must, and never narrows it', () {
    expect(placeForPick(AiPlace.cloud, phone: false), AiPlace.cloud);
    expect(placeForPick(AiPlace.cloud, phone: true), AiPlace.both);
    expect(placeForPick(AiPlace.phone, phone: true), AiPlace.phone);
    expect(placeForPick(AiPlace.phone, phone: false), AiPlace.both);
    expect(placeForPick(AiPlace.both, phone: false), AiPlace.both);
    expect(placeForPick(AiPlace.both, phone: true), AiPlace.both);
    expect(isPhoneModelFor(ModelJob.speech, phoneSpeechMenuId(LocalAsrModel.senseVoice)), isTrue);
    expect(isPhoneModelFor(ModelJob.summary, AppConstants.roughNotesModelLocal), isTrue);
    expect(isPhoneModelFor(ModelJob.tags, AppConstants.roughNotesModelLocal), isFalse);
    expect(isPhoneModelFor(ModelJob.chat, AppConstants.tagModelLocal), isFalse);
  });

  late Directory root;
  late AppDatabase db;
  late GlassToasts toasts;

  setUp(() {
    installChannelMocks();
    root = Directory.systemTemp.createTempSync('model_pick');
    db = memoryDb();
    toasts = GlassToasts();
    PhoneAiSupport.instance = PhoneAiSupport(isAndroid: () => true, abi: () => Abi.androidArm64, androidSdk: () async => 34);
  });
  tearDown(() {
    PhoneAiSupport.instance = const PhoneAiSupport();
    root.deleteSync(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// The app's real Settings and Where AI runs ([place] saved), a Gemini key
  /// saved (the summary and chat models are Gemini's), and [body] on screen.
  Future<({ProviderContainer c, BuildContext context, WidgetRef ref})> pump(
    WidgetTester tester, {
    required AiPlace place,
    required String speech,
    String? summary,
    Widget Function(WidgetRef ref)? body,
  }) async {
    mockStorage(
      prefs: {
        PrefKeys.dataUseConsent: true,
        PrefKeys.aiPlace: place.name,
        PrefKeys.defaultTranscriptionModel: speech,
        PrefKeys.defaultTagModel: AppConstants.tagModelLocal,
        PrefKeys.cloudTranscriptionModel: AppConstants.transcriptionModelGemini,
        PrefKeys.defaultSummaryModel: ?summary,
      },
      keys: {'gemini_api_key': 'g'},
    );
    final c = ProviderContainer(overrides: [
      primedAiPlaceProvider.overrideWithValue(place),
      databaseProvider.overrideWithValue(db),
      localModelsProvider.overrideWith(
          (ref) => LocalModelsNotifier(store: () async => LocalModelStore(Directory('${root.path}/m')), wifi: _Wifi())),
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
        home: Scaffold(
          body: Consumer(builder: (ctx, r, _) {
            context = ctx;
            ref = r;
            return body?.call(r) ?? const SizedBox();
          }),
        ),
      ),
    ));
    await settle(tester);
    return (c: c, context: context, ref: ref);
  }

  Future<void> done(WidgetTester tester, ProviderContainer c) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
    await tester.runAsync(db.close);
    c.dispose();
  }

  HoloToast? toast(String message) =>
      [...toasts.toasts, ...toasts.queued].where((t) => t.message == message).firstOrNull;

  /// Picks [modelId] for [job] and, when "Switch to Both?" shows, answers
  /// it with [answer] ("Switch to Both" or "Cancel"). Completes with
  /// pickJobModel's result and the question's text (null: not asked).
  Future<({bool saved, String? asked})> pick(
    WidgetTester tester,
    ({ProviderContainer c, BuildContext context, WidgetRef ref}) f, {
    required ModelJob job,
    required String modelId,
    String answer = 'Switch to Both',
  }) async {
    bool? saved;
    unawaited(pickJobModel(f.context, f.ref, job: job, modelId: modelId).then((v) => saved = v));
    await settle(tester);
    String? asked;
    if (find.text(AppText.switchToBothTitle).evaluate().isNotEmpty) {
      final texts = tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).whereType<String>();
      asked = texts.firstWhere((t) => t.contains('Where AI runs changes'));
      expect(saved, isNull, reason: 'nothing is saved before the answer');
      await tester.tap(find.text(answer));
      await settle(tester);
    }
    expect(saved, isNotNull);
    return (saved: saved!, asked: asked);
  }

  testWidgets('Both: a cloud tags pick keeps the phone speech pick (it used to flip speech to the cloud)',
      (tester) async {
    final f = await pump(tester, place: AiPlace.both, speech: AppConstants.transcriptionModelLocal);
    final r = await pick(tester, f, job: ModelJob.tags, modelId: 'gpt-6-luna');
    expect(r, (saved: true, asked: null), reason: 'Both allowed it: no question');
    final s = f.c.read(settingsProvider).value!;
    expect(f.c.read(aiPlaceProvider), AiPlace.both);
    expect(s.defaultTagModel, 'gpt-6-luna');
    expect(s.defaultTranscriptionModel, AppConstants.transcriptionModelLocal);
    expect(toast('Model saved'), isNotNull);

    // Entering Both by hand keeps the picks too; a start-up in Both moves nothing.
    await tester.runAsync(() => alignPicksToAiPlace(place: AiPlace.both));
    final prefs = await tester.runAsync(SharedPreferences.getInstance);
    expect(prefs!.getString(PrefKeys.defaultTagModel), 'gpt-6-luna');
    expect(prefs.getString(PrefKeys.defaultTranscriptionModel), AppConstants.transcriptionModelLocal);
    await done(tester, f.c);
  });

  testWidgets('In the cloud: the phone speech model asks first; Cancel changes nothing, Switch to Both widens and saves',
      (tester) async {
    final f = await pump(tester, place: AiPlace.cloud, speech: AppConstants.transcriptionModelGemini);
    final xasr = phoneSpeechMenuId(LocalAsrModel.xasr);
    var r = await pick(tester, f, job: ModelJob.speech, modelId: xasr, answer: 'Cancel');
    expect(r.saved, isFalse);
    expect(r.asked,
        'X-ASR runs on this phone. To use it, Where AI runs changes from In the cloud to Both, so local or cloud '
        'models can be used.');
    expect(f.c.read(aiPlaceProvider), AiPlace.cloud);
    expect(f.c.read(settingsProvider).value!.defaultTranscriptionModel, AppConstants.transcriptionModelGemini);
    expect(toast('Model saved'), isNull);
    var prefs = await tester.runAsync(SharedPreferences.getInstance);
    expect(prefs!.getString(PrefKeys.aiPlace), 'cloud');

    r = await pick(tester, f, job: ModelJob.speech, modelId: xasr);
    expect(r.saved, isTrue);
    expect(f.c.read(aiPlaceProvider), AiPlace.both);
    expect(f.c.read(settingsProvider).value!.defaultTranscriptionModel, AppConstants.transcriptionModelLocal);
    expect(toast('Model saved')?.sub, 'X-ASR · on this phone · Free');
    expect(toast('Model saved')?.undo, isNull, reason: 'no Undo for picks any more');
    expect(toast(AppText.aiModeNowBoth), isNull);
    prefs = await tester.runAsync(SharedPreferences.getInstance);
    expect(prefs!.getString(PrefKeys.aiPlace), 'both');
    expect(prefs.getString(PrefKeys.cloudTranscriptionModel), AppConstants.transcriptionModelGemini,
        reason: 'the cloud pick a move back to the cloud brings back');
    await done(tester, f.c);
  });

  testWidgets('On this phone: a cloud summary pick asks to widen to Both; the phone summary model doesn\'t', (tester) async {
    final f = await pump(tester, place: AiPlace.phone, speech: AppConstants.transcriptionModelLocal);
    expect(await pick(tester, f, job: ModelJob.summary, modelId: AppConstants.roughNotesModelLocal),
        (saved: true, asked: null));
    expect(f.c.read(aiPlaceProvider), AiPlace.phone);
    expect(f.c.read(settingsProvider).value!.defaultSummaryModel, AppConstants.roughNotesModelLocal);
    expect(f.c.read(summaryAiLockProvider), CloudAiLock.open, reason: 'the phone summary runs on the phone');
    expect(f.c.read(cloudAiLockProvider), CloudAiLock.phoneOnly, reason: 'chat and Ask stay off');

    final summaryBefore = f.c.read(settingsProvider).value!.defaultSummaryModel;
    var r = await pick(tester, f, job: ModelJob.summary, modelId: 'gpt-6-luna', answer: 'Cancel');
    expect(r.saved, isFalse);
    expect(r.asked, AppText.switchToBothCloudTranscript('GPT-6 Luna', 'OpenAI'));
    expect(r.asked, startsWith('GPT-6 Luna runs in the cloud: this job will send the transcript to OpenAI.'),
        reason: 'a summary sends the transcript, not the audio');
    expect(f.c.read(aiPlaceProvider), AiPlace.phone);
    expect(f.c.read(settingsProvider).value!.defaultSummaryModel, summaryBefore);

    r = await pick(tester, f, job: ModelJob.summary, modelId: 'gpt-6-luna');
    expect(r.saved, isTrue);
    expect(f.c.read(aiPlaceProvider), AiPlace.both);
    expect(f.c.read(settingsProvider).value!.defaultSummaryModel, 'gpt-6-luna');
    expect(f.c.read(settingsProvider).value!.defaultTranscriptionModel, AppConstants.transcriptionModelLocal);
    expect(toast('Model saved')?.sub, 'GPT-6 Luna · OpenAI');
    await done(tester, f.c);
  });

  testWidgets('Both to In the cloud: a phone Summaries pick goes back to the earlier cloud summary pick', (tester) async {
    // GPT-6 Luna, not the text provider's default (Gemini's), was the pick.
    final f = await pump(tester, place: AiPlace.both, speech: AppConstants.transcriptionModelLocal, summary: 'gpt-6-luna');
    expect(await pick(tester, f, job: ModelJob.summary, modelId: AppConstants.roughNotesModelLocal),
        (saved: true, asked: null));
    expect(f.c.read(settingsProvider).value!.defaultSummaryModel, AppConstants.roughNotesModelLocal);

    unawaited(f.c.read(aiPlaceProvider.notifier).set(AiPlace.cloud));
    await settle(tester);
    expect(f.c.read(settingsProvider).value!.defaultSummaryModel, 'gpt-6-luna');

    // A cloud summary picked in Both is the one the cloud brings back too.
    unawaited(f.c.read(aiPlaceProvider.notifier).set(AiPlace.both, movePicks: false));
    await settle(tester);
    expect(await pick(tester, f, job: ModelJob.summary, modelId: 'claude-sonnet-5-5'), (saved: true, asked: null));
    expect(await pick(tester, f, job: ModelJob.summary, modelId: AppConstants.roughNotesModelLocal),
        (saved: true, asked: null));
    unawaited(f.c.read(aiPlaceProvider.notifier).set(AiPlace.cloud));
    await settle(tester);
    expect(f.c.read(settingsProvider).value!.defaultSummaryModel, 'claude-sonnet-5-5');
    await done(tester, f.c);
  });

  testWidgets('going to On this phone moves Summaries to the phone model too; the cloud brings the cloud pick back',
      (tester) async {
    // QA 1.1.8 N1: Settings kept showing the cloud Summaries pick there.
    final f = await pump(tester, place: AiPlace.both, speech: AppConstants.transcriptionModelGemini, summary: 'gpt-6-luna');
    unawaited(f.c.read(aiPlaceProvider.notifier).set(AiPlace.phone));
    await settle(tester);
    var s = f.c.read(settingsProvider).value!;
    expect(s.defaultSummaryModel, AppConstants.roughNotesModelLocal);
    expect(s.defaultTranscriptionModel, AppConstants.transcriptionModelLocal);
    expect(f.c.read(summaryAiLockProvider), CloudAiLock.open, reason: 'the phone writes the summary');
    var prefs = await tester.runAsync(SharedPreferences.getInstance);
    expect(prefs!.getString(PrefKeys.cloudSummaryModel), 'gpt-6-luna', reason: 'remembered for the way back');

    unawaited(f.c.read(aiPlaceProvider.notifier).set(AiPlace.cloud));
    await settle(tester);
    s = f.c.read(settingsProvider).value!;
    expect(s.defaultSummaryModel, 'gpt-6-luna');
    expect(s.defaultTranscriptionModel, AppConstants.transcriptionModelGemini);
    await done(tester, f.c);
  });

  testWidgets('On this phone: "Switch to Both?" says what each cloud job sends', (tester) async {
    final f = await pump(tester, place: AiPlace.phone, speech: AppConstants.transcriptionModelLocal);
    final speech = await pick(tester, f, job: ModelJob.speech, modelId: 'gpt-4o-transcribe-diarize', answer: 'Cancel');
    expect(speech.asked, AppText.switchToBothCloudAudio('GPT-4o Transcribe', 'OpenAI'));
    expect(speech.asked, contains('send the recording’s audio to OpenAI'));
    final tags = await pick(tester, f, job: ModelJob.tags, modelId: 'gpt-6-luna', answer: 'Cancel');
    expect(tags.asked, contains('send the transcript to OpenAI'), reason: 'tags read the transcript, not the audio');
    expect(f.c.read(aiPlaceProvider), AiPlace.phone);
    await done(tester, f.c);
  });

  testWidgets('On this phone with a key saved: the chat lock never says "needs a cloud key"; Switch to Both opens it',
      (tester) async {
    final f = await pump(
      tester,
      place: AiPlace.phone,
      speech: AppConstants.transcriptionModelLocal,
      body: (ref) {
        final lock = ref.watch(cloudAiLockProvider);
        return lock == CloudAiLock.open ? const Text('open') : cloudLockCard(ref.context, ref, lock, ask: true);
      },
    );
    expect(f.c.read(cloudAiLockProvider), CloudAiLock.phoneOnly);
    expect(find.text(CloudLockCard.askTitle), findsNothing, reason: 'a key is saved');
    expect(find.text('AI runs on this phone only'), findsOneWidget);

    await tester.tap(find.text('Switch to Both'));
    await settle(tester);
    expect(f.c.read(aiPlaceProvider), AiPlace.both);
    expect(find.text('open'), findsOneWidget, reason: 'phone speech pick + Gemini key: chat and Ask can run');
    expect(f.c.read(summaryAiLockProvider), CloudAiLock.open);
    expect(f.c.read(settingsProvider).value!.defaultTranscriptionModel, AppConstants.transcriptionModelLocal,
        reason: 'Switch to Both keeps the speech pick');
    expect(toast(AppText.aiModeNowBoth), isNotNull);
    await done(tester, f.c);
  });
}
