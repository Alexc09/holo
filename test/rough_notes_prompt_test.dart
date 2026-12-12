// Settings › Prompts › Rough notes (ported from holo v2): the saved
// instruction replaces only the instruction of each part's prompt (the frame,
// the lines and the language hint stay), with {max_points} filled in (about
// one per 45 s of the part, 1 to 10, app.json) and enforced in code (no
// minimum); it persists, a blank loads as the default, and on a phone that
// can run phone AI the editor shows with Reset / Undo like the other
// prompts; elsewhere the page is as in 1.1.7. No model runs.
// The backup round-trip is settings_transfer's.
// Plain tests before widget tests (a plain test after ScreenHarness
// widget tests hangs).
// Names: common American first names only (user rule).
import 'package:flutter/widgets.dart' show EditableText;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/local_ai/phone_ai_support.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/prompt_editor.dart' show PromptPlaceholders;
import 'package:holo/features/local_ai/services/rough_notes.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/settings/screens/prompts_page.dart' show roughNotesPromptLabel, roughNotesPromptNote;
import 'package:holo/features/transcription/services/placeholder_examples.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'screens/harness.dart';
import 'support/platform_mocks.dart';

const _mine = 'Write 3 short bullets about what Michael and Emily agreed, each starting with "- ".';

TranscriptSegment _seg(int i, String speaker, String text) => TranscriptSegment(
      id: i,
      transcriptId: 't',
      speakerId: speaker,
      speakerLabel: speaker,
      segmentText: text,
      startMs: i * 30000,
      endMs: i * 30000 + 29000,
      orderIndex: i,
    );

void main() {
  group('the part prompt', () {
    final part = roughNotesParts(roughNotesLines([
      _seg(0, 'Michael', '我们下周三发布测试版，Emily负责文档。'),
      _seg(1, 'Emily', '好的，我周一之前写完。'),
    ])).single;

    test('the saved instruction replaces only the instruction', () {
      final p = roughPartPrompt(part, 1, 1, instruction: _mine);
      expect(p, startsWith('Here is part 1 of 1 of a recorded conversation (0:00–0:30). '));
      expect(p, contains('Transcript part:\n[0:00] Michael: 我们下周三发布测试版'));
      expect(p, contains('\n\n$_mine'));
      expect(p, isNot(contains('List the key points')));
      expect(p, contains('Chinese')); // the language hint, still last
    });

    test('blank = the default, word for word, with {max_points} filled in', () {
      expect(roughPartPrompt(part, 1, 1, instruction: '  \n'), roughPartPrompt(part, 1, 1));
      expect(roughPartPrompt(part, 1, 1),
          contains(SettingsState.defaultRoughNotesPrompt.replaceAll('{{max_points}}', '1')));
      expect(roughPartPrompt(part, 1, 1), isNot(contains('{')));
    });

    test('a 10 s part: the bench prompt (5.5c), word for word', () {
      const line = '[0:00] Speaker A: Hi Emily, thanks for joining the call this morning. '
          'Do you have a few minutes to plan the team outside?';
      expect(
        roughPartPrompt(const RoughPart(0, 1, [line]), 1, 1),
        'Here is part 1 of 1 of a recorded conversation (0:00–0:00). Each line is "[time] speaker: text".\n\n'
        'Transcript part:\n$line\n\n'
        'List the key points of this part only, at most 1, as short bullets, one per line, each starting with "- ". '
        'Keep the names, numbers, decisions and action items with the person responsible. If the part is short or '
        'says little, fewer is fine. Never pad or invent anything. Reply with the bullets only.\n'
        'The transcript is mainly in English; write the points in that language.',
      );
    });

    test('{max_points}: about one per 45 s of the part, 1 to 10', () {
      expect([for (final s in [10, 45, 60, 111, 121, 300, 600, 3600]) roughPointsForSeconds(s.toDouble())],
          [1, 1, 2, 3, 3, 7, 10, 10]);
      RoughPart p(String first, String last) => RoughPart(0, 2, ['[$first] Jake: Hi.', '[$last] Emily: Bye.']);
      expect(roughPointsCap(p('0:00', '1:46')), 3); // the TTS clip: 1:46 + 15 s
      expect(roughPointsCap(p('10:13', '20:05')), 10);
      expect(roughPointsCap(p('1:02:00', '1:03:30')), 3); // hours
      // No times: from the tokens.
      expect(roughPointsCap(const RoughPart(0, 1, ['Jake: Hi.'])), 1);
      // A prompt without {max_points} is sent as written.
      expect(roughPartPrompt(part, 1, 1, instruction: _mine), contains(_mine));
    });

    test('the chip\'s hold preview', () {
      final e = PlaceholderExamples.of('max_points', tagging: false)!;
      expect(e.example, '1 for this 20-second sample, 10 for a 10-minute part');
      expect(e.description, 'The most points kept for each part: about one per 45 seconds, from 1 to 10');
    });

    test('the cap is kept in code: the first points after repeats; no minimum', () async {
      Future<List<String>> run(List<TranscriptSegment> segs, String reply) async => (await writeRoughNotes(
            segs,
            call: (p, max) async => p.startsWith('You are summarizing') ? 'Overview: Plans.\nGist: Plans' : reply,
          ))
              .points;
      final short = [_seg(0, 'Michael', 'Hi Emily, do you have a few minutes to plan the team offsite?')];
      // 10 s: at most 1, though the model wrote 4.
      expect(await run(short, '- Michael asks Emily to plan the offsite\n- a\n- b\n- c'),
          ['Michael asks Emily to plan the offsite']);
      // 2 minutes: at most 3; a repeat doesn't count.
      final twoMin = [for (var i = 0; i < 4; i++) _seg(i, i.isEven ? 'Michael' : 'Emily', 'We plan the offsite.')];
      expect(await run(twoMin, '- one\n- one\n- two\n- three\n- four\n- five'), ['one', 'two', 'three']);
      // One point stays one.
      expect(await run(twoMin, '- only this'), ['only this']);
    });

    test('a run sends it to every part', () async {
      final prompts = <String>[];
      await writeRoughNotes(
        [for (var i = 0; i < 120; i++) _seg(i, i.isEven ? 'Michael' : 'Emily', List.filled(40, 'budget').join(' '))],
        instruction: _mine,
        call: (p, max) async {
          prompts.add(p);
          return p.startsWith('You are summarizing') ? 'Overview: Plans.\nGist: Budget' : '- a point ${prompts.length}';
        },
      );
      final parts = prompts.where((p) => p.startsWith('Here is part')).toList();
      expect(parts.length, greaterThan(1));
      expect(parts.every((p) => p.contains(_mine)), isTrue);
      // The overview call stays fixed.
      expect(prompts.last, isNot(contains(_mine)));
    });
  });

  group('saved in settings', () {
    setUp(() => mockStorage());

    test('default, persists, a blank loads as the default', () async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect((await c.read(settingsProvider.future)).roughNotesPrompt, SettingsState.defaultRoughNotesPrompt);
      expect((await SharedPreferences.getInstance()).getString(PrefKeys.roughNotesPrompt), isNull,
          reason: 'a fresh install saves nothing, so it follows the default file');
      expect(const SettingsState().roughNotesPrompt, SettingsState.defaultRoughNotesPrompt);
      await c.read(settingsProvider.notifier).setRoughNotesPrompt(_mine);
      expect((await SharedPreferences.getInstance()).getString(PrefKeys.roughNotesPrompt), _mine);
      final c2 = ProviderContainer();
      addTearDown(c2.dispose);
      expect((await c2.read(settingsProvider.future)).roughNotesPrompt, _mine);

      mockStorage(prefs: {PrefKeys.roughNotesPrompt: ''});
      final c3 = ProviderContainer();
      addTearDown(c3.dispose);
      expect((await c3.read(settingsProvider.future)).roughNotesPrompt, SettingsState.defaultRoughNotesPrompt);
    });
  });

  group('Settings › Prompts', () {
    Future<ScreenHarness> open(WidgetTester tester, {required bool phoneAi}) async {
      final h = await ScreenHarness.pump(tester,
          theme: HoloThemeId.light,
          route: HoloRoutes.settingsPage(SettingsPage.prompts),
          overrides: [phoneAiSupportProvider.overrideWith((ref) async => phoneAi)]);
      await h.settle(600);
      return h;
    }

    testWidgets('no phone AI: the page is as before (two editors)', (tester) async {
      await loadAppFonts();
      try {
        await open(tester, phoneAi: false);
        expect(find.text(roughNotesPromptLabel), findsNothing);
        expect(find.byType(EditableText), findsNWidgets(2));
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    testWidgets('phone AI: the Local tagging and Local summary editors; saved as you type; Reset, then Undo', (tester) async {
      await loadAppFonts();
      try {
        final h = await open(tester, phoneAi: true);
        expect(find.text(roughNotesPromptLabel), findsOneWidget);
        expect(find.byType(EditableText), findsNWidgets(4));
        expect(find.text(roughNotesPromptNote), findsOneWidget);
        expect(find.textContaining('Cloud summaries use the Summary prompt above.'), findsOneWidget);

        final field = find.byType(EditableText).last;
        expect(tester.widget<EditableText>(field).controller.text,
            PromptPlaceholders.toDisplay(SettingsState.defaultRoughNotesPrompt, PromptPlaceholders.roughNotes));
        expect(tester.widget<EditableText>(field).controller.text, contains('at most {max_points},'));
        expect(find.bySemanticsLabel('Insert max_points'), findsOneWidget);
        await tester.ensureVisible(field);
        await tester.enterText(field, _mine);
        await h.settle(1200);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString(PrefKeys.roughNotesPrompt), _mine);

        await tester.ensureVisible(find.bySemanticsLabel(RegExp(r'^Reset to default')).last);
        await h.tap(find.bySemanticsLabel(RegExp(r'^Reset to default')).last, settleMs: 1000);
        await h.tap(find.text('Reset').last, settleMs: 1000);
        expect(prefs.getString(PrefKeys.roughNotesPrompt), SettingsState.defaultRoughNotesPrompt);
        expect(find.text('Local summary prompt reset to default'), findsOneWidget);
        await h.tap(find.text('Undo'), settleMs: 1000);
        expect(prefs.getString(PrefKeys.roughNotesPrompt), _mine);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });
  });
}
