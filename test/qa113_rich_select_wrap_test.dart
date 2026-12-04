// QA-113 B2: the open transcription menu cut off model names and their
// lines ("Gemini 3.5 Transcr…", "Needs a key · Cheapest · …") because the
// $/hr column took the room. Names and lines now wrap to 2 lines beside the
// price; the closed field wraps too at large text.
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/summary_language.dart';
import 'package:holo/core/widgets/rich_select.dart';
import 'package:holo/features/local_ai/providers/local_models_provider.dart' show LocalModelsState;
import 'package:holo/features/settings/screens/models_page.dart' show summaryLanguageItems;
import 'package:holo/features/settings/screens/phone/models_phone_parts.dart' show phoneMenuModels;
import 'package:holo/features/settings/widgets/model_select.dart';

import 'support/app_harness.dart';

/// [phone]: the phone's speech models first (1.1.8), greyed "Not downloaded".
List<RichSelectItem<AIModel>> _speech({bool phone = false}) {
  final local = phone
      ? phoneMenuModels(LocalModelsState(catalog: phoneModelFacts.packs, loaded: true), speech: true)
      : const <AIModel>[];
  return modelSelectItems(
    [...local, ...AppConstants.transcriptionModels],
    needsKey: (m) => m.provider != 'gemini' && m.provider != 'local', // worst case: two rows lead with "Needs a key"
    enabled: (m) => !local.contains(m),
    groups: kSpeechModelGroups,
  );
}

Future<void> _pump(WidgetTester tester, double scale, {bool phone = false}) async {
  await loadAppFonts();
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(384, 900);
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final items = _speech(phone: phone);
  await tester.pumpWidget(
    testApp(RichSelect<AIModel>(items: items, value: items.first.value, onChanged: (_) {}, title: 'Transcription model')),
  );
  await tester.pump();
}

/// Every visible Text showing [s] fits without an ellipsis.
void _noEllipsis(WidgetTester tester, String s) {
  final found = find.text(s);
  expect(found, findsWidgets, reason: s);
  for (final e in found.evaluate()) {
    final p = e.findRenderObject()! as RenderParagraph;
    expect(p.didExceedMaxLines, isFalse, reason: '"$s" is cut off');
  }
}

void main() {
  for (final scale in [1.0, 2.0]) {
    testWidgets('speech menu rows are not cut off at font $scale', (tester) async {
      await _pump(tester, scale);
      await tester.tap(find.byType(RichSelect<AIModel>));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final rows = tester.widgetList<RichMenuRow<AIModel>>(find.byType(RichMenuRow<AIModel>)).toList();
      expect(rows, hasLength(4));
      for (final r in rows) {
        await tester.ensureVisible(find.byWidget(r));
        await tester.pump();
        _noEllipsis(tester, r.item.label);
        _noEllipsis(tester, r.item.sub!);
        if (r.item.meta != null) expect(find.text(r.item.meta!), findsWidgets);
      }
    });
  }

  testWidgets("speech menu with the phone's rows (greyed, Not downloaded) is not cut off at font 2.0", (tester) async {
    await _pump(tester, 2.0, phone: true);
    await tester.tap(find.byType(RichSelect<AIModel>));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final rows = tester.widgetList<RichMenuRow<AIModel>>(find.byType(RichMenuRow<AIModel>)).toList();
    expect(rows, hasLength(6));
    expect(rows.first.item.group, kPhoneModelGroup);
    for (final r in rows) {
      await tester.ensureVisible(find.byWidget(r));
      await tester.pump();
      _noEllipsis(tester, r.item.label);
      _noEllipsis(tester, r.item.sub!);
    }
    expect(rows.where((r) => r.item.sub!.startsWith('Not downloaded')), hasLength(2));
  });

  testWidgets('closed field shows the whole name at font 2.0', (tester) async {
    await _pump(tester, 2.0);
    _noEllipsis(tester, 'Gemini 3.5 Transcribe');
  });

  testWidgets('a short text-model row stays one line beside its price at font 1.0', (tester) async {
    await loadAppFonts();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(384, 900);
    addTearDown(tester.view.reset);
    final items = modelSelectItems(AppConstants.availableModels);
    await tester.pumpWidget(testApp(RichSelect<AIModel>(items: items, value: items.first.value, onChanged: (_) {}, title: 'Summary model')));
    await tester.tap(find.byType(RichSelect<AIModel>));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final row = tester.widgetList<RichMenuRow<AIModel>>(find.byType(RichMenuRow<AIModel>)).first;
    final title = find.descendant(of: find.byWidget(row), matching: find.text(row.item.label));
    final h = tester.getSize(title).height;
    // One line of rowTitle at height 1.3, not two.
    expect(h, lessThan(30), reason: 'unchanged look where the text fits');
  });

  // 1.1.3: a flag next to each Summary language (user's pick), in the 36 dp
  // slot the model creatures use; screen readers hear only the name.
  group('Summary language flags', () {
    test('every menu value has its flag', () {
      final items = summaryLanguageItems();
      expect(items.map((i) => i.value), ['', ...kSummaryLanguages]);
      for (final i in items) {
        expect(kSummaryLanguageFlags[i.value], isNotEmpty, reason: i.label);
        expect(i.leading, isNotNull, reason: i.label);
      }
      expect(kSummaryLanguageFlags['English'], '🇺🇸');
      expect(kSummaryLanguageFlags['Chinese (Simplified)'], '🇨🇳');
      expect(kSummaryLanguageFlags.containsKey('Chinese (Traditional)'), isFalse);
      expect(kSummaryLanguageFlags['Portuguese'], '🇧🇷');
      expect(kSummaryLanguageFlags['Arabic'], '🇸🇦');
    });

    // With a local model picked, the languages it can't write are greyed out
    // with a line that says why (2026-11-25): that line must fit too.
    for (final (local, scale, width) in [
      for (final local in [null, 'lfm25_12b', 'qwen35_08b_ft'])
        for (final (scale, width) in [(1.0, 384.0), (2.0, 384.0), (2.0, 320.0)]) (local, scale, width),
    ]) {
      testWidgets('menu and field line up with no overflow at font $scale, ${width.round()} dp'
          '${local == null ? '' : ', $local picked'}', (tester) async {
        await loadAppFonts();
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 900);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final semantics = tester.ensureSemantics();
        await tester.pumpWidget(testApp(
          RichSelect<String>(items: summaryLanguageItems(localWriters: [?phoneModelFacts.pack(local ?? '')]), value: 'Chinese (Simplified)', onChanged: (_) {}, title: 'Summary language', semanticLabel: 'Summary language'),
        ));
        await tester.pump();
        expect(tester.takeException(), isNull);

        // The closed field: the flag in a 36 dp box, the name beside it.
        final fieldFlag = find.text('🇨🇳');
        expect(fieldFlag, findsOneWidget);
        expect(tester.getSize(find.ancestor(of: fieldFlag, matching: find.byType(SizedBox)).first), const Size(36, 36));
        _noEllipsis(tester, 'Chinese (Simplified)');
        expect(find.bySemanticsLabel('Summary language: Chinese (Simplified)'), findsOneWidget);

        await tester.tap(find.byType(RichSelect<String>));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.takeException(), isNull);
        final rows = tester.widgetList<RichMenuRow<String>>(find.byType(RichMenuRow<String>)).toList();
        expect(rows, hasLength(kSummaryLanguages.length + 1));
        double? textLeft;
        for (final (i, r) in rows.indexed) {
          final row = find.byWidget(r);
          await tester.ensureVisible(row);
          await tester.pump();
          expect(tester.takeException(), isNull, reason: r.item.label);
          final flag = find.descendant(of: row, matching: find.text(kSummaryLanguageFlags[r.item.value]!));
          expect(flag, findsOneWidget, reason: r.item.label);
          final box = find.ancestor(of: flag, matching: find.byType(SizedBox)).first;
          expect(tester.getSize(box), const Size(36, 36), reason: r.item.label);
          final label = find.descendant(of: row, matching: find.text(r.item.label));
          _noEllipsis(tester, r.item.label);
          if (r.item.sub != null) _noEllipsis(tester, r.item.sub!);
          // Every name starts at the same x, right after the 36 dp slot.
          final left = tester.getTopLeft(label).dx;
          textLeft ??= left;
          expect(left, textLeft, reason: '${r.item.label} lines up');
          expect(tester.getTopLeft(label).dx, greaterThanOrEqualTo(tester.getRect(box).right), reason: r.item.label);
          expect(find.bySemanticsLabel('${r.item.label}, ${r.item.sub == null ? '' : '${r.item.sub}, '}${i + 1} of ${rows.length}'), findsOneWidget);
        }
        // No flag reaches the accessibility tree.
        final flags = kSummaryLanguageFlags.values.toSet();
        expect(find.semantics.byPredicate((n) => flags.any(n.label.contains)), findsNothing);
        semantics.dispose();
      });
    }
  });
}
