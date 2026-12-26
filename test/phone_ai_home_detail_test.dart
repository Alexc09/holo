// 1.1.8, phone AI on the recording page (the Home half is
// phone_ai_home_test.dart):
// - what a recording's usage rows say (made on the phone, Free, a cloud run
//   after it);
// - the line over a phone transcript, the Transcribe card for phone speech
//   and for speech models not on the phone, the language-miss card;
// - the cost sheet's Free rows; ⋮ › Transcribe again uses the Speech to text
//   pick (no "where it runs" tray), and a phone pick not on the phone toasts
//   with Download;
// - a phone transcript whose speaker detection failed says so;
// - the cloud lock, and summaries on the phone on the Summary tab (offer, Download
//   when the tags model isn't on the phone, Part N of M with Cancel, a
//   failure with its reason, Dismiss);
// - a cloud user's recording page is as in 1.1.7;
// - the new cards at 2.0 text and 320 dp.
// No model runs. Names: common American first names only (user rule).
import 'dart:convert';
import 'dart:ffi' show Abi;

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:holo/core/config/app_text.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/local_ai/local_model_store.dart' show vadPackId;
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/services/local_llm_channel.dart' show LocalLlmException;
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/local_ai/providers/ai_place.dart' show AiPlaceNotifier, cloudKeyReadyProvider, summaryAiLockProvider;
import 'package:holo/features/local_ai/providers/local_models_provider.dart';
import 'package:holo/features/transcription/providers/phone_ai_view.dart';
import 'package:holo/features/transcription/screens/phone_ai_actions.dart' show phoneSpeechMissingToast;
import 'package:holo/features/transcription/services/rough_notes_manager.dart';
import 'package:holo/features/transcription/widgets/summarize_tray.dart';
import 'package:holo/features/transcription/providers/transcription_provider.dart';
import 'package:holo/core/local_ai/phone_ai_support.dart';
import 'package:holo/features/transcription/services/summary_service.dart';
import 'package:holo/features/transcription/services/transcription_service.dart';
import 'package:holo/features/transcription/widgets/cloud_lock.dart';
import 'package:holo/features/transcription/widgets/local_recording_notes.dart';
import 'package:holo/features/transcription/widgets/recording_trays.dart';
import 'package:holo/features/transcription/widgets/summary_tab.dart';
import 'package:holo/features/transcription/widgets/transcript_states.dart';
import 'package:holo/features/transcription/widgets/transcription_progress_indicator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visibility_detector/visibility_detector.dart';

import 'screens/harness.dart';
import 'support/platform_mocks.dart';

const _phone = AppConstants.transcriptionModelLocal;

UsageLog _log(int id, String op, String model, double cost) => UsageLog(
      id: id,
      operationType: op,
      model: model,
      provider: 'x',
      inputTokens: 0,
      outputTokens: 0,
      audioDurationSeconds: 0,
      costUsd: cost,
      recordingId: 'r',
      createdAt: DateTime(2026, 11, 15, 10, id),
    );

/// The phone models frozen at a state; records Download taps.
class _FakeModels extends StateNotifier<LocalModelsState> implements LocalModelsNotifier {
  _FakeModels(super.state);
  final calls = <String>[];

  @override
  Future<void> download(Iterable<PhoneModelPack> models) async => calls.add('download:${models.map((p) => p.id).join(',')}');

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

PhoneModelPack _pack(String id) => phoneModelFacts.pack(id)!;
final _lfm = phoneModelFacts.pack('lfm25_12b')!;
final _qwen = phoneModelFacts.defaultTextPack!;

LocalModelsState _models({Set<String>? ready, Map<String, LocalModelStatus> jobs = const {}}) => LocalModelsState(
      catalog: phoneModelFacts.packs,
      loaded: true,
      readyPacks: ready ?? {for (final p in phoneModelFacts.packs) p.id},
      jobs: jobs,
    );

/// A rough-notes job whose runs a test sets; records Start / Cancel / Dismiss.
class _FakeRough extends RoughNotesManager {
  _FakeRough(super.ref);
  final calls = <String>[];
  void put(Map<String, RoughNotesTask> tasks) => state = tasks;

  @override
  Future<void> start(String recordingId, {String? model}) async => calls.add('start:$recordingId');

  @override
  void cancel(String recordingId) => calls.add('cancel:$recordingId');

  @override
  void dismiss(String recordingId) => calls.add('dismiss:$recordingId');
}

/// [child] in a light-themed app at [width] and [textScale]; any route
/// pushed (Settings › Local inference) lands on an empty page.
Widget _app(Widget child, {double width = 360, double textScale = 1, List<Override> overrides = const []}) {
  Widget page(BuildContext context) => MediaQuery(
        data: MediaQueryData(size: Size(width, 800), textScaler: TextScaler.linear(textScale)),
        child: Scaffold(body: Center(child: SizedBox(width: width, child: SingleChildScrollView(child: child)))),
      );
  return ProviderScope(
    overrides: overrides,
    child: MaterialApp.router(
      theme: AppTheme.fromMode(HoloThemeId.light),
      routerConfig: GoRouter(
        routes: [GoRoute(path: '/', builder: (context, _) => page(context))],
        errorBuilder: (_, _) => const SizedBox(),
      ),
    ),
  );
}

final _transcript = Transcript(
  id: 't',
  recordingId: 'r',
  fullText: 'Emily: We ship on Friday.',
  createdAt: DateTime(2026, 11, 15),
  summaryStatus: SummaryStatus.idle,
);

final _segments = [
  TranscriptSegment(
    id: 1,
    transcriptId: 't',
    speakerId: 'A',
    speakerLabel: 'Emily',
    segmentText: 'We ship on Friday, and James writes the notes.',
    startMs: 0,
    endMs: 4000,
    orderIndex: 0,
  ),
];

Widget _summary({Transcript? transcript, String recordingId = 'r'}) => SummaryTab(
      transcript: transcript ?? _transcript,
      segments: _segments,
      hasTranscript: true,
      isTranscribing: false,
      task: null,
      models: const [],
      onGenerate: () {},
      onAskFollowUp: () {},
      recordingId: recordingId,
    );

/// The Summary tab with AI on this phone only and no key ([lock]), the
/// models in [models] and the rough-notes job [rough].
List<Override> _summaryOverrides(_FakeRough Function(Ref) rough,
        {CloudAiLock lock = CloudAiLock.needsKey, LocalModelsState? models}) =>
    [
      cloudAiLockProvider.overrideWithValue(lock),
      summaryAiLockProvider.overrideWithValue(lock),
      localModelsProvider.overrideWith((ref) => _FakeModels(models ?? _models())),
      roughNotesProvider.overrideWith(rough),
    ];

/// r1 ("Weekly product sync") transcribed on the phone: its demo usage rows
/// go, a phone transcription row (and a phone tagging row) comes.
Future<void> Function(AppDatabase) _r1OnPhone({bool miss = false, bool noSpeakers = false, bool phonePick = false}) =>
    (db) async {
      await (db.delete(db.usageLogs)..where((t) => t.recordingId.equals('r1'))).go();
      for (final (op, model) in [('transcription', _phone), ('tagging', AppConstants.tagModelLocal)]) {
        await db.insertUsageLog(UsageLogsCompanion.insert(
          operationType: op,
          model: model,
          provider: 'local',
          costUsd: 0,
          recordingId: const Value('r1'),
        ));
      }
      final prefs = await SharedPreferences.getInstance();
      final notes = [if (miss) 'littleSpeech', if (noSpeakers) 'speakersMissed'];
      if (notes.isNotEmpty) {
        await prefs.setString(PrefKeys.localRecordingNotes, jsonEncode({'r1': notes}));
      }
      // Speech to text picks the phone's model (Settings › Models & defaults).
      if (phonePick) await prefs.setString(PrefKeys.defaultTranscriptionModel, _phone);
    };

List<Override> _phoneOverrides(AiPlace place, {bool keyReady = true}) => [
      aiPlaceProvider.overrideWith((ref) => AiPlaceNotifier.fixed(place)),
      cloudKeyReadyProvider.overrideWithValue(keyReady),
      localModelsProvider.overrideWith((ref) => _FakeModels(_models())),
    ];

void main() {
  setUpAll(loadAppFonts);
  setUp(mockStorage);
  tearDown(KeyHealth.resetForTest);

  group('what the usage rows say', () {
    test('phone transcript and tags: Free; a cloud run after it names the cloud model', () {
      final phone = RecordingPhoneWork.fromLogs([
        _log(1, 'transcription', _phone, 0),
        _log(2, 'tagging', AppConstants.tagModelLocal, 0),
        _log(3, 'summary', 'gemini-3.5-flash', 0.04),
      ]);
      expect((phone.transcribedOnPhone, phone.transcriptionFree, phone.taggingFree, phone.cloudAfterPhone),
          (true, true, true, null));

      final cloud = RecordingPhoneWork.fromLogs([
        _log(1, 'transcription', _phone, 0),
        _log(2, 'transcription', AppConstants.transcriptionModelGemini, 0.012),
      ]);
      expect((cloud.transcribedOnPhone, cloud.transcriptionFree), (false, false));
      expect(cloud.cloudAfterPhone, (model: AppConstants.transcriptionModelGemini, cost: 0.012));

      // Cloud first, then the phone: the line says the phone, the sheet keeps the paid amount.
      final back = RecordingPhoneWork.fromLogs([
        _log(1, 'transcription', AppConstants.transcriptionModelGemini, 0.012),
        _log(2, 'transcription', _phone, 0),
      ]);
      expect((back.transcribedOnPhone, back.transcriptionFree, back.cloudAfterPhone), (true, false, null));

      expect(RecordingPhoneWork.fromLogs([_log(1, 'transcription', AppConstants.transcriptionModelGemini, 0.01)]),
          RecordingPhoneWork.none);
    });

    test('the model names come from phone_models.json', () {
      expect(localTextModelName(), _qwen.name);
      expect(localTextModelName(AppConstants.tagModelLocal), _lfm.name);
      // The Tagging row names the model the tags ran with.
      expect(
          phoneCostRowsOf(
              const RecordingPhoneWork(transcriptionFree: true, taggingFree: true, taggingModel: AppConstants.tagModelLocal),
              'X-ASR'),
          (transcription: 'X-ASR · on this phone', tagging: '${_lfm.name} · on this phone'));
      expect(
          phoneCostRowsOf(
              const RecordingPhoneWork(taggingFree: true, taggingModel: AppConstants.tagModelQwen), 'X-ASR'),
          (transcription: null, tagging: '${_qwen.name} · on this phone'));
      expect(phoneCostRowsOf(RecordingPhoneWork.none, 'X-ASR'), noPhoneCostRows);
    });
  });

  group('cards and trays', () {
    testWidgets('Transcribe card for phone speech: free, nothing uploaded, no key', (tester) async {
      await tester.pumpWidget(_app(TranscribeCta(
        providerLabel: 'Google',
        modelLabel: 'Gemini 3.5 Transcribe',
        estimate: null,
        onTranscribe: () {},
        phoneModel: 'X-ASR',
      )));
      expect(
          find.text('Turn the audio into text with X-ASR, with who said what. '
              'Free: runs on this phone, and nothing is uploaded.'),
          findsOneWidget);
      expect(find.bySemanticsLabel('On this phone · free'), findsOneWidget);
      expect(find.textContaining('key'), findsNothing);
    });

    testWidgets('a job on the phone says so while it runs; a cloud job as before', (tester) async {
      Future<void> pump(bool onDevice) => tester.pumpWidget(_app(TranscriptionProgressIndicator(
            progress: TranscriptionProgress(phase: TranscriptionPhase.processing, progress: .4, onDevice: onDevice),
            elapsed: const Duration(seconds: 12),
          )));
      await pump(true);
      expect(find.text(TranscriptionProgressIndicator.phoneLabel), findsOneWidget);
      await pump(false);
      expect(find.text('Transcribing'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a job waiting for a stopped one says so instead', (tester) async {
      await tester.pumpWidget(_app(const TranscriptionProgressIndicator(
        progress: TranscriptionProgress(
            phase: TranscriptionPhase.processing, progress: 0, onDevice: true, isWaitingForStopped: true),
      )));
      expect(find.text('Finishing the stopped transcription first…'), findsOneWidget);
      expect(find.text(TranscriptionProgressIndicator.phoneLabel), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the phone couldn’t understand it: cloud with its estimate, or add a key; Get SenseVoice', (tester) async {
      var cloud = 0, sense = 0;
      Future<void> pump(bool needsKey, {bool senseVoice = true}) => tester.pumpWidget(_app(LanguageMissCard(
            cloudLine: 'Gemini 3.5 Transcribe · less than \$0.01',
            needsKey: needsKey,
            onCloud: (_) => cloud++,
            onGetSenseVoice: senseVoice ? () => sense++ : null,
          )));
      await pump(false);
      expect(find.text(LanguageMissCard.title), findsOneWidget);
      expect(find.text('Gemini 3.5 Transcribe · less than \$0.01'), findsOneWidget);
      await tester.tap(find.text('Re-transcribe in the cloud'));
      await tester.tap(find.text('Get SenseVoice'));
      expect((cloud, sense), (1, 1));

      await pump(true, senseVoice: false);
      expect(find.text('Add a key to re-transcribe'), findsOneWidget);
      expect(find.text('Get SenseVoice'), findsNothing);

      // AI on this phone only: never the cloud.
      await tester.pumpWidget(_app(LanguageMissCard(onGetSenseVoice: () {}, onChangePlace: () {})));
      expect(find.text('Re-transcribe in the cloud'), findsNothing);
      expect(find.text(LanguageMissCard.phoneOnlyNote), findsOneWidget);
      expect(find.text('Change where AI runs'), findsOneWidget);
    });

    testWidgets('cost sheet: phone jobs read Free with the model; the footnote says what was charged', (tester) async {
      Future<void> pump(Map<String, double> by) => tester.pumpWidget(_app(CostBreakdown(
            byOperation: by,
            onSeeAll: () {},
            phone: (transcription: 'X-ASR · on this phone', tagging: 'LFM2.5 1.2B · on this phone'),
          )));
      await pump(const {'transcription': 0, 'tagging': 0});
      expect(find.text('Free'), findsNWidgets(2));
      expect(find.text('X-ASR · on this phone'), findsOneWidget);
      expect(find.text('LFM2.5 1.2B · on this phone'), findsOneWidget);
      expect(find.text('Made on this phone, so nothing was charged.'), findsOneWidget);
      expect(find.text('\$0.00'), findsNWidgets(3), reason: 'Summary, Chat and Total');

      await pump(const {'transcription': 0, 'summary': 0.05, 'tagging': 0});
      expect(find.text('Work on this phone is free. The rest is charged by each provider to your own key.'), findsOneWidget);

      // Nothing made on the phone: as before.
      await tester.pumpWidget(_app(CostBreakdown(byOperation: const {'summary': 0.05}, onSeeAll: () {})));
      expect(find.text('Free'), findsNothing);
      expect(find.text('Charged by each provider to your own key.'), findsOneWidget);
    });

    testWidgets('cloud lock: Add key or Change where AI runs; key saved but phone only: just the change', (tester) async {
      final taps = <String>[];
      Widget card(bool phoneOnly) => _app(CloudLockCard(
            ask: false,
            phoneOnly: phoneOnly,
            onAddKey: (_) => taps.add('key'),
            onChangePlace: () => taps.add('place'),
          ));
      await tester.pumpWidget(card(false));
      expect(find.text(CloudLockCard.summaryTitle), findsOneWidget);
      expect(find.text(CloudLockCard.body), findsOneWidget);
      await tester.tap(find.text('Add key'));
      await tester.tap(find.text('Change where AI runs'));
      expect(taps, ['key', 'place']);

      await tester.pumpWidget(card(true));
      expect(find.text(CloudLockCard.phoneOnlyBody), findsOneWidget);
      expect(find.text('Add key'), findsNothing);
      expect(find.text('Change where AI runs'), findsOneWidget);
    });
  });

  group('a summary written on the phone, on the Summary tab', () {
    setUp(() => VisibilityDetectorController.instance.updateInterval = Duration.zero);

    testWidgets('no key for the Summaries model: the offer names it, Generate summary starts the job; a cloud user sees Generate summary', (tester) async {
      late _FakeRough rough;
      await tester.pumpWidget(_app(_summary(), overrides: _summaryOverrides((ref) => rough = _FakeRough(ref))));
      await tester.pump();
      expect(find.text('Summarize on this phone'), findsOneWidget);
      expect(find.textContaining('No Google Gemini key yet, so the phone can write the summary'), findsOneWidget);
      expect(find.text('Add key'), findsOneWidget);
      expect(find.textContaining('ough notes'), findsNothing);
      await tester.tap(find.text('Generate summary'));
      expect(rough.calls, ['start:r']);

      // In the cloud: the 1.1.7 card (a fresh scope: overrides don't swap).
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_app(_summary(),
          overrides: _summaryOverrides((ref) => _FakeRough(ref), lock: CloudAiLock.open)));
      await tester.pump();
      expect(find.text('Generate summary'), findsOneWidget);
      expect(find.text('Summarize on this phone'), findsNothing);
    });

    testWidgets('the tags model isn’t on the phone: the offer names it and Downloads it', (tester) async {
      final models = _FakeModels(_models(ready: {vadPackId, _pack('xasr').id}));
      await tester.pumpWidget(_app(_summary(), overrides: [
        ..._summaryOverrides((ref) => _FakeRough(ref)),
        localModelsProvider.overrideWith((ref) => models),
      ]));
      await tester.pump();
      expect(find.textContaining('Summaries on this phone need ${_qwen.name}'), findsOneWidget);
      expect(find.text('Generate summary'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('rough-download')));
      await tester.pump();
      expect(models.calls, ['download:${_qwen.id}']);
      // Leaves for Settings › Local inference; drain the route push.
      await tester.pumpAndSettle();
    });

    testWidgets('a run: Part N of M, Stop summarizing; a failure says why (the tags model by name), Try again', (tester) async {
      late _FakeRough rough;
      await tester.pumpWidget(_app(_summary(), overrides: _summaryOverrides((ref) => rough = _FakeRough(ref))));
      final task = RoughNotesTask('r')
        ..part = 3
        ..parts = 9;
      rough.put({'r': task});
      await tester.pump();
      expect(find.text('Writing your summary'), findsOneWidget);
      expect(find.textContaining('Part 3 of 9 · '), findsOneWidget);
      await tester.tap(find.text('Stop summarizing'));
      expect(rough.calls, ['cancel:r']);

      task
        ..done = true
        ..error = LocalLlmException.notDownloadedMessage;
      rough.put({'r': task});
      await tester.pump();
      expect(find.textContaining(LocalLlmException.notDownloadedMessage), findsNothing,
          reason: 'the phone’s line says "tags model"; the summary names the model it needs');
      expect(find.textContaining('Summaries on this phone need ${_qwen.name}'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      task.stopwatch.stop();
    });

    testWidgets('Stop summarizing fits whole at 320 dp with 200 % text', (tester) async {
      tester.view.devicePixelRatio = 3;
      tester.view.physicalSize = const Size(960, 2100);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      late _FakeRough rough;
      await tester.pumpWidget(_app(_summary(), overrides: _summaryOverrides((ref) => rough = _FakeRough(ref))));
      final task = RoughNotesTask('r')
        ..part = 3
        ..parts = 9;
      rough.put({'r': task});
      await tester.pump();
      expect(tester.takeException(), isNull);
      final label = tester.renderObject<RenderParagraph>(find.text('Stop summarizing'));
      expect(label.didExceedMaxLines, isFalse);
      expect(tester.getRect(find.text('Stop summarizing')).right, lessThanOrEqualTo(320));
      task.stopwatch.stop();
    });

    testWidgets('a saved phone summary (as 1.1.8 builds saved rough notes): Summary with the one line, Regenerate; a failed rewrite can be dismissed', (tester) async {
      late _FakeRough rough;
      final saved = _transcript.copyWith(
        summary: const Value('Emily ships on Friday.'),
        summaryJson: Value(const StructuredSummary(overview: 'Emily ships on Friday.', points: ['James writes the notes.'])
            .toJsonString()),
        summaryModel: const Value(AppConstants.roughNotesModelLocal),
      );
      await tester.pumpWidget(_app(_summary(transcript: saved), overrides: _summaryOverrides((ref) => rough = _FakeRough(ref))));
      await tester.pump();
      expect(find.text('Summary'), findsOneWidget);
      expect(find.text('Written on this phone · ${_lfm.name}'), findsOneWidget);
      expect(find.text('Key points'), findsOneWidget);
      expect(find.text('James writes the notes.'), findsOneWidget);
      expect(find.textContaining('ough notes'), findsNothing);
      expect(find.text('Copy'), findsOneWidget);
      // No cloud key: Regenerate writes it on the phone again.
      await tester.tap(find.text('Regenerate'));
      expect(rough.calls, ['start:r']);

      rough.put({'r': RoughNotesTask('r')..done = true..error = roughNotesFailedMessage});
      await tester.pump();
      expect(find.text('Rewrite didn’t finish · Something went wrong on the phone. Showing the previous summary.'),
          findsOneWidget);
      await tester.tap(find.text('Dismiss'));
      expect(rough.calls, ['start:r', 'dismiss:r']);
    });

    testWidgets('in the cloud, a phone summary shows the same way and Regenerate opens the Summarize path', (tester) async {
      var generated = 0;
      final saved = _transcript.copyWith(
        summary: const Value('Emily ships on Friday.'),
        summaryJson: Value(const StructuredSummary(overview: 'Emily ships on Friday.', points: ['James writes the notes.'])
            .toJsonString()),
        summaryModel: const Value(AppConstants.roughNotesModelLocal),
      );
      await tester.pumpWidget(_app(
          SummaryTab(
            transcript: saved,
            segments: _segments,
            hasTranscript: true,
            isTranscribing: false,
            task: null,
            models: const [],
            onGenerate: () => generated++,
            onAskFollowUp: () {},
            recordingId: 'r',
          ),
          overrides: _summaryOverrides((ref) => _FakeRough(ref), lock: CloudAiLock.open)));
      await tester.pump();
      expect(find.text('Written on this phone · ${_lfm.name}'), findsOneWidget);
      await tester.tap(find.text('Regenerate'));
      expect(generated, 1);
    });

    testWidgets('a phone summary picked in the cloud that failed: the failed card, Retry runs it again', (tester) async {
      late _FakeRough rough;
      await tester.pumpWidget(_app(_summary(),
          overrides: _summaryOverrides((ref) => rough = _FakeRough(ref), lock: CloudAiLock.open)));
      rough.put({'r': RoughNotesTask('r')..done = true..error = roughNotesFailedMessage});
      await tester.pump();
      expect(find.text('The summary didn’t finish'), findsOneWidget);
      await tester.tap(find.text('Retry'));
      expect(rough.calls, ['start:r']);
    });

    testWidgets('the Summarize tray lists the phone’s model; picked, Summarize · Free writes it on the phone', (tester) async {
      late _FakeRough rough;
      final data = TranscriptData(transcript: _transcript, segments: _segments);
      await tester.pumpWidget(_app(
          Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () => showSummarizeTray(context, ref, recordingId: 'r', data: data),
              child: const Text('open'),
            ),
          ),
          overrides: [
            ..._summaryOverrides((ref) => rough = _FakeRough(ref), lock: CloudAiLock.open),
            phoneAiSupportProvider.overrideWith((ref) async => true),
            // Both allows it as is; In the cloud it asks "Switch to Both?"
            // first (summarize_phone_pick_test).
            aiPlaceProvider.overrideWith((ref) => AiPlaceNotifier.fixed(AiPlace.both)),
          ]));
      await tester.pump();
      await tester.tap(find.text('open'));
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      final row = find.text('${_lfm.name} · on this phone');
      expect(row, findsOneWidget);
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pump();
      expect(find.text('Next'), findsNothing, reason: 'no style or cost step for the phone');
      await tester.tap(find.byKey(const ValueKey('summarize-phone')));
      await tester.pump();
      expect(rough.calls, ['start:r']);
      await tester.pumpAndSettle();
    });

    testWidgets('the new cards fit at 2.0× text on a 320 dp phone', (tester) async {
      for (final w in <Widget>[
        _summary(),
        CloudLockCard(ask: true, phoneOnly: false, onAddKey: (_) {}, onChangePlace: () {}),
        LanguageMissCard(cloudLine: 'Gemini 3.5 Transcribe · less than \$0.01', onCloud: (_) {}, onGetSenseVoice: () {}),
        const PhoneSpeechMissingCard(line: 'X-ASR is downloading · 42%. Transcribe once it’s on this phone: it’s free.', busy: true, onTap: _noop),
        TranscribeCta(providerLabel: 'Google', modelLabel: 'Gemini', estimate: null, onTranscribe: () {}, phoneModel: 'X-ASR'),
        CostBreakdown(
            byOperation: const {'summary': 0.05},
            onSeeAll: () {},
            phone: (transcription: 'X-ASR · on this phone', tagging: 'LFM2.5 1.2B · on this phone')),
      ]) {
        await tester.pumpWidget(_app(w, width: 320, textScale: 2, overrides: _summaryOverrides((ref) => _FakeRough(ref))));
        await tester.pump();
        expect(tester.takeException(), isNull, reason: '${w.runtimeType}');
      }
    });
  });

  group('recording page', () {
    Future<ScreenHarness> open(WidgetTester tester, String id, RecordingTab tab,
        {Future<void> Function(AppDatabase)? seed, List<Override> overrides = const []}) async {
      final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, seedExtra: seed, overrides: overrides);
      h.router.push(HoloRoutes.transcript(id, tab: tab));
      await h.settle(1400);
      return h;
    }

    testWidgets('a phone transcript: "X-ASR · on this phone · Free" over it', (tester) async {
      try {
        await open(tester, 'r1', RecordingTab.transcript, seed: _r1OnPhone(), overrides: _phoneOverrides(AiPlace.both));
        expect(find.bySemanticsLabel('X-ASR · on this phone, free'), findsOneWidget);
        expect(find.text(LanguageMissCard.title), findsNothing);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    testWidgets('speaker detection failed on the phone: the transcript says why it has one speaker', (tester) async {
      try {
        await open(tester, 'r1', RecordingTab.transcript,
            seed: _r1OnPhone(noSpeakers: true), overrides: _phoneOverrides(AiPlace.both));
        expect(find.bySemanticsLabel('X-ASR · on this phone, free'), findsOneWidget);
        expect(find.text(AppText.phoneSpeakersMissed), findsOneWidget);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    testWidgets('the picked people couldn’t be looked for: a cloud transcript says names may be missing', (tester) async {
      try {
        await open(tester, 'r1', RecordingTab.transcript, seed: (db) async {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(PrefKeys.localRecordingNotes, jsonEncode({'r1': ['voicesMissed']}));
          // One speaker without a name is enough.
          final t = (await db.getTranscriptForRecording('r1'))!;
          final line = (await db.getSegments(t.id)).last;
          await (db.update(db.transcriptSegments)..where((s) => s.id.equals(line.id)))
              .write(const TranscriptSegmentsCompanion(speakerId: Value('B'), speakerLabel: Value('B')));
        });
        expect(find.text(AppText.voiceNamesMissed), findsOneWidget);
        expect(find.bySemanticsLabel('X-ASR · on this phone, free'), findsNothing);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    testWidgets('…and once every speaker has a name, that line goes', (tester) async {
      try {
        await open(tester, 'r1', RecordingTab.transcript, seed: (db) async {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(PrefKeys.localRecordingNotes, jsonEncode({'r1': ['voicesMissed']}));
          await db.update(db.transcriptSegments).write(const TranscriptSegmentsCompanion(speakerLabel: Value('Emma')));
        });
        expect(find.text(AppText.voiceNamesMissed), findsNothing);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    group('⋮ › Transcribe again with the phone picked for Speech to text', () {
      setUp(() => PhoneAiSupport.instance =
          PhoneAiSupport(isAndroid: () => true, abi: () => Abi.androidArm64, androidSdk: () async => 34));
      tearDown(() => PhoneAiSupport.instance = const PhoneAiSupport());

      Future<void> transcribeAgain(ScreenHarness h) async {
        await h.tap(find.bySemanticsLabel('More'), settleMs: 400);
        await h.tap(find.text('Transcribe again').last, settleMs: 1200);
      }

      testWidgets('models on the phone: straight to Transcribe again?, no "where it runs" question', (tester) async {
        try {
          final h = await open(tester, 'r1', RecordingTab.transcript,
              seed: _r1OnPhone(phonePick: true), overrides: _phoneOverrides(AiPlace.both));
          await transcribeAgain(h);
          expect(find.text(AppText.transcribeAgainTitle), findsOneWidget);
          expect(find.textContaining('Pick where it runs'), findsNothing);
          expect(find.textContaining('In the cloud ·'), findsNothing);
          expect(find.text(phoneSpeechMissingToast), findsNothing);
        } finally {
          await ScreenHarness.finish(tester);
        }
      });

      testWidgets('the phone model isn’t on the phone: a toast says so, with Download; nothing asked', (tester) async {
        try {
          final h = await open(tester, 'r1', RecordingTab.transcript, seed: _r1OnPhone(phonePick: true), overrides: [
            ..._phoneOverrides(AiPlace.both),
            localModelsProvider.overrideWith((ref) => _FakeModels(_models(ready: {_lfm.id}))),
          ]);
          await transcribeAgain(h);
          expect(find.text(phoneSpeechMissingToast), findsOneWidget);
          expect(find.text('Download'), findsWidgets);
          expect(find.text(AppText.transcribeAgainTitle), findsNothing);
        } finally {
          await ScreenHarness.finish(tester);
        }
      });
    });

    testWidgets('a language the phone doesn’t know: the card over the lines it heard', (tester) async {
      try {
        await open(tester, 'r1', RecordingTab.transcript,
            seed: _r1OnPhone(miss: true), overrides: _phoneOverrides(AiPlace.both));
        expect(find.text(LanguageMissCard.title), findsOneWidget);
        expect(find.textContaining('Gemini Transcribe 1 · '), findsOneWidget);
        expect(find.bySemanticsLabel('X-ASR · on this phone, free'), findsNothing);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    group('while the phone writes the summary', () {
      late _FakeRough rough;
      List<Override> overrides() => [
            ..._phoneOverrides(AiPlace.both),
            roughNotesProvider.overrideWith((ref) => rough = _FakeRough(ref)),
            // A provider whose key the demo has.
            cloudSpeechModelProvider.overrideWith((ref) async => AppConstants.transcriptionModelMuse),
          ];
      void run() => rough.put({'r1': RoughNotesTask('r1')});

      testWidgets('⋮ has no Transcribe again and the cloud button is off; Stop summarizing stays', (tester) async {
        try {
          final h = await open(tester, 'r1', RecordingTab.transcript, seed: _r1OnPhone(miss: true), overrides: overrides());
          HoloPrimaryButton cloud() => tester.widget(find.widgetWithText(HoloPrimaryButton, 'Re-transcribe in the cloud'));
          expect(cloud().onTap, isNotNull);
          run();
          await h.settle(400);
          expect(find.text(LanguageMissCard.title), findsOneWidget);
          expect(cloud().onTap, isNull);
          expect(find.text(LanguageMissCard.phoneOnlyNote), findsNothing);
          await h.tap(find.bySemanticsLabel('More'), settleMs: 400);
          expect(find.text('Details and cost'), findsOneWidget);
          expect(find.text('Transcribe again'), findsNothing);
          h.router.pop();
          await h.settle(400);
          h.router.pushReplacement(HoloRoutes.transcript('r1', tab: RecordingTab.summary));
          await h.settle(1400);
          expect(find.text(AppText.stopSummarizing), findsOneWidget);
          rough.put(const {}); // its stopwatch line stops
          await h.settle(400);
        } finally {
          await ScreenHarness.finish(tester);
        }
      });

      for (final (from, button) in [('⋮', null), ('the card', 'Re-transcribe in the cloud')]) {
        testWidgets('started while the dialog of $from is open: it is stopped before the reset', (tester) async {
          try {
            final h = await open(tester, 'r1', RecordingTab.transcript,
                seed: _r1OnPhone(miss: true), overrides: overrides());
            if (button == null) {
              await h.tap(find.bySemanticsLabel('More'), settleMs: 400);
              await h.tap(find.text('Transcribe again').last, settleMs: 1200);
            } else {
              await h.tap(find.text(button), settleMs: 1200);
            }
            run();
            await h.settle(400);
            await h.tap(find.text(AppText.transcribeOnly), settleMs: 1200);
            expect(rough.calls, ['cancel:r1']);
            rough.put(const {});
            await h.settle(400);
          } finally {
            await ScreenHarness.finish(tester);
          }
        });
      }
    });

    testWidgets('no speech at all on the phone: No speech found, not the language card (QA 1.1.8 Bug 7)', (tester) async {
      try {
        await open(tester, 'r1', RecordingTab.transcript, seed: (db) async {
          await _r1OnPhone(miss: true)(db);
          final t = await db.getTranscriptForRecording('r1');
          await (db.delete(db.transcriptSegments)..where((s) => s.transcriptId.equals(t!.id))).go();
          await (db.update(db.transcripts)..where((x) => x.id.equals(t!.id))).write(const TranscriptsCompanion(
              fullText: Value(' '), summary: Value(null), summaryJson: Value(null), gist: Value(null)));
        }, overrides: _phoneOverrides(AiPlace.phone));
        expect(find.text('No speech found in this recording'), findsOneWidget);
        expect(find.text('Transcribe again'), findsOneWidget);
        expect(find.text(LanguageMissCard.title), findsNothing);
        expect(find.textContaining('another language'), findsNothing);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    testWidgets('AI on this phone only: the miss card offers no cloud; Summary offers the phone', (tester) async {
      try {
        final h = await open(tester, 'r1', RecordingTab.transcript,
            seed: _r1OnPhone(miss: true), overrides: _phoneOverrides(AiPlace.phone));
        expect(find.text(LanguageMissCard.title), findsOneWidget);
        expect(find.text('Re-transcribe in the cloud'), findsNothing);
        expect(find.text('Change where AI runs'), findsWidgets);

        h.router.pushReplacement(HoloRoutes.transcript('r4', tab: RecordingTab.summary));
        await h.settle(1400);
        expect(find.text('Summarize on this phone'), findsOneWidget);
        expect(find.textContaining('AI runs on this phone only, so the phone can write the summary'), findsOneWidget);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    testWidgets('in the cloud (every 1.1.7 user) the page is unchanged: no phone line, no lock, the cloud card', (tester) async {
      try {
        final h = await open(tester, 'r1', RecordingTab.transcript);
        expect(find.byKey(const ValueKey('phone-source-line')), findsNothing);
        expect(find.text(LanguageMissCard.title), findsNothing);
        expect(find.text(CloudLockCard.summaryTitle), findsNothing);
        h.router.pushReplacement(HoloRoutes.transcript('r8', tab: RecordingTab.transcript));
        await h.settle(1400);
        expect(find.text('Not transcribed yet'), findsOneWidget);
        expect(find.textContaining('charged to your own key'), findsOneWidget);
        expect(find.byKey(const ValueKey('transcribe-phone')), findsNothing);
        expect(find.byKey(const ValueKey('phone-speech-missing')), findsNothing);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    testWidgets('on this phone without the speech models: the card says so, with Download', (tester) async {
      try {
        await open(tester, 'r8', RecordingTab.transcript, overrides: [
          ..._phoneOverrides(AiPlace.phone),
          localModelsProvider.overrideWith((ref) => _FakeModels(_models(ready: {_lfm.id}))),
        ]);
        expect(find.byKey(const ValueKey('phone-speech-missing')), findsOneWidget);
        expect(find.textContaining('Speech to text on this phone isn’t downloaded yet'), findsOneWidget);
        expect(find.text('Download'), findsOneWidget);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    testWidgets('speech on the phone: the Transcribe card is free, with no key', (tester) async {
      try {
        await open(tester, 'r8', RecordingTab.transcript, overrides: _phoneOverrides(AiPlace.both));
        expect(find.byKey(const ValueKey('transcribe-phone')), findsOneWidget);
        expect(find.textContaining('Free: runs on this phone'), findsOneWidget);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });
  });
}

void _noop() {}
