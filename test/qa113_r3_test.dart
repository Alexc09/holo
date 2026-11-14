// QA-113 r3 (1.1.3, 2026-11-13):
// 1. Chat answered in the Summary language: the answer-language rule is now
//    the LAST line of the system prompt (after the summary and transcripts)
//    and names the question's language when it shows.
// 2. One language for every summary value and the gist; Latin-script
//    languages are named from their common function words.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/script_hint.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/chat/services/library_ask.dart';
import 'package:holo/features/transcription/services/summary_service.dart';
import 'package:holo/features/transcription/services/tag_service.dart';

import 't1_fake_http.dart';

const _rule = 'Answer in the language of the user\'s question, even when the summary or transcripts are in another language.';
const _zhSummary = '概述：会议决定把发布推迟到五月十二日。门票每张四十美元。';
const _english = 'How much are the tickets?';

void main() {
  // One for the file: the HTTP client is made once, under the first override.
  final http = FakeHttp();
  setUpAll(() => HttpOverrides.global = http);

  group('1. chat answers in the question\'s language', () {
    test('the question\'s language, named when its words show it', () {
      expect(answerLanguageRule(_english), '$_rule The user\'s question is in English; answer in English.');
      expect(answerLanguageRule('¿Cuánto cuestan las entradas?'), endsWith('is in Spanish; answer in Spanish.'));
      expect(answerLanguageRule('门票多少钱？'), endsWith('is in Chinese; answer in Chinese.'));
      expect(answerLanguageRule('チケットはいくらですか？'), endsWith('is in Japanese; answer in Japanese.'));
      expect(answerLanguageRule('Tickets?'),
          endsWith('is in English or another Latin-script language; answer in that same language.'),
          reason: 'Latin script, no telling words');
      expect(answerLanguageRule('???'), _rule, reason: 'nothing to go on');
    });

    test('one recording: the rule is the last line, after a Chinese summary and the transcript', () {
      final p = ChatService.systemPrompt('[#1 0:00] Megan: Tickets are forty dollars each.',
          summary: _zhSummary, citations: true, question: _english);
      expect(p, endsWith('$_rule The user\'s question is in English; answer in English.'));
      expect(p.indexOf(_rule), greaterThan(p.indexOf(_zhSummary)));
      expect(p.indexOf(_rule), greaterThan(p.indexOf('Transcript:')));
      expect(ChatService.systemPrompt(''), isNot(contains(_rule)), reason: 'the neutral prompt (summaries, tags)');
    });

    test('Ask across recordings: the same, after the transcripts', () {
      final p = LibraryAsk.systemPrompt('=== Recording 1 of 1 ===\n[#1 0:00] Megan: 门票四十美元。',
          today: DateTime(2026, 11, 13), scopeLabel: 'All recordings', question: _english);
      expect(p, endsWith('$_rule The user\'s question is in English; answer in English.'));
      expect(p.indexOf(_rule), greaterThan(p.indexOf('Transcripts:')));
    });

    test('a sent question carries its own language in the system prompt', () async {
      http.handler = (_) => FakeReply.json(200, {
            'choices': [
              {'message': {'content': 'Forty dollars each.'}}
            ],
            'usage': {'prompt_tokens': 50, 'completion_tokens': 5},
          });
      await ChatService().sendMessage(_english, '[#1 0:00] Megan: 门票四十美元。', const [],
          model: AppConstants.openAiTextModel, keys: const ProviderKeys(openai: 'sk-t'), summary: _zhSummary, citations: true);
      final system = ((http.requests.single.json['messages'] as List).first as Map)['content'] as String;
      expect(system, endsWith('The user\'s question is in English; answer in English.'));
    });
  });

  group('2. one language for summaries and gists', () {
    test('the contract asks for ONE language, last', () {
      expect(SummaryPromptBuilder.outputContract,
          endsWith('if the transcript mixes languages, use the one most of the talking is in. '
              'Use ONE language for every value, including the action items and the gist.'));
    });

    test('Latin-script languages from their common words; a mix or a short text gets no name', () {
      const texts = {
        'English': 'Megan: We have the budget and the designers are ready. Jake: Yes, but we need to check the dates '
            'with the team, because the prices will change too.',
        'Spanish': 'Megan: Bueno, entonces el presupuesto está listo y los diseñadores tienen todo. Jake: Sí, pero hay '
            'que revisar las fechas con el equipo, ya que también cambian los precios.',
        'French': 'Megan : Alors, nous avons le budget et les designers sont prêts. Jake : Oui, mais il faut revoir les '
            'dates avec l’équipe, car les prix changent aussi dans cette version.',
        'German': 'Megan: Wir haben das Budget und die Designer sind bereit. Jake: Ja, aber wir müssen die Termine mit '
            'dem Team noch prüfen, denn die Preise ändern sich auch.',
        'Portuguese': 'Megan: Nós já temos o orçamento e os designers estão prontos. Jake: Sim, mas você precisa ver as '
            'datas com a equipe, porque os preços também mudaram muito.',
      };
      for (final MapEntry(key: lang, value: text) in texts.entries) {
        expect(mainLanguage(text), lang);
        expect(transcriptLanguageHint(text), 'The transcript is mainly in $lang; write every value in that language.');
      }
      const mixed = 'Megan: We have the budget and the designers are ready, and they will start on Monday. '
          'Jake: Bueno, pero hay que revisar las fechas con el equipo y los precios.';
      expect(mainLanguage(mixed), isNull, reason: 'English 9 hits, Spanish 7: no clear lead');
      expect(transcriptLanguageHint(mixed), isNull);
      expect(mainLanguage('We moved the launch.'), isNull, reason: 'too few words to say');
      expect(mainLanguage('Café crème, señor, Größe.'), isNull);

      final es = SummaryPromptBuilder.build(template: 'Summarize.', transcript: texts['Spanish']!, speakers: const []);
      expect(es, endsWith('The transcript is mainly in Spanish; write every value in that language.'));
    });

    test('the gist instructions carry the one-language and mixed-language clause', () async {
      const clause = 'if it mixes languages, use the one most of the talking is in. Use ONE language for the whole gist.';
      expect(TagService.gistInstruction, contains('Write it in the same language as the text above; $clause'));
      expect(LibraryAsk.gistPrompt('We talked budget.'), contains('Write it in the same language as the transcript; $clause'));

      http.handler = (_) => FakeReply.json(200, {
            'choices': [
              {'message': {'content': '{"tags": ["presupuesto"], "gist": "Megan aprueba el presupuesto"}'}}
            ],
            'usage': {'prompt_tokens': 50, 'completion_tokens': 9},
          });
      const spanish = 'Megan: Bueno, entonces el presupuesto está listo y los diseñadores tienen todo. Jake: Sí, pero hay '
          'que revisar las fechas con el equipo, ya que también cambian los precios.';
      await TagService(chatService: ChatService())
          .generateTags(spanish, model: AppConstants.openAiTextModel, keys: const ProviderKeys(openai: 'sk-t'), withGist: true);
      final sent = ((http.requests.last.json['messages'] as List).last as Map)['content'] as String;
      expect(sent, contains(clause));
      expect(sent, endsWith('The transcript is mainly in Spanish; write the gist in that language.'));
    });
  });
}
