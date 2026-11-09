// A folder's dot colour wraps every 8
// (`max(0, i) % 8`): the 9th folder starts over at the first colour instead
// of every folder from the 9th on getting the 8th.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_theme_ext.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/features/library/widgets/library_rows.dart';

void main() {
  final h = HoloTheme.from(HoloThemeId.light.palette);

  test('wraps every 8; a missing folder (-1) takes the first colour', () {
    for (var i = 0; i < 20; i++) {
      expect(folderDotColor(h, i), h.speakers[i % 8], reason: 'folder $i');
    }
    expect(folderDotColor(h, 8), isNot(folderDotColor(h, 7)));
    expect(folderDotColor(h, -1), h.speakers[0]);
  });

  testWidgets('Library: the 9th and 10th folders paint the 1st and 2nd colours', (tester) async {
    for (final (index, want) in [(8, 0), (9, 1)]) {
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: Scaffold(
          body: FolderRow(
            folder: 'Folder $index',
            count: 1,
            colorIndex: index,
            current: false,
            editing: false,
            onTap: () {},
            onHold: () {},
            onRename: () {},
            onDelete: () {},
          ),
        ),
      ));
      final dot = find.byWidgetPredicate(
        (w) => w is Container && w.decoration is BoxDecoration && (w.decoration! as BoxDecoration).shape == BoxShape.circle,
      );
      expect((tester.widget<Container>(dot.first).decoration! as BoxDecoration).color, h.speakers[want]);
    }
  });
}
