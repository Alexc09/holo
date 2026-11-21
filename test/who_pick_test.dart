// D3.4 logic (no UI yet): WhoPick.toggle under a speech provider's limit of
// people (OpenAI: 4). A tap past the limit ticks nobody and is remembered in
// overLimitTap until the next tick or untick.
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/features/voices/services/who_pick.dart';

void main() {
  group('WhoPick.toggle', () {
    late WhoPick pick;
    late int notified;

    setUp(() {
      pick = WhoPick('rec-1');
      notified = 0;
      pick.addListener(() => notified++);
    });

    test('no limit: ticks and unticks anyone', () {
      for (final id in ['a', 'b', 'c', 'd', 'e']) {
        expect(pick.toggle(id, null), PickTap.ticked);
      }
      expect(pick.picked, {'a', 'b', 'c', 'd', 'e'});
      expect(pick.toggle('c', null), PickTap.unticked);
      expect(pick.picked, {'a', 'b', 'd', 'e'});
      expect(pick.overLimitTap, isNull);
    });

    test('at the limit, a fifth person is not ticked and is remembered', () {
      for (final id in ['a', 'b', 'c', 'd']) {
        pick.toggle(id, 4);
      }
      notified = 0;
      expect(pick.toggle('e', 4), PickTap.overLimit);
      expect(pick.picked, {'a', 'b', 'c', 'd'});
      expect(pick.overLimitTap, 'e');
      expect(notified, 1, reason: 'the picker redraws to explain the limit');
    });

    test('unticking someone clears it, and then the fifth person can be ticked', () {
      for (final id in ['a', 'b', 'c', 'd', 'e']) {
        pick.toggle(id, 4);
      }
      expect(pick.overLimitTap, 'e');
      expect(pick.toggle('b', 4), PickTap.unticked);
      expect(pick.overLimitTap, isNull);
      expect(pick.toggle('e', 4), PickTap.ticked);
      expect(pick.picked, {'a', 'c', 'd', 'e'});
      expect(pick.overLimitTap, isNull);
    });

    test('a ticked person can always be unticked at the limit', () {
      for (final id in ['a', 'b', 'c', 'd']) {
        pick.toggle(id, 4);
      }
      expect(pick.toggle('a', 4), PickTap.unticked);
      expect(pick.picked, {'b', 'c', 'd'});
    });
  });
}
