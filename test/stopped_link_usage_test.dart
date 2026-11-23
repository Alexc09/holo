// Money (CODING_STANDARDS §3): a cloud transcription stopped part-way logs
// what was already paid for. The speaker linker's answered requests count
// too: the warm-up pairs (references path) and the final pass, logged as
// speaker_link on the tag model like a finished run's.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/transcription/services/speaker_linker.dart';
import 'package:holo/features/transcription/services/transcription_job_steps.dart';
import 'package:holo/features/transcription/services/transcription_service.dart';

import 'support/app_harness.dart';

TranscriptionResult _chunk(List<(String, double, double)> segs) => TranscriptionResult(
      fullText: '',
      segments: [
        for (final s in segs) TranscriptionSegment(speaker: s.$1, start: s.$2, end: s.$3, text: '${s.$1} talks'),
      ],
    );

/// A linker whose "model" answers [answer] at 100 in / 20 out per request;
/// [onSend] runs before each answer.
SpeakerLinker _linker(String answer, {void Function()? onSend}) => SpeakerLinker(
      model: AppConstants.defaultTagModel,
      send: (prompt) async {
        onSend?.call();
        return (text: answer, inputTokens: 100, outputTokens: 20);
      },
    );

/// Three 60 s parts with two voices each, no voice references.
class _PartsClient implements TranscriptionClient {
  @override
  Future<TranscriptionResult> transcribe(String filePath, {void Function(double progress)? onUploadProgress}) async =>
      _chunk([('A', 0, 20), ('B', 21, 40)]);

  @override
  Future<PreparedAudio> prepareUpload(String sourcePath) async => PreparedAudio(sourcePath);

  @override
  int get maxChunkSeconds => 60;

  @override
  int get maxConcurrentRequests => 3;

  @override
  int get maxUploadBytes => 1 << 30;
}

void main() {
  test('stopped after the warm-up: the runner still knows the linker tokens it was answered', () async {
    final monologue = _chunk([('A', 0, 6), ('A', 7, 12)]);
    final runner = SpeakerAwareChunkRunner(
      totalChunks: 3,
      chunkSeconds: 300,
      useReferences: true,
      extractReferences: (i, chunk) async => {
        for (final s in SpeakerLinker.localSpeakers(chunk)) s: SpeakerReference(name: s, filePath: '/x/$i$s.m4a'),
      },
      linker: _linker('{"mapping":{"A":"A"},"new":["B"],"confidence":0.9}'),
      transcribeChunk: (i, refs) async => switch (i) {
        0 => monologue,
        1 => _chunk([('A', 0, 20), ('B', 21, 40)]),
        _ => throw const TranscriptionStoppedException(),
      },
    );

    await expectLater(runner.run(), throwsA(anything));
    expect(runner.answeredLinkTokens, (input: 100, output: 20), reason: 'the warm-up pair was sent and answered');
  });

  test('a stopped cloud run logs the speaker linker’s answered tokens', () async {
    final tmp = Directory.systemTemp.createTempSync('stopped_link');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final audio = File('${tmp.path}/long.m4a')..writeAsBytesSync(List.filled(4096, 1));
    final stop = TranscriptionStop();
    final service = TranscriptionService(splitAudioForTest: (path, durationSec, chunkSec) async => [
          for (var i = 0; i < (durationSec / chunkSec).ceil(); i++)
            (File('${tmp.path}/part$i.m4a')..writeAsBytesSync([i])).path,
        ]);

    // Stop transcribing tapped while the linker's final pass is answering.
    final linker = _linker('{"mapping":{"A":"A","B":"B"},"confidence":0.95}', onSend: stop.stop);
    await expectLater(
      service.transcribe(audio.path, _PartsClient(), durationMs: 180000, speakerLinker: linker, stop: stop),
      throwsA(isA<TranscriptionStoppedException>()),
    );
    final tokens = service.answeredLinkTokens;
    expect(tokens.input, greaterThan(0));

    final db = memoryDb();
    addTearDown(db.close);
    await logStoppedTranscriptionUsage(db,
        model: AppConstants.transcriptionModelGemini,
        recordingId: 'a',
        speech: null,
        answeredSeconds: service.answeredSeconds,
        linkModel: AppConstants.defaultTagModel,
        linkTokens: tokens);

    final logs = await db.getAllUsageLogs();
    expect({for (final l in logs) (l.operationType, l.model, l.inputTokens, l.outputTokens)}, {
      ('transcription', AppConstants.transcriptionModelGemini, 0, 0),
      ('speaker_link', AppConstants.defaultTagModel, tokens.input, tokens.output),
    });
  });
}
