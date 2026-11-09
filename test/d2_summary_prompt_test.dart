import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/features/settings/providers/settings_provider.dart';
import 'package:vesper/features/transcription/services/summary_service.dart';

/// What the Summarize tray's step 2 shows, and what is sent, for the saved
/// Settings summary prompt.
void main() {
  const def = SettingsState.defaultSummaryPrompt;
  const defaultInstructions =
      'Write a short overview (one to three sentences), then the key points, the decisions that were made, '
      'and the action items with the person responsible for each. Use the speakers\' names. '
      'Do not invent facts; if something is unclear, leave it out.';

  String send(String template) =>
      SummaryPromptBuilder.build(template: template, transcript: 'Emma: hi\nBen: hello', speakers: ['Emma', 'Ben']);

  String run(SummaryPreset preset, String saved, [String? edit]) =>
      SummaryPromptBuilder.template(preset: preset, savedSummaryPrompt: saved, override: edit);

  group('default prompt', () {
    test('step 2 shows only the instructions', () {
      final shown = SummaryPreset.standard.instructionsFor(def);
      expect(shown, defaultInstructions);
      expect(SummaryPromptParts.hasPlaceholder(shown), isFalse);
      expect(shown, isNot(contains('You are summarizing')));
      expect(shown, isNot(contains('Speakers:')));
    });

    test('framing is the intro + speakers line before, transcript after', () {
      final parts = SummaryPromptParts.split(def);
      expect(parts.prefix, 'You are summarizing a recorded conversation.\n\nSpeakers: {{speakers}}\n\n');
      expect(parts.suffix, '\n\nTranscript:\n{{transcript}}');
      expect(parts.prefix + parts.instructions + parts.suffix, def);
      expect(def, startsWith(SummaryPromptParts.defaultIntro));
    });

    test('an edit keeps the framing; speakers and transcript appear once', () {
      final template = run(SummaryPreset.standard, def, '  Only the action items.  ');
      expect(
        template,
        'You are summarizing a recorded conversation.\n\nSpeakers: {{speakers}}\n\n'
        'Only the action items.\n\nTranscript:\n{{transcript}}',
      );
      final sent = send(template);
      expect('Speakers:'.allMatches(sent).length, 1);
      expect('Emma: hi'.allMatches(sent).length, 1);
      expect(sent, contains('Speakers: Emma, Ben\n\nOnly the action items.\n\nTranscript:\nEmma: hi'));
      expect(sent, endsWith(SummaryPromptBuilder.outputContract));
    });
  });

  group('customised prompts', () {
    test('default framing with the user\'s own (multi-paragraph) instructions', () {
      const saved = 'You are summarizing a recorded conversation.\n\nSpeakers: {{speakers}}\n\n'
          'First, a haiku.\n\nThen the decisions.\n\nTranscript:\n{{transcript}}';
      expect(SummaryPreset.standard.instructionsFor(saved), 'First, a haiku.\n\nThen the decisions.');
      expect(run(SummaryPreset.standard, saved, 'Just a haiku.'),
          'You are summarizing a recorded conversation.\n\nSpeakers: {{speakers}}\n\nJust a haiku.\n\nTranscript:\n{{transcript}}');
    });

    test('instructions followed by the transcript only', () {
      const saved = 'Summarize briefly.\n\n{{transcript}}';
      final parts = SummaryPromptParts.split(saved);
      expect(parts.prefix, '');
      expect(parts.instructions, 'Summarize briefly.');
      expect(parts.suffix, '\n\n{{transcript}}');
      expect(run(SummaryPreset.standard, saved, 'Summarize at length.'), 'Summarize at length.\n\n{{transcript}}');
    });

    test('a prompt with no placeholders is shown and replaced whole', () {
      const saved = 'Be brief and list the action items.';
      expect(SummaryPromptParts.split(saved).isSplit, isFalse);
      expect(SummaryPreset.standard.instructionsFor(saved), saved);
      expect(run(SummaryPreset.standard, saved, 'Be long.'), 'Be long.');
    });

    test('prompts that can\'t be split cleanly are shown whole', () {
      for (final saved in [
        'Mine: {{transcript}}',
        'My prompt {{transcript}}',
        // Own intro before the speakers line: which part is "instructions"?
        'You summarize meetings.\n\nSpeakers: {{speakers}}\n\nList decisions.\n\nTranscript:\n{{transcript}}',
        // Token in the middle paragraph.
        'Speakers: {{speakers}}\n\nAttribute each point to one of {{speakers}}.\n\nHere:\n{{transcript}}',
        'Use these words: Speakers: {{speakers}} Transcript: {{transcript}}',
      ]) {
        final parts = SummaryPromptParts.split(saved);
        expect(parts.isSplit, isFalse, reason: saved);
        expect(SummaryPreset.standard.instructionsFor(saved), saved, reason: saved);
      }
    });

    test('the split never drops or changes a character', () {
      for (final saved in [
        def,
        SettingsState.legacyDefaultSummaryPrompt,
        '  \n\nSpeakers: {{speakers}}\n\n\n   Write X.  \n \n\nTranscript:\n{{transcript}}\n',
        'Intro {{speakers}}\n\nA\n\nB\n\nEnd {{transcript}}',
        '',
      ]) {
        final p = SummaryPromptParts.split(saved);
        expect(p.prefix + p.instructions + p.suffix, saved, reason: saved);
      }
      final ws = SummaryPromptParts.split('  \n\nSpeakers: {{speakers}}\n\n\n   Write X.  \n \n\nTranscript:\n{{transcript}}\n');
      expect(ws.instructions, 'Write X.');
    });

    test('a tray edit that brings its own placeholder is used as the whole template', () {
      expect(run(SummaryPreset.standard, def, 'For {{speakers}}: one line.'), 'For {{speakers}}: one line.');
    });
  });

  group('presets', () {
    for (final preset in SummaryPreset.values.where((p) => p.instructions != null)) {
      test('${preset.label}: shows and sends its own text, whatever the saved prompt', () {
        for (final saved in [def, 'Mine: {{transcript}}']) {
          expect(preset.instructionsFor(saved), preset.instructions);
          expect(run(preset, saved), preset.instructions);
          expect(run(preset, saved, ' My edit. '), 'My edit.');
        }
        expect(send(run(preset, def)),
            '${preset.instructions}\n\nSpeakers: Emma, Ben\n\nTranscript:\nEmma: hi\nBen: hello\n\n${SummaryPromptBuilder.outputContract}');
      });
    }

    test('Standard is the only preset that reads the saved prompt', () {
      expect(SummaryPreset.values.where((p) => p.instructions == null), [SummaryPreset.standard]);
    });
  });

  group('existing users: what is sent is unchanged', () {
    // Before this change the template was: the trimmed tray edit if any, else
    // preset text, else the whole saved prompt.
    String before(SummaryPreset preset, String saved, String? edit) {
      final o = edit?.trim();
      if (o != null && o.isNotEmpty) return o;
      return preset.instructions ?? saved;
    }

    final savedPrompts = [
      def,
      SettingsState.legacyDefaultSummaryPrompt,
      'Mine: {{transcript}}',
      'Summarize briefly.\n\n{{transcript}}',
      'Be brief and list the action items.',
      'You are summarizing a recorded conversation.\n\nSpeakers: {{speakers}}\n\nFirst, a haiku.\n\nTranscript:\n{{transcript}}',
    ];

    test('tray left untouched (no edit): byte-identical prompt for every preset', () {
      for (final saved in savedPrompts) {
        for (final preset in SummaryPreset.values) {
          expect(send(run(preset, saved)), send(before(preset, saved, null)), reason: '$preset / $saved');
        }
      }
    });

    test('Standard with the shown text sent back unchanged: identical prompt', () {
      for (final saved in savedPrompts) {
        final shown = SummaryPreset.standard.instructionsFor(saved);
        expect(send(run(SummaryPreset.standard, saved, shown)), send(before(SummaryPreset.standard, saved, null)),
            reason: saved);
      }
    });

    test('auto-summary (no tray) still sends the whole default prompt', () {
      expect(run(SummaryPreset.standard, def), def);
    });
  });
}
