// T1: one short recording through BackgroundTranscriptionManager with the
// network faked — transcript + segments saved, job done, cost logged, then
// the auto-tag and auto-summary hooks (N18),
// and a rejected key ending as a plain-English failure.
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/transcription/services/background_summary_manager.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';

import 't1_fake_http.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = FakeHttp();
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    HttpOverrides.global = http;
  });

  late Directory tmp;
  late AppDatabase db;
  late ProviderContainer container;

  final diarized = {
    'text': 'We should book the trip. Agreed.',
    'segments': [
      {'speaker': 'A', 'start': 0.0, 'end': 2.5, 'text': 'We should book the trip.'},
      {'speaker': 'B', 'start': 2.5, 'end': 3.0, 'text': 'Agreed.'},
    ],
  };
  String chat(String content) => jsonEncode({
        'choices': [
          {'message': {'content': content}}
        ],
        'usage': {'prompt_tokens': 300, 'completion_tokens': 40},
      });
  final summaryJson = jsonEncode({'overview': 'They agreed to book the trip.', 'key_points': [], 'decisions': [], 'action_items': []});

  /// Transcription → diarized JSON; chat → tags or summary depending on the prompt.
  FakeReply route(FakeRequestLog r) {
    if (r.uri.path == '/v1/audio/transcriptions') return FakeReply.json(200, diarized);
    if (r.uri.path == '/v1/chat/completions') {
      return r.body.contains('tags') && !r.body.contains('overview')
          ? FakeReply(200, body: chat('["travel", "made-up"]'))
          : FakeReply(200, body: chat(summaryJson));
    }
    return FakeReply.json(404, {'error': 'unexpected ${r.uri}'});
  }

  Future<void> start(Map<String, Object> prefs) async {
    SharedPreferences.setMockInitialValues({'data_use_consent': true, ...prefs});
    FlutterSecureStorage.setMockInitialValues({'openai_api_key': 'sk-t1'});
    KeyHealth.resetForTest();
    http.requests.clear();
    tmp = await Directory.systemTemp.createTemp('t1_pipe_');
    final audio = File(p.join(tmp.path, 'r1.m4a'))..writeAsBytesSync(List.filled(2048, 7));
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);
    await db.insertRecording(RecordingsCompanion.insert(
      id: 'r1',
      title: 'Trip',
      audioFilePath: audio.path,
      durationMs: const Value(3000),
      fileSize: const Value(2048),
    ));
  }

  tearDown(() async {
    container.dispose();
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<void> transcribe() async {
    final m = container.read(backgroundTranscriptionProvider.notifier);
    await m.startTranscription('r1');
    await m.getTask('r1')!.future;
  }

  /// The tag hook runs after the task completes; wait for its usage log.
  Future<void> settle(bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  test('saves transcript and segments, marks the job done and logs the transcription cost', () async {
    await start({'auto_tag': false});
    http.handler = route;
    await transcribe();

    final upload = http.requests.first;
    expect(upload.uri.path, '/v1/audio/transcriptions');
    expect(upload.body, contains(AppConstants.transcriptionModelDiarize));
    expect(upload.body, contains('diarized_json'));

    final r = (await db.getRecording('r1'))!;
    expect(r.isTranscribed, isTrue);
    expect(r.jobStatus, JobStatus.idle);
    expect(r.jobError, isNull);
    final t = (await db.getTranscriptForRecording('r1'))!;
    expect(t.fullText, 'We should book the trip. Agreed.');
    final segs = await db.getSegments(t.id);
    expect(segs.map((s) => (s.speakerId, s.startMs, s.endMs, s.orderIndex)),
        [('A', 0, 2500, 0), ('B', 2500, 3000, 1)]);

    final log = (await db.getAllUsageLogs()).single;
    expect((log.operationType, log.provider, log.audioDurationSeconds), ('transcription', 'openai', 3));
    expect(log.costUsd, closeTo(ApiPricing.calculateTranscriptionCost(3, model: AppConstants.transcriptionModelDiarize), 1e-12));
    expect(container.read(backgroundTranscriptionProvider)['r1']!.error, isNull);
  });

  test('auto-tag (on, with configured tags) adds only allowed AI tags and logs a tagging cost', () async {
    await start({'auto_tag': true, 'configured_tags': ['travel', 'work'], 'allow_ai_suggested_tags': false});
    http.handler = route;
    await transcribe();
    await settle(() => http.requests.length >= 2);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final tags = await db.getTagsForRecording('r1');
    expect(tags.map((t) => (t.tag, t.isAutoGenerated)), [('travel', true)]);
    final ops = (await db.getAllUsageLogs()).map((l) => l.operationType).toSet();
    expect(ops, {'transcription', 'tagging'});
  });

  test('auto-tag on but no tags configured and no AI suggestions: no tag request', () async {
    await start({'auto_tag': true, 'allow_ai_suggested_tags': false});
    http.handler = route;
    await transcribe();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(http.requests.map((r) => r.uri.path), ['/v1/audio/transcriptions']);
  });

  test('auto-summary (N18) runs only when switched on', () async {
    await start({'auto_tag': false, 'auto_summary': true});
    http.handler = route;
    await transcribe();
    await settle(() => container.read(backgroundSummaryProvider)['r1']?.isComplete ?? false);
    final task = container.read(backgroundSummaryProvider)['r1'];
    expect(task, isNotNull, reason: 'a summary was queued');
    await task!.future;
    final t = (await db.getTranscriptForRecording('r1'))!;
    expect(t.summaryJson, isNotNull);
    expect(t.summaryModel, AppConstants.openAiTextModel, reason: 'an OpenAI-only phone stays on OpenAI');
  });

  test('auto-summary off (the default): no summary is started', () async {
    await start({'auto_tag': false});
    http.handler = route;
    await transcribe();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(container.read(backgroundSummaryProvider), isEmpty);
    expect((await db.getTranscriptForRecording('r1'))!.summary, isNull);
  });

  test('a rejected key ends as a persisted, plain-English failure and nothing is saved', () async {
    await start({'auto_tag': false});
    http.handler = (_) => FakeReply.json(401, {'error': {'message': 'Incorrect API key provided'}});
    await transcribe();

    final r = (await db.getRecording('r1'))!;
    expect(r.jobStatus, JobStatus.failed);
    expect(r.jobError, isNotEmpty);
    expect(r.jobError!.toLowerCase(), contains('key'));
    expect(r.isTranscribed, isFalse);
    expect(await db.getTranscriptForRecording('r1'), isNull);
    expect(await db.getAllUsageLogs(), isEmpty);
    expect(http.requests.length, 1, reason: 'a 401 is not retried');
  });
}
