// Summarize tray, step 1 (R4): model rows match
// the model-menu rows: a 32 dp creature, the name at 600, the menu's one-line
// tagline (AIModel.strengthLabel) instead of the provider, and this summary's
// "≈ $x" estimate on the right, from the same ApiPricing.estimateSummaryCost
// as step 3 (this recording's transcript, preset and prompt). No overflow at
// 320 dp with 2.0× text, in light and midnight.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/theme/holo_theme_ext.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/core/widgets/creature.dart';
import 'package:holo/core/widgets/full_screen_overlay.dart' show HoloPressable;
import 'package:holo/features/settings/providers/custom_models_provider.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/transcription/services/summary_service.dart';

import 'screens/harness.dart';

const _rec = 'r-nosummary';

Future<void> _run(WidgetTester tester, Future<void> Function() body) async {
  await loadAppFonts();
  try {
    await body();
  } finally {
    await ScreenHarness.finish(tester);
  }
}

Future<ScreenHarness> _openTray(WidgetTester tester, HoloThemeId theme, {Size? logical}) async {
  final h = await ScreenHarness.pump(tester, theme: theme, route: HoloRoutes.transcript(_rec, tab: RecordingTab.summary));
  if (logical != null) {
    tester.view.physicalSize = logical * kDpr;
    await h.settle(600);
  }
  await tester.ensureVisible(find.text('Generate summary'));
  await h.settle(300);
  await h.tapText('Generate summary', settleMs: 1200);
  expect(find.text('Summarize with'), findsOneWidget);
  return h;
}

/// The estimate the tray should show for [m]: the step-3 formula on this
/// recording's transcript, preset and saved prompt.
Future<String> _expected(WidgetTester tester, ScreenHarness h, AIModel m) async {
  final t = (await tester.runAsync(() => h.db.getTranscriptForRecording(_rec)))!;
  final settings = (await tester.runAsync(() => h.container.read(settingsProvider.future)))!;
  final preset = SummaryPreset.fromId(t.summaryPreset);
  return ApiPricing.estimateSummaryCost(
    modelId: m.id,
    transcriptChars: t.fullText.length,
    outputFactor: preset.outputFactor,
    promptChars: preset.instructionsFor(settings.summaryPrompt).length,
  ).label;
}

Finder _row(String name) =>
    find.ancestor(of: find.text(name), matching: find.byType(HoloPressable)).first;

void main() {
  testWidgets('step 1 rows: 32 dp creature, 600 name, tagline, "≈ \$x" estimate = step 3', (tester) async {
    await _run(tester, () async {
      final h = await _openTray(tester, HoloThemeId.light);
      expect(find.text('Step 1 of 3 · Choose the model that writes it.'), findsOneWidget);

      final models = h.container.read(allModelsProvider);
      expect(models, isNotEmpty);
      final shown = models.take(4).toList(); // the rows on screen without scrolling
      for (final m in shown) {
        final row = _row(m.displayName);
        final creature = tester.widget<Creature>(find.descendant(of: row, matching: find.byType(Creature)));
        expect(creature.size, 32, reason: m.id);
        final name = tester.widget<Text>(find.descendant(of: row, matching: find.text(m.displayName)));
        expect(name.style!.fontWeight, FontWeight.w600, reason: m.id);
        expect(find.descendant(of: row, matching: find.text(m.strengthLabel)), findsOneWidget, reason: '${m.id} tagline');
        final est = await _expected(tester, h, m);
        expect(est, anyOf(startsWith('≈ \$'), startsWith('<\$')));
        final trail = find.descendant(of: row, matching: find.text(est));
        expect(trail, findsOneWidget, reason: '${m.id} estimate $est');
        // On the right, after the name.
        expect(tester.getRect(trail).left, greaterThan(tester.getRect(find.descendant(of: row, matching: find.text(m.displayName))).left));
        final style = tester.widget<Text>(trail).style!;
        expect(style.fontSize, HoloFontSize.sm);
        expect(style.color, tester.element(trail).holo.textSubtle);
      }
      // No provider-only subtitle any more ("OpenAI" under GPT rows).
      final gpt = models.firstWhere((m) => m.provider == 'openai');
      expect(find.descendant(of: _row(gpt.displayName), matching: find.text('OpenAI')), findsNothing);

      // The same number as step 3's "Estimated cost" for the picked model:
      // one with a key (a keyless row only nudges) other than the one the
      // tray opened with, so the tap really changes the model.
      final settings = (await tester.runAsync(() => h.container.read(settingsProvider.future)))!;
      final pick = models.firstWhere((m) =>
          m.id != settings.defaultSummaryModel && settings.providerKeys.hasForModel(m.id, m.apiProvider));
      await h.reveal(find.text(pick.displayName));
      await h.tapText(pick.displayName);
      final rowEst = await _expected(tester, h, pick);
      await tester.ensureVisible(find.text('Next').first);
      await h.settle(300);
      await h.tapText('Next', settleMs: 1200);
      await tester.ensureVisible(find.text('Next').first);
      await h.settle(300);
      await h.tapText('Next', settleMs: 1200);
      final costRow = find.ancestor(of: find.text('Estimated cost'), matching: find.byType(Row)).first;
      expect(find.text(pick.displayName), findsWidgets, reason: 'step 3 names the picked model');
      expect(find.descendant(of: costRow, matching: find.text(rowEst)), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('step 1: the reason a model can’t be picked is never cut off', (tester) async {
    await _run(tester, () async {
      final h = await _openTray(tester, HoloThemeId.light, logical: Size(360, kPhysical.height / kDpr));
      final review = find.textContaining('Needs AWS review');
      await tester.scrollUntilVisible(review.first, 200, scrollable: find.byType(Scrollable).last);
      await h.settle(300);
      for (final e in review.evaluate()) {
        final line = find.descendant(of: find.byWidget(e.widget), matching: find.byType(RichText));
        final drawn = tester.renderObject<RenderParagraph>(line);
        // The tagline after the reason may still end in "…".
        final text = (e.widget as Text).data!;
        const end = 'data retention turned on';
        final reason = TextPainter(
          text: TextSpan(text: text.substring(0, text.indexOf(end) + end.length), style: drawn.text.style),
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: drawn.size.width);
        expect(reason.computeLineMetrics().length, lessThanOrEqualTo(drawn.maxLines!), reason: text);
        reason.dispose();
      }
      expect(tester.takeException(), isNull);
    });
  });

  for (final theme in [HoloThemeId.light, HoloThemeId.midnight]) {
    testWidgets('step 1 at 320 dp, 2.0× text (${theme.name}): no overflow, estimates inside the tray', (tester) async {
      await _run(tester, () async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final h = await _openTray(tester, theme, logical: Size(320, kPhysical.height / kDpr));
        expect(tester.takeException(), isNull);
        final screenH = kPhysical.height / kDpr;
        final models = h.container.read(allModelsProvider);
        // The tray opens scrolled to the picked model; check from the top,
        // where every name is unique (the Bedrock Claude rows repeat the
        // Anthropic names further down).
        final list = find.ancestor(of: find.text(models.first.displayName).first, matching: find.byType(Scrollable)).first;
        tester.state<ScrollableState>(list).position.jumpTo(0);
        await tester.pump();
        var checked = 0;
        var greyed = 0;
        for (final m in models) {
          final name = find.text(m.displayName);
          if (name.evaluate().isEmpty) continue;
          if (find.ancestor(of: name.first, matching: find.byType(HoloPressable)).evaluate().isEmpty) {
            // A "Needs a key" row (not a button): its Add key stays on screen.
            final add = find.descendant(
              of: find.ancestor(of: name.first, matching: find.byType(Row)).first,
              matching: find.text('Add key'),
            );
            if (add.evaluate().isEmpty) continue;
            final r = tester.getRect(add);
            if (r.bottom > screenH || r.top < 0) continue;
            expect(r.right, lessThanOrEqualTo(320), reason: '${m.id} Add key $r');
            greyed++;
            continue;
          }
          final row = tester.getRect(_row(m.displayName));
          if (row.bottom > screenH || row.top < 0) continue; // scrolled out of view
          final est = find.descendant(of: _row(m.displayName), matching: find.text(await _expected(tester, h, m)));
          expect(est, findsOneWidget, reason: m.id);
          final r = tester.getRect(est);
          expect(r.right, lessThanOrEqualTo(row.right), reason: '${m.id} $r in $row');
          expect(r.left, greaterThanOrEqualTo(row.left), reason: '${m.id} $r in $row');
          expect(r.right, lessThanOrEqualTo(320), reason: '${m.id} $r');
          checked++;
        }
        expect(checked, greaterThan(0));
        expect(checked + greyed, greaterThan(1));
        expect(tester.takeException(), isNull);
      });
    });
  }
}
