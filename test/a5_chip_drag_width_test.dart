// A5: when a drag starts, every folder chip shows its count. The count used
// to widen each chip, so the chips slid sideways and a different chip ended
// up under the finger (QA aimed at Work and landed on Zed or Bin). Now the
// count is a small badge on the chip's corner: no chip moves or resizes.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/home/widgets/folder_chip_rail.dart';

const _folders = ['Default', 'Work', 'Zed', 'Bin'];
const _counts = {'Default': 12, 'Work': 3, 'Zed': 140, 'Bin': 7};

Widget _app(Widget rail, {TextDirection dir = TextDirection.ltr}) => MaterialApp(
      theme: AppTheme.fromMode(HoloThemeId.light),
      home: Directionality(textDirection: dir, child: Scaffold(body: Align(alignment: Alignment.topLeft, child: rail))),
    );

FolderChipRail _rail(Map<String, GlobalKey> keys, {required bool dragging, String? hover}) => FolderChipRail(
      folders: _folders,
      counts: _counts,
      selected: null,
      onSelect: (_) {},
      onHold: (_) {},
      chipKeys: keys,
      dragging: dragging,
      dropStates: {for (final f in _folders) f: ChipDropState(hover: hover == f, showCount: dragging)},
      onNewFolder: () {},
    );

/// The chip's laid-out box (before the hover's 1.06 scale, a paint transform).
Rect _layoutRect(GlobalKey key) {
  final box = key.currentContext!.findRenderObject()! as RenderBox;
  final parent = box.parent! as RenderBox;
  return box.localToGlobal(Offset.zero, ancestor: parent) & box.size;
}

void main() {
  for (final dir in TextDirection.values) {
    testWidgets('starting a drag never moves or resizes a chip (${dir.name})', (tester) async {
      tester.view.physicalSize = const Size(1600, 400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final keys = <String, GlobalKey>{};

      await tester.pumpWidget(_app(_rail(keys, dragging: false), dir: dir));
      await tester.pumpAndSettle();
      final before = {for (final f in _folders) f: tester.getRect(find.byKey(keys[f]!))};
      final sizes = {for (final f in _folders) f: _layoutRect(keys[f]!).size};
      final plus = tester.getRect(find.byType(NewFolderChip));
      expect(
        tester.widget<AnimatedOpacity>(find.ancestor(of: find.text('3'), matching: find.byType(AnimatedOpacity)).first).opacity,
        0,
        reason: 'no counts at rest',
      );

      // The drag starts; the finger is over Work.
      await tester.pumpWidget(_app(_rail(keys, dragging: true, hover: 'Work'), dir: dir));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 30));
        for (final f in _folders) {
          expect(_layoutRect(keys[f]!).size, sizes[f], reason: '$f resized mid-animation (frame $i)');
          if (f != 'Work') expect(tester.getRect(find.byKey(keys[f]!)), before[f], reason: '$f moved (frame $i)');
        }
      }
      await tester.pumpAndSettle();
      for (final f in _folders) {
        expect(_layoutRect(keys[f]!).size, sizes[f], reason: '$f resized');
        if (f != 'Work') expect(tester.getRect(find.byKey(keys[f]!)), before[f], reason: '$f moved');
      }
      // Work only grows in place (its 1.06 hover scale), around the same centre.
      expect(tester.getRect(find.byKey(keys['Work']!)).center, before['Work']!.center);
      expect(tester.getRect(find.byType(NewFolderChip)), plus);

      // Every count still shows, on the chip's end corner.
      for (final f in _folders) {
        final count = tester.getRect(find.text('${_counts[f]}'));
        final chip = before[f]!;
        if (dir == TextDirection.ltr) {
          expect(count.right, greaterThan(chip.right - 24), reason: '$f count at the end (right) corner');
        } else {
          expect(count.left, lessThan(chip.left + 24), reason: '$f count at the end (left) corner');
        }
        expect(count.top, lessThan(chip.center.dy), reason: '$f count on the top corner');
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the counts go when the drag ends; the chips stay put', (tester) async {
    tester.view.physicalSize = const Size(1600, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final keys = <String, GlobalKey>{};
    await tester.pumpWidget(_app(_rail(keys, dragging: true)));
    await tester.pumpAndSettle();
    final during = {for (final f in _folders) f: tester.getRect(find.byKey(keys[f]!))};
    await tester.pumpWidget(_app(_rail(keys, dragging: false)));
    await tester.pumpAndSettle();
    for (final f in _folders) {
      expect(tester.getRect(find.byKey(keys[f]!)), during[f]);
    }
    final badge = tester.widget<AnimatedOpacity>(
      find.ancestor(of: find.text('3'), matching: find.byType(AnimatedOpacity)).first,
    );
    expect(badge.opacity, 0);
  });
}
