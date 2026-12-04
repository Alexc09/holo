// Settings › Prompts › Local tagging prompt (1.1.9, QWEN_PHONE_PLAN P3/P4):
// the local text models get their own tag instruction, separate from the
// cloud Tagging prompt. Its default follows "Let AI suggest new tags" from
// the frozen phone copies; tagPromptFor routes a local tags pick to it and
// any other model to the cloud prompt. It persists (blank = default). On a
// phone that can run phone AI the page shows 4 boxes, and a local box warns
// only when its text is edited and the job's local model (its pick, or the
// default local model for a cloud pick) learned the default prompt
// (Qwen3.5 0.8B fine-tuned), not for LFM. No model runs.
// The backup round-trip is in t1_backup_roundtrip_test.dart.
// Names: common American first names only (user rule).
import 'package:flutter/widgets.dart' show EditableText, ValueKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/app_text.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/config/prompt_texts.dart';
import 'package:holo/core/local_ai/phone_ai_support.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/widgets/prompt_editor.dart' show PromptPlaceholders;
import 'package:holo/features/local_ai/services/local_ai.dart' show localTextPackOrDefault;
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/transcription/services/tag_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'screens/harness.dart';
import 'support/platform_mocks.dart';

const _mine = 'Pick up to 3 tags about what Mike and Emily planned. {{allowed_tags}}\n\n{{transcript}}';
const _cloudMine = 'Cloud only: {{allowed_tags}} {{transcript}}';
const _qwenWarning =
    'Qwen3.5 0.8B (fine-tuned) learned the default prompt. Changing it can make local tags and gists worse. Reset to default anytime.';

void main() {
  group('the local default and tagPromptFor', () {
    test('the default follows the switch, from the frozen phone copies', () {
      const on = SettingsState(allowAiSuggestedTags: true);
      const off = SettingsState(allowAiSuggestedTags: false);
      expect(on.effectiveLocalTagPrompt, Prompts.phoneTagsDefaultSuggest.text);
      expect(off.effectiveLocalTagPrompt, Prompts.phoneTagsDefault.text);
      // A saved default of either kind still follows the switch.
      expect(SettingsState(localTagPrompt: Prompts.phoneTagsDefault.text, allowAiSuggestedTags: true).effectiveLocalTagPrompt,
          Prompts.phoneTagsDefaultSuggest.text);
      expect(SettingsState.isDefaultLocalTagPrompt(''), isTrue);
      expect(SettingsState.isDefaultLocalTagPrompt(Prompts.phoneTagsDefaultSuggest.text), isTrue);
      expect(SettingsState.isDefaultLocalTagPrompt(_mine), isFalse);
      expect(const SettingsState(localTagPrompt: _mine).effectiveLocalTagPrompt, _mine);
    });

    test('the default is what is really sent for the picked local model: LFM always gets the suggestions one', () {
      for (final (pick, allow) in [
        (AppConstants.tagModelQwen, false),
        (AppConstants.tagModelQwen, true),
        (AppConstants.tagModelLocal, false),
        (AppConstants.tagModelLocal, true),
        (AppConstants.defaultTagModel, false), // a cloud pick: the default local model's
      ]) {
        final s = SettingsState(defaultTagModel: pick, allowAiSuggestedTags: allow);
        final pack = localTextPackOrDefault(pick);
        final sent = TagService.localTagRequest('Sarah: hi',
            isSummary: false, pack: pack, allowedTags: const ['budget'], allowNew: allow, withGist: false);
        // The default's text up to its first placeholder (the rest is filled in).
        final shown = s.defaultLocalTagPromptForSwitch.split('{{').first;
        expect(shown.length, greaterThan(40));
        expect(sent, contains(shown), reason: '$pick allowNew=$allow');
        expect(s.effectiveLocalTagPrompt, s.defaultLocalTagPromptForSwitch);
      }
      expect(const SettingsState(defaultTagModel: AppConstants.tagModelLocal, allowAiSuggestedTags: false)
          .defaultLocalTagPromptForSwitch, Prompts.phoneTagsDefaultSuggest.text);
      // A pasted cloud default is not the user's own text either: the local default is sent for it.
      expect(SettingsState.isDefaultLocalTagPrompt(SettingsState.defaultTagPrompt), isTrue);
    });

    test('a local tags pick gets the local prompt; a cloud model the cloud one', () {
      const s = SettingsState(tagPrompt: _cloudMine, localTagPrompt: _mine);
      expect(s.tagPromptFor(AppConstants.tagModelQwen), _mine);
      expect(s.tagPromptFor(AppConstants.tagModelLocal), _mine);
      expect(s.tagPromptFor(AppConstants.defaultTagModel), _cloudMine);
      // An edited cloud prompt never reaches the local models.
      const cloudOnly = SettingsState(tagPrompt: _cloudMine, allowAiSuggestedTags: false);
      expect(cloudOnly.tagPromptFor(AppConstants.tagModelQwen), Prompts.phoneTagsDefault.text);
      expect(cloudOnly.tagPromptFor(AppConstants.defaultTagModel), _cloudMine);
    });
  });

  group('saved in settings', () {
    setUp(() => mockStorage());

    test('a fresh install saves nothing; an edit persists; a blank loads as the default', () async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect((await c.read(settingsProvider.future)).localTagPrompt, '');
      expect((await SharedPreferences.getInstance()).getString(PrefKeys.localTagPrompt), isNull);
      await c.read(settingsProvider.notifier).setLocalTagPrompt(_mine);
      expect((await SharedPreferences.getInstance()).getString(PrefKeys.localTagPrompt), _mine);
      final c2 = ProviderContainer();
      addTearDown(c2.dispose);
      expect((await c2.read(settingsProvider.future)).effectiveLocalTagPrompt, _mine);

      mockStorage(prefs: {PrefKeys.localTagPrompt: '  '});
      final c3 = ProviderContainer();
      addTearDown(c3.dispose);
      expect(SettingsState.isDefaultLocalTagPrompt((await c3.read(settingsProvider.future)).localTagPrompt), isTrue);
    });

    test('a saved cloud Tagging prompt stays the cloud one; the local box starts at default', () async {
      mockStorage(prefs: {PrefKeys.tagPrompt: _cloudMine});
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final s = await c.read(settingsProvider.future);
      expect(s.effectiveTagPrompt, _cloudMine);
      expect(s.tagPromptFor(AppConstants.tagModelQwen), s.defaultLocalTagPromptForSwitch);
    });
  });

  group('Settings › Prompts', () {
    Future<ScreenHarness> open(WidgetTester tester) async {
      final h = await ScreenHarness.pump(tester,
          theme: HoloThemeId.light,
          route: HoloRoutes.settingsPage(SettingsPage.prompts),
          overrides: [phoneAiSupportProvider.overrideWith((ref) async => true)]);
      await h.settle(600);
      return h;
    }

    Finder localTagField() =>
        find.descendant(of: find.byKey(const ValueKey('local-tag-prompt')), matching: find.byType(EditableText));
    final tagWarning = find.byKey(const ValueKey('local-tag-prompt-warning'));
    final summaryWarning = find.byKey(const ValueKey('local-summary-prompt-warning'));

    testWidgets('4 boxes; the tagging warning shows only for an edited prompt with Qwen; Reset, Undo', (tester) async {
      await loadAppFonts();
      try {
        final h = await open(tester);
        expect(find.byType(EditableText), findsNWidgets(4));
        expect(find.text('Summary prompt'), findsWidgets);
        expect(find.text('Tagging prompt'), findsWidgets);
        expect(find.text(AppText.localTagPromptLabel), findsOneWidget);
        expect(find.text('Local summary prompt · Local model'), findsOneWidget);
        expect(find.text(AppText.tagPromptCloudNoteLocal), findsOneWidget);
        expect(find.text(AppText.localTagPromptNote), findsOneWidget);

        // The seeded switch is off: the strict local default shows.
        expect(tester.widget<EditableText>(localTagField()).controller.text,
            PromptPlaceholders.toDisplay(Prompts.phoneTagsDefault.text, PromptPlaceholders.tagging));
        expect(tagWarning, findsNothing, reason: 'default text');

        // The Tags and gists pick is a cloud model: the default local model (Qwen) counts.
        await tester.ensureVisible(localTagField());
        await tester.enterText(localTagField(), 'Pick 2 tags. {allowed_tags} {transcript}');
        await h.settle(1200);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString(PrefKeys.localTagPrompt), 'Pick 2 tags. {{allowed_tags}} {{transcript}}');
        expect(prefs.getString(PrefKeys.tagPrompt), isNot(contains('Pick 2 tags')), reason: 'the cloud box is apart');
        expect(find.text(_qwenWarning), findsOneWidget);

        // LFM picked: no warning.
        await tester.runAsync(() => h.container.read(settingsProvider.notifier).saveTagModel(AppConstants.tagModelLocal));
        await h.settle(300);
        expect(tagWarning, findsNothing);
        // LFM picked with the default text: the box shows what LFM is sent (the suggestions default).
        final edited = prefs.getString(PrefKeys.localTagPrompt)!;
        await tester.runAsync(() => h.container.read(settingsProvider.notifier).setLocalTagPrompt(''));
        await h.settle(300);
        expect(tester.widget<EditableText>(localTagField()).controller.text,
            PromptPlaceholders.toDisplay(Prompts.phoneTagsDefaultSuggest.text, PromptPlaceholders.tagging));
        await tester.runAsync(() => h.container.read(settingsProvider.notifier).setLocalTagPrompt(edited));
        await h.settle(300);
        // Qwen picked: the warning is back.
        await tester.runAsync(() => h.container.read(settingsProvider.notifier).saveTagModel(AppConstants.tagModelQwen));
        await h.settle(300);
        expect(tagWarning, findsOneWidget);

        final reset = find.descendant(
            of: find.byKey(const ValueKey('local-tag-prompt')), matching: find.bySemanticsLabel(RegExp(r'^Reset to default')));
        await tester.ensureVisible(reset);
        await h.tap(reset, settleMs: 1000);
        await h.tap(find.text('Reset').last, settleMs: 1000);
        expect(SettingsState.isDefaultLocalTagPrompt(prefs.getString(PrefKeys.localTagPrompt)!), isTrue);
        expect(find.text('Local tagging prompt reset to default'), findsOneWidget);
        expect(tagWarning, findsNothing);
        await h.tap(find.text('Undo'), settleMs: 1000);
        expect(prefs.getString(PrefKeys.localTagPrompt), 'Pick 2 tags. {{allowed_tags}} {{transcript}}');
        expect(tagWarning, findsOneWidget);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    testWidgets('the summary warning: edited with Qwen (or a cloud pick) yes, with LFM no', (tester) async {
      await loadAppFonts();
      try {
        final h = await open(tester);
        expect(summaryWarning, findsNothing, reason: 'default text');
        final n = h.container.read(settingsProvider.notifier);
        await tester.runAsync(() => n.setRoughNotesPrompt('Three points about what Sarah decided.'));
        await h.settle(300);
        expect(
            find.text('Qwen3.5 0.8B (fine-tuned) learned the default prompt. Changing it can make local summaries worse. '
                'Reset to default anytime.'),
            findsOneWidget,
            reason: 'a cloud Summaries pick: the default local model (Qwen) writes local summaries');
        await tester.runAsync(() => n.saveModel(PrefKeys.defaultSummaryModel, AppConstants.roughNotesModelLocal));
        await h.settle(300);
        expect(summaryWarning, findsNothing);
        await tester.runAsync(() => n.saveModel(PrefKeys.defaultSummaryModel, AppConstants.roughNotesModelQwen));
        await h.settle(300);
        expect(summaryWarning, findsOneWidget);
        expect(tagWarning, findsNothing, reason: 'each box warns on its own');
      } finally {
        await ScreenHarness.finish(tester);
      }
    });
  });
}
