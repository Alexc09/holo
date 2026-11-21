// QA 2026-11-21 (qa/refactor-2026-11-21/QA.md check 3): a 39 s recording
// sent to Deepgram with one person picked showed "Uploading 3%" for the
// whole ~5 s, then jumped to the transcript. Two causes: "Uploading" was
// announced before the voice samples were added in front (FFmpeg, seconds
// on a phone), and the wait for Deepgram's answer eased at Gemini's pace
// (a time constant of 20 s or more) though Deepgram answers in a second or two.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:holo/core/api/deepgram_client.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';
import 'package:holo/features/transcription/services/transcription_service.dart';
import 'package:holo/features/transcription/services/voice_lead_in_client.dart';
import 'package:holo/features/voices/services/voice_lead_in.dart';

import 'support/app_harness.dart';
import 'support/fake_http.dart';
import 'support/platform_mocks.dart';
import 'support/seed.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();
  final deepgramReply = jsonDecode(File('test/fixtures/deepgram/c3_baseline.json').readAsStringSync());

  late Directory tmp;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('dg_progress_');
    KeyHealth.resetForTest();
  });
  tearDown(() => tmp.delete(recursive: true));

  test('while the voice samples are added in front, the card does not say "Uploading"', () async {
    http.reset((_) => FakeReply.json(200, deepgramReply));
    final audio = File(p.join(tmp.path, 'r1.m4a'))..writeAsBytesSync(List.filled(4096, 7));
    final plan = LeadInPlan.compute([
      (profileId: 's1', clipSamples: [24000 * 4]),
    ]);
    var prepared = false;
    final client = VoiceLeadInClient.wrap(
      DeepgramClient(apiKey: 'dg-progress-0123'),
      VoiceLeadIn(wavPath: '/unused/lead_in.wav', plan: plan, names: const {'s1': 'Sarah'}),
      workDir: tmp.path,
      prependForTest: (chunk, out) async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        File(out).writeAsBytesSync(List.filled(300 * 1024, 1));
        prepared = true;
      },
    )!;

    final events = <({TranscriptionPhase phase, bool prepared})>[];
    await TranscriptionService().transcribe(audio.path, client,
        durationMs: 39000, onProgress: (e) => events.add((phase: e.phase, prepared: prepared)));

    expect(events.where((e) => !e.prepared), isEmpty,
        reason: 'nothing is uploaded until the samples are in front of the recording');
    expect(events.first.phase, TranscriptionPhase.uploading);
    expect(events.last.phase, TranscriptionPhase.processing);
  });

  test('a slow Deepgram answer: "Transcribing", and the percent keeps climbing', () async {
    mockStorage(
      prefs: {
        'data_use_consent': true,
        'auto_tag': false,
        'default_transcription_model': AppConstants.transcriptionModelDeepgram,
      },
      keys: {'deepgram_api_key': 'dg-progress-0123'},
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tmp.path,
    );
    final audio = File(p.join(tmp.path, 'r1.m4a'))..writeAsBytesSync(List.filled(600 * 1024, 7));
    final db = memoryDb();
    final container = dbContainer(db);
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    await seedRecording(db, 'r1', title: 'dg two voices', audioPath: audio.path, durationMs: 39000, fileSize: 600 * 1024);

    final seen = <({TranscriptionPhase? phase, int percent})>[];
    TranscriptionTask task() => container.read(backgroundTranscriptionProvider)['r1']!;
    http.reset((r) async {
      // The audio is sent; Deepgram takes 2.2 s to answer. What the card
      // shows each 0.55 s meanwhile:
      for (var i = 0; i < 4; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 550));
        seen.add((phase: task().progress?.phase, percent: task().percent));
      }
      return FakeReply.json(200, deepgramReply);
    });

    final m = container.read(backgroundTranscriptionProvider.notifier);
    await m.startTranscription('r1');
    await m.getTask('r1')!.future;
    expect(task().error, isNull);

    expect(seen.map((s) => s.phase).toSet(), {TranscriptionPhase.processing}, reason: '$seen');
    for (var i = 1; i < seen.length; i++) {
      expect(seen[i].percent, greaterThanOrEqualTo(seen[i - 1].percent), reason: '$seen');
    }
    // After 2 s the bar is well past the 40 % where the upload left it.
    // Before: 44 % (a 23 s time constant).
    expect(seen.last.percent, greaterThanOrEqualTo(60), reason: '$seen');
  });
}
