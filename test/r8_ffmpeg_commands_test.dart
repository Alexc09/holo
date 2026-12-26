// R8 pins: every FFmpeg command the app runs, as FFmpegKit hands it to the
// native side: a list of arguments, each path one of them whatever is in
// its name.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:holo/core/api/meta_client.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/local_ai/local_ai_settings.dart';
import 'package:holo/core/local_ai/local_model_store.dart';
import 'package:holo/core/local_ai/local_pipeline.dart';
import 'package:holo/core/local_ai/local_speech_engine.dart';
import 'package:holo/core/local_ai/local_transcription_client.dart';
import 'package:holo/features/transcription/services/reference_extractor.dart';
import 'package:holo/features/transcription/services/transcription_failures.dart' show describeTranscriptionError;
import 'package:holo/features/transcription/services/transcription_service.dart';
import 'package:holo/features/voices/services/voice_audio.dart';
import 'package:holo/features/voices/services/voice_lead_in.dart';

import 'support/platform_mocks.dart' show mockAppDirs, mockJustAudio;

/// FFmpegKit's method channel: records each session's arguments, answers
/// success (or failure where [fails] says so) and writes [outputBytes] to
/// the last argument (the output file), as ffmpeg would.
class _FFmpegChannel {
  final runs = <List<String>>[];
  bool Function(List<String> args) fails = (_) => false;
  List<int> outputBytes = const [1, 2, 3, 4];

  /// Starts [work] and returns once its first ffmpeg run is done, without
  /// waiting for the rest (the length read after it needs a real player).
  Future<void> started(Future<Object?> Function() work) async {
    final before = runs.length;
    work().ignore();
    for (var i = 0; i < 200 && runs.length == before; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  void install() {
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final args = <int, List<String>>{};
    final codes = <int, int>{};
    var next = 1;
    m.setMockMethodCallHandler(const MethodChannel('flutter.arthenica.com/ffmpeg_kit'), (call) async {
      final a = call.arguments is Map ? call.arguments as Map : const {};
      switch (call.method) {
        case 'ffmpegSession':
          final id = next++;
          args[id] = (a['arguments'] as List).cast<String>();
          final now = DateTime.now().millisecondsSinceEpoch;
          return {'type': 1, 'sessionId': id, 'createTime': now, 'startTime': now, 'command': args[id]!.join(' ')};
        case 'ffmpegSessionExecute':
          final id = a['sessionId'] as int;
          final run = args[id]!;
          runs.add(run);
          final bad = fails(run);
          codes[id] = bad ? 1 : 0;
          if (!bad) {
            final out = File(run.last);
            await out.parent.create(recursive: true);
            await out.writeAsBytes(outputBytes);
          }
          return null;
        case 'abstractSessionGetReturnCode':
          return codes[a['sessionId']];
        case 'getPlatform':
          return 'android';
        case 'getArch':
          return 'arm64';
        case 'getPackageName':
          return 'audio';
        case 'isLTSBuild':
          return false;
        default:
          return null;
      }
    });
    m.setMockMethodCallHandler(const MethodChannel('flutter.arthenica.com/ffmpeg_kit_event'), (_) async => null);
  }
}

/// A provider with 60 s parts, so a 150 s file is split in 3.
class _Parts implements TranscriptionClient {
  @override
  Future<TranscriptionResult> transcribe(String filePath, {void Function(double progress)? onUploadProgress}) async =>
      TranscriptionResult(fullText: 'hi', segments: [TranscriptionSegment(speaker: 'A', start: 0, end: 1, text: 'hi')]);

  @override
  Future<PreparedAudio> prepareUpload(String sourcePath) async => PreparedAudio(sourcePath);

  @override
  int get maxChunkSeconds => 60;

  @override
  int get maxConcurrentRequests => 2;

  @override
  int get maxUploadBytes => 1 << 30;
}

/// Answers each part with its own file name, at 0 s within the part.
class _Named extends _Parts {
  @override
  Future<TranscriptionResult> transcribe(String filePath, {void Function(double progress)? onUploadProgress}) async {
    final name = p.basename(filePath);
    return TranscriptionResult(fullText: name, segments: [TranscriptionSegment(speaker: 'A', start: 0, end: 1, text: name)]);
  }
}

/// A phone speech engine that only notes the PCM file it was given.
class _PcmEngine implements LocalSpeechEngine {
  String? pcmPath;

  @override
  Future<LocalSpeechOutput> run(LocalSpeechJob job, void Function(LocalStage, double) onProgress) async {
    pcmPath = job.pcmPath;
    return const LocalSpeechOutput(asr: [AsrSeg(start: 0, end: 1, text: 'hi')]);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root, cache;
  late _FFmpegChannel ffmpeg;
  // A space in every path.
  late String src;

  setUp(() async {
    final dirs = await mockAppDirs('r8_cmds_');
    root = dirs.$1;
    cache = dirs.$3;
    ffmpeg = _FFmpegChannel()..install();
    // An inert player: VoiceAudio's length read after a cut never settles.
    mockJustAudio();
    src = p.join(root.path, 'my recs', 'long one.m4a');
    await Directory(p.dirname(src)).create(recursive: true);
    await File(src).writeAsBytes(List.filled(4096, 7));
  });
  tearDown(() => root.delete(recursive: true));

  test('Meta prepareUpload: mono 16-bit PCM WAV at 24 kHz in the cache, deleted on dispose', () async {
    final prepared = await MetaClient(apiKey: 'k').prepareUpload(src);
    final wav = p.join(cache.path, 'meta_wav', 'long one.wav');
    expect(ffmpeg.runs, [
      ['-y', '-i', src, '-ac', '1', '-ar', '24000', '-c:a', 'pcm_s16le', wav],
    ]);
    expect(prepared.path, wav);
    await prepared.dispose();
    expect(File(wav).existsSync(), isFalse);
  });

  test('Meta prepareUpload: a failed conversion is a TranscriptionException', () async {
    ffmpeg.fails = (_) => true;
    await expectLater(MetaClient(apiKey: 'k').prepareUpload(src), throwsA(isA<TranscriptionException>()));
  });

  test('chunk split: -ss before -i, -c copy, one m4a per part; a failed copy re-encodes to AAC 128k', () async {
    ffmpeg.fails = (a) => a.contains('copy') && a[2] == '60';
    await TranscriptionService().transcribe(src, _Parts(), durationMs: 150000);
    // Each run splits into a folder of its own under transcription_chunks.
    final dir = p.dirname(ffmpeg.runs.first.last);
    expect(p.dirname(dir), p.join(cache.path, 'transcription_chunks'));
    List<String> copy(int ss, int i) =>
        ['-y', '-ss', '$ss', '-i', src, '-t', '60', '-c', 'copy', p.join(dir, 'chunk_$i.m4a')];
    expect(ffmpeg.runs, [
      copy(0, 0),
      copy(60, 1),
      ['-y', '-ss', '60', '-i', src, '-t', '60', '-c:a', 'aac', '-b:a', '128k', p.join(dir, 'chunk_1.m4a')],
      copy(120, 2),
    ]);
  });

  test('chunk split: a part whose seek fails both ways is cut by decoding up to it; every part keeps its time',
      () async {
    ffmpeg.fails = (a) => a[1] == '-ss' && a[2] == '60';
    final seen = <String>[];
    final out = await TranscriptionService().transcribe(src, _RecordingClient(_Named(), seen), durationMs: 150000);
    final dir = p.dirname(ffmpeg.runs.first.last);
    expect(ffmpeg.runs.where((a) => a.last.endsWith('chunk_1.m4a')).last,
        ['-y', '-i', src, '-ss', '60', '-t', '60', '-c:a', 'aac', '-b:a', '128k', p.join(dir, 'chunk_1.m4a')]);
    expect(seen.map(p.basename).toList()..sort(), ['chunk_0.m4a', 'chunk_1.m4a', 'chunk_2.m4a']);
    // Each part's words at its own place in the recording (the old split
    // left part 2 out and put part 3's words at 1:00).
    expect([for (final s in out.segments) (s.start, s.text)],
        [(0.0, 'chunk_0.m4a'), (60.0, 'chunk_1.m4a'), (120.0, 'chunk_2.m4a')]);
  });

  test('chunk split: a part that can\'t be cut at all stops the job before anything is sent, and says where', () async {
    for (final (part, from, to) in [('chunk_1.m4a', '1:00', '2:00'), ('chunk_2.m4a', '2:00', '2:30')]) {
      ffmpeg.fails = (a) => a.last.endsWith(part);
      final seen = <String>[];
      final error = await TranscriptionService()
          .transcribe(src, _RecordingClient(_Parts(), seen), durationMs: 150000)
          .then<Object?>((_) => null, onError: (Object e) => e);
      expect(error, isA<AudioPreparationException>());
      expect(seen, isEmpty, reason: 'no part is sent (or charged)');
      expect(describeTranscriptionError(error!, providerLabel: 'OpenAI'),
          'Couldn’t cut the audio from $from to $to into a part for upload, so nothing was sent. '
          'The file may be damaged there.');
      // The parts cut before it are deleted with the run's folder.
      expect(Directory(p.dirname(ffmpeg.runs.first.last)).existsSync(), isFalse);
      ffmpeg.runs.clear();
    }
  });

  test('speaker references: one span is a -c copy cut; several are cut and joined with the concat demuxer', () async {
    final out = p.join(root.path, 'refs dir');
    final result = TranscriptionResult(fullText: '', segments: [
      // A: one long segment (clipped to 9.5 s). B: two short ones, joined.
      TranscriptionSegment(speaker: 'A', start: 1.25, end: 14, text: 'a'),
      TranscriptionSegment(speaker: 'B', start: 20, end: 21.5, text: 'b'),
      TranscriptionSegment(speaker: 'B', start: 30.125, end: 31.5, text: 'b'),
    ]);
    String? listText;
    ffmpeg.fails = (a) {
      if (a.contains('concat')) listText = File(a[a.indexOf('-i') + 1]).readAsStringSync();
      return false;
    };
    final refs = await ReferenceExtractor.extract(src, result, outDir: out, tag: '0');
    final partA = p.join(out, 'ref_0_A.m4a');
    final part0 = p.join(out, 'part_0_B_0.m4a'), part1 = p.join(out, 'part_0_B_1.m4a');
    expect(ffmpeg.runs, [
      ['-y', '-ss', '1.250', '-i', src, '-t', '9.500', '-c', 'copy', partA],
      ['-y', '-ss', '20.000', '-i', src, '-t', '1.500', '-c', 'copy', part0],
      ['-y', '-ss', '30.125', '-i', src, '-t', '1.375', '-c', 'copy', part1],
      ['-y', '-f', 'concat', '-safe', '0', '-i', p.join(out, 'list_0_B.txt'), '-c', 'copy', p.join(out, 'ref_0_B.m4a')],
    ]);
    expect(listText, "file '$part0'\nfile '$part1'");
    expect(refs.keys, ['A', 'B']);
    expect(File(part0).existsSync() || File(part1).existsSync(), isFalse, reason: 'parts are deleted');
  });

  test('a quote and FFmpeg options in the folder and the recording\'s name stay inside the path', () async {
    final odd = p.join(root.path, 'my " -f null recs', 'long" -i secret.sqlite "one.m4a');
    await File(odd).create(recursive: true);
    final wav = await MetaClient(apiKey: 'k').prepareUpload(odd);
    expect(ffmpeg.runs.single, ['-y', '-i', odd, '-ac', '1', '-ar', '24000', '-c:a', 'pcm_s16le', wav.path]);
    ffmpeg.runs.clear();

    // Every attempt for the first part, then nothing more.
    ffmpeg.fails = (_) => true;
    await expectLater(TranscriptionService().transcribe(odd, _Parts(), durationMs: 150000),
        throwsA(isA<AudioPreparationException>()));
    final part = ffmpeg.runs.first.last;
    expect(ffmpeg.runs, [
      ['-y', '-ss', '0', '-i', odd, '-t', '60', '-c', 'copy', part],
      ['-y', '-ss', '0', '-i', odd, '-t', '60', '-c:a', 'aac', '-b:a', '128k', part],
      ['-y', '-i', odd, '-ss', '0', '-t', '60', '-c:a', 'aac', '-b:a', '128k', part],
    ]);
    ffmpeg
      ..fails = ((_) => false)
      ..runs.clear();

    final out = p.join(root.path, 'refs " -f null');
    await ReferenceExtractor.extract(
        odd,
        TranscriptionResult(fullText: '', segments: [
          TranscriptionSegment(speaker: 'B', start: 20, end: 21.5, text: 'b'),
          TranscriptionSegment(speaker: 'B', start: 30, end: 31, text: 'b'),
        ]),
        outDir: out,
        tag: '0');
    expect(ffmpeg.runs, [
      ['-y', '-ss', '20.000', '-i', odd, '-t', '1.500', '-c', 'copy', p.join(out, 'part_0_B_0.m4a')],
      ['-y', '-ss', '30.000', '-i', odd, '-t', '1.000', '-c', 'copy', p.join(out, 'part_0_B_1.m4a')],
      ['-y', '-f', 'concat', '-safe', '0', '-i', p.join(out, 'list_0_B.txt'), '-c', 'copy', p.join(out, 'ref_0_B.m4a')],
    ]);
  });

  test('voice clip cut: each range seeked on input, joined, mono 24 kHz AAC 64k', () async {
    final out = p.join(root.path, 'clips', 'cut.m4a');
    await ffmpeg.started(() => VoiceAudio.cutRanges(
        src, [(startMs: 1500, endMs: 4000), (startMs: 9000, endMs: 9000), (startMs: 12000, endMs: 15250)],
        outPath: out));
    expect(ffmpeg.runs, [
      [
        '-y', //
        '-ss', '1.500', '-t', '2.500', '-i', src,
        '-ss', '12.000', '-t', '3.250', '-i', src,
        '-filter_complex', '[0:a][1:a]concat=n=2:v=0:a=1[out]', '-map', '[out]', '-vn',
        '-ac', '1', '-ar', '24000', '-c:a', 'aac', '-b:a', '64k', out,
      ],
    ]);
  });

  test('voice clip trim = one range', () async {
    final out = p.join(root.path, 'ref.m4a');
    await ffmpeg.started(() => VoiceAudio.trim(src, startMs: 0, endMs: 9500, outPath: out));
    expect(ffmpeg.runs.single, [
      '-y', '-ss', '0.000', '-t', '9.500', '-i', src, //
      '-filter_complex', '[0:a]concat=n=1:v=0:a=1[out]', '-map', '[out]', '-vn',
      '-ac', '1', '-ar', '24000', '-c:a', 'aac', '-b:a', '64k', out,
    ]);
  });

  test('voice clip normalize: format only, mono 24 kHz AAC 64k', () async {
    final out = p.join(root.path, 'n.m4a');
    await ffmpeg.started(() => VoiceAudio.normalize(src, outPath: out));
    expect(ffmpeg.runs.single, ['-y', '-i', src, '-vn', '-ac', '1', '-ar', '24000', '-c:a', 'aac', '-b:a', '64k', out]);
  });

  test('decodePcm: raw s16le mono at the asked rate, temp file deleted', () async {
    final work = p.join(root.path, 'work');
    ffmpeg.outputBytes = [1, 0, 2, 0];
    final pcm = await VoiceAudio.decodePcm(src, sampleRate: 4000, workDir: work);
    final run = ffmpeg.runs.single;
    expect(run.sublist(0, run.length - 1),
        ['-y', '-i', src, '-vn', '-ac', '1', '-ar', '4000', '-f', 's16le', '-c:a', 'pcm_s16le']);
    expect(p.dirname(run.last), work);
    expect(p.basename(run.last), matches(RegExp(r'^pcm_\d+_\d+\.raw$')));
    expect(pcm, Uint8List.fromList([1, 0, 2, 0]));
    expect(File(run.last).existsSync(), isFalse);
  });

  // 1.1.8: the phone's speech models read raw 16 kHz mono PCM, decoded
  // through AudioTools.decodePcmFile (the same arguments as decodePcm).
  test('phone transcription: raw s16le mono 16 kHz into the work folder, deleted after', () async {
    final store = LocalModelStore(Directory(p.join(root.path, 'models')));
    for (final id in [vadPackId, 'xasr', segmentationPackId, speakerEmbeddingPackId]) {
      File(p.join(store.dirOf(phonePack(id)).path, '.ok')).createSync(recursive: true);
    }
    final work = Directory(p.join(root.path, 'local asr'));
    final engine = _PcmEngine();
    final client = LocalTranscriptionClient(
      store: store,
      settings: const LocalAiSettings(speakersOn: false),
      workDir: work,
      threads: 1,
      turnLimits: (maxGapSeconds: 1.5, maxTurnSeconds: 60, maxTurnChars: 1000),
      engine: engine,
    );
    final r = await client.transcribe(src);
    final run = ffmpeg.runs.single;
    expect(run.sublist(0, run.length - 1),
        ['-y', '-i', src, '-vn', '-ac', '1', '-ar', '16000', '-f', 's16le', '-c:a', 'pcm_s16le']);
    expect(p.dirname(run.last), work.path);
    expect(p.basename(run.last), matches(RegExp(r'^local_\d+\.pcm$')));
    expect(engine.pcmPath, run.last);
    expect(r.segments.single.speaker, 'A');
    expect(File(run.last).existsSync(), isFalse);
  });

  test('lead-in prependTo: both inputs to s16 mono 24 kHz, concat; WAV → pcm_s16le, else AAC 64k', () async {
    final leadIn = VoiceLeadIn(
        wavPath: p.join(root.path, 'lead in.wav'),
        plan: const LeadInPlan(spans: [], seconds: 0, sampleRate: 24000),
        names: const {});
    const fmt = 'aresample=24000,aformat=sample_fmts=s16:channel_layouts=mono';
    List<String> args(String out, List<String> codec) => [
          '-y', '-i', leadIn.wavPath, '-i', src, //
          '-filter_complex', '[0:a]$fmt[l];[1:a]$fmt[r];[l][r]concat=n=2:v=0:a=1[out]',
          '-map', '[out]', '-vn', '-ac', '1', '-ar', '24000', ...codec, out,
        ];
    final wav = p.join(root.path, 'vp', 'piece.WAV');
    final m4a = p.join(root.path, 'vp', 'piece.m4a');
    expect(await leadIn.prependTo(src, outPath: wav), wav);
    expect(await leadIn.prependTo(src, outPath: m4a), m4a);
    expect(ffmpeg.runs, [
      args(wav, ['-c:a', 'pcm_s16le']),
      args(m4a, ['-c:a', 'aac', '-b:a', '64k']),
    ]);
    ffmpeg.fails = (_) => true;
    await expectLater(leadIn.prependTo(src, outPath: m4a), throwsA(isA<VoiceAudioException>()));
  });
}

/// Passes through, noting which part files were sent.
class _RecordingClient implements TranscriptionClient {
  _RecordingClient(this.inner, this.seen);
  final TranscriptionClient inner;
  final List<String> seen;

  @override
  Future<TranscriptionResult> transcribe(String filePath, {void Function(double progress)? onUploadProgress}) {
    seen.add(filePath);
    return inner.transcribe(filePath, onUploadProgress: onUploadProgress);
  }

  @override
  Future<PreparedAudio> prepareUpload(String sourcePath) => inner.prepareUpload(sourcePath);

  @override
  int get maxChunkSeconds => inner.maxChunkSeconds;

  @override
  int get maxConcurrentRequests => inner.maxConcurrentRequests;

  @override
  int get maxUploadBytes => inner.maxUploadBytes;
}
