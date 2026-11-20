import 'dart:ui' show CheckedState, Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/widgets/glass_switch.dart';
import 'package:holo/core/widgets/number_slider.dart';
import 'package:holo/core/widgets/segmented_control.dart';

import 'support/app_harness.dart';

void main() {
  group('GlassSwitch', () {
    testWidgets('semantics: toggled + label, tap toggles', (tester) async {
      final handle = tester.ensureSemantics();
      var value = false;
      await tester.pumpWidget(testApp(StatefulBuilder(
        builder: (context, setState) => GlassSwitch(
          value: value,
          semanticLabel: 'Auto summary',
          onChanged: (v) => setState(() => value = v),
        ),
      )));
      final node = find.bySemanticsLabel('Auto summary');
      final d0 = tester.getSemantics(node).getSemanticsData();
      expect(d0.flagsCollection.isToggled, Tristate.isFalse);
      expect(d0.flagsCollection.isEnabled, Tristate.isTrue);
      expect(d0.hasAction(SemanticsAction.tap), isTrue);

      await tester.tap(find.byType(GlassSwitch));
      await tester.pumpAndSettle();
      expect(value, isTrue);
      expect(tester.getSemantics(node).flagsCollection.isToggled, Tristate.isTrue);

      // TalkBack double-tap goes through the semantics tap action.
      tester.semantics.tap(find.semantics.byLabel('Auto summary'));
      await tester.pumpAndSettle();
      expect(value, isFalse);
      handle.dispose();
    });

    testWidgets('a drag past the middle turns it on; a short drag springs back', (tester) async {
      var value = false;
      await tester.pumpWidget(testApp(Center(
        child: StatefulBuilder(
          builder: (context, setState) => GlassSwitch(value: value, onChanged: (v) => setState(() => value = v)),
        ),
      )));
      final c = tester.getCenter(find.byType(GlassSwitch));
      await tester.dragFrom(c - const Offset(14, 0), const Offset(30, 0));
      await tester.pumpAndSettle();
      expect(value, isTrue);

      await tester.dragFrom(c + const Offset(10, 0), const Offset(-4, 0)); // under the slop: a tap-sized wiggle
      await tester.pumpAndSettle();
      expect(value, isFalse, reason: 'a wiggle is a tap, which toggles');
    });

    testWidgets('disabled: no tap action, dimmed', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(testApp(const GlassSwitch(value: true, onChanged: null, semanticLabel: 'Off limits')));
      final data = tester.getSemantics(find.bySemanticsLabel('Off limits')).getSemanticsData();
      expect(data.hasAction(SemanticsAction.tap), isFalse);
      expect(data.flagsCollection.isEnabled, Tristate.isFalse);
      expect(tester.widget<Opacity>(find.descendant(of: find.byType(GlassSwitch), matching: find.byType(Opacity)).first).opacity, 0.45);
      handle.dispose();
    });
  });

  group('NumberSlider', () {
    Widget slider({required int value, required ValueChanged<int> onChanged}) => NumberSlider(
          value: value,
          min: 1,
          max: 15,
          label: 'Parallel chunks',
          onChanged: onChanged,
        );

    testWidgets('semantics: slider with value, increased/decreased values', (tester) async {
      final handle = tester.ensureSemantics();
      var value = 4;
      await tester.pumpWidget(testApp(StatefulBuilder(
        builder: (context, setState) => slider(value: value, onChanged: (v) => setState(() => value = v)),
      )));
      final node = find.bySemanticsLabel('Parallel chunks');
      var data = tester.getSemantics(node).getSemanticsData();
      expect(data.flagsCollection.isSlider, isTrue);
      expect(data.value, '4');
      expect(data.increasedValue, '5');
      expect(data.decreasedValue, '3');
      expect(data.hasAction(SemanticsAction.increase), isTrue);
      expect(data.hasAction(SemanticsAction.decrease), isTrue);

      tester.semantics.increase(find.semantics.byLabel('Parallel chunks'));
      await tester.pumpAndSettle();
      expect(value, 5);
      data = tester.getSemantics(node).getSemanticsData();
      expect(data.value, '5');
      handle.dispose();
    });

    testWidgets('range ends: no increase at max, no decrease at min', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(testApp(slider(value: 15, onChanged: (_) {})));
      var data = tester.getSemantics(find.bySemanticsLabel('Parallel chunks')).getSemanticsData();
      expect(data.hasAction(SemanticsAction.increase), isFalse);
      expect(data.increasedValue, '');
      await tester.pumpWidget(testApp(slider(value: 1, onChanged: (_) {})));
      data = tester.getSemantics(find.bySemanticsLabel('Parallel chunks')).getSemanticsData();
      expect(data.hasAction(SemanticsAction.decrease), isFalse);
      handle.dispose();
    });

    testWidgets('value mapping: tap jumps to the step under the finger', (tester) async {
      final changes = <int>[];
      await tester.pumpWidget(testApp(slider(value: 1, onChanged: changes.add)));
      final track = find.descendant(of: find.byType(NumberSlider), matching: find.byType(GestureDetector)).first;
      final r = tester.getRect(track);
      // Thumb centre runs from left + 14 (min) to right − 14 (max).
      double xFor(int v) => r.left + 14 + (r.width - 28) * (v - 1) / 14;
      await tester.tapAt(Offset(xFor(15), r.bottom - 14));
      await tester.pumpAndSettle();
      await tester.tapAt(Offset(xFor(8), r.bottom - 14));
      await tester.pumpAndSettle();
      await tester.tapAt(Offset(r.left + 2, r.bottom - 14)); // left of the min stop clamps to 1
      await tester.pumpAndSettle();
      expect(changes, [15, 8, 1]);
    });

    testWidgets('drag commits once, on release', (tester) async {
      final changes = <int>[];
      final live = <int>[];
      await tester.pumpWidget(testApp(NumberSlider(
        value: 1,
        min: 1,
        max: 15,
        label: 'Parallel chunks',
        onChanged: changes.add,
        onChanging: live.add,
      )));
      final track = find.descendant(of: find.byType(NumberSlider), matching: find.byType(GestureDetector)).first;
      final r = tester.getRect(track);
      await tester.timedDragFrom(Offset(r.left + 14, r.bottom - 14), Offset(r.width, 0), const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(changes, [15]);
      expect(live.last, 15);
      expect(live.length, greaterThan(1));
    });
  });

  group('SegmentedControl', () {
    testWidgets('radio semantics and selection', (tester) async {
      final handle = tester.ensureSemantics();
      var v = 'week';
      await tester.pumpWidget(testApp(StatefulBuilder(
        builder: (context, setState) => SegmentedControl<String>(
          segments: const [
            Segment(value: 'week', label: 'Week'),
            Segment(value: 'month', label: 'Month'),
            Segment(value: 'all', label: 'All time'),
          ],
          value: v,
          onChanged: (x) => setState(() => v = x),
        ),
      )));
      SemanticsData data(String l) => tester.getSemantics(find.bySemanticsLabel(l)).getSemanticsData();
      expect(data('Week').flagsCollection.isChecked, CheckedState.isTrue);
      expect(data('Month').flagsCollection.isChecked, CheckedState.isFalse);
      expect(data('Month').flagsCollection.isInMutuallyExclusiveGroup, isTrue);
      await tester.tap(find.text('All time'));
      await tester.pumpAndSettle();
      expect(v, 'all');
      expect(data('All time').flagsCollection.isChecked, CheckedState.isTrue);
      handle.dispose();
    });
  });
}
