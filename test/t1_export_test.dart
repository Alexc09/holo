// T1: transcript export (TXT / SRT / VTT / PDF) and the shared filename
// helpers.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/utils/duration_formatter.dart';
import 'package:holo/core/utils/filename_sanitizer.dart';
import 'package:holo/features/transcription/services/export_service.dart';
import 'package:holo/features/transcription/widgets/transcript_tab.dart' show formatTranscriptLines;

TranscriptSegment seg(int i, String speaker, int start, int end, String text) => TranscriptSegment(
      id: i,
      transcriptId: 't',
      speakerId: speaker,
      speakerLabel: speaker,
      startMs: start,
      endMs: end,
      segmentText: text,
      orderIndex: i,
    );

void main() {
  // The PDF loads its font (Inter) from the asset bundle.
  TestWidgetsFlutterBinding.ensureInitialized();
  final service = ExportService();
  final segments = [
    seg(0, 'Ann', 0, 4500, 'Hello.'),
    seg(1, 'Ben', 3723004, 3725999, 'An hour in.'),
  ];

  test('TXT: title, one block per line with speaker and m:ss range, summary at the end', () {
    final txt = service.generateTxt(title: 'Sync', segments: segments, summary: 'Short.');
    expect(txt, startsWith('Transcript: Sync\n\n[Ann] (00:00 - 00:04)\nHello.\n\n'));
    expect(txt, contains('[Ben] (62:03 - 62:05)\nAn hour in.'), reason: 'minutes are not wrapped at 60');
    expect(txt.trimRight(), endsWith('---\nSummary:\nShort.'));
    expect(service.generateTxt(title: 'Sync', segments: segments), isNot(contains('Summary:')));
  });

  test('SRT: numbered cues, hh:mm:ss,mmm, speaker in brackets', () {
    final srt = service.generateSrt(segments);
    expect(srt, startsWith('1\n00:00:00,000 --> 00:00:04,500\n[Ann] Hello.\n\n2\n01:02:03,004 --> 01:02:05,999\n'));
  });

  test('VTT: header, hh:mm:ss.mmm, voice tags', () {
    final vtt = service.generateVtt(segments);
    expect(vtt, startsWith('WEBVTT\n\n00:00:00.000 --> 00:00:04.500\n<v Ann>Hello.\n'));
    expect(vtt, contains('01:02:03.004 --> 01:02:05.999\n<v Ben>An hour in.'));
  });

  // QA core #10: an unnamed speaker was "[B]" in the file while the app and
  // the summary in the same file say "Speaker B".
  test('an unnamed speaker is "Speaker B" in every format, as in the app', () {
    final mixed = [seg(0, 'Sam', 0, 1000, 'Hi.'), seg(1, 'B', 1000, 2000, 'Hello.')];
    final txt = service.generateTxt(title: 'Garden', segments: mixed);
    expect(txt, contains('[Sam] (00:00 - 00:01)'));
    expect(txt, contains('[Speaker B] (00:01 - 00:02)'));
    expect(txt, isNot(contains('[B]')));
    expect(service.generateSrt(mixed), contains('[Speaker B] Hello.'));
    expect(service.generateVtt(mixed), contains('<v Speaker B>Hello.'));
    expect(formatTranscriptLines(mixed), 'Sam (00:00): Hi.\n\nSpeaker B (00:01): Hello.');
  });

  test('empty transcript exports valid empty files', () {
    expect(service.generateSrt(const []), isEmpty);
    expect(service.generateVtt(const []), 'WEBVTT\n\n');
  });

  group('exportToFile', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('t1_export_'));
    tearDown(() => dir.delete(recursive: true));

    test('writes each format with a file-safe name from the title', () async {
      for (final f in ExportFormat.values) {
        final path = await service.exportToFile(
            format: f, title: 'Team: Q3 / plan?', segments: segments, summary: 'S', outputDir: dir.path);
        expect(p.basename(path), 'Team_Q3_plan.${f.name}');
        expect(File(path).lengthSync(), greaterThan(0));
      }
      final pdf = File(p.join(dir.path, 'Team_Q3_plan.pdf')).readAsBytesSync();
      expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
    });

    test('creates a missing output folder', () async {
      final nested = p.join(dir.path, 'a', 'b');
      final path = await service.exportToFile(format: ExportFormat.txt, title: 'x', segments: segments, outputDir: nested);
      expect(File(path).existsSync(), isTrue);
    });

    // Worst-case data: non-Latin titles. Dart's \w is ASCII-only, so the
    // export name loses every letter of a Japanese/Chinese/Cyrillic title.
    test('a non-Latin title keeps a usable, visible file name', () async {
      for (final title in ['会議', 'Встреча', '🎙️']) {
        final path = await service.exportToFile(format: ExportFormat.txt, title: title, segments: segments, outputDir: dir.path);
        final name = p.basename(path);
        expect(name.startsWith('.'), isFalse, reason: '"$title" exported as "$name" (a hidden file with no name)');
      }
    });
  });

  group('shared helpers', () {
    test('sanitizeFilename replaces only illegal characters and trims (backup matching relies on it)', () {
      expect(sanitizeFilename('  a<b>c:d"e/f\\g|h?i*j  '), 'a_b_c_d_e_f_g_h_i_j');
      expect(sanitizeFilename('会議 notes'), '会議 notes');
    });

    test('DurationFormat.timer is unbounded mm:ss; clock adds hours from 1 h', () {
      expect(DurationFormat.timer(const Duration(minutes: 73, seconds: 5)), '73:05');
      expect(DurationFormat.timer(Duration.zero), '00:00');
      expect(DurationFormat.clock(const Duration(minutes: 9, seconds: 7)), '09:07');
      expect(DurationFormat.clock(const Duration(hours: 1, minutes: 2, seconds: 3)), '1:02:03');
      expect(DurationFormat.clock(const Duration(hours: 1, minutes: 2, seconds: 3), padHours: true), '01:02:03');
    });
  });
}
