// R8: the AudioTools seam. The commands' exact arguments, the Home duration repair's decisions, and the audio code run
// end to end on this computer's ffmpeg (VoiceReferencesClient.prepare, the
// chunk split, Meta's WAV conversion, voice clip cuts, the lead-in).
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:holo/core/api/meta_client.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/audio/audio_tools.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/features/home/services/duration_repair.dart';
import 'package:holo/features/transcription/services/reference_extractor.dart';
import 'package:holo/features/transcription/services/transcription_failures.dart' show interruptedJobsRecoveryProvider;
import 'package:holo/features/transcription/services/transcription_service.dart';
import 'package:holo/features/transcription/services/voice_lead_in_client.dart';
import 'package:holo/features/voices/models/voice_models.dart';
import 'package:holo/features/voices/services/voice_audio.dart';
import 'package:holo/features/voices/services/voice_lead_in.dart';

import 'support/app_harness.dart' show dbContainer, memoryDb;
import 'support/audio_tools_fakes.dart';
import 'support/platform_mocks.dart' show mockAppDirs, mockStorage;
import 'support/seed.dart';

/// [maxChunkSeconds]-second parts; notes which files were sent.
class _Parts implements TranscriptionClient {
  _Parts([this.onSend]);

  final sent = <String>[];
  final Future<void> Function(String path)? onSend;

  @override
  int get maxChunkSeconds => 60;

  @override
  Future<TranscriptionResult> transcribe(String filePath, {void Function(double progress)? onUploadProgress}) async {
    sent.add(filePath);
    await onSend?.call(filePath);
    return TranscriptionResult(fullText: 'hi', segments: [TranscriptionSegment(speaker: 'A', start: 0, end: 1, text: 'hi')]);
  }

  @override
  Future<PreparedAudio> prepareUpload(String sourcePath) async => PreparedAudio(sourcePath);

  @override
  int get maxConcurrentRequests => 2;

  @override
  int get maxUploadBytes => 1 << 30;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root, cache;
  late void Function() restore;

  setUp(() async {
    final dirs = await mockAppDirs('r8_tools_');
    root = dirs.$1;
    cache = dirs.$3;
  });
  tearDown(() async {
    restore();
    await root.delete(recursive: true);
  });

  group('commands, argument by argument', () {
    late FakeAudioTools fake;
    late String src;

    setUp(() async {
      restore = useAudioTools(fake = FakeAudioTools());
      src = p.join(root.path, 'my recs', 'long one.m4a');
      await File(src).create(recursive: true);
    });

    test('Meta WAV conversion', () async {
      await MetaClient(apiKey: 'k').prepareUpload(src);
      expect(fake.argRuns, [
        ['-y', '-i', src, '-ac', '1', '-ar', '24000', '-c:a', 'pcm_s16le', p.join(cache.path, 'meta_wav', 'long one.wav')],
      ]);
    });

    test('chunk split and its re-encode fallback; the length comes from ffprobe when not given', () async {
      fake
        ..probe = 150.4
        ..fails = (c) => c.contains('-ss 60 ') && c.contains('-c copy');
      await TranscriptionService().transcribe(src, _Parts());
      // Each run splits into a folder of its own under transcription_chunks.
      final dir = p.dirname(fake.argRuns.first.last);
      expect(p.dirname(dir), p.join(cache.path, 'transcription_chunks'));
      expect(fake.argRuns, [
        ['-y', '-ss', '0', '-i', src, '-t', '60', '-c', 'copy', '$dir/chunk_0.m4a'],
        ['-y', '-ss', '60', '-i', src, '-t', '60', '-c', 'copy', '$dir/chunk_1.m4a'],
        ['-y', '-ss', '60', '-i', src, '-t', '60', '-c:a', 'aac', '-b:a', '128k', '$dir/chunk_1.m4a'],
        ['-y', '-ss', '120', '-i', src, '-t', '60', '-c', 'copy', '$dir/chunk_2.m4a'],
      ]);
    });

    test('an unreadable length (no ffprobe answer) is 0 s: one request, no split', () async {
      final client = _Parts();
      await TranscriptionService().transcribe(src, client);
      expect(fake.argRuns, isEmpty);
      expect(client.sent, [src]);
    });

    test('speaker reference cut and concat', () async {
      final out = p.join(root.path, 'refs');
      await ReferenceExtractor.extract(
          src,
          TranscriptionResult(fullText: '', segments: [
            TranscriptionSegment(speaker: 'A', start: 1.25, end: 4, text: 'a'),
            TranscriptionSegment(speaker: 'B', start: 20, end: 21.5, text: 'b'),
            TranscriptionSegment(speaker: 'B', start: 30, end: 31, text: 'b'),
          ]),
          outDir: out,
          tag: '3');
      expect(fake.argRuns, [
        ['-y', '-ss', '1.250', '-i', src, '-t', '2.750', '-c', 'copy', '$out/ref_3_A.m4a'],
        ['-y', '-ss', '20.000', '-i', src, '-t', '1.500', '-c', 'copy', '$out/part_3_B_0.m4a'],
        ['-y', '-ss', '30.000', '-i', src, '-t', '1.000', '-c', 'copy', '$out/part_3_B_1.m4a'],
        ['-y', '-f', 'concat', '-safe', '0', '-i', '$out/list_3_B.txt', '-c', 'copy', '$out/ref_3_B.m4a'],
      ]);
    });

    test('lengths: voice clips read with no time limit', () async {
      fake.lengthMs = (_) => 1234;
      expect(await VoiceAudio.durationMs(src), 1234);
      expect(fake.lengthCalls, [(src, null)]);
    });
  });

  group('DurationRepair (Home, rows saved with a 0 duration)', () {
    late AppDatabase db;
    late FakeAudioTools fake;

    setUp(() async {
      restore = () {};
      db = memoryDb();
      fake = FakeAudioTools(lengthMs: (path) => switch (p.basename(path)) {
            'zero.m4a' => 0,
            'unreadable.m4a' => null,
            _ => 61000,
          });
    });
    tearDown(() => db.close());

    Future<String> file(String name) async => (await File(p.join(root.path, name)).create()).path;

    test('due: length 0 or below, except a row still importing', () async {
      await seedRecording(db, 'a', title: 'a', durationMs: 0);
      await seedRecording(db, 'b', title: 'b', durationMs: 5000);
      await seedRecording(db, 'c', title: 'c', durationMs: -1);
      await seedRecording(db, 'd', title: 'd', durationMs: 0);
      await db.markJobRunning('d', JobStatus.importing);
      final due = DurationRepair.due(await db.getAllRecordings());
      expect(due.map((r) => r.id).toSet(), {'a', 'c'});
    });

    test('saves a length above 0 read within 5 s; skips missing, unreadable and 0-length files', () async {
      await seedRecording(db, 'ok', title: 'ok', durationMs: 0, audioPath: await file('ok.m4a'));
      await seedRecording(db, 'gone', title: 'gone', durationMs: 0, audioPath: p.join(root.path, 'gone.m4a'));
      await seedRecording(db, 'bad', title: 'bad', durationMs: 0, audioPath: await file('unreadable.m4a'));
      await seedRecording(db, 'empty', title: 'empty', durationMs: 0, audioPath: await file('zero.m4a'));
      await seedRecording(db, 'fine', title: 'fine', durationMs: 9000, audioPath: await file('fine.m4a'));

      expect(await DurationRepair(db, fake).runOnce(await db.getAllRecordings()), isTrue);
      final ms = {for (final r in await db.getAllRecordings()) r.id: r.durationMs};
      expect(ms, {'ok': 61000, 'gone': 0, 'bad': 0, 'empty': 0, 'fine': 9000});
      expect(fake.lengthCalls.map((c) => p.basename(c.$1)).toSet(), {'ok.m4a', 'unreadable.m4a', 'zero.m4a'},
          reason: 'missing files and rows with a length are never read');
      expect(fake.lengthCalls.map((c) => c.$2).toSet(), {const Duration(seconds: 5)});
    });

    test('once per Home screen: the first list only, even when it had nothing to repair', () async {
      final repair = DurationRepair(db, fake);
      expect(await repair.runOnce(const []), isFalse);
      await seedRecording(db, 'ok', title: 'ok', durationMs: 0, audioPath: await file('ok.m4a'));
      expect(await repair.runOnce(await db.getAllRecordings()), isFalse);
      expect(fake.lengthCalls, isEmpty);
      expect((await db.getAllRecordings()).single.durationMs, 0);
    });

    test('nothing read back above 0: false (Home does not reload)', () async {
      await seedRecording(db, 'empty', title: 'empty', durationMs: 0, audioPath: await file('zero.m4a'));
      expect(await DurationRepair(db, fake).runOnce(await db.getAllRecordings()), isFalse);
    });

    test('a length read that throws leaves the row and goes on', () async {
      final throwing = FakeAudioTools(lengthMs: (path) => path.endsWith('a.m4a') ? throw StateError('x') : 7000);
      await seedRecording(db, 'a', title: 'a', durationMs: 0, audioPath: await file('a.m4a'));
      await seedRecording(db, 'b', title: 'b', durationMs: 0, audioPath: await file('b.m4a'));
      expect(await DurationRepair(db, throwing).runOnce(await db.getAllRecordings()), isTrue);
      expect({for (final r in await db.getAllRecordings()) r.id: r.durationMs}, {'a': 0, 'b': 7000});
    });
  });

  group('on this computer\'s ffmpeg', () {
    late HostAudioTools host;

    setUp(() => restore = useAudioTools(host = HostAudioTools()));

    VoicePerson person(String id, List<(String, int)> clips) {
      final created = DateTime(2026, 11, 21);
      return VoicePerson(
        profile: VoiceProfile(id: id, name: id, colorIndex: 0, sortOrder: 0, createdAt: created),
        clips: [
          for (final (i, (file, ms)) in clips.indexed)
            ProfileClip(
                id: file,
                profileId: id,
                fileName: file,
                durationMs: ms,
                source: VoiceClipSource.file,
                orderIndex: i,
                createdAt: created),
        ],
      );
    }

    test('VoiceReferencesClient.prepare: the longest clip, cut to 9.5 s when longer; a short one as it is', () async {
      final long = await HostAudioTools.tone(p.join(root.path, 'clips', 'long clip.m4a'), 12);
      final short = await HostAudioTools.tone(p.join(root.path, 'clips', 'short.m4a'), 6);
      final other = await HostAudioTools.tone(p.join(root.path, 'clips', 'other.m4a'), 3);
      final files = {'long clip.m4a': long, 'short.m4a': short, 'other.m4a': other};
      final work = p.join(root.path, 'voice run');
      final refs = await VoiceReferencesClient.prepare([
        person('p1', [('other.m4a', 3000), ('long clip.m4a', 12000)]),
        person('p2', [('short.m4a', 6000)]),
        person('p3', const []),
      ], workDir: work, clipPath: (c) async => files[c.fileName]!);

      expect(refs.map((r) => r.profileId), ['p1', 'p2']);
      expect(refs[0].path, p.join(work, 'ref_0.m4a'));
      expect(refs[1].path, short, reason: 'under 9.5 s: sent as saved');
      final ms = await host.durationMs(refs[0].path);
      expect(ms, inInclusiveRange(9400, 9550), reason: 'OpenAI refuses exactly 10.0 s');
    }, skip: HostAudioTools.skipReason);

    test('chunk split: 150 s in 60 s parts, -c copy, each part about its length', () async {
      final src = await HostAudioTools.tone(p.join(root.path, 'rec ording.m4a'), 150);
      // Parts are measured as they are sent (the folder is cleared after).
      final lengths = <String, int?>{};
      final client = _Parts((f) async => lengths[p.basename(f)] = await host.durationMs(f));
      await TranscriptionService().transcribe(src, client, durationMs: 150000);
      final dir = p.dirname(client.sent.first);
      expect(p.dirname(dir), p.join(cache.path, 'transcription_chunks'), reason: 'a folder of its own per run');
      expect(client.sent.toSet(), {for (var i = 0; i < 3; i++) p.join(dir, 'chunk_$i.m4a')});
      expect(lengths['chunk_0.m4a'], closeTo(60000, 200));
      expect(lengths['chunk_1.m4a'], closeTo(60000, 200));
      expect(lengths['chunk_2.m4a'], closeTo(30000, 200));
      expect(host.runs.every((r) => r.contains('copy')), isTrue, reason: 'no re-encode needed');
    }, skip: HostAudioTools.skipReason);

    test('Meta: a mono 16-bit PCM WAV at 24 kHz', () async {
      final src = await HostAudioTools.tone(p.join(root.path, 'a b.m4a'), 2);
      final prepared = await MetaClient(apiKey: 'k').prepareUpload(src);
      final bytes = await File(prepared.path).readAsBytes();
      final h = ByteData.sublistView(bytes, 0, 44);
      expect(String.fromCharCodes(bytes.sublist(0, 4)), 'RIFF');
      expect(h.getUint16(22, Endian.little), 1, reason: 'mono');
      expect(h.getUint32(24, Endian.little), 24000);
      expect(h.getUint16(34, Endian.little), 16);
      await prepared.dispose();
    }, skip: HostAudioTools.skipReason);

    test('voice clips: cut ranges, normalize and the lead-in, with real lengths', () async {
      final src = await HostAudioTools.tone(p.join(root.path, 'src.m4a'), 20);
      final cut = await VoiceAudio.cutRanges(src, [(startMs: 1000, endMs: 4000), (startMs: 10000, endMs: 12000)],
          outPath: p.join(root.path, 'cut.m4a'));
      expect(cut.durationMs, closeTo(5000, 150));
      final norm = await VoiceAudio.normalize(src, outPath: p.join(root.path, 'norm.m4a'));
      expect(norm.durationMs, closeTo(20000, 150));

      final leadIn = await VoiceLeadIn.build([
        LeadInPersonInput(profileId: 'p1', name: 'Mary', clipPaths: [cut.path]),
      ], workDir: p.join(root.path, 'lead'));
      final piece = await HostAudioTools.tone(p.join(root.path, 'piece.m4a'), 4);
      final out = await leadIn.prependTo(piece, outPath: p.join(root.path, 'with lead.wav'));
      expect(await host.durationMs(out), closeTo((leadIn.plan.seconds + 4) * 1000, 150));
      await leadIn.dispose();
    }, skip: HostAudioTools.skipReason);
  });

  test('cut audio a killed transcription left goes at app start, in the step every job waits for', () async {
    restore = () {};
    mockStorage();
    final db = memoryDb();
    addTearDown(db.close);
    final left = [
      File(p.join(cache.path, 'transcription_chunks', 'killed-run', 'chunk_0.m4a')),
      File(p.join(cache.path, 'meta_wav', 'Weekly sync.wav')),
    ];
    final other = File(p.join(cache.path, 'voice_play', 'clip.m4a'));
    for (final f in [...left, other]) {
      await f.create(recursive: true);
    }
    final app = dbContainer(db);
    addTearDown(app.dispose);
    await app.read(interruptedJobsRecoveryProvider.future);
    expect([for (final f in left) f.existsSync()], [false, false]);
    expect(other.existsSync(), isTrue);
  });

  test('the phone uses FFmpegKit and just_audio', () {
    restore = () {};
    expect(AudioTools.instance, isA<PlatformAudioTools>());
  });
}
