import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/features/settings/providers/settings_provider.dart';
import 'package:vesper/features/transcription/services/summary_service.dart';

void main() {
  group('SummaryParser.parse', () {
    test('reads the JSON contract', () {
      const raw = '{"overview": "The team reviewed the sprint.", '
          '"points": ["Three releases shipped.", "Reviews were slow."], '
          '"decisions": ["Every PR gets a first review within a day."], '
          '"actions": [{"owner": "Ben", "text": "Watch the crash dashboard."}, {"owner": null, "text": "Write the post."}]}';
      final s = SummaryParser.parse(raw)!;
      expect(s.isStructured, isTrue);
      expect(s.overview, 'The team reviewed the sprint.');
      expect(s.points, ['Three releases shipped.', 'Reviews were slow.']);
      expect(s.decisions, ['Every PR gets a first review within a day.']);
      expect(s.actions, [
        const SummaryAction(owner: 'Ben', text: 'Watch the crash dashboard.'),
        const SummaryAction(text: 'Write the post.'),
      ]);
    });

    test('tolerates a code fence and prose around the JSON', () {
      const raw = 'Here is the summary:\n```json\n{"overview":"Two repairs.","points":["Tap: 90 euros."],'
          '"decisions":[],"actions":[]}\n```\nLet me know if you need more.';
      final s = SummaryParser.parse(raw)!;
      expect(s.isStructured, isTrue);
      expect(s.overview, 'Two repairs.');
      expect(s.points, ['Tap: 90 euros.']);
    });

    test('accepts alternative key names and string actions', () {
      const raw = '{"summary":"Overview.","key_points":["a"],"action_items":["Call Sam", {"who":"Emma","task":"Send notes"}]}';
      final s = SummaryParser.parse(raw)!;
      expect(s.overview, 'Overview.');
      expect(s.points, ['a']);
      expect(s.actions, [
        const SummaryAction(text: 'Call Sam'),
        const SummaryAction(owner: 'Emma', text: 'Send notes'),
      ]);
    });

    test('falls back to markdown headings', () {
      const raw = '## Overview\nA short call about the balcony.\n\n'
          '## Key points\n- Two posts need replacing.\n- Quote: about 1,400.\n\n'
          '**Decisions**\n1. Confirm by Friday.\n\n'
          '### Action items\n- **Sam**: Send the written quote.\n- Confirm by Friday.';
      final s = SummaryParser.parse(raw)!;
      expect(s.isStructured, isTrue);
      expect(s.overview, 'A short call about the balcony.');
      expect(s.points, ['Two posts need replacing.', 'Quote: about 1,400.']);
      expect(s.decisions, ['Confirm by Friday.']);
      expect(s.actions, [
        const SummaryAction(owner: 'Sam', text: 'Send the written quote.'),
        const SummaryAction(text: 'Confirm by Friday.'),
      ]);
    });

    test('legacy plain text becomes an unstructured overview', () {
      const raw = 'The team agreed to ship on Tuesday and Ben will watch the dashboard.';
      final s = SummaryParser.parse(raw)!;
      expect(s.isStructured, isFalse);
      expect(s.overview, raw);
      expect(s.points, isEmpty);
      expect(s.toPlainText(), raw);
      expect(s.firstLine, raw);
    });

    test('a lone "Summary" title does not count as structure', () {
      const raw = 'Summary\nJust one paragraph of text here.';
      final s = SummaryParser.parse(raw)!;
      expect(s.isStructured, isFalse);
    });

    test('empty or whitespace input is null', () {
      expect(SummaryParser.parse(''), isNull);
      expect(SummaryParser.parse('  \n '), isNull);
    });

    test('JSON with no content falls through to legacy text', () {
      final s = SummaryParser.parse('{"overview": ""}')!;
      expect(s.isStructured, isFalse);
    });
  });

  group('SummaryParser.fromStored', () {
    test('prefers the JSON column', () {
      final s = SummaryParser.fromStored(
        summaryJson: '{"overview":"From JSON","points":[],"decisions":[],"actions":[]}',
        summaryText: 'From text',
      )!;
      expect(s.overview, 'From JSON');
      expect(s.isStructured, isTrue);
    });

    test('old rows with only plain text load as legacy', () {
      final s = SummaryParser.fromStored(summaryText: 'Old 50-word summary.')!;
      expect(s.isStructured, isFalse);
      expect(s.overview, 'Old 50-word summary.');
    });

    test('nothing stored is null', () {
      expect(SummaryParser.fromStored(), isNull);
      expect(SummaryParser.fromStored(summaryJson: '', summaryText: ' '), isNull);
    });
  });

  group('StructuredSummary', () {
    test('round-trips through JSON', () {
      const s = StructuredSummary(
        overview: 'O',
        points: ['p1'],
        decisions: ['d1'],
        actions: [SummaryAction(owner: 'Ben', text: 'a1')],
      );
      final back = SummaryParser.fromStored(summaryJson: s.toJsonString())!;
      expect(back, s);
    });

    test('toPlainText lists sections with owners', () {
      const s = StructuredSummary(
        overview: 'O',
        points: ['p1'],
        decisions: [],
        actions: [SummaryAction(owner: 'Ben', text: 'a1'), SummaryAction(text: 'a2')],
      );
      expect(s.toPlainText(), 'O\n\nKey points\n• p1\n\nAction items\n• Ben: a1\n• a2');
    });

    test('firstLine is the first line of the overview', () {
      const s = StructuredSummary(overview: 'First.\nSecond.');
      expect(s.firstLine, 'First.');
    });
  });

  group('SummaryPreset', () {
    test('ids round-trip and unknown falls back to standard', () {
      for (final p in SummaryPreset.values) {
        expect(SummaryPreset.fromId(p.id), p);
      }
      expect(SummaryPreset.fromId('nope'), SummaryPreset.standard);
      expect(SummaryPreset.fromId(null), SummaryPreset.standard);
    });

    test('Standard shows the saved prompt; others their own text', () {
      expect(SummaryPreset.standard.instructionsFor('saved'), 'saved');
      expect(SummaryPreset.brief.instructionsFor('saved'), SummaryPreset.brief.instructions);
    });
  });

  group('SummaryPromptBuilder', () {
    test('template: tray edit wins, then preset, then saved prompt', () {
      expect(
        SummaryPromptBuilder.template(preset: SummaryPreset.brief, savedSummaryPrompt: 'saved', override: ' edited '),
        'edited',
      );
      expect(
        SummaryPromptBuilder.template(preset: SummaryPreset.brief, savedSummaryPrompt: 'saved', override: '  '),
        SummaryPreset.brief.instructions,
      );
      expect(
        SummaryPromptBuilder.template(preset: SummaryPreset.standard, savedSummaryPrompt: 'saved'),
        'saved',
      );
    });

    test('fills placeholders and appends the contract after everything', () {
      final out = SummaryPromptBuilder.build(
        template: 'Speakers: {{speakers}}\n\nSummarize:\n{{transcript}}',
        transcript: 'Emma: hi',
        speakers: ['Emma', 'Ben'],
      );
      expect(out, startsWith('Speakers: Emma, Ben\n\nSummarize:\nEmma: hi'));
      expect(out, endsWith(SummaryPromptBuilder.outputContract));
      expect(out.indexOf('Emma: hi'), lessThan(out.indexOf('Output format')));
    });

    test('adds transcript and speakers when the template has no placeholders', () {
      final out = SummaryPromptBuilder.build(
        template: 'Three lines and the action items.',
        transcript: 'A: hello',
        speakers: ['A'],
      );
      expect(out, contains('Three lines and the action items.\n\nSpeakers: A\n\nTranscript:\nA: hello'));
      expect(out, endsWith(SummaryPromptBuilder.outputContract));
    });

    test('no speakers reads "unknown"', () {
      final out = SummaryPromptBuilder.build(template: 'x {{speakers}}', transcript: 't', speakers: const []);
      expect(out, startsWith('x unknown'));
    });

    test('the new default prompt carries both placeholders and differs from v1', () {
      expect(SettingsState.defaultSummaryPrompt, contains('{{transcript}}'));
      expect(SettingsState.defaultSummaryPrompt, contains('{{speakers}}'));
      expect(SettingsState.defaultSummaryPrompt, isNot(SettingsState.legacyDefaultSummaryPrompt));
      expect(SettingsState.legacyDefaultSummaryPrompt, contains('under 50 words'));
    });
  });

  group('describeAiError', () {
    test('maps common failures to plain English', () {
      expect(describeAiError(Exception('No OpenAI API key yet. Add one in Settings.')), 'No API key');
      expect(describeAiError(StateError('The model returned an empty summary')),
          'The model returned an empty summary');
      expect(describeAiError(Exception('Connection timed out after 30s')), 'Model timed out');
      expect(describeAiError(Exception('SocketException: Failed host lookup')), 'No connection');
      expect(describeAiError(Exception('Rate limit exceeded for requests')), 'Rate limited');
      expect(describeAiError(Exception('x' * 200)), 'Something went wrong');
    });
  });
}
