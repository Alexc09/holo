// Voice profiles (D1, P2): "Who was speaking?" after the recorder's Stop with
// Auto-transcribe on, and the "Who's in this recording?" step.
// - shouldAskWhoWasSpeaking: every condition must hold.
// - stopRecordingAndTranscribe(canAskPeople: true) with profiles saved: saved,
//   nothing queued, askPeople; the widget and notification Stop
//   (canAskPeople: false) transcribe at once.
// - The cost line ("… to each piece · about $0.02 more").
// - The sheet: saved people as chips, OpenAI's 5th chip off with "OpenAI
//   takes at most 4 people", Skip starts the job, Don't ask again turns the
//   switch off with Undo.
// - QA1 B3: the "Saved to Default · Open" toast shown at Stop, just before
//   the sheet opens, moves above the sheet instead of covering Skip /
//   Transcribe.
// - Gemini only: a "Why?" after the cost line opens "Why Gemini Flash?" as a
//   step of the same tray; Back / ← return with the picks kept; fits at
//   320 dp and 2.0x text in every theme.
import 'dart:async';
import 'dart:ui' show Size;

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/core/widgets/full_screen_overlay.dart' show HoloPressable, HoloRoundButton;
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/recording/services/audio_recorder_service.dart';
import 'package:holo/features/recording/services/headless_recording_controller.dart';
import 'package:holo/features/recording/services/stop_recording.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';
import 'package:holo/features/voices/models/voice_models.dart';
import 'package:holo/features/voices/services/voice_repository.dart';
import 'package:holo/features/voices/voice_limits.dart' show VoiceChunking;
import 'package:holo/features/voices/widgets/who_is_in.dart';
import 'package:holo/features/widgets/services/widget_data_service.dart';

import 'screens/harness.dart';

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

VoicePerson _person(String id, String name, List<int> clipMs) => VoicePerson(
      profile: VoiceProfile(id: id, name: name, colorIndex: 0, sortOrder: 0, createdAt: DateTime(2026, 11, 20)),
      clips: [
        for (var i = 0; i < clipMs.length; i++)
          ProfileClip(
            id: '$id-$i',
            profileId: id,
            fileName: '$id/$i.m4a',
            durationMs: clipMs[i],
            source: VoiceClipSource.recording,
            orderIndex: i,
            createdAt: DateTime(2026, 11, 20),
          ),
      ],
    );

void main() {
  group('shouldAskWhoWasSpeaking', () {
    bool ask({bool auto = true, bool consent = true, bool pref = true, int people = 2, bool canAsk = true}) =>
        shouldAskWhoWasSpeaking(autoTranscribe: auto, consent: consent, askPref: pref, people: people, canAsk: canAsk);

    test('asks only when every condition holds', () {
      expect(ask(), isTrue);
      expect(ask(auto: false), isFalse, reason: 'Auto-transcribe off: nothing is transcribed, nothing to ask');
      expect(ask(consent: false), isFalse, reason: 'no data-use consent: saved, nothing sent');
      expect(ask(pref: false), isFalse, reason: 'Ask who was speaking off');
      expect(ask(people: 0), isFalse, reason: 'no voice profiles: never asks');
      expect(ask(canAsk: false), isFalse, reason: 'widget / notification Stop: no screen to ask on');
    });
  });

  group('cost line', () {
    const base = 'Adds up to 30 s of audio per person (plus short gaps) to each piece';
    const geminiBase = 'Asks Gemini Flash who’s speaking in each piece';
    const openaiBase = 'Sends one short clip per person with each piece';
    final gemini = AppConstants.transcriptionModels.firstWhere((m) => m.apiProvider == ApiProvider.gemini).id;

    test('each strategy has its own sentence', () {
      expect(whoIsInCostSentence(ApiProvider.gemini), geminiBase);
      expect(whoIsInCostSentence(ApiProvider.openai), openaiBase);
      expect(whoIsInCostSentence(ApiProvider.meta), base);
      expect(whoIsInCostSentence(ApiProvider.deepgram), base);
    });

    test('nobody picked: just the sentence', () {
      expect(
        whoIsInCostLine(picked: const [], recordingSec: 600, model: gemini, provider: ApiProvider.gemini),
        '$geminiBase.',
      );
      final meta = AppConstants.transcriptionModels.firstWhere((m) => m.apiProvider == ApiProvider.meta).id;
      expect(whoIsInCostLine(picked: const [], recordingSec: 600, model: meta, provider: ApiProvider.meta), '$base.');
    });

    test('OpenAI: one reference clip per person (the longest, cut to 9.5 s) with every piece', () {
      final openai = AppConstants.transcriptionModels.firstWhere((m) => m.apiProvider == ApiProvider.openai).id;
      final sarah = _person('p1', 'Sarah', [8400, 9000, 6600]); // longest 9 s
      final mike = _person('p2', 'Mike', [12000]); // cut to 9.5 s
      final pieces = VoiceChunking.requestCount(3600, speechChunkSecondsFor(ApiProvider.openai), 0);
      final extra = pieces * (9.0 + 9.5);
      final want = ApiPricing.formatCost(ApiPricing.calculateTranscriptionCost(extra.ceil(), model: openai));
      expect(
        whoIsInCostLine(picked: [sarah, mike], recordingSec: 3600, model: openai, provider: ApiProvider.openai),
        '$openaiBase · about $want more',
      );
    });

    test('picked people (lead-in provider): the extra audio of every piece, priced through the model', () {
      final meta = AppConstants.transcriptionModels.firstWhere((m) => m.apiProvider == ApiProvider.meta).id;
      final sarah = _person('p1', 'Sarah', [8400, 9000, 6600]); // 24 s
      final lead = VoiceChunking.leadInSecondsFor([
        [8400, 9000, 6600],
      ]);
      final extra = VoiceChunking.extraAudioSeconds(3600, speechChunkSecondsFor(ApiProvider.meta), lead);
      expect(extra, greaterThan(0));
      final want = ApiPricing.formatCost(ApiPricing.calculateTranscriptionCost(extra.ceil(), model: meta));
      expect(
        whoIsInCostLine(picked: [sarah], recordingSec: 3600, model: meta, provider: ApiProvider.meta),
        '$base · about $want more',
      );
    });

    test('Gemini: the general-model request per piece (piece + clips), at Flash prices', () {
      final sarah = _person('p1', 'Sarah', [8400, 9000, 6600]); // 24 s
      // 3600 s in 1200 s pieces = 3 requests: (3600 + 3 × 24) s of audio at
      // 25 tokens/s + 3 × 200 prompt tokens in, 60 min × 1550 tokens out.
      final want = ApiPricing.formatCost(
          ApiPricing.calculateChatCost(AppConstants.geminiFlash, (3600 + 3 * 24) * 25 + 3 * 200, 60 * 1550));
      expect(
        whoIsInCostLine(picked: [sarah], recordingSec: 3600, model: gemini, provider: ApiProvider.gemini),
        '$geminiBase · about $want more',
      );
      expect(
        whoIsInCostLine(picked: [sarah], recordingSec: 0, model: gemini, provider: ApiProvider.gemini),
        '$geminiBase.',
        reason: 'length not known yet: no price',
      );
    });

    test('a model without a price says so', () {
      expect(
        whoIsInCostLine(
            picked: [_person('p1', 'Sarah', [5000])], recordingSec: 60, model: 'no-such-model', provider: ApiProvider.gemini),
        '$geminiBase · cost unknown',
      );
    });
  });

  group('stopRecordingAndTranscribe', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

    late AppDatabase db;
    late ProviderContainer container;
    late _SavingRecorder recorder;

    Future<void> setUpWith({bool auto = true, bool askPref = true, int people = 1}) async {
      SharedPreferences.setMockInitialValues({
        PrefKeys.dataUseConsent: true,
        PrefKeys.autoTranscribe: auto,
        PrefKeys.askWhoWasSpeaking: askPref,
        'auto_tag': false,
      });
      FlutterSecureStorage.setMockInitialValues({}); // no keys: a queued job can't send anything
      KeyHealth.resetForTest();
      db = AppDatabase.forTesting(NativeDatabase.memory());
      final repo = VoiceProfileRepository(db);
      for (final name in ['Sarah', 'Mike'].take(people)) {
        await repo.createPerson(name);
      }
      recorder = _SavingRecorder(db)
        ..seed(const HeadlessRecordingState(
          status: HeadlessRecordingStatus.recording,
          elapsed: Duration(seconds: 55),
          title: 'Recording Nov 20, 9:12 AM',
          folder: 'Work',
        ));
      container = ProviderContainer(overrides: [
        databaseProvider.overrideWithValue(db),
        headlessRecordingProvider.overrideWith((ref) => recorder),
      ]);
    }

    tearDown(() async {
      container.dispose();
      await db.close();
    });

    bool queued() => container.read(backgroundTranscriptionProvider).containsKey('rec-1');

    test('recorder Stop with profiles saved: saved, nothing queued, asks who was speaking', () async {
      await setUpWith();
      final r = await stopRecordingAndTranscribe(container.read, canAskPeople: true);
      expect(r.id, 'rec-1');
      expect(r.askPeople, isTrue);
      expect(r.transcribing, isFalse, reason: 'the toast says "Saved to Work", no "· transcribing"');
      expect(queued(), isFalse, reason: 'while the sheet is open the row reads "Not transcribed"');
      expect(recorder.state.lastEnd?.transcribing, isFalse);
    });

    test('widget / notification Stop (canAskPeople false): transcribes at once with nobody', () async {
      await setUpWith();
      final r = await stopRecordingAndTranscribe(container.read);
      expect(r.askPeople, isFalse);
      expect(r.transcribing, isTrue);
      expect(queued(), isTrue);
    });

    test('Ask who was speaking off: transcribes at once', () async {
      await setUpWith(askPref: false);
      final r = await stopRecordingAndTranscribe(container.read, canAskPeople: true);
      expect(r.askPeople, isFalse);
      expect(queued(), isTrue);
    });

    test('no profiles saved: transcribes at once', () async {
      await setUpWith(people: 0);
      final r = await stopRecordingAndTranscribe(container.read, canAskPeople: true);
      expect(r.askPeople, isFalse);
      expect(queued(), isTrue);
    });

    test('Auto-transcribe off: saved, nothing queued, nothing asked', () async {
      await setUpWith(auto: false);
      final r = await stopRecordingAndTranscribe(container.read, canAskPeople: true);
      expect(r.askPeople, isFalse);
      expect(r.transcribing, isFalse);
      expect(queued(), isFalse);
    });
  });

  group('"Who was speaking?" sheet', () {
    const names = ['Sarah', 'Mike', 'Emily', 'David', 'Chris'];

    Future<(ScreenHarness, String)> open(
      WidgetTester tester, {
      bool savedToast = false,
      bool gemini = false,
      HoloThemeId theme = HoloThemeId.light,
      bool narrowBigText = false,
    }) async {
      await loadAppFonts();
      if (narrowBigText) {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      }
      late String recId;
      final h = await ScreenHarness.pump(
        tester,
        theme: theme,
        online: false, // a started job parks as "Waiting for a connection"
        seedExtra: (db) async {
          final repo = VoiceProfileRepository(db);
          final ids = <String>[];
          for (final n in names) {
            ids.add((await repo.createPerson(n)).id);
          }
          recId = (await db.getAllRecordings()).first.id;
          await db.setVoicePick(recId, ids.take(4).toList());
        },
      );
      if (narrowBigText) tester.view.physicalSize = Size(320 * kDpr, kPhysical.height);
      // The demo's speech model is OpenAI's: 4 people at most.
      if (gemini) {
        await h.container.read(settingsProvider.notifier).setTranscriptionModel(AppConstants.transcriptionModelGemini);
        await h.settle(300);
      }
      final nav = h.router.routerDelegate.navigatorKey.currentContext!;
      // As the recorder's Stop does: the toast first, then the sheet.
      if (savedToast) {
        GlassToasts.of(nav).show('Saved to Default', kind: ToastKind.success, action: ToastAction('Open', () {}));
        await h.settle(300);
      }
      unawaited(showWhoWasSpeakingSheet(nav, recordingId: recId));
      await h.settle(900);
      return (h, recId);
    }

    Finder chip(String name) => find.ancestor(of: find.text(name), matching: find.byType(HoloPressable)).first;

    testWidgets('chips, last pick ticked, OpenAI cap; Skip starts the job with nobody', (tester) async {
      try {
        final (h, recId) = await open(tester);
        expect(find.text('Who was speaking?'), findsOneWidget);
        for (final n in names) {
          expect(find.text(n), findsOneWidget, reason: n);
        }
        expect(tester.widget<HoloPressable>(chip('Sarah')).selected, isTrue);
        expect(tester.widget<HoloPressable>(chip('Chris')).onTap, isNull, reason: 'a 5th person is off on OpenAI');
        expect(find.text('OpenAI takes at most 4 people'), findsOneWidget);
        expect(find.textContaining('Sends one short clip per person with each piece'), findsOneWidget);
        expect(find.text('Don’t ask again'), findsOneWidget);
        expect(find.text('Why?'), findsNothing, reason: '"Why?" is only for Gemini');
        expect(find.bySemanticsLabel('Why Gemini Flash costs more'), findsNothing);

        await h.tapText('Skip', settleMs: 900);
        expect(find.text('Who was speaking?'), findsNothing);
        expect(h.container.read(backgroundTranscriptionProvider).containsKey(recId), isTrue);
        final rec = await tester.runAsync(() => h.db.getRecording(recId));
        expect(VoicePick.decode(rec!.voicePick), isEmpty, reason: 'Skip = nobody');
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    // QA2: a ticked chip says "selected" to screen readers, as the folder chips do.
    testWidgets('a ticked chip reads as selected; an unticked one does not', (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        await open(tester);
        final on = tester.getSemantics(chip('Sarah'));
        expect(on, isSemantics(label: 'Sarah', value: 'selected', isSelected: true, hasSelectedState: true, isButton: true));
        final off = tester.getSemantics(chip('Chris'));
        expect(off, isSemantics(label: 'Chris', value: '', isSelected: false, hasSelectedState: true));
      } finally {
        await ScreenHarness.finish(tester);
        semantics.dispose();
      }
    });

    // Gemini names people through a second request to Flash: a "Why?" after
    // the cost line explains it in a step of the same tray.
    testWidgets('Gemini: "Why?" opens "Why Gemini Flash?"; Back and ← keep the picks', (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        final (h, _) = await open(tester, gemini: true);
        expect(find.textContaining('Asks Gemini Flash who’s speaking in each piece'), findsOneWidget);
        expect(find.text('OpenAI takes at most 4 people'), findsNothing);
        final why = find.bySemanticsLabel('Why Gemini Flash costs more');
        expect(why, findsOneWidget);
        expect(tester.getSemantics(why), isSemantics(label: 'Why Gemini Flash costs more', isButton: true));
        final whyBox = tester.getSize(find.ancestor(of: find.text('Why?'), matching: find.byType(HoloPressable)).first);
        expect(whyBox.height, greaterThanOrEqualTo(48));
        expect(whyBox.width, greaterThanOrEqualTo(48));

        // Change the pick: Sarah off, Chris on (no cap on Gemini).
        await h.tap(chip('Sarah'), settleMs: 300);
        await h.tap(chip('Chris'), settleMs: 300);
        bool on(String n) => tester.widget<HoloPressable>(chip(n)).selected!;
        expect([on('Sarah'), on('Mike'), on('Chris')], [false, true, true]);

        await h.tapText('Why?', settleMs: 900);
        expect(find.text('Why Gemini Flash?'), findsOneWidget);
        expect(find.textContaining('up to about a third of the words'), findsOneWidget);
        expect(find.textContaining('97–100% of words got the right name'), findsOneWidget);
        expect(find.text('Who was speaking?'), findsNothing);

        await h.tapText('Back', settleMs: 900);
        expect(find.text('Who was speaking?'), findsOneWidget);
        expect([on('Sarah'), on('Mike'), on('Chris')], [false, true, true], reason: 'Back keeps the picks');

        // The header ← does the same.
        await h.tapText('Why?', settleMs: 900);
        expect(find.text('Why Gemini Flash?'), findsOneWidget);
        await h.tap(find.byWidgetPredicate((w) => w is HoloRoundButton && w.semanticLabel == 'Back'), settleMs: 900);
        expect(find.text('Who was speaking?'), findsOneWidget);
        expect([on('Sarah'), on('Mike'), on('Chris')], [false, true, true], reason: '← keeps the picks');
      } finally {
        await ScreenHarness.finish(tester);
        semantics.dispose();
      }
    });

    for (final theme in HoloThemeId.values) {
      testWidgets('Gemini "Why?" and its step fit at 320 dp, 2.0x text (${theme.name})', (tester) async {
        try {
          final (h, _) = await open(tester, gemini: true, theme: theme, narrowBigText: true);
          expect(tester.takeException(), isNull, reason: 'Who was speaking?');
          await tester.ensureVisible(find.text('Why?'));
          await h.settle(300);
          final r = tester.getRect(find.text('Why?'));
          expect(r.right, lessThanOrEqualTo(320.5));
          await h.tapText('Why?', settleMs: 900);
          expect(find.text('Why Gemini Flash?'), findsOneWidget);
          expect(tester.takeException(), isNull, reason: 'Why Gemini Flash?');
          await h.tapText('Back', settleMs: 900);
          expect(find.text('Who was speaking?'), findsOneWidget);
          expect(tester.takeException(), isNull);
        } finally {
          await ScreenHarness.finish(tester);
        }
      });
    }

    testWidgets('the "Saved to …" toast from Stop sits above the sheet, not over its buttons', (tester) async {
      try {
        await open(tester, savedToast: true);
        expect(find.text('Who was speaking?'), findsOneWidget);
        final toast = tester.getRect(find.text('Saved to Default'));
        final title = tester.getRect(find.text('Who was speaking?'));
        for (final b in ['Skip', 'Transcribe']) {
          expect(toast.overlaps(tester.getRect(find.text(b))), isFalse, reason: b);
        }
        expect(toast.bottom, lessThan(title.top), reason: 'above the sheet');
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    testWidgets('Don’t ask again: switch off, toast with Undo, the job still starts', (tester) async {
      try {
        final (h, recId) = await open(tester);
        await h.tapText('Don’t ask again', settleMs: 900);
        expect(h.container.read(settingsProvider).valueOrNull?.askWhoWasSpeaking, isFalse);
        expect(find.text('holo won’t ask again'), findsOneWidget);
        expect(find.text('Turn it back on with Ask who was speaking in Settings › Models & defaults'), findsOneWidget);
        expect(h.container.read(backgroundTranscriptionProvider).containsKey(recId), isTrue);
        await h.tapText('Undo', settleMs: 600);
        expect(h.container.read(settingsProvider).valueOrNull?.askWhoWasSpeaking, isTrue);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });
  });
}
