import 'package:flutter_test/flutter_test.dart';
import 'package:holo/features/voices/widgets/add_clip_flow.dart';

void main() {
  group('MakeRoomPlan', () {
    // Sarah: 9 s + 7 s + 8 s = 24 s; a new 14.4 s clip is 8.4 s over.
    const sarah = {'c1': 9000, 'c2': 7000, 'c3': 8000};

    test('nothing ticked: how much must go', () {
      const plan = MakeRoomPlan(clipMs: sarah, newClipMs: 14400, drop: {});
      expect(plan.keptMs, 24000);
      expect(plan.overMs, 8400);
      expect(plan.fits, isFalse);
      expect(plan.status, 'Remove 8.4 s more');
      expect(plan.button, 'Save');
    });

    test('ticking a clip that is enough: fits, and the button names it', () {
      final plan = MakeRoomPlan(clipMs: sarah, newClipMs: 14400, drop: {'c1'});
      expect(plan.keptMs, 15000);
      expect(plan.fits, isTrue);
      expect(plan.status, 'Fits · 29.4 s of 30 s');
      expect(plan.button, 'Remove 1 clip and save');
    });

    test('ticking too little: still over', () {
      final plan = MakeRoomPlan(clipMs: sarah, newClipMs: 14400, drop: {'c2'});
      expect(plan.status, 'Remove 1.4 s more');
      expect(MakeRoomPlan(clipMs: sarah, newClipMs: 14400, drop: {'c2', 'c3'}).button, 'Remove 2 clips and save');
    });

    test('over by less than the 0.1 s the screen shows: fits (QA 1.1.8 Bug 5)', () {
      // Kevin: 10 s + 10 s, so "10 s left"; the imported clip is 10.008 s
      // and reads "10 s" too.
      const kevin = MakeRoomPlan(clipMs: {'a': 10000, 'b': 10000}, newClipMs: 10008, drop: {});
      expect((kevin.overMs, kevin.fits, kevin.status, kevin.button), (0, true, 'Fits · 30 s of 30 s', 'Save'));
      const almost = MakeRoomPlan(clipMs: {'a': 20000}, newClipMs: 10099, drop: {});
      expect((almost.fits, almost.status), (true, 'Fits · 30 s of 30 s'), reason: 'never reads more than 30 s');
    });

    test('a tenth or more over: the remove line never reads 0', () {
      const plan = MakeRoomPlan(clipMs: {'a': 20000}, newClipMs: 10100, drop: {});
      expect((plan.overMs, plan.fits, plan.status), (100, false, 'Remove 0.1 s more'));
    });

    test('exactly 30 s fits', () {
      const plan = MakeRoomPlan(clipMs: {'a': 20000}, newClipMs: 10000, drop: {});
      expect(plan.fits, isTrue);
      expect(plan.status, 'Fits · 30 s of 30 s');
    });
  });
}
