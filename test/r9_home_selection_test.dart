// R9: Home's selection controller ([HomeSelection]) without widgets: select
// mode, toggles, the top bar's Select all / Deselect all, the folder sheet's
// "Select all in folder" and v1's drag-select.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/features/home/screens/home_selection.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized(); // HoloHaptics on drag-select

  late HomeSelection s;
  late int changes;

  setUp(() {
    s = HomeSelection();
    changes = 0;
    s.addListener(() => changes++);
  });

  tearDown(() => s.dispose());

  test('enter picks the held row; exit clears; toggle flips one row', () {
    s.enter('a');
    expect(s.active, isTrue);
    expect(s.toList(), ['a']);
    s.toggle('b');
    s.toggle('a');
    expect(s.toList(), ['b']);
    s.exit();
    expect((s.active, s.count), (false, 0));
    expect(changes, 4);
  });

  test('Select all picks every row; tapped again with all picked, it clears', () {
    s.enter();
    s.toggleAll({'a', 'b'});
    expect(s.toList(), unorderedEquals(['a', 'b']));
    s.toggleAll({'a', 'b'});
    expect((s.active, s.count), (true, 0));
  });

  test('Select all in folder turns select mode on and adds to the picks', () {
    s.enter('x');
    s.exit();
    s.selectAll(['a', 'b']);
    s.selectAll(['c']);
    expect(s.active, isTrue);
    expect(s.toList(), ['a', 'b', 'c']);
  });

  test('drag-select picks rows under the finger, once each, until it ends', () {
    s.enter('a');
    s.startDragSelect('b');
    expect(s.dragSelecting, isTrue);
    final rects = {
      'b': const Rect.fromLTWH(0, 0, 100, 50),
      'c': const Rect.fromLTWH(0, 50, 100, 50),
    };
    final before = changes;
    s.dragSelectAt(const Offset(10, 70), rects);
    s.dragSelectAt(const Offset(20, 80), rects); // already picked: no change
    s.dragSelectAt(const Offset(10, 300), rects); // under no row
    expect(changes - before, 1);
    expect(s.toList(), ['a', 'b', 'c']);
    s.endDragSelect();
    expect(s.dragSelecting, isFalse);
  });

  test('retainOnly forgets rows that are gone without a rebuild', () {
    s.selectAll(['a', 'b', 'c']);
    final before = changes;
    s.retainOnly({'a', 'c'});
    expect(s.toList(), ['a', 'c']);
    expect(changes, before);
  });
}
