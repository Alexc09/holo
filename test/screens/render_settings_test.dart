// S4 — Settings index + sub-pages, API usage and Help render shots.
@Tags(['screens'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/router/holo_routes.dart';

import 'harness.dart';

String _page(SettingsPage p) => HoloRoutes.settingsPage(p);

void main() {
  forBothThemes('settings-index', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, route: HoloRoutes.settings);
    await h.shot('settings-index-$s');
    await h.jumpScroll(100000);
    await h.shot('settings-index-bottom-$s');
  });

  for (final (page, shot) in const [
    (SettingsPage.appearance, 'settings-appearance'),
    (SettingsPage.keys, 'settings-keys'),
    (SettingsPage.tags, 'settings-tags'),
    (SettingsPage.custom, 'settings-custom'),
    (SettingsPage.prompts, 'settings-prompts'),
    (SettingsPage.storage, 'settings-storage'),
    (SettingsPage.about, 'settings-about'),
  ]) {
    forBothThemes(shot, (tester, theme, s) async {
      final h = await ScreenHarness.pump(tester, theme: theme, route: _page(page));
      await h.settle(600);
      await h.shot('$shot-$s');
    });
  }

  forBothThemes('settings-privacy-policy', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, route: _page(SettingsPage.about));
    await h.settle(600);
    await h.tapText('Privacy policy', settleMs: 900);
    await h.shot('settings-privacy-policy-$s');
    await h.jumpScroll(1800, scrollable: find.byType(Scrollable).last);
    await h.shot('settings-privacy-policy-providers-$s');
    await h.jumpScroll(100000, scrollable: find.byType(Scrollable).last);
    await h.shot('settings-privacy-policy-bottom-$s');
  });

  forBothThemes('settings-keys-tray', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, route: _page(SettingsPage.keys));
    await h.tap(find.bySemanticsLabel(RegExp(r'Google Gemini key$')), settleMs: 1000);
    await h.shot('settings-keys-tray-$s');
    await h.tapLabel('Back', settleMs: 800);
    await h.tap(find.bySemanticsLabel(RegExp(r'OpenRouter key$')), settleMs: 1000);
    await h.shot('settings-keys-tray-openrouter-$s');
    await h.tapLabel('Back', settleMs: 800);
    await h.tap(find.bySemanticsLabel(RegExp(r'AWS Bedrock key$')), settleMs: 1000);
    await h.shot('settings-keys-tray-bedrock-$s');
  });

  forBothThemes('settings-models', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, route: _page(SettingsPage.models));
    await h.settle(600);
    await h.shot('settings-models-$s');
    await h.jumpScroll(100000);
    await h.shot('settings-models-bottom-$s');
  });

  forBothThemes('settings-model-menu', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, route: _page(SettingsPage.models));
    await h.settle(600);
    await h.tap(find.bySemanticsLabel(RegExp(r'^Transcription model')), settleMs: 1000);
    await h.shot('settings-model-menu-$s');
    // Hold the 2nd row, Gemini 3 Flash Audio (bubble "Gemini 3 Flash Audio · Gemini"). Bring it fully
    // into view first so the press lands on the row (not the menu header), then hold well past the 450 ms delay.
    // Anchored patterns: a bare 'Muse Voice' also matches the Parallel chunks help text behind the menu, and
    // ensureVisible on that scrolls the page and holds the scrim instead of a row.
    final gemini = find.textContaining(RegExp(r'^Gemini 3'));
    final target = gemini.evaluate().isNotEmpty ? gemini.first : find.textContaining(RegExp(r'^Muse Voice Trans')).first;
    await h.reveal(target);
    await h.holdAt(tester.getCenter(target), hold: const Duration(milliseconds: 900));
    if (find.textContaining('per minute of audio').evaluate().isEmpty) {
      // ignore: avoid_print
      print('settings-model-hold-price-$s: WARNING no price bubble after the hold');
    }
    await h.shot('settings-model-hold-price-$s');
    await h.release();
  });

  forBothThemes('settings-model-menu-text', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, route: _page(SettingsPage.models));
    await h.settle(600);
    await h.tap(find.bySemanticsLabel(RegExp(r'^Summaries model')), settleMs: 1000);
    await h.shot('settings-model-menu-text-$s');
    final llama = find.textContaining('Muse Ember');
    if (llama.evaluate().isNotEmpty) {
      await tester.ensureVisible(llama.first);
      await h.settle(300);
      await h.holdAt(tester.getCenter(llama.first), hold: const Duration(milliseconds: 800));
      await h.shot('settings-model-hold-price-openrouter-$s');
      await h.release();
    }
    // Menu scrolled to the top (OpenAI + Gemini groups).
    final scrollables = find.descendant(of: find.byType(Overlay), matching: find.byType(Scrollable));
    if (scrollables.evaluate().isNotEmpty) {
      await h.jumpScroll(0, scrollable: scrollables.last);
    }
    await h.shot('settings-model-menu-text-top-$s');
  });

  forBothThemes('settings-custom-tray', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, route: _page(SettingsPage.custom));
    await h.tapText('Add custom model', settleMs: 1000);
    await h.shot('settings-custom-tray-$s');
    final provider = find.bySemanticsLabel(RegExp(r'^Provider'));
    if (provider.evaluate().isNotEmpty) {
      await h.tap(provider);
      await h.tap(find.text('OpenRouter').last);
      await h.shot('settings-custom-tray-openrouter-$s');
    }
  });

  forBothThemes('settings-prompt-editor', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, route: _page(SettingsPage.prompts));
    await h.settle(600);
    await h.tap(find.bySemanticsLabel(RegExp(r'^Expand Summary prompt')), settleMs: 1200);
    await h.shot('settings-prompt-editor-full-$s');
  });

  forBothThemes('settings-prompt-reset-diff', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, route: _page(SettingsPage.prompts));
    await h.settle(600);
    final field = find.byType(EditableText).first;
    final current = tester.widget<EditableText>(field).controller.text;
    final edited = '${current.replaceFirst('You are summarizing', 'Give me a crisp')} Keep it under 200 words.';
    await tester.enterText(field, edited);
    await h.settle(1200);
    await h.tap(find.bySemanticsLabel(RegExp(r'^Reset to default')).first, settleMs: 1000);
    await h.shot('settings-prompt-reset-diff-$s');
  });

  forBothThemes('settings-usage', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, route: HoloRoutes.usage);
    await h.settle(900);
    await h.shot('settings-usage-$s');
    await tester.ensureVisible(find.text('By provider').first);
    await h.settle(500);
    await h.shot('settings-usage-providers-$s');
  });

  forBothThemes('settings-usage-many', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, scenario: 'many', theme: theme, route: HoloRoutes.usage);
    await h.settle(1200);
    await h.shot('settings-usage-many-$s');
  });

  forBothThemes('settings-usage-empty', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, scenario: 'empty', theme: theme, route: HoloRoutes.usage);
    await h.settle(900);
    await h.shot('settings-usage-empty-$s');
  });

  forBothThemes('settings-help', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, route: HoloRoutes.help);
    await h.settle(600);
    await h.shot('settings-help-$s');
    // Every page (D26 demos show their still key frame: the harness runs
    // with reduced motion).
    for (var i = 0; i < 12 && find.text('Next').evaluate().isNotEmpty; i++) {
      await h.tapText('Next', settleMs: 500);
      await h.shot('settings-help-p${i + 2}-$s');
    }
    await h.shot('settings-help-last-$s');
  });
}
