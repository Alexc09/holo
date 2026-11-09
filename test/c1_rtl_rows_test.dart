// Q3 #11: user content in Home / Library rows follows its own script. An
// Arabic title reads right-to-left: it sits on the right and is cut on the
// left; app chrome and Latin titles stay LTR.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/database/app_database.dart';
import 'package:vesper/core/services/key_health.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/features/home/widgets/recording_list_tile.dart';
import 'package:vesper/features/library/widgets/library_rows.dart';
import 'package:vesper/features/transcription/services/background_transcription_manager.dart';

const _arabicShort = 'اجتماع الفريق';
const _arabicLong = 'اجتماع الفريق الأسبوعي لمراجعة خطة المنتج والجدول الزمني والميزانية للربع القادم';

Recording _rec(String id, String title) => Recording(
      id: id,
      title: title,
      folder: 'Default',
      audioFilePath: '/nowhere/$id.m4a',
      durationMs: 60000,
      fileSize: 1,
      isTranscribed: false,
      createdAt: DateTime(2026, 11, 7, 12),
      jobStatus: JobStatus.idle,
    );

Widget _app(Widget child, {List<Override> overrides = const []}) => ProviderScope(
      overrides: overrides,
      child: MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: Scaffold(body: Align(alignment: Alignment.topLeft, child: SizedBox(width: 360, child: child))),
      ),
    );

RenderParagraph _para(WidgetTester tester, String text) =>
    tester.renderObject<RenderParagraph>(find.text(text, findRichText: true).first);

/// Left / right of the painted glyphs, in the paragraph's own box.
(double, double) _ink(RenderParagraph p) {
  final boxes = p.getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: p.text.toPlainText().length));
  return (boxes.map((b) => b.left).reduce((a, b) => a < b ? a : b), boxes.map((b) => b.right).reduce((a, b) => a > b ? a : b));
}

void main() {
  Future<void> pumpTile(WidgetTester tester, String title) => tester.pumpWidget(_app(
        RecordingListTile(recording: _rec('r', title)),
        overrides: [
          transcriptionStatusProvider('r').overrideWithValue(const TranscriptionStatus(state: TranscriptionState.notTranscribed)),
          hasAnyKeyProvider.overrideWithValue(true),
        ],
      ));

  testWidgets('Home row: a short Arabic title sits on the right', (tester) async {
    await pumpTile(tester, _arabicShort);
    final p = _para(tester, _arabicShort);
    expect(p.textDirection, TextDirection.rtl);
    final (left, right) = _ink(p);
    expect(right, moreOrLessEquals(p.size.width, epsilon: 1), reason: 'starts at the right edge');
    expect(left, greaterThan(40), reason: 'the free space is on the left');
  });

  testWidgets('Home row: a long Arabic title is cut on the left (ellipsis at its end)', (tester) async {
    await pumpTile(tester, _arabicLong);
    final p = _para(tester, _arabicLong);
    expect(p.textDirection, TextDirection.rtl);
    expect(p.didExceedMaxLines, isTrue);
    // The first character is the rightmost glyph; the cut (and "…") is on the left.
    final first = p.getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: 1)).single;
    expect(first.right, moreOrLessEquals(p.size.width, epsilon: 1));
  });

  testWidgets('Home row: a Latin title stays left-to-right', (tester) async {
    await pumpTile(tester, 'Weekly sync');
    final p = _para(tester, 'Weekly sync');
    expect(p.textDirection, TextDirection.ltr);
    expect(_ink(p).$1, moreOrLessEquals(0, epsilon: 1));
  });

  testWidgets('Library folder row: an Arabic folder name reads right-to-left; chrome stays LTR', (tester) async {
    await tester.pumpWidget(_app(Column(children: [
      LibraryRow(label: _arabicShort, onTap: () {}),
      LibraryRow(label: 'All recordings', onTap: () {}),
    ])));
    final ar = _para(tester, _arabicShort);
    expect(ar.textDirection, TextDirection.rtl);
    expect(_ink(ar).$2, moreOrLessEquals(ar.size.width, epsilon: 1));
    expect(_para(tester, 'All recordings').textDirection, TextDirection.ltr);
  });
}
