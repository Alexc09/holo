// A speech model its provider switches off on a set day (models.json
// `endsOn`: OpenAI's, 2027-02-26, by the phone's own date). The day before,
// nothing changes. From that day the menus and setup grey it out with "Ended
// Feb 2027"; a transcription with it sends nothing and says so, with Change
// model; holo never moves the pick itself; a fresh install never lands on it.
import 'dart:async';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/services/network_status.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/model_end.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/local_ai/providers/ai_place.dart';
import 'package:holo/features/onboarding/providers/onboarding_provider.dart';
import 'package:holo/features/onboarding/widgets/onboarding_choice.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/settings/widgets/model_select.dart';
import 'package:holo/features/transcription/screens/recording_actions.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';
import 'package:holo/features/transcription/services/phone_transcription_queue.dart' show retryModelOf, setRetryModel;
import 'package:shared_preferences/shared_preferences.dart';

import 'screens/harness.dart';
import 'support/app_harness.dart';
import 'support/fake_http.dart';
import 'support/platform_mocks.dart';
import 'support/seed.dart';

const _openAi = AppConstants.transcriptionModelDiarize;
const _key = {'openai_api_key': 'sk-test-0000000000000000'};
const _message = 'OpenAI ended this model. Pick another speech model.';
final _dayBefore = DateTime(2027, 2, 25, 23, 59);
final _firstDay = DateTime(2027, 2, 26);

AIModel get _model => AppConstants.transcriptionModels.firstWhere((m) => m.id == _openAi);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();
  setUp(() {
    http.reset();
    ApiPricing.now = () => _firstDay;
  });
  tearDown(() => ApiPricing.now = DateTime.now);

  Future<String?> pick() async =>
      (await SharedPreferences.getInstance()).getString(PrefKeys.defaultTranscriptionModel);

  group('the day', () {
    test('only OpenAI’s models end, at the start of the phone’s own day', () {
      ApiPricing.now = () => _dayBefore;
      expect([_openAi, AppConstants.transcriptionModel].map(speechModelEnded), [false, false]);
      expect(modelNotice(_model), 'Ends Feb 2027');
      ApiPricing.now = () => _firstDay;
      expect([_openAi, AppConstants.transcriptionModel].map(speechModelEnded), [true, true]);
      expect(modelNotice(_model), 'Ended Feb 2027');
      ApiPricing.now = () => DateTime(2030);
      for (final m in [...AppConstants.transcriptionModels, ...AppConstants.availableModels]) {
        expect(speechModelEnded(m.id), m.id == _openAi, reason: m.id);
      }
    });

    test('the failure’s words, and only they are told apart from others', () {
      expect(speechModelEndedMessage('OpenAI'), _message);
      expect(isSpeechModelEndedReason(_message), isTrue);
      expect(isSpeechModelEndedReason('No OpenAI key yet. Add one in Settings › API keys.'), isFalse);
    });

    test('the menu greys it out, without Add key; the day before it is as today', () {
      List<({bool enabled, bool needsKey, String? sub})> row() => [
            for (final i in modelSelectItems(AppConstants.transcriptionModels,
                groups: kSpeechModelGroups, needsKey: (m) => m.id == _openAi))
              if (i.value.id == _openAi) (enabled: i.enabled, needsKey: i.needsKey, sub: i.sub),
          ];
      expect(row(), [(enabled: false, needsKey: false, sub: 'Ended Feb 2027 · ${_model.strengthLabel}')]);
      ApiPricing.now = () => _dayBefore;
      expect(row(), [(enabled: true, needsKey: true, sub: 'Needs a key · Ends Feb 2027 · ${_model.strengthLabel}')]);
    });
  });

  group('settings', () {
    Future<SettingsState> load(Map<String, Object> prefs) {
      mockStorage(prefs: prefs, keys: _key);
      final c = ProviderContainer();
      addTearDown(c.dispose);
      return c.read(settingsProvider.future);
    }

    test('a fresh install with only an OpenAI key keeps the Gemini default (no key yet), unsaved', () async {
      final s = await load({});
      expect(s.defaultTranscriptionModel, AppConstants.defaultTranscriptionModel);
      expect(s.defaultChatModel, AppConstants.openAiTextModel, reason: 'OpenAI still writes the text');
      expect(await pick(), isNull);
    });

    test('a saved pick stays, and so does the model of someone from before 1.1.2', () async {
      expect((await load({PrefKeys.defaultTranscriptionModel: _openAi})).defaultTranscriptionModel, _openAi);
      expect((await load({PrefKeys.installedBefore112: true})).defaultTranscriptionModel, _openAi);
    });
  });

  test('no cloud speech pick, OpenAI for text: going to the cloud never picks another provider', () async {
    mockStorage(
        prefs: {PrefKeys.textProvider: ApiProvider.openai.id, PrefKeys.defaultTranscriptionModel: AppConstants.transcriptionModelLocal},
        keys: {..._key, 'gemini_api_key': 'AIza-test'});
    expect(await cloudTranscriptionModel(), _openAi);
  });

  test('Retry’s remembered model stays once it has ended, so the Retry can say so', () async {
    mockStorage(prefs: {}, keys: _key);
    await setRetryModel('a', _openAi);
    for (final day in [_dayBefore, _firstDay]) {
      ApiPricing.now = () => day;
      expect(await retryModelOf('a'), _openAi);
    }
  });

  group('a transcription', () {
    late AppDatabase db;
    late FakeConnectivity net;
    late ProviderContainer c;

    setUp(() async {
      mockStorage(
          prefs: {PrefKeys.dataUseConsent: true, PrefKeys.defaultTranscriptionModel: _openAi, PrefKeys.autoTranscribe: true},
          keys: _key);
      db = memoryDb();
      net = FakeConnectivity();
      c = dbContainer(db, [connectivitySourceProvider.overrideWithValue(net)]);
      c.listen(recordingsProvider, (_, _) {});
      await seedRecording(db, 'a', title: 'Kickoff with Emma', audioPath: '/nowhere/a.m4a', durationMs: 11000);
    });
    tearDown(() async {
      await pumpEventQueue();
      c.dispose();
      await net.close();
      await db.close();
    });

    Future<void> until(FutureOr<bool> Function() done) async {
      for (var i = 0; i < 400 && !await done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    test('sends nothing, fails once with the reason, keeps the recording and the pick; so does Retry', () async {
      final m = c.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('a');
      await until(() => m.getTask('a')?.error != null);
      for (var i = 0; i < 2; i++) {
        expect(m.getTask('a')!.error, _message);
        final r = (await db.getRecording('a'))!;
        expect((r.isTranscribed, r.jobError), (false, _message));
        expect(http.requests, isEmpty);
        expect(await pick(), _openAi);
        // Nothing starts it again by itself.
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(m.getTask('a')!.error, _message);
        if (i == 0) {
          await m.retryTranscription('a');
          await until(() => m.getTask('a')?.error != null);
        }
      }
      expect(await db.watchUsageLogsForRecording('a').first, isEmpty);
    });

    test('a Retry whose remembered model has ended fails with the reason, never on another model; the next uses the pick',
        () async {
      await (await SharedPreferences.getInstance())
          .setString(PrefKeys.defaultTranscriptionModel, AppConstants.defaultTranscriptionModel);
      await setRetryModel('a', _openAi);
      final m = c.read(backgroundTranscriptionProvider.notifier);
      await m.retryTranscription('a');
      await until(() => m.getTask('a')?.error != null);
      expect(m.getTask('a')!.error, _message);
      expect(await retryModelOf('a'), isNull);
      await m.retryTranscription('a');
      await until(() => m.getTask('a')?.error != null);
      expect(m.getTask('a')!.error, startsWith('No Gemini key yet'), reason: 'the user’s own pick');
      expect(http.requests, isEmpty);
    });

    test('a job queued offline before that day and run after it sends nothing', () async {
      ApiPricing.now = () => _dayBefore;
      net.online = false;
      final m = c.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('a');
      await until(() => m.getTask('a')?.isWaitingForNetwork ?? false);
      ApiPricing.now = () => _firstDay;
      net.online = true;
      await until(() => m.getTask('a')?.error != null);
      expect(m.getTask('a')!.error, _message);
      expect(http.requests, isEmpty);
    });

    test('Transcribe again brings the old transcript back, with Change model on the toast', () async {
      await db.insertTranscript(const TranscriptsCompanion(id: Value('t'), recordingId: Value('a'), fullText: Value('Hello.')));
      await RecordingActions(db, 'a', invalidate: c.invalidate).resetTranscription();
      final m = c.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('a');
      await until(() => m.getTask('a') == null);
      expect((await db.getTranscriptForRecording('a'))?.fullText, 'Hello.');
      final t = c.read(glassToastsProvider);
      final toast = [...t.toasts, ...t.queued].single;
      expect(toast.sub, '$_message Your old transcript is kept.');
      expect(toast.action?.label, 'Change model');
      expect(http.requests, isEmpty);
    });
  });

  group('screens', () {
    Future<void> run(WidgetTester tester, Future<void> Function() body) async {
      await loadAppFonts();
      try {
        await body();
      } finally {
        await ScreenHarness.finish(tester);
      }
    }

    testWidgets('the failed recording offers Change model, which opens the speech model menu', (tester) async {
      await run(tester, () async {
        final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, seedExtra: (db) async {
          await seedRecording(db, 'ended', title: 'Budget review', durationMs: 60000);
          await db.markJobFailed('ended', _message);
        });
        h.router.push(HoloRoutes.transcript('ended', tab: RecordingTab.transcript));
        await h.settle(1500);
        expect(find.textContaining('OpenAI ended this model'), findsWidgets);
        expect(find.text('Retry'), findsNothing);
        await h.tapText('Change model', settleMs: 900);
        expect(find.textContaining('Ended Feb 2027'), findsWidgets);
        expect(tester.takeException(), isNull);
      });
    });

    for (final (day, words) in [
      (_dayBefore, 'the day before, a recording not transcribed yet offers the model'),
      (_firstDay, 'from that day, a recording not transcribed yet says so on its card'),
    ]) {
      testWidgets(words, (tester) async {
        ApiPricing.now = () => day;
        await run(tester, () async {
          final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, seedExtra: (db) async {
            await (await SharedPreferences.getInstance()).setString(PrefKeys.defaultTranscriptionModel, _openAi);
            await seedRecording(db, 'new', title: 'Budget review', durationMs: 60000);
          });
          h.router.push(HoloRoutes.transcript('new', tab: RecordingTab.transcript));
          await h.settle(1500);
          expect(find.text('Not transcribed yet'), findsOneWidget);
          final ended = day == _firstDay;
          expect(find.text(_message), ended ? findsOneWidget : findsNothing);
          expect(find.textContaining('Turn the audio into text with OpenAI'), ended ? findsNothing : findsOneWidget);
        });
      });
    }

    testWidgets('Home’s Retry with the ended pick says so, with Change model to Models & defaults', (tester) async {
      await run(tester, () async {
        final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, seedExtra: (db) async {
          await (await SharedPreferences.getInstance()).setString(PrefKeys.defaultTranscriptionModel, _openAi);
          await seedRecording(db, 'ended', title: 'Budget review', durationMs: 60000, createdAt: DateTime.now());
          await db.markJobFailed('ended', 'No connection');
        });
        await h.tap(find.textContaining('Retry').first, settleMs: 1200);
        expect(find.text('OpenAI ended this model'), findsOneWidget);
        expect(find.text('Pick another speech model.'), findsOneWidget);
        expect(http.requests, isEmpty);
        await h.tapText('Change model', settleMs: 1200);
        expect(find.text('Models & defaults'), findsWidgets);
      });
    });

    for (final onHome in [true, false]) {
      testWidgets('${onHome ? 'Home' : 'The recording page'}’s Retry of a job on the ended model says so once, then uses the pick',
          (tester) async {
        await run(tester, () async {
          final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, seedExtra: (db) async {
            await (await SharedPreferences.getInstance())
                .setString(PrefKeys.defaultTranscriptionModel, AppConstants.defaultTranscriptionModel);
            await setRetryModel('ended', _openAi);
            await seedRecording(db, 'ended', title: 'Budget review', durationMs: 60000, createdAt: DateTime.now());
            await db.markJobFailed('ended', 'No connection');
          });
          if (!onHome) {
            h.router.push(HoloRoutes.transcript('ended', tab: RecordingTab.transcript));
            await h.settle(1500);
          }
          await h.tap(find.textContaining('Retry').last, settleMs: 1200);
          expect(find.text('OpenAI ended this model'), findsOneWidget);
          expect(find.text('Change model'), findsOneWidget);
          expect(http.requests, isEmpty);
          expect(await tester.runAsync(() => retryModelOf('ended')), isNull);
        });
      });
    }

    testWidgets('setup greys OpenAI out for speech and can’t pick it; it still writes summaries', (tester) async {
      await run(tester, () async {
        final h = await ScreenHarness.pump(tester,
            scenario: 'empty', theme: HoloThemeId.light, route: HoloRoutes.onboarding, onboardingComplete: false);
        await h.settle(1200);
        final n = h.container.read(onboardingProvider.notifier)..next();
        await h.settle(900);
        unawaited(n.agree());
        await h.settle(900);
        final row = find.ancestor(of: find.text('Ended Feb 2027 · GPT-4o Transcribe'), matching: find.byType(ObChoice));
        expect(tester.widget<ObChoice>(row).enabled, isFalse);
        await tester.tap(row, warnIfMissed: false);
        n.pickVoice(ApiProvider.openai);
        await h.settle(400);
        expect(h.container.read(onboardingProvider).voice, ApiProvider.gemini);
        n.pickText(ApiProvider.openai);
        await h.settle(400);
        final s = h.container.read(onboardingProvider);
        expect((s.voice, s.text), (ApiProvider.gemini, ApiProvider.openai));
        expect(find.textContaining('two keys'), findsWidgets, reason: 'speech needs a Gemini key too');
      });
    });
  });
}
