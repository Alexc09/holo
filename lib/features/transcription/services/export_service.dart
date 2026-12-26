import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:path_provider/path_provider.dart';
import 'package:intl/intl.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/duration_formatter.dart';
import '../../../core/utils/transcript_context.dart';

enum ExportFormat { txt, srt, vtt, pdf }

/// File name (without extension) for an exported transcript. Removes only
/// filesystem-illegal and control characters, so non-Latin titles keep their
/// letters (Dart's `\w` is ASCII-only and used to strip "会議" to nothing),
/// turns whitespace runs into a single `_`, and falls back to "transcript"
/// when nothing visible is left.
String exportFileStem(String title) {
  final stem = title
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '')
      .trim()
      .replaceAll(RegExp(r'[\s_]+'), '_')
      .replaceAll(RegExp(r'^[._]+|[._]+$'), '');
  return stem.isEmpty ? 'transcript' : stem;
}

/// The PDF fonts: the app's bundled Inter. The PDF default (Helvetica) has
/// no "•", curly quotes, "≈" or non-Latin-1 letters and drew them as boxes.
Future<pw.ThemeData> loadPdfTheme() async {
  final regular = await rootBundle.load('assets/fonts/Inter-Regular.ttf');
  final bold = await rootBundle.load('assets/fonts/Inter-Bold.ttf');
  return pw.ThemeData.withFont(base: pw.Font.ttf(regular), bold: pw.Font.ttf(bold));
}

class ExportService {
  ExportService({Future<pw.ThemeData> Function()? pdfTheme}) : _pdfTheme = pdfTheme ?? loadPdfTheme;

  final Future<pw.ThemeData> Function() _pdfTheme;

  /// Points a PDF page must have left for a heading (a speaker's name and
  /// time, or Summary) and the first lines of what it heads.
  static const _headingRoom = 72.0;

  /// File extension (no dot) for [format].
  static String extensionFor(ExportFormat format) => format.name;

  String generateTxt({
    required String title,
    required List<TranscriptSegment> segments,
    String? summary,
  }) {
    final buffer = StringBuffer();
    buffer.writeln('Transcript: $title');
    buffer.writeln('');

    for (final segment in segments) {
      final start = _formatMinSec(segment.startMs);
      final end = _formatMinSec(segment.endMs);
      buffer.writeln('[${TranscriptContext.displayName(segment)}] ($start - $end)');
      buffer.writeln(segment.segmentText);
      buffer.writeln('');
    }

    if (summary != null) {
      buffer.writeln('---');
      buffer.writeln('Summary:');
      buffer.writeln(summary);
    }

    return buffer.toString();
  }

  String generateSrt(List<TranscriptSegment> segments) {
    final buffer = StringBuffer();

    for (var i = 0; i < segments.length; i++) {
      final segment = segments[i];
      buffer.writeln('${i + 1}');
      buffer.writeln(
          '${_formatSrtTimestamp(segment.startMs)} --> ${_formatSrtTimestamp(segment.endMs)}');
      buffer.writeln('[${TranscriptContext.displayName(segment)}] ${segment.segmentText}');
      buffer.writeln('');
    }

    return buffer.toString();
  }

  String generateVtt(List<TranscriptSegment> segments) {
    final buffer = StringBuffer();
    buffer.writeln('WEBVTT');
    buffer.writeln('');

    for (final segment in segments) {
      buffer.writeln(
          '${_formatVttTimestamp(segment.startMs)} --> ${_formatVttTimestamp(segment.endMs)}');
      buffer.writeln('<v ${TranscriptContext.displayName(segment)}>${segment.segmentText}');
      buffer.writeln('');
    }

    return buffer.toString();
  }

  pw.Document generatePdf({
    required String title,
    required List<TranscriptSegment> segments,
    String? summary,
    int? durationMs,
    DateTime? createdAt,
    pw.ThemeData? theme,
  }) {
    final doc = pw.Document(theme: theme);

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(40),
        build: (context) {
          final widgets = <pw.Widget>[];

          // Title
          widgets.add(pw.Text(
            title,
            style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold),
          ));
          widgets.add(pw.SizedBox(height: 8));

          // Metadata line
          final meta = <String>[];
          if (createdAt != null) {
            meta.add(DateFormat('yyyy-MM-dd HH:mm').format(createdAt));
          }
          if (durationMs != null && durationMs > 0) {
            meta.add('Duration: ${DurationFormat.length(Duration(milliseconds: durationMs))}');
          }
          if (meta.isNotEmpty) {
            widgets.add(pw.Text(
              meta.join(' | '),
              style: pw.TextStyle(fontSize: 10, color: PdfColors.grey700),
            ));
            widgets.add(pw.SizedBox(height: 16));
          }

          // Segments
          for (final segment in segments) {
            final start = _formatMinSec(segment.startMs);
            final end = _formatMinSec(segment.endMs);
            // A new page when the name's own text couldn't start under it.
            widgets.add(pw.NewPage(freeSpace: _headingRoom));
            widgets.add(pw.RichText(
              text: pw.TextSpan(
                children: [
                  pw.TextSpan(
                    text: '${TranscriptContext.displayName(segment)} ',
                    style: pw.TextStyle(
                        fontSize: 11, fontWeight: pw.FontWeight.bold),
                  ),
                  pw.TextSpan(
                    text: '($start - $end)',
                    style: pw.TextStyle(
                        fontSize: 9, color: PdfColors.grey600),
                  ),
                ],
              ),
            ));
            widgets.add(pw.SizedBox(height: 2));
            widgets.add(pw.Text(
              segment.segmentText,
              style: const pw.TextStyle(fontSize: 11),
              overflow: pw.TextOverflow.span,
            ));
            widgets.add(pw.SizedBox(height: 10));
          }

          // Summary
          if (summary != null) {
            widgets.add(pw.NewPage(freeSpace: _headingRoom));
            widgets.add(pw.Divider());
            widgets.add(pw.SizedBox(height: 8));
            widgets.add(pw.Text(
              'Summary',
              style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
            ));
            widgets.add(pw.SizedBox(height: 6));
            widgets.add(pw.Text(
              summary,
              style: const pw.TextStyle(fontSize: 11),
              overflow: pw.TextOverflow.span,
            ));
          }

          return widgets;
        },
      ),
    );

    return doc;
  }

  /// The exported file's contents for [format].
  Future<Uint8List> exportBytes({
    required ExportFormat format,
    required String title,
    required List<TranscriptSegment> segments,
    String? summary,
    int? durationMs,
    DateTime? createdAt,
  }) async {
    switch (format) {
      case ExportFormat.pdf:
        final doc = generatePdf(
          title: title,
          segments: segments,
          summary: summary,
          durationMs: durationMs,
          createdAt: createdAt,
          theme: await _pdfTheme(),
        );
        return doc.save();
      case ExportFormat.txt:
        return utf8.encode(generateTxt(title: title, segments: segments, summary: summary));
      case ExportFormat.srt:
        return utf8.encode(generateSrt(segments));
      case ExportFormat.vtt:
        return utf8.encode(generateVtt(segments));
    }
  }

  Future<String> exportToFile({
    required ExportFormat format,
    required String title,
    required List<TranscriptSegment> segments,
    String? summary,
    int? durationMs,
    DateTime? createdAt,
    String? outputDir,
  }) async {
    final dir = outputDir != null ? Directory(outputDir) : await getTemporaryDirectory();
    if (outputDir != null && !dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    final file = File('${dir.path}/${exportFileStem(title)}.${extensionFor(format)}');
    await file.writeAsBytes(await exportBytes(
      format: format,
      title: title,
      segments: segments,
      summary: summary,
      durationMs: durationMs,
      createdAt: createdAt,
    ));
    return file.path;
  }

  String _formatMinSec(int ms) {
    final seconds = ms ~/ 1000;
    final minutes = seconds ~/ 60;
    final secs = seconds % 60;
    return '${minutes.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }

  String _formatSrtTimestamp(int ms) {
    final hours = ms ~/ 3600000;
    final minutes = (ms % 3600000) ~/ 60000;
    final seconds = (ms % 60000) ~/ 1000;
    final millis = ms % 1000;
    return '${hours.toString().padLeft(2, '0')}:'
        '${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')},'
        '${millis.toString().padLeft(3, '0')}';
  }

  String _formatVttTimestamp(int ms) {
    final hours = ms ~/ 3600000;
    final minutes = (ms % 3600000) ~/ 60000;
    final seconds = (ms % 60000) ~/ 1000;
    final millis = ms % 1000;
    return '${hours.toString().padLeft(2, '0')}:'
        '${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')}.'
        '${millis.toString().padLeft(3, '0')}';
  }
}
