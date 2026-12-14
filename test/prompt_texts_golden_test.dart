// Pins the exact text of every AI prompt holo builds, as built before the
// prompts moved out of Dart into assets/config/prompts/. Fixed sample inputs
// (speakers, transcript, language, tags) go through the public builders;
// tagging, which assembles its prompt inside the call, is pinned as the
// messages of the request it sends (FakeHttp, an OpenAI-compatible custom
// model, as in text_golden_requests_test.dart). The move must not change a
// single character, so this file and its golden must stay unchanged.
//
// Not repeated here: what text_golden_requests_test.dart already pins (the
// chat system prompt with a summary and citations inside each provider's
// request, and the "Reply with OK" checks).
//
// Regenerate (only for an intended prompt change):
// UPDATE_GOLDENS=1 flutter test --no-pub test/prompt_texts_golden_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/openai_compatible_client.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/config/prompt_texts.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/utils/gist_style.dart';
import 'package:holo/core/utils/script_hint.dart';
import 'package:holo/core/utils/transcript_context.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/chat/services/library_ask.dart';
import 'package:holo/features/chat/view_models/chat_view_model.dart';
import 'package:holo/features/local_ai/services/rough_notes.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/transcription/services/gemini_voice_names_client.dart';
import 'package:holo/features/transcription/services/speaker_linker.dart';
import 'package:holo/features/transcription/services/summary_service.dart';
import 'package:holo/features/transcription/services/tag_service.dart';
import 'package:holo/features/voices/services/voice_labels.dart';

import 'support/fake_http.dart';
import 'support/platform_mocks.dart';

const _goldenPath = 'test/fixtures/prompt_texts_golden.json';

// ---------------------------------------------------------------------------
// Sample inputs

const _speakers = ['Hannah', 'Marcus'];
const _transcript = 'Hannah: We need the budget by Friday.\nMarcus: I will send it on Thursday.';
const _chineseTranscript = 'Hannah: 我们需要在星期五之前拿到预算表。\nMarcus: 我星期四会把预算表发给大家，然后我们再一起看一下。';
const _summaryText = 'Hannah and Marcus agreed the budget is due Friday.';
const _citable = '[#1 0:00] Hannah: We need the budget by Friday.\n[#2 0:04] Marcus: I will send it on Thursday.';
const _tags = ['meeting', 'budget', 'planning'];

final _today = DateTime(2026, 11, 21, 9, 30);

Recording _recording(String id, String title, DateTime at, int durationMs, {String folder = 'Work'}) => Recording(
      id: id,
      title: title,
      folder: folder,
      audioFilePath: '/audio/$id.m4a',
      durationMs: durationMs,
      fileSize: 1024,
      isTranscribed: true,
      createdAt: at,
      jobStatus: JobStatus.idle,
    );

TranscriptSegment _seg(int id, String speakerId, String label, int startMs, String text) => TranscriptSegment(
      id: id,
      transcriptId: 't$id',
      speakerId: speakerId,
      speakerLabel: label,
      startMs: startMs,
      endMs: startMs + 3000,
      segmentText: text,
      orderIndex: id,
    );

TranscriptionResult _chunk(List<(String, String)> turns) {
  final segs = [
    for (var i = 0; i < turns.length; i++)
      TranscriptionSegment(speaker: turns[i].$1, start: i * 3.0, end: i * 3.0 + 2.5, text: turns[i].$2),
  ];
  return TranscriptionResult(fullText: segs.map((s) => s.text).join(' '), segments: segs);
}

// ---------------------------------------------------------------------------
// Tagging goes out through a request: an OpenAI-compatible custom model.

const _compatUrl = 'https://llm.example.com/v1';
const _compatKey = 'compat-golden-0000';
const _compat = CustomModel(
  id: 'golden-text-model',
  displayName: 'Golden model',
  inputPricePerMillion: 0,
  outputPricePerMillion: 0,
  provider: CustomModel.providerOpenAiCompatible,
  baseUrl: _compatUrl,
  priced: false,
);
const _keys = ProviderKeys(openai: 'sk-golden-openai-0000');

FakeReply _answer(String text) => FakeReply.json(200, {
      'choices': [
        {
          'message': {'role': 'assistant', 'content': text},
        }
      ],
      'usage': {'prompt_tokens': 100, 'completion_tokens': 10},
    });

final _results = <String, Object?>{};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();
  final update = Platform.environment['UPDATE_GOLDENS'] == '1';
  final golden = update || !File(_goldenPath).existsSync()
      ? <String, dynamic>{}
      : jsonDecode(File(_goldenPath).readAsStringSync()) as Map<String, dynamic>;

  setUp(() {
    mockStorage();
    OpenAICompatibleClient.resetForTest();
    CustomModelStore.setForTest(const [_compat]);
    CustomModelKeys.setForTest(const {_compatUrl: _compatKey});
  });

  tearDown(() {
    CustomModelStore.setForTest(const []);
    CustomModelKeys.setForTest(const {});
  });

  tearDownAll(() {
    if (!update) return;
    File(_goldenPath).writeAsStringSync('${const JsonEncoder.withIndent('  ').convert(_results)}\n');
  });

  void check(String name, Object? value) {
    final canonical = jsonDecode(jsonEncode(value));
    _results[name] = canonical;
    if (update) return;
    expect(golden.containsKey(name), isTrue, reason: 'no golden for "$name" (run with UPDATE_GOLDENS=1)');
    expect(canonical, golden[name], reason: name);
  }

  /// The messages of every request [run] sends (each answered with [reply]).
  Future<List<Object?>> sent(Future<void> Function() run, {List<String> replies = const ['["meeting"]']}) async {
    var i = 0;
    http.reset((_) => _answer(replies[i < replies.length ? i++ : replies.length - 1]));
    await run();
    return [for (final r in http.requests) r.json['messages']];
  }

  group('Settings › Prompts defaults', () {
    test('default and legacy texts', () {
      check('settings/defaultSummaryPrompt', SettingsState.defaultSummaryPrompt);
      check('settings/legacyDefaultSummaryPrompt', SettingsState.legacyDefaultSummaryPrompt);
      check('settings/defaultTagPrompt', SettingsState.defaultTagPrompt);
      check('settings/defaultTagPromptWithSuggestions', SettingsState.defaultTagPromptWithSuggestions);
      check('settings/legacyDefaultTagPrompts', [
        for (final e in SettingsState.legacyDefaultTagPrompts.entries) {'old': e.key, 'new': e.value},
      ]);
      check('settings/legacyTagsToken', SettingsState.legacyTagsToken);
      check('settings/migrateTagPrompt', SettingsState.migrateTagPrompt('Pick from [{{tags}}].\n\n{{transcript}}'));
    });

    test('what a fresh install runs with', () {
      const fresh = SettingsState();
      check('settings/fresh', {
        'summaryPrompt': fresh.summaryPrompt,
        'tagPrompt': fresh.tagPrompt,
        'effectiveTagPrompt': fresh.effectiveTagPrompt,
        'allowAiSuggestedTags': fresh.allowAiSuggestedTags,
        'effectiveTagPromptStrict': fresh.copyWith(allowAiSuggestedTags: false).effectiveTagPrompt,
        'isDefaultTagPrompt': [
          SettingsState.isDefaultTagPrompt(''),
          SettingsState.isDefaultTagPrompt(SettingsState.defaultTagPrompt),
          SettingsState.isDefaultTagPrompt(SettingsState.defaultTagPromptWithSuggestions),
          SettingsState.isDefaultTagPrompt('My own prompt'),
        ],
      });
    });
  });

  group('Summary', () {
    test('presets and the default prompt split', () {
      check('summary/presets', {
        for (final p in SummaryPreset.values)
          p.id: {'instructions': p.instructions, 'instructionsFor': p.instructionsFor(SettingsState.defaultSummaryPrompt)},
      });
      final parts = SummaryPromptParts.split(SettingsState.defaultSummaryPrompt);
      check('summary/defaultIntro', SummaryPromptParts.defaultIntro);
      check('summary/defaultSplit', {'prefix': parts.prefix, 'instructions': parts.instructions, 'suffix': parts.suffix});
    });

    test('output contract and language rules', () {
      check('summary/outputContract', SummaryPromptBuilder.outputContract);
      check('summary/contractFor/null', SummaryPromptBuilder.contractFor(null));
      check('summary/contractFor/Spanish', SummaryPromptBuilder.contractFor('Spanish'));
      check('summary/pickedLanguageRule/French', SummaryPromptBuilder.pickedLanguageRule('French'));
      check('summary/speakerLine', [SummaryPromptBuilder.speakerLine(_speakers), SummaryPromptBuilder.speakerLine(const [])]);
    });

    test('whole messages', () {
      String build(String template,
              {String transcript = _transcript,
              List<String> speakers = _speakers,
              List<String> unnamed = const [],
              String? language}) =>
          SummaryPromptBuilder.build(
              template: template, transcript: transcript, speakers: speakers, unnamedSpeakers: unnamed, language: language);
      final standard = SettingsState.defaultSummaryPrompt;
      final brief = SummaryPreset.brief.instructions!;
      check('summary/build/standard', build(standard));
      check('summary/build/standard-no-speakers', build(standard, speakers: const []));
      check('summary/build/standard-one-unnamed', build(standard, speakers: const ['Hannah', 'Speaker B'], unnamed: const ['Speaker B']));
      check('summary/build/standard-three-unnamed',
          build(standard, speakers: const ['Speaker A', 'Speaker B', 'Unknown speaker'], unnamed: const ['Speaker A', 'Speaker B', 'Unknown speaker']));
      check('summary/build/standard-language', build(standard, language: 'German'));
      check('summary/build/standard-chinese-hint', build(standard, transcript: _chineseTranscript));
      check('summary/build/brief-preset', build(brief));
      check('summary/build/detailed-preset', build(SummaryPreset.detailed.instructions!));
      check('summary/build/minutes-preset', build(SummaryPreset.minutes.instructions!));
      check('summary/build/legacy-default', build(SettingsState.legacyDefaultSummaryPrompt));
      check('summary/build/speakers-only-template', build('Summarize the talk between {{speakers}}.'));
      check(
          'summary/build/tray-edit-standard',
          build(SummaryPromptBuilder.template(
              preset: SummaryPreset.standard, savedSummaryPrompt: standard, override: 'Just the decisions, please.')));
    });

    test('language repair', () {
      const s = StructuredSummary(
        overview: 'The team agreed on the budget for the launch.',
        points: ['The budget is due on Friday.'],
        decisions: ['Marcus sends it on Thursday.'],
        actions: [
          SummaryAction(owner: 'Marcus', text: '星期四之前把预算表发给大家'),
          SummaryAction(owner: 'Hannah', text: 'Review the budget on Friday.'),
        ],
        gist: '预算表星期五之前交给汉娜',
      );
      check('summary/repair/actions-and-gist',
          SummaryLanguageRepair.prompt(s, (language: 'English', actions: const [0], gist: true)));
      check('summary/repair/cyrillic-overview',
          SummaryLanguageRepair.prompt(s, (language: 'Russian or another Cyrillic-script language', actions: const [0, 1], gist: false)));
      check('summary/repair/gist-only', SummaryLanguageRepair.prompt(s, (language: 'Spanish', actions: const [], gist: true)));
    });

    test('as sent, with the language repair call', () async {
      final reply = jsonEncode({
        'overview': 'The team agreed on the budget for the launch, and they will meet again on Friday to review it.',
        'points': ['The budget is due on Friday and it is the first thing on the list for the team.'],
        'decisions': ['Marcus sends it to the team on Thursday.'],
        'actions': [
          {'owner': 'Marcus', 'text': '星期四之前把预算表发给大家'},
        ],
        'gist': 'Marcus sends the budget on Thursday',
      });
      check(
          'summary/sent/with-repair',
          await sent(
              () => SummaryService().summarize(_transcript,
                  model: _compat.id, template: SettingsState.defaultSummaryPrompt, speakers: _speakers, keys: _keys),
              replies: [reply, '{"actions": ["Send the budget to everyone by Thursday"]}']));
    });

    test('unnamed speaker notes', () {
      check('summary/unnamedSpeakerNote', [
        TranscriptContext.unnamedSpeakerNote(const []),
        TranscriptContext.unnamedSpeakerNote(const ['Speaker B']),
        TranscriptContext.unnamedSpeakerNote(const ['Speaker A', 'Speaker B']),
        TranscriptContext.unnamedSpeakerNote(const ['Speaker A', 'Speaker B', 'Unknown speaker']),
      ]);
    });
  });

  group('Tags (as sent)', () {
    Future<List<Object?>> tags({
      String transcript = _transcript,
      List<String>? allowed = _tags,
      String? customPrompt,
      bool suggest = false,
      String? summary,
      bool withGist = false,
      String? language,
      bool withRepair = false,
    }) async {
      final all = await sent(() => TagService().generateTags(transcript,
          model: _compat.id,
          keys: _keys,
          allowedTags: allowed,
          customPrompt: customPrompt,
          allowAiSuggestedTags: suggest,
          summary: summary,
          withGist: withGist,
          language: language));
      // The tagging request; a reply in another script than asked for also
      // sends the language repair (TagLanguageRepair), pinned on its own.
      return withRepair ? all : all.take(1).toList();
    }

    test('gist instructions', () {
      check('tags/gistInstruction', TagService.gistInstruction);
      check('tags/gistInstructionIn/German', TagService.gistInstructionIn('German'));
    });

    test('built-in prompts (no custom prompt)', () async {
      check('tags/sent/no-list', await tags(allowed: null));
      check('tags/sent/empty-list', await tags(allowed: const []));
      check('tags/sent/strict', await tags());
      check('tags/sent/suggest', await tags(suggest: true));
      check('tags/sent/strict-from-summary', await tags(summary: _summaryText));
    });

    // New tags follow Settings › Language for AI notes; list tags stay as
    // written; list-only mode is unchanged.
    test('the language of new tags', () async {
      check('tags/sent/suggest-language', await tags(suggest: true, language: 'Korean'));
      check('tags/sent/strict-language', await tags(language: 'Korean'));
      check('tags/sent/no-list-language', await tags(allowed: null, language: 'Korean'));
      check('tags/sent/suggest-chinese-hint', await tags(suggest: true, transcript: _chineseTranscript));
      check('tags/sent/suggest-gist-language',
          await tags(customPrompt: SettingsState.defaultTagPromptWithSuggestions, suggest: true, withGist: true, language: 'Korean'));
      // "meeting" for a Korean pick: the tagging request, then the rewrite.
      check('tags/sent/language-repair', await tags(suggest: true, language: 'Korean', withRepair: true));
    });

    test('custom prompts', () async {
      check('tags/sent/settings-default', await tags(customPrompt: SettingsState.defaultTagPrompt));
      check('tags/sent/settings-default-suggest',
          await tags(customPrompt: SettingsState.defaultTagPromptWithSuggestions, suggest: true));
      check('tags/sent/settings-default-from-summary',
          await tags(customPrompt: SettingsState.defaultTagPrompt, summary: _summaryText));
      check('tags/sent/custom-tokens-no-list', await tags(customPrompt: SettingsState.defaultTagPrompt, allowed: null));
      check('tags/sent/custom-v1-token', await tags(customPrompt: 'Pick from [{{tags}}].\n\n{{transcript}}'));
      check('tags/sent/custom-no-transcript-token', await tags(customPrompt: 'Tag this recording with up to three words.'));
      check('tags/sent/custom-no-transcript-token-summary',
          await tags(customPrompt: 'Tag this recording with up to three words.', summary: _summaryText));
    });

    test('with a gist', () async {
      check('tags/sent/gist', await tags(customPrompt: SettingsState.defaultTagPrompt, withGist: true));
      check('tags/sent/gist-chinese-hint',
          await tags(customPrompt: SettingsState.defaultTagPrompt, transcript: _chineseTranscript, withGist: true));
      check('tags/sent/gist-language',
          await tags(customPrompt: SettingsState.defaultTagPrompt, withGist: true, language: 'Japanese'));
      check('tags/sent/gist-no-list', await tags(allowed: null, withGist: true));
    });
  });

  group('Chat about one recording', () {
    test('system prompts', () {
      Map<String, Object?> parts(String context, {String? summary, bool citations = false, String question = ''}) {
        final p = ChatService.systemPromptParts(context, summary: summary, citations: citations, question: question);
        return {'text': p.text, 'stable': p.stable};
      }

      check('chat/neutral', parts(''));
      check('chat/plain', parts(_transcript, question: 'What was decided?'));
      check('chat/plain-empty-question', parts(_transcript));
      check('chat/summary-no-citations', parts(_transcript, summary: '  $_summaryText\n', question: 'Who sends it?'));
      check('chat/citations-chinese-question', parts(_citable, citations: true, question: '谁会发送预算表？'));
      check('chat/citations-blank-summary', parts(_citable, summary: '   ', citations: true, question: 'Wann ist die Frist?'));
    });

    test('the answer-language line', () {
      check('chat/answerLanguageRule', {
        for (final q in const [
          '',
          'What was decided?',
          'ok',
          '¿Qué se decidió en la reunión de presupuesto?',
          '预算什么时候交？',
          'Когда нужен бюджет?',
          '42',
        ])
          q: answerLanguageRule(q),
      });
    });

    test('a stopped answer in the history', () {
      check('chat/stoppedPlaceholder', ChatViewModel.stoppedPlaceholder);
    });
  });

  group('Ask across recordings', () {
    final recs = [
      _recording('r1', 'Budget sync', DateTime(2026, 11, 20, 15), 32 * 60000),
      _recording('r2', '', DateTime(2026, 11, 7, 10), 65 * 60000, folder: 'Personal'),
      _recording('r3', 'Launch plan with a very long title that goes on and on about the launch and the plan for it', DateTime(2026, 10, 3, 8), 30000),
    ];
    final index = [
      LibraryIndexEntry(
          number: 1,
          recording: recs[0],
          transcriptId: 't1',
          gist: 'Marcus sends the budget on Thursday',
          overview: 'Hannah and Marcus agreed the Q4 budget; Marcus sends the final numbers on Thursday.',
          tags: const ['budget', 'meeting'],
          speakers: const ['Hannah', 'Marcus'],
          keywordHits: 3),
      LibraryIndexEntry(number: 2, recording: recs[1], transcriptId: 't2', keywordHits: 1),
      LibraryIndexEntry(number: 3, recording: recs[2], transcriptId: 't3', gist: '  ', speakers: const ['Speaker A']),
    ];

    test('gist prompts', () {
      check('library/gistStyle', LibraryAsk.gistStyle);
      check('library/kGistStyle', kGistStyle);
      check('library/gistMixedClause', LibraryAsk.gistMixedClause);
      check('library/gistPrompt', LibraryAsk.gistPrompt(_transcript));
      check('library/gistPrompt-chinese-hint', LibraryAsk.gistPrompt(_chineseTranscript));
      check('library/gistPrompt-language', LibraryAsk.gistPrompt(_transcript, language: 'Korean'));
    });

    test('step 1: pick the recordings', () {
      check('library/indexLines', [for (final e in index) e.line]);
      check('library/pickPrompt', LibraryAsk.pickPrompt('  What did Marcus say about the budget?  ', index, today: _today));
      check('library/pickPrompt-empty-index', LibraryAsk.pickPrompt('Anything new?', const [], today: _today));
    });

    test('step 2: the transcripts and the answer prompt', () {
      final context = LibraryContext.build([
        (recs[0], [_seg(1, 'A', 'Hannah', 0, 'We need the budget by Friday.'), _seg(2, 'B', 'B', 4000, ' I will send it. ')]),
        (recs[1], [_seg(3, 'A', 'A', 61000, ''), _seg(4, 'unknown', '', 3725000, 'Thanks, everyone.')]),
      ]);
      check('library/context', context.text);

      Map<String, Object?> parts(
          {int? lookedIn, int? scopeCount, bool followUp = false, bool cacheable = false, String question = 'Who sends the budget?'}) {
        final p = LibraryAsk.systemPromptParts(context.text,
            today: _today,
            scopeLabel: 'Work · budget',
            lookedIn: lookedIn,
            scopeCount: scopeCount,
            followUp: followUp,
            question: question,
            cacheable: cacheable);
        return {'text': p.text, 'stable': p.stable};
      }

      check('library/system/read-all', parts());
      check('library/system/read-all-equal-counts', parts(lookedIn: 4, scopeCount: 4));
      check('library/system/picked-first', parts(lookedIn: 3, scopeCount: 48));
      check('library/system/picked-follow-up', parts(lookedIn: 3, scopeCount: 48, followUp: true));
      check('library/system/picked-first-cacheable', parts(lookedIn: 3, scopeCount: 48, cacheable: true));
      check('library/system/picked-follow-up-cacheable', parts(lookedIn: 3, scopeCount: 48, followUp: true, cacheable: true));
      check('library/system/chinese-question', parts(question: '谁负责预算？'));
      check(
          'library/systemPrompt',
          LibraryAsk.systemPrompt(context.text,
              today: _today, scopeLabel: 'All recordings', lookedIn: 2, scopeCount: 9, question: 'What was decided?'));
    });
  });

  group('Speaker matching across parts', () {
    final prev = _chunk([
      ('A', 'Thanks for joining, everyone.'),
      ('B', 'Happy to be here.'),
      ('A', 'Over to you, Marcus.'),
      ('B', 'So the budget is due Friday.'),
      ('B', 'And I will send it Thursday.'),
    ]);
    final next = _chunk([
      ('A', 'Thursday works for me.'),
      ('B', 'Hannah, can you review it?'),
      ('C', 'Sorry I am late.'),
    ]);

    test('lettered speakers only', () {
      check('linker/plain', SpeakerLinker.buildPrompt(prev, next));
      check('linker/plain-two-turns', SpeakerLinker.buildPrompt(prev, next, turnsPerSide: 2));
    });

    test('with speakers known by their voice', () {
      final sarah = VoiceLabels.person('p-sarah');
      final lookAlike = VoiceLabels.lookAlike(const ['p-mike', 'p-ben']);
      final withKnown = _chunk([(sarah, 'Morning, all.'), ('A', 'Morning, Sarah.'), (lookAlike, 'Let us start.')]);
      final nextKnown = _chunk([(sarah, 'First item is the budget.'), ('B', 'I have it here.'), (VoiceLabels.person('p-gone'), 'Noted.')]);
      check(
          'linker/known-voices',
          SpeakerLinker.buildPrompt(withKnown, nextKnown,
              names: const {'p-sarah': 'Sarah', 'p-mike': 'Mike', 'p-ben': 'Ben'}));
    });
  });

  group('Voice names (Gemini)', () {
    test('prompt parts around the clips', () {
      const people = <VoiceNamesPerson>[
        (profileId: 'p-sarah', name: 'Sarah', clipPaths: ['/c/s1.wav', '/c/s2.wav']),
        (profileId: 'p-mike', name: 'Mike', clipPaths: ['/c/m1.wav']),
      ];
      final clips = [
        [
          {'clip': 'sarah-1'},
          {'clip': 'sarah-2'},
        ],
        [
          {'clip': 'mike-1'},
        ],
      ];
      check('voiceNames/parts', GeminiVoiceNamesClient.buildParts(people, clips, {'piece': 'recording'}));
      check('voiceNames/labels', [GeminiVoiceNamesClient.labelFor(0), GeminiVoiceNamesClient.labelFor(2)]);
    });
  });

  group('Language hints', () {
    test('the transcript-language line', () {
      check('hint/transcriptLanguageHint', {
        for (final (name, text) in const [
          ('english', _transcript),
          ('chinese', _chineseTranscript),
          ('japanese', 'Hannah: 金曜日までに予算が必要です。Marcus: 木曜日に送りますね。それでいいですか。'),
          ('russian', 'Hannah: Нам нужен бюджет к пятнице. Marcus: Я отправлю его в четверг, хорошо?'),
          ('hindi', 'Hannah: हमें शुक्रवार तक बजट चाहिए। Marcus: मैं गुरुवार को भेज दूंगा, ठीक है?'),
        ])
          name: {'value': transcriptLanguageHint(text), 'gist': transcriptLanguageHint(text, what: 'the gist')},
      });
    });
  });

  // Added with 1.1.8 (holo v2's Rough notes, written on the phone): pinned on
  // their first run, so later edits to assets/config/prompts/phone/ show here.
  group('Rough notes (phone)', () {
    final segments = [
      _seg(1, 'A', 'Hannah', 0, 'We need the budget by Friday.'),
      _seg(2, 'B', 'Marcus', 4000, 'I will send it on Thursday.'),
    ];
    final chinese = [
      _seg(1, 'A', 'Hannah', 0, '我们需要在星期五之前拿到预算表。'),
      _seg(2, 'B', 'Marcus', 4000, '我星期四会把预算表发给大家。'),
    ];

    test('the Settings default and the system line', () {
      check('phone/defaultRoughNotesPrompt', SettingsState.defaultRoughNotesPrompt);
      check('phone/roughNotesSystem', Prompts.phoneRoughNotesSystem.text);
    });

    test('part prompts', () {
      final part = roughNotesParts(roughNotesLines(segments)).single;
      check('phone/part/default', roughPartPrompt(part, 1, 1));
      check('phone/part/user-instruction', roughPartPrompt(part, 2, 3, instruction: 'Only the dates, at most {{max_points}}.'));
      check('phone/part/chinese-hint', roughPartPrompt(roughNotesParts(roughNotesLines(chinese)).single, 1, 1));
      // Language for AI notes = Korean, which the phone's model writes: the
      // language line instead of the transcript hint.
      check('phone/part/chinese-in-korean', roughPartPrompt(roughNotesParts(roughNotesLines(chinese)).single, 1, 1, language: 'Korean'));
    });

    test('overview prompts', () {
      const points = [
        (label: 'Part 1 (0:00–0:04)', points: ['Hannah needs the budget by Friday', 'Marcus sends it on Thursday']),
      ];
      check('phone/overview/default', roughOverviewPrompt(points, _speakers));
      check('phone/overview/no-speakers', roughOverviewPrompt(points, const []));
      check('phone/overview/chinese-hint', roughOverviewPrompt(const [
        (label: 'Part 1', points: ['汉娜星期五之前需要预算表', '马库斯星期四发送预算表']),
      ], _speakers));
      check('phone/overview/chinese-in-korean', roughOverviewPrompt(const [
        (label: 'Part 1', points: ['汉娜星期五之前需要预算表', '马库斯星期四发送预算表']),
      ], _speakers, language: 'Korean'));
    });
  });

  // Added with 1.1.9: the frozen phone tag, merge and gist files
  // (assets/config/prompts/phone/tags/), the text the fine-tuned local model
  // was trained on. A wanted change here needs a retrain first.
  group('Phone tags (frozen)', () {
    test('every frozen file, as read', () {
      for (final p in Prompts.all.where((p) => p.name.startsWith('phone/tags/'))) {
        check(p.name, p.text);
      }
    });
  });

  test('golden file has no stale entries', () {
    if (update) return;
    expect(golden.keys.toSet().difference(_results.keys.toSet()), isEmpty);
  });
}
