// QA-113 r4 (user-approved fix): on a ~50/50 English/Chinese recording,
// Gemini 3.5 Flash-Lite wrote the overview, points and decisions in English
// but the action items and gist in Chinese. holo now checks the parsed
// summary and, only on a clear mismatch, makes ONE more call that rewrites
// the mismatched action items and gist; a failed or odd repair keeps the
// summary as it came.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/utils/gist_style.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/transcription/services/summary_service.dart';

/// Answers each call with the next reply (an Exception is thrown) and
/// records the messages.
class _QueueChat extends ChatService {
  _QueueChat(this.replies);
  final List<Object> replies;
  final messages = <String>[];

  @override
  Future<ChatReply> sendMessage(
    String message,
    String transcriptContext,
    List<Map<String, String>> history, {
    required String model,
    ProviderKeys? keys,
    String? openaiKey,
    String? bedrockApiKey,
    String? bedrockRegion,
    String? summary,
    bool citations = false,
  }) async {
    messages.add(message);
    final r = replies[messages.length - 1];
    if (r is Exception) throw r;
    return (text: r as String, inputTokens: 100, outputTokens: 10, billedModel: model, cacheWriteTokens: 0, cacheReadTokens: 0);
  }
}

const _speakers = ['Speaker A', 'Speaker B'];

/// The r4 "Bilingual standup" reply, as Flash-Lite gave it.
final _r4Mixed = jsonEncode({
  'overview':
      'Speaker A and Speaker B coordinated the trade show. The brochures are due next Monday and the '
      'flights still need to be booked.',
  'points': ['The booth design is final and the printer has the files.', 'The hotel is close to the venue.'],
  'decisions': ['Speaker A will handle the printing and Speaker B will book the travel.'],
  'actions': [
    {'owner': 'Speaker A', 'text': '下週一之前印好宣傳冊'},
    {'owner': 'Speaker B', 'text': '今天買機票並發送酒店詳細信息'},
  ],
  'gist': 'Speaker A與Speaker B協調展會事宜',
});

final _repairReply = jsonEncode({
  'actions': ['Print the brochures before next Monday', 'Buy the plane tickets today and send the hotel details'],
  'gist': 'Speaker A and Speaker B plan the trade show',
});

final _english = jsonEncode({
  'overview': 'The team moved the beta launch to March because QA needs another week.',
  'points': ['QA found two blocking bugs in the export flow.', 'The budget is still \$40,000.'],
  'decisions': ['The launch moves to March 12.'],
  'actions': [
    {'owner': 'Sarah', 'text': 'Tell the customers about the new date'},
    {'owner': 'Jake', 'text': 'Fix the export bugs'},
    {'owner': 'Megan', 'text': 'OK'},
  ],
  'gist': 'Sarah moves the beta launch to March',
});

final _chinese = jsonEncode({
  'overview': '团队决定把发布推迟到五月十二日，因为质量保证需要一整周。',
  'points': ['预算是三万美元。', '导出功能有两个严重问题。'],
  'decisions': ['发布日期改为五月十二日。'],
  'actions': [
    {'owner': 'Megan', 'text': '通知客户新的发布日期'},
    {'owner': 'Jake', 'text': '修复 PDF 导出问题'},
  ],
  'gist': 'Megan 把发布推迟到五月十二日',
});

final _spanish = jsonEncode({
  'overview':
      'El equipo decidió que el lanzamiento se mueve a marzo porque las pruebas tienen problemas y ya no '
      'hay tiempo. También hablaron de cuánto cuesta la campaña y dónde están los folletos.',
  'points': ['Los folletos están listos pero el presupuesto es muy alto.', 'Hay dos errores en la exportación.'],
  'decisions': ['El lanzamiento se mueve al 12 de marzo.'],
  'actions': [
    {'owner': 'Lucía', 'text': 'Enviar el presupuesto a María antes del viernes'},
    {'owner': 'Diego', 'text': 'Revisar los folletos'},
  ],
  'gist': 'Lucía mueve el lanzamiento a marzo',
});

Future<(SummaryResult, _QueueChat)> _run(
  List<Object> replies, {
  String? language,
  List<String> speakers = _speakers,
}) async {
  final chat = _QueueChat(replies);
  final r = await SummaryService(chatService: chat).summarize(
    'Speaker A: …',
    model: 'gemini-3.5-flash-lite',
    template: '{{transcript}}',
    speakers: speakers,
    language: language,
  );
  return (r, chat);
}

void main() {
  test('(a) the r4 mixed reply triggers exactly one repair and comes out all English', () async {
    final (r, chat) = await _run([_r4Mixed, _repairReply]);
    expect(chat.messages, hasLength(2), reason: 'the summary, then one repair');

    final fix = chat.messages[1];
    expect(fix, contains('in English.'));
    expect(fix, contains('下週一之前印好宣傳冊'));
    expect(fix, contains('今天買機票並發送酒店詳細信息'));
    expect(fix, contains('Speaker A與Speaker B協調展會事宜'));
    expect(fix, contains('The "gist" is $kGistStyle.'));
    expect(fix, isNot(contains('The booth design is final')), reason: 'only the mismatched values are sent');

    final s = r.summary;
    expect(s.overview, startsWith('Speaker A and Speaker B coordinated'));
    expect(s.points.first, 'The booth design is final and the printer has the files.');
    expect(s.actions.map((a) => a.owner), _speakers, reason: 'owners are kept');
    expect(s.actions.map((a) => a.text), [
      'Print the brochures before next Monday',
      'Buy the plane tickets today and send the hotel details',
    ]);
    expect(s.gist, 'Speaker A and Speaker B plan the trade show');
    final all = [s.overview, ...s.points, ...s.decisions, ...s.actions.map((a) => a.text), s.gist!].join(' ');
    expect(RegExp(r'[一-鿿]').hasMatch(all), isFalse, reason: 'no Chinese left');

    expect(r.inputTokens, 200, reason: 'the repair is counted on the summary usage line');
    expect(r.outputTokens, 20);
    expect(r.raw, _r4Mixed);
  });

  test('(a) only the mismatched action is rewritten; a matching gist is left alone', () async {
    final reply = jsonEncode({
      'overview': 'Speaker A and Speaker B coordinated the trade show and the travel for the team.',
      'points': ['The booth design is final and the printer has the files.'],
      'actions': [
        {'owner': 'Speaker A', 'text': 'Print the brochures before next Monday'},
        {'owner': 'Speaker B', 'text': '今天買機票並發送酒店詳細信息'},
      ],
      'gist': 'Speaker A and Speaker B plan the trade show',
    });
    final (r, chat) = await _run([
      reply,
      jsonEncode({
        'actions': ['Buy the plane tickets today'],
      }),
    ]);
    expect(chat.messages, hasLength(2));
    expect(chat.messages[1], isNot(contains('Print the brochures')));
    expect(chat.messages[1], isNot(contains('"gist"')));
    expect(r.summary.actions.map((a) => a.text), [
      'Print the brochures before next Monday',
      'Buy the plane tickets today',
    ]);
    expect(r.summary.gist, 'Speaker A and Speaker B plan the trade show');
  });

  test('(b) English-only, Chinese-only and Spanish replies make no extra call', () async {
    for (final (name, reply, speakers) in [
      ('English', _english, const ['Sarah', 'Jake', 'Megan']),
      ('Chinese', _chinese, const ['Megan', 'Jake']),
      ('Spanish', _spanish, const ['Lucía', 'Diego']),
    ]) {
      final (r, chat) = await _run([reply], speakers: speakers);
      expect(chat.messages, hasLength(1), reason: '$name: no repair');
      expect(r.summary, SummaryParser.parse(reply), reason: '$name: unchanged');
      expect(r.summary.gist, SummaryParser.parse(reply)!.gist);
      expect(r.inputTokens, 100);
    }
  });

  test('(b) short or unclear values and unclear main sections never trigger a repair', () async {
    // An English summary with a Chinese name, a number and a short mixed item.
    final names = jsonEncode({
      'overview': 'The team agreed on the budget and the date for the launch with the vendor.',
      'points': ['The budget is \$30,000.'],
      'actions': [
        {'owner': '王明', 'text': '王明'},
        {'owner': 'Jake', 'text': '3万'},
        {'owner': 'Jake', 'text': 'Book 酒店'},
      ],
      'gist': '王明 agrees the budget',
    });
    // Main sections half and half: no clear language, so nothing to repair to.
    final half = jsonEncode({
      'overview': 'We met today about the trade show. 我们今天开会了。',
      'actions': [
        {'owner': 'A', 'text': '今天買機票並發送酒店詳細信息'},
      ],
    });
    for (final reply in [names, half, 'Just a plain paragraph about the meeting, no JSON at all.']) {
      final (_, chat) = await _run([reply]);
      expect(chat.messages, hasLength(1), reason: reply);
    }
  });

  test('(c) a failed or unparseable repair keeps the original summary', () async {
    final original = SummaryParser.parse(_r4Mixed)!;
    for (final second in <Object>[
      Exception('429 Too Many Requests'),
      'Sorry, I cannot help with that.',
      jsonEncode({
        'actions': ['Only one item'],
        'gist': 'A gist',
      }),
      jsonEncode({
        'actions': ['Print the brochures', ''],
        'gist': 'A gist',
      }),
      jsonEncode({
        'actions': ['Print the brochures', 'Buy the tickets'],
      }),
      '[1, 2]',
    ]) {
      final (r, chat) = await _run([_r4Mixed, second]);
      expect(chat.messages, hasLength(2), reason: '$second: one repair, no retry');
      expect(r.summary, original, reason: '$second');
      expect(r.summary.gist, 'Speaker A與Speaker B協調展會事宜', reason: '$second');
    }
  });

  test('(d) a picked Summary language is the repair target', () async {
    // Setting English; the model wrote everything in Chinese: the action
    // items and gist are rewritten in English (not the main sections' Chinese).
    final toEnglish = jsonEncode({
      'actions': ['Tell the customers the new launch date', 'Fix the PDF export'],
      'gist': 'Megan moves the launch to May 12',
    });
    final (r, chat) = await _run([_chinese, toEnglish], language: 'English', speakers: const ['Megan', 'Jake']);
    expect(chat.messages, hasLength(2));
    expect(chat.messages[1], contains('in English.'));
    expect(chat.messages[1], contains('通知客户新的发布日期'));
    expect(r.summary.overview, startsWith('团队决定'), reason: 'only the action items and gist are rewritten');
    expect(r.summary.actions.map((a) => a.text), ['Tell the customers the new launch date', 'Fix the PDF export']);
    expect(r.summary.gist, 'Megan moves the launch to May 12');

    // Setting Simplified Chinese; Chinese main sections, English actions.
    final zhMainEnActions = jsonEncode({
      'overview': '团队决定把发布推迟到五月十二日，因为质量保证需要一整周。',
      'actions': [
        {'owner': 'Megan', 'text': 'Tell the customers about the new date'},
      ],
      'gist': 'Megan 把发布推迟到五月十二日',
    });
    final (r2, chat2) = await _run(
      [
        zhMainEnActions,
        jsonEncode({
          'actions': ['告诉客户新的日期'],
        }),
      ],
      language: 'Simplified Chinese',
      speakers: const ['Megan'],
    );
    expect(chat2.messages, hasLength(2));
    expect(chat2.messages[1], contains('in Simplified Chinese.'));
    expect(chat2.messages[1], isNot(contains('"gist"')), reason: 'the Chinese gist already matches');
    expect(r2.summary.actions.single.text, '告诉客户新的日期');

    // Setting Spanish on the English summary: everything is "wrong" but the
    // check only covers the action items and gist; both are English.
    final (_, chat3) = await _run(
      [_english, 'not json'],
      language: 'Spanish',
      speakers: const ['Sarah', 'Jake', 'Megan'],
    );
    expect(chat3.messages, hasLength(2));
    expect(chat3.messages[1], contains('in Spanish.'));
  });

  test('plan: detectors name the languages; Japanese and Chinese are never a clear mismatch', () {
    final mixed = SummaryParser.parse(_r4Mixed)!;
    final p = SummaryLanguageRepair.plan(mixed, names: _speakers)!;
    expect(p.language, 'English');
    expect(p.actions, [0, 1]);
    expect(p.gist, isTrue);

    final ja = SummaryParser.parse(
      jsonEncode({
        'overview': '会議では来月の予算について話し合いました。',
        'actions': [
          {'owner': 'Ken', 'text': '来週月曜日前印刷'},
        ],
      }),
    )!;
    expect(SummaryLanguageRepair.plan(ja, language: 'Japanese', names: const ['Ken']), isNull);
  });
}
