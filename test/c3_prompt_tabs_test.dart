import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/widgets/prompt_editor.dart';
import 'package:holo/core/widgets/quiet_tabs.dart';

import 'support/app_harness.dart';

void main() {
  group('PromptPlaceholders', () {
    const names = PromptPlaceholders.summary;

    test('round trip: stored {{x}} ⇄ shown {x}', () {
      const stored = 'Speakers: {{speakers}}\n\nTranscript:\n{{transcript}}';
      final shown = PromptPlaceholders.toDisplay(stored, names);
      expect(shown, 'Speakers: {speakers}\n\nTranscript:\n{transcript}');
      expect(PromptPlaceholders.toStored(shown, names), stored);
    });

    test('unknown braces and already-doubled tokens are left alone', () {
      expect(PromptPlaceholders.toStored('Use {other} and {{transcript}} and {transcript}', names),
          'Use {other} and {{transcript}} and {{transcript}}');
      expect(PromptPlaceholders.toDisplay('{{tags}} {{transcript}}', names), '{{tags}} {transcript}');
      expect(PromptPlaceholders.toDisplay('{{tags}}', PromptPlaceholders.tagging), '{tags}');
      expect(PromptPlaceholders.toStored('{{{transcript}}}', names), '{{{transcript}}}');
    });
  });

  group('promptLineDiff', () {
    test('marks removed and added lines, collapses long unchanged runs', () {
      final before = ['a', 'b', 'c', 'd', 'e', 'f', 'old', 'z'].join('\n');
      final after = ['a', 'b', 'c', 'd', 'e', 'f', 'new', 'z'].join('\n');
      final d = promptLineDiff(before, after);
      expect(d.map((l) => l.toString()).toList(), [
        'skipped: … 4 unchanged lines',
        'same: e',
        'same: f',
        'added: new',
        'removed: old',
        'same: z',
      ]);
    });
  });

  group('PromptEditor', () {
    testWidgets('shows {x}, saves {{x}} 600 ms after typing, chips insert at the caret', (tester) async {
      final saved = <String>[];
      await tester.pumpWidget(testApp(PromptEditor(
        value: 'Summarise.\n{{transcript}}',
        onSaved: saved.add,
        title: 'Summary prompt',
      )));
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller!.text, 'Summarise.\n{transcript}');
      expect(find.text('23 characters'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'Who: ');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('{speakers}'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(saved, isEmpty, reason: 'debounced');
      await tester.pump(const Duration(milliseconds: 400));
      expect(saved, ['Who: {{speakers}}']);
      expect(find.text('Saved'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('tag prompt: {allowed_tags} chip (no {tags} chip); a v1 {{tags}} still round-trips', (tester) async {
      final saved = <String>[];
      await tester.pumpWidget(testApp(PromptEditor(
        value: 'Pick from [{{tags}}].',
        onSaved: saved.add,
        placeholders: PromptPlaceholders.tagging,
      )));
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'Pick from [{tags}].');
      expect(find.text('{transcript}'), findsOneWidget);
      expect(find.text('{allowed_tags}'), findsOneWidget);
      expect(find.text('{tags}'), findsNothing, reason: 'legacy token: no chip');
      await tester.enterText(find.byType(TextField), 'Use {tags} or ');
      await tester.tap(find.text('{allowed_tags}'));
      await tester.pump(const Duration(milliseconds: 700));
      expect(saved.last, 'Use {{tags}} or {{allowed_tags}}');
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('showTitle draws the .field label above the box; off by default', (tester) async {
      await tester.pumpWidget(testApp(PromptEditor(value: 'x', onSaved: (_) {}, title: 'Instructions')));
      expect(find.text('Instructions'), findsNothing);
      await tester.pumpWidget(testApp(PromptEditor(value: 'x', onSaved: (_) {}, title: 'Instructions', showTitle: true)));
      final label = tester.widget<Text>(find.text('Instructions'));
      expect(label.style!.fontSize, 14);
      expect(label.style!.fontWeight, FontWeight.w500);
      final gap = tester.getTopLeft(find.byType(TextField)).dy - tester.getBottomLeft(find.text('Instructions')).dy;
      expect(gap, greaterThanOrEqualTo(6));
      expect(tester.getBottomLeft(find.text('Instructions')).dy, lessThan(tester.getTopLeft(find.byType(TextField)).dy));
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('a pending save is flushed on dispose', (tester) async {
      final saved = <String>[];
      await tester.pumpWidget(testApp(PromptEditor(value: '', onSaved: saved.add)));
      await tester.enterText(find.byType(TextField), 'Keep this {transcript}');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpWidget(testApp(const SizedBox()));
      expect(saved, ['Keep this {{transcript}}']);
    });

    testWidgets('reset: confirm → default saved at once → onReset gets the old text; a new value replaces the text', (tester) async {
      final saved = <String>[];
      String? before;
      var value = 'Mine {{transcript}}';
      await tester.pumpWidget(testApp(StatefulBuilder(
        builder: (context, setState) => Column(children: [
          PromptEditor(
            value: value,
            defaultValue: 'Default {{transcript}}',
            onSaved: (s) {
              saved.add(s);
              value = s;
            },
            confirmReset: (context, current, def) async => true,
            onReset: (b) => before = b,
          ),
          TextButton(onPressed: () => setState(() => value = before!), child: const Text('Undo')),
        ]),
      )));
      await tester.tap(find.bySemanticsLabel('Reset to default'));
      await tester.pump();
      expect(saved, ['Default {{transcript}}']);
      expect(before, 'Mine {{transcript}}');
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'Default {transcript}');

      await tester.tap(find.text('Undo'));
      await tester.pump();
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'Mine {transcript}');
      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('QuietTabs + QuietTabView', () {
    testWidgets('tap switches tab, semantics selected + n of N, visited tabs keep state', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(testApp(const _Tabs()));
      SemanticsNode tab(String l) => tester.getSemantics(find.bySemanticsLabel(RegExp('^$l, tab')));
      expect(tab('Summary').label, 'Summary, tab 1 of 3');
      expect(tab('Summary').getSemanticsData().flagsCollection.isSelected.toBoolOrNull(), isTrue);
      expect(find.text('chat body'), findsNothing, reason: 'lazy: not built until shown');

      await tester.enterText(find.byType(TextField), 'draft question');
      await tester.tap(find.text('Chat'));
      await tester.pumpAndSettle();
      expect(tab('Chat').getSemanticsData().flagsCollection.isSelected.toBoolOrNull(), isTrue);
      expect(find.text('chat body'), findsOneWidget);

      await tester.tap(find.text('Summary'));
      await tester.pumpAndSettle();
      expect(find.text('draft question'), findsOneWidget, reason: 'IndexedStack keeps the summary state');
      handle.dispose();
    });

    testWidgets('swipe: past 30 % commits, a short drag springs back', (tester) async {
      await tester.pumpWidget(testApp(const _Tabs()));
      final view = find.byType(QuietTabView);
      final c = tester.getCenter(view);
      await tester.dragFrom(c, const Offset(-40, 0));
      await tester.pumpAndSettle();
      expect(DefaultTabController.of(tester.element(find.text('summary body'))).index, 0);
      await tester.dragFrom(c, const Offset(-300, 0)); // > 30 % of the 768 dp panel
      await tester.pumpAndSettle();
      expect(DefaultTabController.of(tester.element(find.text('transcript body'))).index, 1);
    });
  });
}

class _Tabs extends StatelessWidget {
  const _Tabs();

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Builder(builder: (context) {
        final c = DefaultTabController.of(context);
        return Column(children: [
          QuietTabs(controller: c, labels: const ['Summary', 'Transcript', 'Chat']),
          Expanded(
            child: QuietTabView(controller: c, children: const [
              Column(children: [Text('summary body'), TextField()]),
              Center(child: Text('transcript body')),
              Center(child: Text('chat body')),
            ]),
          ),
        ]);
      }),
    );
  }
}
