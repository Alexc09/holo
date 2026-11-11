// D4: (1) audio import lets every supported format through the system picker
// (Q1 bug 1: .m4a greyed out on API 36); (2) diarized segments are merged
// into speaker turns at transcription time (Q1 bug 12: 587 rows for ~120
// turns, leading spaces, a 1-word Unknown counted as a 4th speaker).
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:holo/core/api/meta_client.dart';
import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/features/home/services/audio_import_service.dart';
import 'package:holo/features/transcription/services/transcript_turns.dart';
import 'package:holo/features/transcription/services/transcription_service.dart';

import 't1_fake_http.dart';

class _FakePicker extends FilePicker {
  FileType? type;
  List<String>? allowedExtensions;
  bool? withData;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    this.type = type;
    this.allowedExtensions = allowedExtensions;
    this.withData = withData;
    return FilePickerResult([PlatformFile(name: 'meeting.m4a', size: 3)]);
  }
}

TranscriptionSegment seg(String speaker, double start, double end, String text) =>
    TranscriptionSegment(speaker: speaker, start: start, end: end, text: text);

/// The app's .txt export of the Q1 15-min OpenAI transcript, back into
/// segments: "[A] (00:04 - 00:04)\n Elena,\n".
List<TranscriptionSegment> loadMeetingFixture() {
  final text = File('test/fixtures/meeting15min_openai.txt').readAsStringSync();
  double sec(String m, String s) => int.parse(m) * 60.0 + int.parse(s);
  return [
    for (final m in RegExp(r'^\[(\w+)\] \((\d+):(\d+) - (\d+):(\d+)\)\n(.*)$', multiLine: true).allMatches(text))
      seg(m[1]!, sec(m[2]!, m[3]!), sec(m[4]!, m[5]!), m[6]!),
  ];
}

int words(Iterable<TranscriptionSegment> segs) =>
    segs.expand((s) => s.text.split(RegExp(r'\s+'))).where((w) => w.isNotEmpty).length;

void main() {
  group('Import: picker and allowed types', () {
    test('every supported format is accepted, case-insensitively', () {
      for (final name in [
        'meeting.m4a', 'MEETING.M4A', 'call.mp4', 'a.mp3', 'a.wav', 'a.aac', 'a.ogg', 'a.flac', 'a.webm',
      ]) {
        expect(AudioImportService.isSupported(name), isTrue, reason: name);
      }
    });

    test('formats the transcription path cannot take are refused', () {
      for (final name in ['memo.amr', 'memo.3gp', 'voice.opus', 'notes.pdf', 'noext', 'trailingdot.', '.m4a']) {
        expect(AudioImportService.isSupported(name), isFalse, reason: name);
      }
      expect(AudioImportService.supportedList, '.m4a, .mp4, .mp3, .wav, .aac, .ogg, .flac, .webm');
    });

    test('the picker asks for audio/*, not an extension list (m4a → one MIME on Android)', () async {
      final fake = _FakePicker();
      FilePicker.platform = fake;
      final files = await AudioImportService().pickAudioFiles();
      expect(fake.type, FileType.audio);
      expect(fake.allowedExtensions, isNull);
      expect(fake.withData, isFalse, reason: 'withData loads the file into Java memory: big files crash');
      expect(files!.single.name, 'meeting.m4a');
    });
  });

  group('TranscriptTurns.merge', () {
    test('trims text, drops empty pieces and joins one speaker across small gaps', () {
      final out = TranscriptTurns.merge([
        seg('A', 0, 4, ' The roadmap has three bets.'),
        seg('A', 4.2, 4.6, ' Elena,'),
        seg('A', 5.0, 6.0, ' can you take the next one?'),
        seg('A', 6.0, 6.1, '   '),
        seg('B', 7.0, 7.4, ' Okay,'),
      ]);
      expect(out.map((s) => (s.speaker, s.start, s.end, s.text)), [
        ('A', 0, 6, 'The roadmap has three bets. Elena, can you take the next one?'),
        ('B', 7.0, 7.4, 'Okay,'),
      ]);
    });

    test('a gap over 1.5 s, a turn over 60 s or over 1000 chars starts a new turn', () {
      expect(TranscriptTurns.merge([seg('A', 0, 2, 'one'), seg('A', 3.6, 5, 'two')]).length, 2);
      expect(TranscriptTurns.merge([seg('A', 0, 2, 'one'), seg('A', 3.5, 5, 'two')]).length, 1);
      expect(TranscriptTurns.merge([seg('A', 0, 59, 'one'), seg('A', 59.5, 61, 'two')]).length, 2);
      final long = 'x' * 600;
      expect(TranscriptTurns.merge([seg('A', 0, 2, long), seg('A', 2, 4, long)]).length, 2);
    });

    test('a tiny Unknown folds into the nearer known neighbour (next on a tie)', () {
      final tie = TranscriptTurns.merge([
        seg('B', 897, 898, 'Go ahead, Marcus.'),
        seg('Unknown', 899, 899, ' Good.'),
        seg('C', 900, 901, ' Question, Elena,'),
      ]);
      expect(tie.map((s) => (s.speaker, s.text)), [('B', 'Go ahead, Marcus.'), ('C', 'Good. Question, Elena,')]);
      expect(tie.last.start, 899);

      final nearPrev = TranscriptTurns.merge([
        seg('A', 0, 3, 'I think so'),
        seg('Unknown', 3.1, 3.4, 'too.'),
        seg('B', 6, 8, 'Right.'),
      ]);
      expect(nearPrev.map((s) => (s.speaker, s.text, s.end)), [('A', 'I think so too.', 3.4), ('B', 'Right.', 8)]);

      // Between two pieces of one speaker: one turn, even past the gap rule.
      final between = TranscriptTurns.merge([
        seg('A', 0, 2, 'So'),
        seg('Unknown', 3, 3.5, 'um'),
        seg('A', 5, 6, 'anyway.'),
      ]);
      expect(between.map((s) => (s.speaker, s.text)), [('A', 'So um anyway.')]);
    });

    test('a real Unknown stretch, or a transcript with no speakers, keeps its label', () {
      final longUnknown = seg('Unknown', 10, 20, 'This part was not attributed to anyone at all.');
      expect(TranscriptTurns.merge([seg('A', 0, 9, 'Hi.'), longUnknown]).map((s) => s.speaker), ['A', 'Unknown']);
      expect(TranscriptTurns.merge([seg('Unknown', 0, 0.5, 'Hi.')]).single.speaker, 'Unknown');
    });
  });

  group('Q1 meeting fixture (OpenAI diarized, 15 min)', () {
    final raw = loadMeetingFixture();

    void expectClean(List<TranscriptionSegment> turns) {
      expect(turns.length, inInclusiveRange(115, 130));
      expect(turns.where((s) => s.text != s.text.trim()), isEmpty, reason: 'no leading/trailing spaces');
      expect(turns.map((s) => s.speaker).toSet(), {'A', 'B', 'C'}, reason: 'no phantom Unknown');
      expect(turns.where((s) => s.text == 'Elena,'), isEmpty);
      expect(words(turns), words(raw), reason: 'no words lost');
      for (var i = 1; i < turns.length; i++) {
        expect(turns[i].start, greaterThanOrEqualTo(turns[i - 1].start));
      }
      for (final t in turns) {
        expect(t.text.length, lessThanOrEqualTo(TranscriptTurns.maxTurnChars + 20));
      }
    }

    test('raw shape: 587 rows, leading spaces, one Unknown', () {
      expect(raw.length, 587);
      expect(raw.first.text, startsWith(' '));
      expect(raw.where((s) => s.speaker == 'Unknown').length, 1);
    });

    test('merged as one list: about 120 turns, clean', () {
      final turns = TranscriptTurns.merge(raw);
      expectClean(turns);
      expect(turns.first.text,
          'The roadmap for next quarter has three big vets and I want us to agree on the order. Elena, can you take the next one?');
      expect((turns.first.start, turns.first.end), (0, 6));
    });

    test('merged per 300 s chunk (what the service does): still about 120 turns', () {
      final turns = <TranscriptionSegment>[];
      for (var c = 0; c * 300 < 908; c++) {
        final part = raw.where((s) => s.start >= c * 300 && s.start < (c + 1) * 300).toList();
        turns.addAll(TranscriptTurns.merge(part));
      }
      expectClean(turns);
      // A cut can only split a turn, never join two.
      expect(turns.length, greaterThanOrEqualTo(TranscriptTurns.merge(raw).length));
    });

    test('Meta-style turns merge the same way', () {
      // Meta returns turns already; re-labelled fragments must give the same result.
      final meta = [for (final s in raw) seg(s.speaker, s.start, s.end, s.text.trim())];
      final a = TranscriptTurns.merge(raw);
      final b = TranscriptTurns.merge(meta);
      expect(b.map((s) => (s.speaker, s.start, s.end, s.text)), a.map((s) => (s.speaker, s.start, s.end, s.text)));
      // And already-whole turns are left alone.
      expect(TranscriptTurns.merge(a).length, a.length);
    });
  });

  group('Pipeline: merge applies at transcription time', () {
    final http = FakeHttp();
    late Directory tmp;
    late AppDatabase db;
    setUpAll(() {
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      HttpOverrides.global = http;
    });
    tearDownAll(() => HttpOverrides.global = null);
    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('d4_turns_');
      db = AppDatabase.forTesting(NativeDatabase.memory());
    });
    tearDown(() async {
      await db.close();
      await tmp.delete(recursive: true);
    });

    final fragments = [
      {'speaker': 'A', 'start': 0.0, 'end': 4.0, 'text': ' The roadmap has three bets.'},
      {'speaker': 'A', 'start': 4.1, 'end': 4.5, 'text': ' Elena,'},
      {'speaker': 'A', 'start': 4.9, 'end': 6.0, 'text': ' can you take the next one?'},
      {'speaker': 'Unknown', 'start': 6.6, 'end': 6.8, 'text': ' Okay,'},
      {'speaker': 'B', 'start': 7.0, 'end': 9.0, 'text': ' tickets are down eleven per cent.'},
    ];

    test('OpenAI diarized reply → stored segments are trimmed turns, no Unknown', () async {
      http.handler = (_) => FakeReply.json(200, {'text': 'x', 'segments': fragments});
      final audio = File(p.join(tmp.path, 'r1.m4a'))..writeAsBytesSync(List.filled(1024, 7));
      await db.insertRecording(RecordingsCompanion.insert(
        id: 'r1',
        title: 'Roadmap',
        audioFilePath: audio.path,
        durationMs: const Value(9000),
        fileSize: const Value(1024),
      ));
      final result = await TranscriptionService().transcribe(
        audio.path,
        OpenAIClient(apiKey: 'sk-d4turns0000000000000000'),
        database: db,
        recordingId: 'r1',
        durationMs: 9000,
      );
      expect(result.segments.length, 2);

      final t = (await db.getTranscriptForRecording('r1'))!;
      final segs = await db.getSegments(t.id);
      expect(segs.map((s) => (s.speakerId, s.startMs, s.endMs, s.orderIndex, s.segmentText)), [
        ('A', 0, 6000, 0, 'The roadmap has three bets. Elena, can you take the next one?'),
        ('B', 6600, 9000, 1, 'Okay, tickets are down eleven per cent.'),
      ]);
    });

    test('Meta Muse turns still parse, and merge to the same turns', () async {
      http.handler = (_) => FakeReply.json(200, {
            'transcript': 'x',
            'turns': [
              for (final f in fragments)
                {
                  'speaker': f['speaker'],
                  'startMs': ((f['start'] as double) * 1000).round(),
                  'endMs': ((f['end'] as double) * 1000).round(),
                  'transcript': f['text'],
                }
            ],
          });
      final wav = File(p.join(tmp.path, 'c.wav'))..writeAsBytesSync(List.filled(64, 1));
      final parsed = await MetaClient(apiKey: 'meta-d4turns').transcribe(wav.path);
      expect(parsed.segments.length, 5);
      final turns = TranscriptTurns.merge(parsed.segments);
      expect(turns.map((s) => (s.speaker, s.start, s.end, s.text)), [
        ('A', 0.0, 6.0, 'The roadmap has three bets. Elena, can you take the next one?'),
        ('B', 6.6, 9.0, 'Okay, tickets are down eleven per cent.'),
      ]);
    });
  });
}
