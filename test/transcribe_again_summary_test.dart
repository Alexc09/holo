// Transcribe again and the summary. Over a
// summary a cloud AI can remake, Transcribe again asks: Transcribe only (the
// new transcript gets the old summary, marked as made from the earlier
// transcript, and no auto-summary runs) or Transcribe and summarize (a new
// summary with the default summary model even with Auto-summarize off).
// Without a summary, or with AI on this phone only, one button as before.
// Before, the dialog said "This replaces the transcript and summary", and a
// summary came back only with Auto-summarize on. Phone jobs run on a stand-in
// engine (support/phone_ai_fakes.dart); the cloud is FakeHttp.
import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/local_ai/local_pipeline.dart';
import 'package:holo/core/local_ai/local_speech_engine.dart';
import 'package:holo/core/services/network_status.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/backup/services/backup_service.dart';
import 'package:holo/features/backup/services/transcript_json.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/transcription/screens/recording_actions.dart';
import 'package:holo/features/transcription/services/background_summary_manager.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/transcription/services/rough_notes_manager.dart';
import 'package:holo/features/transcription/services/tag_service.dart';
import 'package:holo/features/transcription/services/tagging_action.dart';
import 'package:holo/features/transcription/services/transcription_follow_ups.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_harness.dart';
import 'support/fake_http.dart';
import 'support/fakes.dart';
import 'support/phone_ai_fakes.dart';
import 'support/platform_mocks.dart';
import 'support/seed.dart';

const _geminiKey = {'gemini_api_key': 'AIza-test-key-0123456789012345678901'};

final _followUpsProvider = Provider<AutoFollowUps>(AutoFollowUps.new);

/// A phone speech engine that breaks.
class _BrokenEngine extends FakeSpeechEngine {
  _BrokenEngine() : super(const []);

  @override
  Future<LocalSpeechOutput> run(LocalSpeechJob job, void Function(LocalStage, double) onProgress) async {
    runs++;
    throw StateError('the speech engine broke');
  }
}

/// Tags without a model call; keeps the summary each call was given.
class _SummarySpy extends TagService {
  final summaries = <String?>[];

  @override
  Future<TagReply> generateTags(String transcriptText,
      {required String model,
      ProviderKeys? keys,
      List<String>? allowedTags,
      String? customPrompt,
      bool allowAiSuggestedTags = false,
      String? summary,
      bool withGist = false,
      String? language,
      Duration? recordingLength,
      void Function(int done, int total)? onProgress,
      LocalJobStop? stop,
      bool localFirstPartOnly = false}) async {
    summaries.add(summary);
    return (tags: <String>['budget'], gist: null, inputTokens: 1, outputTokens: 1, billedModel: model,
        cacheWriteTokens: 0, cacheReadTokens: 0);
  }
}

/// Gemini's answer to the summary request.
FakeReply _summaryReply() => FakeReply.json(200, {
      'candidates': [
        {
          'content': {
            'parts': [
              {'text': jsonEncode({'overview': 'Train to Boston.', 'points': <String>[]})},
            ],
          },
          'finishReason': 'STOP',
        },
      ],
      'usageMetadata': {'promptTokenCount': 100, 'candidatesTokenCount': 20},
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();
  final ai = PhoneAi.use();

  late AppDatabase db;
  late FakeConnectivity net;

  /// Speech on the phone (the stand-in engine); summaries in the cloud with
  /// a Gemini key, unless [place] is 'phone'.
  void prefs({String place = 'both', bool autoSummary = false, bool key = true}) => mockStorage(prefs: {
        PrefKeys.aiPlace: place,
        PrefKeys.dataUseConsent: true,
        PrefKeys.autoSummary: autoSummary,
        PrefKeys.autoTag: false,
        PrefKeys.defaultTranscriptionModel: AppConstants.transcriptionModelLocal,
      }, keys: key ? _geminiKey : const {});

  setUp(() {
    http.reset((r) => r.uri.path.endsWith(':generateContent')
        ? _summaryReply()
        : FakeReply.json(404, {'error': 'unexpected ${r.uri}'}));
    ai.engine = FakeSpeechEngine(const [AsrSeg(start: 0, end: 5, text: 'We booked the train to Boston.')]);
    ai.ready(speechPackIds);
    db = memoryDb();
    net = FakeConnectivity();
    prefs();
  });

  tearDown(() async {
    await pumpEventQueue();
    await net.close();
    await db.close();
  });

  ProviderContainer container([List<Override> more = const []]) {
    final c = dbContainer(db, [connectivitySourceProvider.overrideWithValue(net), ...ai.overrides, ...more]);
    addTearDown(c.dispose);
    c.listen(recordingsProvider, (_, _) {});
    return c;
  }

  final summaryAt = DateTime(2026, 11, 20, 9, 30);

  /// Recording "a" with transcript "t" and its summary.
  Future<void> seed() async {
    await db.insertRecording(const RecordingsCompanion(
      id: Value('a'),
      title: Value('Kickoff with Emma'),
      audioFilePath: Value('/nowhere/a.m4a'),
      durationMs: Value(11000),
      isTranscribed: Value(true),
    ));
    await db.insertTranscript(TranscriptsCompanion(
      id: const Value('t'),
      recordingId: const Value('a'),
      fullText: const Value('Emma: The budget is due on Monday.'),
      summary: const Value('Budget due Monday.'),
      summaryJson: Value(jsonEncode({'overview': 'Budget due Monday.'})),
      summaryModel: const Value('gemini-flash'),
      summaryAt: Value(summaryAt),
    ));
    await db.insertSegments([
      TranscriptSegmentsCompanion.insert(
          transcriptId: 't', speakerId: 'A', speakerLabel: 'Emma', startMs: 0, endMs: 4000,
          segmentText: 'The budget is due on Monday.', orderIndex: 0),
    ]);
  }

  Future<void> transcribeAgain(ProviderContainer c, TranscribeAgainSummary summary) async {
    await RecordingActions(db, 'a', invalidate: c.invalidate).resetTranscription(summary: summary);
    final m = c.read(backgroundTranscriptionProvider.notifier);
    await m.startTranscription('a');
    await m.getTask('a')?.future;
  }

  Future<void> until(FutureOr<bool> Function() done) async {
    for (var i = 0; i < 400 && !await done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  bool summaryStarted(ProviderContainer c) => c.read(backgroundSummaryProvider).containsKey('a');

  test('Transcribe only: the new transcript keeps the summary, marked as from the earlier one; no auto-summary',
      () async {
    prefs(autoSummary: true);
    final c = container();
    await seed();

    await transcribeAgain(c, TranscribeAgainSummary.keep);
    await pumpEventQueue();

    final t = (await db.getTranscriptForRecording('a'))!;
    expect(t.id, isNot('t'));
    expect(t.fullText, contains('Boston'));
    expect((t.summary, t.summaryModel, t.summaryAt), ('Budget due Monday.', 'gemini-flash', summaryAt));
    expect(t.summaryJson, contains('Budget due Monday.'));
    expect(t.isSummaryFromEarlier, isTrue);
    expect(t.hasSummary, isTrue);
    expect(summaryStarted(c), isFalse, reason: 'Auto-summarize is on, but this run keeps the summary');
    expect(http.requests, isEmpty);
    expect(await c.read(_followUpsProvider).skippedForMissingKey(summaryPlan: TranscribeAgainSummary.keep), isNull,
        reason: 'no "Summary skipped" note either');

    // Summarize again: a new summary of this transcript, no longer marked.
    await db.saveSummary(t.id, summary: 'Train to Boston.', model: 'gemini-flash');
    final again = (await db.getTranscriptForRecording('a'))!;
    expect((again.summary, again.isSummaryFromEarlier), ('Train to Boston.', false));
  });

  test('Transcribe only twice: still marked as from an earlier transcript', () async {
    final c = container();
    await seed();
    await transcribeAgain(c, TranscribeAgainSummary.keep);
    await transcribeAgain(c, TranscribeAgainSummary.keep);
    final t = (await db.getTranscriptForRecording('a'))!;
    expect((t.summary, t.isSummaryFromEarlier), ('Budget due Monday.', true));
  });

  test('Transcribe and summarize: the old summary goes and a new one starts, with Auto-summarize off', () async {
    final c = container();
    await seed();

    await transcribeAgain(c, TranscribeAgainSummary.remake);
    await until(() => summaryStarted(c));

    expect(summaryStarted(c), isTrue);
    await until(() => c.read(backgroundSummaryProvider)['a']!.isComplete);
    final t = (await db.getTranscriptForRecording('a'))!;
    expect(t.fullText, contains('Boston'));
    expect((t.summary, t.isSummaryFromEarlier), ('Train to Boston.', false));
    expect(c.read(backgroundSummaryProvider)['a']!.modelId, AppConstants.defaultSummaryModel,
        reason: 'the default summary model');
  });

  for (final (where, pick) in [('in the cloud', null), ('on the phone', AppConstants.roughNotesModelQwen)]) {
    test('a phone summary still ending when the new transcript is there: the new one is written $where', () async {
      final oldCall = Completer<String>();
      var runs = 0;
      final c = container([
        roughNotesProvider.overrideWith((ref) => RoughNotesManager(ref, run: () {
              final isOld = runs++ == 0;
              return (
                call: (prompt, max) async => isOld
                    ? await oldCall.future
                    : prompt.contains('Overview:')
                        ? 'Overview: Train to Boston.\nGist: Boston'
                        : '- Train to Boston',
                cancel: () {},
              );
            })),
      ]);
      await seed();
      final notes = c.read(roughNotesProvider.notifier);
      final old = notes.start('a');
      await until(() => c.read(roughNotesProvider)['a']!.parts > 0);
      if (pick != null) {
        await (await SharedPreferences.getInstance()).setString(PrefKeys.defaultSummaryModel, pick);
        c.invalidate(settingsProvider);
      }

      notes.cancel('a');
      unawaited(transcribeAgain(c, TranscribeAgainSummary.remake));
      await until(() async => ((await db.getTranscriptForRecording('a'))?.id ?? 't') != 't');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(summaryStarted(c), isFalse, reason: 'one summary at a time');
      oldCall.complete('- The budget is due on Monday');
      await old;

      await until(() async => (await db.getTranscriptForRecording('a'))?.summary != null);
      final t = (await db.getTranscriptForRecording('a'))!;
      expect(t.summary, contains('Train to Boston.'));
      expect(t.summaryModel, pick ?? AppConstants.defaultSummaryModel);
    });
  }

  test('Transcribe and summarize without a key: skipped and said, like the auto-summary', () async {
    prefs(key: false);
    final followUps = container().read(_followUpsProvider);
    final skipped = await followUps.skippedForMissingKey(summaryPlan: TranscribeAgainSummary.remake);
    expect(skipped?.headline, 'Summary skipped');
    expect(await followUps.skippedForMissingKey(), isNull, reason: 'Auto-summarize off: nothing was skipped');
  });

  test('a plain Transcribe again (no summary to keep) follows Auto-summarize as before', () async {
    final c = container();
    await seed();
    await transcribeAgain(c, TranscribeAgainSummary.asSettings);
    await pumpEventQueue();
    final t = (await db.getTranscriptForRecording('a'))!;
    expect((t.summary, t.isSummaryFromEarlier), (null, false));
    expect(summaryStarted(c), isFalse);
  });

  test('a failed Transcribe only brings back the old transcript and its summary, unmarked', () async {
    ai.engine = _BrokenEngine();
    final c = container();
    await seed();

    await transcribeAgain(c, TranscribeAgainSummary.keep);
    await until(() => c.read(backgroundTranscriptionProvider.notifier).getTask('a') == null);

    final t = (await db.getTranscriptForRecording('a'))!;
    expect((t.id, t.summary, t.summaryAt, t.isSummaryFromEarlier), ('t', 'Budget due Monday.', summaryAt, false));
    expect(await db.restoreHeldTranscript('a'), isFalse, reason: 'nothing is left held');
  });

  test('a held transcript from before this change (no summary choice) restores and saves as before', () async {
    await seed();
    await db.resetTranscription('a');
    final row = await db.select(db.heldTranscripts).getSingle();
    final old = jsonDecode(row.held) as Map<String, dynamic>
      ..remove('summaryPlan');
    (old['transcript'] as Map<String, dynamic>).remove('summaryTranscriptId');
    await (db.update(db.heldTranscripts)..where((h) => h.recordingId.equals('a')))
        .write(HeldTranscriptsCompanion(held: Value(jsonEncode(old))));
    expect(await db.heldSummaryPlan('a'), TranscribeAgainSummary.asSettings);
    expect(await db.restoreHeldTranscript('a'), isTrue);
    expect((await db.getTranscriptForRecording('a'))!.summary, 'Budget due Monday.');
  });

  group('backups', () {
    Future<Transcript> roundTrip({required bool expectMark}) async {
      final json = TranscriptJson.build(
        recording: (await db.getRecording('a'))!,
        transcript: (await db.getTranscriptForRecording('a'))!,
        segmentList: await db.getSegments('t'),
        tagList: const [],
      );
      expect(json.containsKey(TranscriptJson.summaryFromEarlier), expectMark, reason: 'written only when true');
      final fresh = memoryDb();
      addTearDown(fresh.close);
      await seedRecording(fresh, 'a', title: 'Kickoff with Emma', audioPath: '/n.m4a');
      final decoded = jsonDecode(jsonEncode(json)) as Map<String, dynamic>;
      expect(await BackupService().restoreTranscriptJson(fresh, (await fresh.getRecording('a'))!, decoded), isTrue);
      return (await fresh.getTranscriptForRecording('a'))!;
    }

    test('a kept summary is exported marked and restored marked', () async {
      await seed();
      await db.updateTranscript(const TranscriptsCompanion(id: Value('t'), summaryTranscriptId: Value('older')));
      final restored = await roundTrip(expectMark: true);
      expect((restored.summary, restored.isSummaryFromEarlier), ('Budget due Monday.', true));
    });

    test('a summary made from its transcript (and a backup from before the mark) restores unmarked', () async {
      await seed();
      final restored = await roundTrip(expectMark: false);
      expect((restored.summary, restored.isSummaryFromEarlier), ('Budget due Monday.', false));
    });
  });

  test('tagging leaves out a summary from an earlier transcript; its own summary goes along', () async {
    await seed();
    final spy = _SummarySpy();
    const settings = SettingsState(autoTag: true, defaultTagModel: 'gpt-6-luna', configuredTags: ['budget']);
    await TaggingAction(db, spy).run('a', settings: settings, keys: ProviderKeys.none, withGist: true);
    await db.updateTranscript(const TranscriptsCompanion(id: Value('t'), summaryTranscriptId: Value('older')));
    await TaggingAction(db, spy).run('a', settings: settings, keys: ProviderKeys.none, withGist: true);
    expect(spy.summaries, ['Budget due Monday.', null]);
  });
}
