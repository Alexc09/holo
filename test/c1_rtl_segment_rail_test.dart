// RTL: the folder rail's count sits 6 dp after its label on the start side's
// far end; a transcript line's now-playing bar is on the start side (right
// in RTL), and its "0:04 – 0:11" time range still reads left to right.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/database/app_database.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/features/home/widgets/folder_chip_rail.dart';
import 'package:vesper/features/transcription/widgets/editable_segment_tile.dart';
import 'package:vesper/features/transcription/widgets/recording_trays.dart' show SpeakerAvatar;

Widget _app(Widget child, TextDirection dir) => ProviderScope(
      child: MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: Directionality(
          textDirection: dir,
          child: Scaffold(body: Align(alignment: Alignment.topCenter, child: SizedBox(width: 360, child: child))),
        ),
      ),
    );

const _seg = TranscriptSegment(
  id: 1,
  transcriptId: 't',
  speakerId: 'A',
  speakerLabel: 'Emma',
  startMs: 4000,
  endMs: 11000,
  segmentText: 'Okay, let us start.',
  orderIndex: 0,
);

Widget _tile() => EditableSegmentTile(
      segment: _seg,
      speakerColor: const Color(0xFF3B82F6),
      editMode: false,
      selectMode: false,
      isSelected: false,
      searchQuery: '',
      onTapTimestamp: () {},
      onToggleSelect: () {},
      onTextEdited: (_) {},
      onSpeakerTap: () {},
      nowPlaying: true,
    );

void main() {
  for (final dir in TextDirection.values) {
    testWidgets('folder rail count: 6 dp on the start side of the number (${dir.name})', (tester) async {
      await tester.pumpWidget(_app(
        FolderChipRail(
          folders: const ['Work'],
          counts: const {'Work': 7},
          selected: null,
          onSelect: (_) {},
          onHold: (_) {},
          chipKeys: {},
          dropStates: const {'Work': ChipDropState(showCount: true)},
          dragging: true,
        ),
        dir,
      ));
      await tester.pumpAndSettle();
      final count = tester.getRect(find.text('7'));
      final label = tester.getRect(find.text('Work'));
      final pad = tester.getRect(find.ancestor(of: find.text('7'), matching: find.byType(Padding)).first);
      if (dir == TextDirection.rtl) {
        expect(count.right, lessThanOrEqualTo(label.left), reason: 'the count follows the label, to its left');
        expect(pad.right - count.right, 6);
      } else {
        expect(count.left, greaterThanOrEqualTo(label.right));
        expect(count.left - pad.left, 6);
      }
    });

    testWidgets('transcript line: now-playing bar on the start side, times read left to right (${dir.name})', (tester) async {
      await tester.pumpWidget(_app(_tile(), dir));
      await tester.pump(const Duration(milliseconds: 500));
      final row = find.descendant(of: find.byType(EditableSegmentTile), matching: find.byType(AnimatedContainer)).first;
      final box = tester.getRect(row);
      final avatar = tester.getRect(find.byType(SpeakerAvatar));
      final border = (tester.widget<AnimatedContainer>(row).decoration! as BoxDecoration).border! as BorderDirectional;
      expect(border.start.width, 3);
      expect(border.end, BorderSide.none);
      // The 3 dp bar insets the start side: the avatar is 12 dp padding + 3 dp
      // bar from the start edge (right in RTL).
      final fromStart = dir == TextDirection.rtl ? box.right - avatar.right : avatar.left - box.left;
      expect(fromStart, moreOrLessEquals(15));

      final time = tester.renderObject<RenderParagraph>(find.text('0:04 – 0:11'));
      expect(time.textDirection, TextDirection.ltr);
      final start = time.getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: 4)).first;
      final end = time.getBoxesForSelection(const TextSelection(baseOffset: 7, extentOffset: 11)).first;
      expect(start.left, lessThan(end.left), reason: '0:04 is painted left of 0:11');
    });
  }
}
