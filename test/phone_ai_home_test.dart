// 1.1.8, phone AI on Home and the chat / Ask lock (HANDOFF 6.13), the Home
// half of v2's phone_ai_home_detail_test:
// - the Home download notice: downloading (View), waiting for Wi-Fi (Use
//   mobile data), failed after the quiet retries (Download again), paused
//   (Resume); gone when nothing was asked for, and never on a phone that
//   can't run phone AI;
// - "Add a key to transcribe" only while speech runs in the cloud;
// - rows: " · On this phone" on a phone transcript (not when AI runs only on
//   the phone), "Waiting for the phone models", no key needed on the phone;
// - Chat, Ask and Home search's Ask holo row say "Ask needs a cloud key"
//   without a key in Both, or "AI runs on this phone only" (Switch to Both)
//   when AI runs on this phone only, key or not; in the cloud all is as 1.1.7.
// Names: common American first names only (user rule).
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:holo/features/settings/widgets/data_use_disclosure.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/local_ai/local_model_store.dart' show formatModelSize, vadPackId;
import 'package:holo/core/local_ai/phone_ai_support.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/services/device_storage.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/widgets/full_screen_overlay.dart' show HoloPressable;
import 'package:holo/features/home/providers/recordings_provider.dart' show databaseProvider;
import 'package:holo/features/home/widgets/home_banners.dart';
import 'package:holo/features/home/widgets/recording_list_tile.dart';
import 'package:holo/features/local_ai/providers/ai_place.dart'
    show AiPlaceNotifier, cloudAiLockProvider, cloudKeyReadyProvider, speechPickOnPhoneProvider;
import 'package:holo/features/settings/providers/settings_provider.dart' show settingsProvider;
import 'package:holo/features/local_ai/providers/local_models_provider.dart';
import 'package:holo/features/transcription/providers/phone_ai_view.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';
import 'package:holo/features/transcription/widgets/cloud_lock.dart' show CloudLockCard;

import 'screens/harness.dart';
import 'support/app_harness.dart' show memoryDb;
import 'support/platform_mocks.dart';

/// The phone models frozen at a state; records what the notice asks.
class _FakeModels extends StateNotifier<LocalModelsState> implements LocalModelsNotifier {
  _FakeModels(super.state);
  final calls = <String>[];

  @override
  Future<void> setUseMobileData(bool on) async => calls.add('mobile:$on');

  @override
  Future<void> download(Iterable<PhoneModelPack> models) async => calls.add('download:${models.map((p) => p.id).join(',')}');

  @override
  void resumeAll(Iterable<PhoneModelPack> models) => calls.add('resume:${models.map((p) => p.id).join(',')}');

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

const _mb = 1000 * 1000;
PhoneModelPack _pack(String id) => phoneModelFacts.pack(id)!;
final _xasr = _pack('xasr');
final _text = phoneModelFacts.defaultTextPack!;
final _vad = _pack(vadPackId);

LocalModelsState _state({
  Set<String> ready = const {},
  Set<String> batch = const {},
  Map<String, LocalModelStatus> jobs = const {},
  Set<String> paused = const {},
  Map<String, int> partial = const {},
  Map<String, String> errors = const {},
  bool onWifi = true,
}) =>
    LocalModelsState(
      catalog: phoneModelFacts.packs,
      loaded: true,
      onWifi: onWifi,
      readyPacks: ready,
      batch: batch,
      jobs: jobs,
      paused: paused,
      partialBytes: partial,
      errors: errors,
    );

/// Silero VAD done; X-ASR downloading (86 MB in); the default local text
/// model waiting for Wi-Fi (HANDOFF 6.13's example).
LocalModelsState _downloading() => _state(
      ready: {_vad.id},
      batch: {_vad.id, _xasr.id},
      jobs: {
        _xasr.id: LocalModelStatus(phase: LocalModelPhase.downloading, doneBytes: 86 * _mb, totalBytes: _xasr.downloadBytes),
        _text.id: LocalModelStatus(phase: LocalModelPhase.waitingForWifi, totalBytes: _text.downloadBytes),
      },
    );

final _rec = Recording(
  id: 'r',
  title: 'Voice memo — app idea',
  folder: 'Default',
  audioFilePath: '/nowhere/r.m4a',
  durationMs: 60000,
  fileSize: 1,
  isTranscribed: true,
  createdAt: DateTime(2026, 11, 7, 12),
  jobStatus: JobStatus.idle,
);

void main() {
  setUpAll(loadAppFonts);
  setUp(mockStorage);
  tearDown(KeyHealth.resetForTest);

  group('the phone models query', () {
    test('a recording whose latest transcription row is the phone; nothing queried without phone AI', () async {
      final db = memoryDb();
      addTearDown(db.close);
      Future<void> add(String rec, String model, int minute) => db.insertUsageLog(UsageLogsCompanion.insert(
            operationType: 'transcription',
            model: model,
            provider: 'x',
            costUsd: 0,
            recordingId: Value(rec),
            createdAt: Value(DateTime(2026, 11, 15, 9, minute)),
          ));
      await add('a', AppConstants.transcriptionModelGemini, 1);
      await add('a', AppConstants.transcriptionModelLocal, 2);
      await add('b', AppConstants.transcriptionModelLocal, 3);
      await add('b', AppConstants.transcriptionModelGemini, 4);
      Future<Set<String>> ids({required bool phoneAi}) async {
        final c = ProviderContainer(overrides: [
          databaseProvider.overrideWithValue(db),
          phoneAiSupportProvider.overrideWith((ref) async => phoneAi),
        ]);
        addTearDown(c.dispose);
        await c.read(phoneAiSupportProvider.future);
        c.listen(phoneTranscribedIdsProvider, (_, _) {});
        return c.read(phoneTranscribedIdsProvider.future);
      }

      expect(await ids(phoneAi: true), {'a'}, reason: 'b went back to the cloud');
      expect(await ids(phoneAi: false), isEmpty);
    });
  });

  group('Home download notice', () {
    Future<(_FakeModels, GoRouter)> pump(
      WidgetTester tester,
      LocalModelsState models, {
      bool phoneAi = true,
      double width = 412,
      TextDirection dir = TextDirection.ltr,
    }) async {
      final fake = _FakeModels(models);
      final router = GoRouter(routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(
            body: Directionality(
              textDirection: dir,
              child: Center(child: SizedBox(width: width, child: const HomeBanners(hasRecordings: true))),
            ),
          ),
        ),
        GoRoute(path: '/settings/:page', builder: (_, s) => Text('settings page ${s.pathParameters['page']}')),
      ]);
      addTearDown(router.dispose);
      await tester.pumpWidget(ProviderScope(
        key: UniqueKey(),
        overrides: [
          phoneAiSupportProvider.overrideWith((ref) async => phoneAi),
          localModelsProvider.overrideWith((ref) => fake),
          speechPlaceProvider.overrideWithValue(JobPlace.phone),
          deviceStorageProvider.overrideWith((ref) async => null),
          offlineNoticeProvider.overrideWithValue(null),
        ],
        child: MaterialApp.router(theme: AppTheme.fromMode(HoloThemeId.light), routerConfig: router),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      return (fake, router);
    }

    testWidgets('downloading: "Downloading phone models · N%", what is coming, who waits for Wi-Fi; View opens Local inference',
        (tester) async {
      final (_, router) = await pump(tester, _downloading());
      final round = _downloading().downloadProgress;
      final percent = (round.fraction * 100).floor();
      // Silero VAD (done) + X-ASR this round: "2 models".
      final sub = '2 models · ${formatModelSize(round.doneBytes)} of ${formatModelSize(round.totalBytes)} · '
          '${_text.name} waits for Wi-Fi';
      expect(
          find.byWidgetPredicate(
              (w) => w is Semantics && w.properties.label == 'Downloading phone models, $percent%. $sub'),
          findsOneWidget);
      expect(find.text(sub), findsOneWidget);
      expect(find.text('Add a key to transcribe'), findsNothing, reason: 'speech runs on the phone');
      await tester.tap(find.text('View'));
      await tester.pumpAndSettle();
      expect(router.state.uri.toString(), HoloRoutes.settingsPage(SettingsPage.phone));
    });

    testWidgets('waiting for Wi-Fi: what is left; Use mobile data turns the switch on', (tester) async {
      final (fake, _) = await pump(
        tester,
        _state(onWifi: false, jobs: {
          _xasr.id: LocalModelStatus(phase: LocalModelPhase.waitingForWifi, doneBytes: 86 * _mb, totalBytes: _xasr.downloadBytes),
        }),
      );
      expect(find.text('Phone models · waiting for Wi-Fi'), findsOneWidget);
      expect(find.text('${formatModelSize(_xasr.downloadBytes - 86 * _mb)} left to download'), findsOneWidget);
      await tester.tap(find.text('Use mobile data'));
      expect(fake.calls, ['mobile:true']);
    });

    testWidgets('failed after the quiet retries: the reason; Download again starts it again', (tester) async {
      const reason = 'The download stopped. Check the connection and try again.';
      final (fake, _) = await pump(tester, _state(errors: {_xasr.id: reason}, partial: {_xasr.id: 86 * _mb}));
      expect(find.text('Phone models didn’t download'), findsOneWidget);
      expect(find.text(reason), findsOneWidget);
      await tester.tap(find.text('Download again'));
      expect(fake.calls, ['download:${_xasr.id}']);
    });

    testWidgets('paused: how much is there; Resume carries on', (tester) async {
      final (fake, _) = await pump(tester, _state(paused: {_xasr.id}, partial: {_xasr.id: 86 * _mb}));
      expect(find.text('Phone models paused'), findsOneWidget);
      expect(find.text('86 MB of ${formatModelSize(_xasr.downloadBytes)} downloaded'), findsOneWidget);
      await tester.tap(find.text('Resume'));
      expect(fake.calls, ['resume:${_xasr.id}']);
    });

    testWidgets('gone when nothing was asked for, or all of it is on the phone', (tester) async {
      final (fake, _) = await pump(tester, _downloading());
      expect(find.textContaining('phone models'), findsOneWidget);
      fake.state = _state(ready: {_vad.id, _xasr.id}, batch: const {});
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.textContaining('hone models'), findsNothing);
    });

    testWidgets('never on a phone that can’t run phone AI', (tester) async {
      await pump(tester, _downloading(), phoneAi: false);
      expect(find.textContaining('hone models'), findsNothing);
    });

    testWidgets('large text, 320 dp and right-to-left: no overflow; the button stacks under the text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pump(tester, _downloading(), width: 320);
      expect(tester.takeException(), isNull);
      expect(tester.getTopLeft(find.text('View')).dy, greaterThan(tester.getBottomLeft(find.text('Downloading phone models · ')).dy));
      expect(tester.getSize(find.ancestor(of: find.text('View'), matching: find.byType(HoloPressable))).height,
          greaterThanOrEqualTo(44));
      await pump(tester, _state(paused: {_xasr.id}, partial: {_xasr.id: 86 * _mb}), width: 320, dir: TextDirection.rtl);
      expect(tester.takeException(), isNull);
      expect(find.text('Resume'), findsOneWidget);
    });
  });

  group('"Add a key to transcribe"', () {
    Future<void> pump(WidgetTester tester, JobPlace speech) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [
          speechPlaceProvider.overrideWithValue(speech),
          deviceStorageProvider.overrideWith((ref) async => null),
          offlineNoticeProvider.overrideWithValue(null),
        ],
        child: MaterialApp(
          theme: AppTheme.fromMode(HoloThemeId.light),
          home: const Scaffold(body: HomeBanners(hasRecordings: true)),
        ),
      ));
      await tester.pump();
      await tester.pump();
    }

    testWidgets('only while speech runs in the cloud', (tester) async {
      await pump(tester, JobPlace.cloud);
      expect(find.text('Add a key to transcribe'), findsOneWidget);
      await pump(tester, JobPlace.phone);
      expect(find.text('Add a key to transcribe'), findsNothing);
      await pump(tester, JobPlace.none);
      expect(find.text('Add a key to transcribe'), findsNothing);
    });
  });

  group('Home rows', () {
    final marker = find.byKey(const ValueKey('row-on-phone'));

    Future<void> pump(
      WidgetTester tester, {
      Recording? recording,
      Set<String> onPhone = const {},
      AiPlace place = AiPlace.both,
      JobPlace speech = JobPlace.phone,
      bool hasKey = true,
      double width = 360,
    }) async {
      final r = recording ?? _rec;
      await tester.pumpWidget(ProviderScope(
        key: UniqueKey(),
        overrides: [
          transcriptionStatusProvider('r').overrideWithValue(TranscriptionStatus(
              state: r.isTranscribed ? TranscriptionState.transcribed : TranscriptionState.notTranscribed)),
          hasAnyKeyProvider.overrideWithValue(hasKey),
          phoneTranscribedIdsProvider.overrideWith((ref) => Stream.value(onPhone)),
          aiPlaceProvider.overrideWith((ref) => AiPlaceNotifier.fixed(place)),
          speechPlaceProvider.overrideWithValue(speech),
        ],
        child: MaterialApp(
          theme: AppTheme.fromMode(HoloThemeId.light),
          home: Scaffold(body: Center(child: SizedBox(width: width, child: RecordingListTile(recording: r)))),
        ),
      ));
      await tester.pump();
      await tester.pump();
    }

    testWidgets('a phone transcript says " · On this phone" (Phone and cloud); not when AI runs only on the phone',
        (tester) async {
      await pump(tester, onPhone: {'r'});
      expect(marker, findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(', On this phone, ')), findsOneWidget);
      await pump(tester, onPhone: {'r'}, place: AiPlace.phone);
      expect(marker, findsNothing);
      await pump(tester, onPhone: const {});
      expect(marker, findsNothing);
      await pump(tester, onPhone: {'r'}, place: AiPlace.cloud, speech: JobPlace.cloud);
      expect(marker, findsOneWidget, reason: 'made on the phone before going back to the cloud');
    });

    testWidgets('a full meta line at 2.0 text on 320 dp: the marker drops out of sight, the date stays whole',
        (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pump(tester, onPhone: {'r'}, width: 320);
      final meta = tester.getRect(find.textContaining('Nov 7'));
      expect(tester.getTopLeft(marker).dy, greaterThan(meta.top), reason: 'wrapped below, clipped');
      expect(tester.takeException(), isNull);
    });

    testWidgets('not transcribed: "Waiting for the phone models" until speech is on the phone; no key needed there',
        (tester) async {
      final todo = _rec.copyWith(isTranscribed: false);
      await pump(tester, recording: todo, speech: JobPlace.none, hasKey: false);
      expect(find.text('Waiting for the phone models'), findsOneWidget);
      await pump(tester, recording: todo, speech: JobPlace.phone, hasKey: false);
      expect(find.text('Not transcribed'), findsOneWidget);
      expect(find.text('Add a key to transcribe'), findsNothing);
      await pump(tester, recording: todo, speech: JobPlace.cloud, hasKey: false);
      expect(find.text('Add a key to transcribe'), findsOneWidget);
    });
  });

  group('chat and Ask lock', () {
    Future<ScreenHarness> open(WidgetTester tester,
        {required bool? keySaved, required String route, AiPlace place = AiPlace.phone}) async {
      final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, overrides: [
        if (keySaved != null) ...[
          aiPlaceProvider.overrideWith((ref) => AiPlaceNotifier.fixed(place)),
          cloudKeyReadyProvider.overrideWithValue(keySaved),
          phoneAiSupportProvider.overrideWith((ref) async => true),
          // Both locks chat and Ask only while speech runs on the phone
          // (the phone's speech pick, models not read yet: counted as there).
          if (place == AiPlace.both) ...[
            speechPickOnPhoneProvider.overrideWithValue(true),
            localModelsProvider.overrideWith((ref) => _FakeModels(LocalModelsState(catalog: phoneModelFacts.packs))),
          ],
        ],
      ]);
      h.router.push(route);
      await h.settle(1400);
      return h;
    }

    bool sendOffered(WidgetTester tester) => find
        .byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Send')
        .evaluate()
        .isNotEmpty;

    testWidgets('Ask, AI on this phone only with a key saved: the card, the switched-off composer, Switch to Both',
        (tester) async {
      try {
        await open(tester, keySaved: true, route: HoloRoutes.askAcross());
        // A key is saved, so never "needs a cloud key" (1.1.8 phone test).
        expect(find.text(CloudLockCard.askTitle), findsNothing);
        expect(find.text(CloudLockCard.phoneOnlyTitle), findsNWidgets(2), reason: 'the card and the composer’s hint');
        expect(find.text(CloudLockCard.phoneOnlyChatBody), findsOneWidget);
        expect(find.text(CloudLockCard.switchToBothLabel), findsNWidgets(2));
        expect(find.text(CloudLockCard.changePlaceLabel), findsOneWidget);
        expect(find.text('Ask across your recordings'), findsNothing);
        expect(sendOffered(tester), isFalse);
        final field = tester.widget<TextField>(find.byType(TextField).last);
        expect(field.enabled, isFalse);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    testWidgets('Search’s Ask row, AI on this phone only, data use not agreed: the card, never the data-use question',
        (tester) async {
      // QA8e (2026-11-25): the question showed first, though nothing could be sent.
      try {
        final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, overrides: [
          aiPlaceProvider.overrideWith((ref) => AiPlaceNotifier.fixed(AiPlace.phone)),
          cloudKeyReadyProvider.overrideWithValue(true),
          phoneAiSupportProvider.overrideWith((ref) async => true),
        ]);
        await tester.runAsync(withdrawDataUseConsent);
        h.router.push(HoloRoutes.askAcross(ask: 'What about the budget?', send: true));
        await h.settle(1400);
        expect(find.text('How holo uses your data'), findsNothing);
        expect(find.text(CloudLockCard.phoneOnlyChatBody), findsOneWidget);
        final field = tester.widget<TextField>(find.byType(TextField).last);
        expect(field.controller?.text, 'What about the budget?', reason: 'the question waits in the box');
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    testWidgets('Ask, AI on this phone only and no key: still "AI runs on this phone only" with Switch to Both',
        (tester) async {
      // A key alone wouldn't help: the mode is the cause (LESSONS rule 2).
      try {
        await open(tester, keySaved: false, route: HoloRoutes.askAcross());
        expect(find.text(CloudLockCard.askTitle), findsNothing);
        expect(find.text(CloudLockCard.phoneOnlyTitle), findsNWidgets(2), reason: 'the card and the composer’s hint');
        expect(find.text(CloudLockCard.phoneOnlyChatBody), findsOneWidget);
        expect(find.text(CloudLockCard.switchToBothLabel), findsNWidgets(2));
        expect(find.text(CloudLockCard.addKeyLabel), findsNothing);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    testWidgets('recording Chat, AI on this phone only and no key: the phone-only card, composer Switch to Both',
        (tester) async {
      try {
        await open(tester, keySaved: false, route: HoloRoutes.transcript('r-emptychat', tab: RecordingTab.chat));
        expect(find.text(CloudLockCard.askTitle), findsNothing);
        expect(find.text(CloudLockCard.phoneOnlyTitle), findsWidgets);
        expect(find.text(CloudLockCard.switchToBothLabel), findsWidgets);
        expect(find.text(CloudLockCard.addKeyLabel), findsNothing);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    testWidgets('Settings, AI on this phone only and no key: Models & defaults says "AI runs on this phone only"',
        (tester) async {
      try {
        await open(tester, keySaved: false, route: HoloRoutes.settings);
        expect(find.textContaining('Ask needs a cloud key'), findsNothing);
        expect(find.textContaining('${CloudLockCard.phoneOnlyTitle} · auto-transcribe'), findsOneWidget);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    // 1.1.9 phone test (2026-11-28): On this phone › Switch to Both showed a
    // full-page "Ask needs a cloud key" for the saved AWS Bedrock chat pick,
    // though OpenAI and Gemini keys were saved. Now Ask and Chat are always
    // the normal screen: the pick stays, the composer says it has no key
    // with Add key, and the menu greys keyless models with Add key.
    Future<void> useKeys(ScreenHarness h, Map<String, String> keys) async {
      FlutterSecureStorage.setMockInitialValues(keys);
      h.container.invalidate(settingsProvider);
      await h.settle(400);
    }

    const bedrockPick = 'Chat model: Claude Sonnet 5.5. Tap to change';

    Future<void> openMenu(WidgetTester tester, ScreenHarness h) async {
      await tester.tap(find.bySemanticsLabel(bedrockPick));
      await h.settle(800);
    }

    testWidgets('On this phone › Switch to Both, keys for OpenAI and Gemini, a Bedrock pick: the normal Ask screen',
        (tester) async {
      try {
        final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, overrides: [
          aiPlaceProvider.overrideWith((ref) => AiPlaceNotifier.fixed(AiPlace.phone)),
          cloudKeyReadyProvider.overrideWithValue(false), // the Bedrock pick has no key
          phoneAiSupportProvider.overrideWith((ref) async => true),
          speechPickOnPhoneProvider.overrideWithValue(true),
          localModelsProvider.overrideWith((ref) => _FakeModels(LocalModelsState(catalog: phoneModelFacts.packs))),
        ]);
        await useKeys(h, {'openai_api_key': 'sk-test-openai', 'gemini_api_key': 'test-gemini'});
        h.router.push(HoloRoutes.askAcross());
        await h.settle(1400);
        expect(find.text(CloudLockCard.phoneOnlyChatBody), findsOneWidget, reason: 'On this phone: the lock, as before');
        await tester.tap(find.text(CloudLockCard.switchToBothLabel).first);
        await h.settle(1400);
        expect(h.container.read(aiPlaceProvider), AiPlace.both);
        expect(h.container.read(cloudAiLockProvider), CloudAiLock.needsKey, reason: 'the state the bug showed in');
        expect(find.text(CloudLockCard.askTitle), findsNothing);
        expect(find.text(CloudLockCard.body), findsNothing);
        expect(find.text(CloudLockCard.phoneOnlyTitle), findsNothing);
        expect(find.text('Ask across your recordings'), findsOneWidget);
        expect(tester.widget<TextField>(find.byType(TextField).last).enabled, isTrue);
        // The saved pick stays; the composer names its missing key.
        expect(find.bySemanticsLabel(bedrockPick), findsOneWidget);
        expect(find.text('No AWS Bedrock key yet'), findsOneWidget);
        expect(find.text(CloudLockCard.addKeyLabel), findsOneWidget);
        await openMenu(tester, h);
        expect(find.bySemanticsLabel('Add an AWS Bedrock key for Claude Sonnet 5.5'), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp(r'^Add an OpenAI key for ')), findsNothing, reason: 'OpenAI has a key');
        expect(find.bySemanticsLabel(RegExp(r'^Add a Google Gemini key for ')), findsNothing, reason: 'Gemini has a key');
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    testWidgets('Both with no keys at all: the normal Ask screen, every cloud model greyed with Add key', (tester) async {
      try {
        final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, overrides: [
          aiPlaceProvider.overrideWith((ref) => AiPlaceNotifier.fixed(AiPlace.both)),
          cloudKeyReadyProvider.overrideWithValue(false),
          phoneAiSupportProvider.overrideWith((ref) async => true),
          speechPickOnPhoneProvider.overrideWithValue(true),
          localModelsProvider.overrideWith((ref) => _FakeModels(LocalModelsState(catalog: phoneModelFacts.packs))),
        ]);
        await useKeys(h, {});
        h.router.push(HoloRoutes.askAcross());
        await h.settle(1400);
        expect(find.text(CloudLockCard.askTitle), findsNothing);
        expect(find.text('Ask across your recordings'), findsOneWidget);
        expect(find.text('No AWS Bedrock key yet'), findsOneWidget);
        await openMenu(tester, h);
        expect(find.bySemanticsLabel(RegExp(r'^Add an? .+ key for ')), findsWidgets);
        expect(find.bySemanticsLabel(RegExp(r'^Add an OpenAI key for ')), findsWidgets);
        expect(find.bySemanticsLabel('Add an AWS Bedrock key for Claude Sonnet 5.5'), findsOneWidget);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    testWidgets('Both with a key for the pick: the normal Ask screen, no key line', (tester) async {
      try {
        await open(tester, keySaved: true, route: HoloRoutes.askAcross(), place: AiPlace.both);
        expect(find.text(CloudLockCard.askTitle), findsNothing);
        expect(find.text('Ask across your recordings'), findsOneWidget);
        expect(find.bySemanticsLabel(bedrockPick), findsOneWidget);
        expect(find.text('No AWS Bedrock key yet'), findsNothing);
        expect(find.text(CloudLockCard.addKeyLabel), findsNothing);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    testWidgets('recording Chat in Both with a keyless pick: the suggestions and the key line, no lock card',
        (tester) async {
      try {
        final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, overrides: [
          aiPlaceProvider.overrideWith((ref) => AiPlaceNotifier.fixed(AiPlace.both)),
          cloudKeyReadyProvider.overrideWithValue(false),
          phoneAiSupportProvider.overrideWith((ref) async => true),
          speechPickOnPhoneProvider.overrideWithValue(true),
          localModelsProvider.overrideWith((ref) => _FakeModels(LocalModelsState(catalog: phoneModelFacts.packs))),
        ]);
        await useKeys(h, {'openai_api_key': 'sk-test-openai'});
        h.router.push(HoloRoutes.transcript('r-emptychat', tab: RecordingTab.chat));
        await h.settle(1400);
        expect(find.byKey(const ValueKey('cloud-lock')), findsNothing);
        expect(find.text(CloudLockCard.askTitle), findsNothing);
        expect(find.text('No AWS Bedrock key yet'), findsOneWidget);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    testWidgets('recording Chat, AI on this phone only: the lock card instead of the suggestions', (tester) async {
      try {
        await open(tester, keySaved: true, route: HoloRoutes.transcript('r-emptychat', tab: RecordingTab.chat));
        expect(find.text(CloudLockCard.askTitle), findsNothing, reason: 'a key is saved');
        expect(find.text(CloudLockCard.phoneOnlyTitle), findsWidgets);
        expect(find.text(CloudLockCard.switchToBothLabel), findsWidgets);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    testWidgets('in the cloud (1.1.7): no lock anywhere, Send works as before', (tester) async {
      try {
        await open(tester, keySaved: null, route: HoloRoutes.askAcross());
        expect(find.text(CloudLockCard.askTitle), findsNothing);
        expect(find.text('Ask across your recordings'), findsOneWidget);
        await tester.enterText(find.byType(TextField).last, 'What did Emma decide?');
        await tester.pump();
        expect(sendOffered(tester), isTrue);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    testWidgets('Home search: the Ask holo row says "AI runs on this phone only" while locked, and only then',
        (tester) async {
      for (final locked in [true, false]) {
        try {
          final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, overrides: [
            if (locked) ...[
              aiPlaceProvider.overrideWith((ref) => AiPlaceNotifier.fixed(AiPlace.phone)),
              cloudKeyReadyProvider.overrideWithValue(true),
            ],
          ]);
          await h.tapLabel('Search recordings');
          await tester.enterText(find.byType(TextField).first, 'budget');
          await h.settle(900);
          expect(find.text(CloudLockCard.askTitle), findsNothing, reason: 'a key is saved');
          expect(find.text(CloudLockCard.phoneOnlyTitle), locked ? findsOneWidget : findsNothing);
          expect(
              find.byWidgetPredicate((w) =>
                  w is Semantics &&
                  (w.properties.label ?? '').startsWith('Ask holo: budget. ${CloudLockCard.phoneOnlyTitle}')),
              locked ? findsOneWidget : findsNothing);
        } finally {
          await ScreenHarness.finish(tester);
        }
      }
    });
  });
}
