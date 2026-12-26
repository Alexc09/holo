// L1 (Q1 #8, #17): PDF export draws every character we emit (no missing-glyph
// boxes), and "Save to device" remembers its folder.
import 'dart:async';
import 'dart:convert';
import 'dart:io' show zlib;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/features/transcription/services/export_saver.dart';
import 'package:holo/features/transcription/services/export_service.dart';

TranscriptSegment seg(int i, String speaker, String text) => TranscriptSegment(
      id: i,
      transcriptId: 't',
      speakerId: speaker,
      speakerLabel: speaker,
      startMs: i * 1000,
      endMs: i * 1000 + 900,
      segmentText: text,
      orderIndex: i,
    );

/// Characters the app puts in transcripts and summaries: bullets, curly
/// quotes, middle dot, dashes, ≈, ellipsis, arrows, currency, accented,
/// Greek and Cyrillic names.
const _tricky = '• ’ ‘ “ ” · — – ≈ … → € £ × ° é è ü ö ñ ç å ø ß Łukasz Zoë Ångström Şükrü Ψ Кирилл';

/// Lays out and saves a PDF; returns the pdf package's missing-glyph warnings.
Future<List<String>> missingGlyphWarnings(pw.ThemeData? theme) async {
  final warnings = <String>[];
  // The pdf package prints the warning (debug only) while laying out pages,
  // which happens in addPage as well as save.
  await runZoned(
    () => ExportService()
        .generatePdf(
          title: 'Plan “Aurora” — €149',
          segments: [seg(0, 'Zoë', 'It’s ≈ 3 weeks… → ship'), seg(1, 'Кирилл', _tricky)],
          summary: 'Key points\n• Marketing has the press kit ready.\n• Price · \$149',
          theme: theme,
        )
        .save(),
    zoneSpecification: ZoneSpecification(print: (_, _, _, line) {
      if (line.contains('Unable to find a font')) warnings.add(line);
    }),
  );
  return warnings;
}

/// The words on each page of an exported PDF, in drawing order. In the
/// package's own Helvetica, whose text stays readable in the page streams.
Future<List<String>> _pageTexts(List<TranscriptSegment> segments, {int? durationMs}) async {
  final bytes = await ExportService().generatePdf(title: 'Plan', segments: segments, durationMs: durationMs).save();
  final raw = latin1.decode(bytes);
  return [
    for (final m in RegExp(r'stream\r?\n').allMatches(raw))
      if (!raw.substring(0, m.start).endsWith('end'))
        if (_inflate(bytes.sublist(m.end, raw.indexOf('endstream', m.end))) case final page? when page.contains('BT'))
          [for (final t in RegExp(r'\[\((.*?)(?<!\\)\)\]').allMatches(page)) t[1]!.replaceAll('\\', '')].join(' '),
  ];
}

String? _inflate(List<int> data) {
  try {
    return latin1.decode(zlib.decode(data));
  } on FormatException {
    return null; // Not a compressed stream.
  }
}

class FakeFolders implements ExportFolderPlatform {
  final picks = <String?>[];
  final writes = <(String, String)>[];
  ExportFolder? nextPick;
  final names = <String, String>{};

  @override
  Future<ExportFolder?> pick({String? initialUri}) async {
    picks.add(initialUri);
    final f = nextPick;
    if (f != null) names[f.uri] = f.name;
    return f;
  }

  @override
  Future<String?> folderName(String uri) async => names[uri];

  @override
  Future<String> write(String folderUri, String fileName, Uint8List bytes) async {
    writes.add((folderUri, fileName));
    return fileName;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PDF glyphs (#8)', () {
    test('the bundled PDF font has a glyph for every character we emit', () async {
      final theme = await loadPdfTheme();
      final doc = pw.Document(theme: theme);
      final ctx = pw.Context(document: doc.document);
      for (final font in [theme.defaultTextStyle.font!, theme.defaultTextStyle.fontBold!]) {
        final pdfFont = font.getFont(ctx);
        final missing = _tricky.runes.where((r) => r != 0x20 && !pdfFont.isRuneSupported(r));
        expect(missing.map(String.fromCharCode), isEmpty);
      }
    });

    test('an exported PDF draws "•", curly quotes and accents without boxes', () async {
      expect(await missingGlyphWarnings(await loadPdfTheme()), isEmpty);
    });

    test('the check catches boxes: the old default font (Helvetica) misses "•" and Cyrillic', () async {
      final warnings = await missingGlyphWarnings(null);
      expect(warnings, isNotEmpty);
      expect(warnings.any((w) => w.contains('U+2022')), isTrue);
    });

    test('exportBytes(pdf) uses the bundled font', () async {
      final bytes = await ExportService().exportBytes(
          format: ExportFormat.pdf, title: 'x', segments: [seg(0, 'A', 'hi')], summary: '• one');
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
      expect(String.fromCharCodes(bytes), contains('Inter'), reason: 'Inter is embedded');
    });
  });

  group('PDF layout', () {
    test('the length reads like the app’s', () async {
      final pages = await _pageTexts([seg(0, 'Emma', 'hi')], durationMs: 572600);
      expect(pages.single, contains('Duration: 9:33'));
    });

    test('a speaker’s name and time never end a page', () async {
      final heading = RegExp(r'\(\d\d:\d\d - \d\d:\d\d\)$');
      // Each extra line of the first text moves every heading down a line.
      for (var extra = 0; extra < 12; extra++) {
        final pages = await _pageTexts([
          seg(0, 'Emma', 'word ' * 20 * (extra + 1)),
          for (var i = 1; i < 60; i++) seg(i, i.isOdd ? 'Jake' : 'Emma', 'One short line.'),
        ]);
        expect(pages.length, greaterThan(1));
        for (final page in pages) {
          expect(page.trim(), isNot(matches(heading)), reason: '$extra');
        }
      }
    });

    test('a text longer than a page runs on to the next one', () async {
      final pages = await _pageTexts([seg(0, 'Emma', 'word ' * 3000)]);
      expect(pages.length, greaterThan(1));
    });
  });

  group('Save to device (#17)', () {
    late FakeFolders folders;
    late SharedPreferences prefs;
    final bytes = Uint8List.fromList([1, 2, 3]);
    const docs = ExportFolder('content://tree/primary%3ADocuments', 'Documents');
    const meetings = ExportFolder('content://tree/primary%3ADocuments%2FMeetings', 'Meetings');

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      folders = FakeFolders();
    });

    test('first save asks for a folder and remembers it; the next save skips the picker', () async {
      final saver = ExportSaver(prefs, platform: folders);
      expect(await saver.currentFolder(), isNull);

      folders.nextPick = docs;
      final first = await saver.save('meeting.pdf', bytes);
      expect(folders.picks, [null]);
      expect(first!.folder, 'Documents');
      expect(prefs.getString(PrefKeys.exportFolderUri), docs.uri);

      final second = await saver.save('meeting.txt', bytes);
      expect(folders.picks, hasLength(1), reason: 'no picker the second time');
      expect(second!.folder, 'Documents');
      expect(second.fileName, 'meeting.txt');
      expect(folders.writes, [(docs.uri, 'meeting.pdf'), (docs.uri, 'meeting.txt')]);
      expect((await saver.currentFolder())!.name, 'Documents');
    });

    test('Change folder opens the picker in the last folder and remembers the new one', () async {
      final saver = ExportSaver(prefs, platform: folders);
      folders.nextPick = docs;
      await saver.save('a.pdf', bytes);

      folders.nextPick = meetings;
      final saved = await saver.save('b.pdf', bytes, changeFolder: true);
      expect(folders.picks, [null, docs.uri]);
      expect(saved!.folder, 'Meetings');
      expect(prefs.getString(PrefKeys.exportFolderUri), meetings.uri);
      expect(folders.writes.last, (meetings.uri, 'b.pdf'));
    });

    test('lost access: asks again, starting in the old folder', () async {
      final saver = ExportSaver(prefs, platform: folders);
      folders.nextPick = docs;
      await saver.save('a.pdf', bytes);
      folders.names.clear(); // permission revoked / folder deleted

      folders.nextPick = docs;
      await saver.save('b.pdf', bytes);
      expect(folders.picks, [null, docs.uri]);
    });

    test('backing out of the picker saves nothing and keeps the old folder', () async {
      final saver = ExportSaver(prefs, platform: folders);
      folders.nextPick = docs;
      await saver.save('a.pdf', bytes);

      folders.nextPick = null;
      expect(await saver.save('b.pdf', bytes, changeFolder: true), isNull);
      expect(folders.writes, hasLength(1));
      expect(prefs.getString(PrefKeys.exportFolderUri), docs.uri);
    });
  });
}
