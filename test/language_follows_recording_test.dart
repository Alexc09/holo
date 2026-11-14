// 1.1.3 (user-approved): summaries are written in the recording's language
// (a rule in the always-appended output contract, so custom prompts get it
// too; JSON keys stay English because they are parsed), and chat answers,
// per recording and across recordings, follow the language of the question.
// Tags are left alone (they come from the user's own tag list).
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/chat/services/library_ask.dart';
import 'package:holo/features/transcription/services/summary_service.dart';

void main() {
  const answerRule = 'Answer in the language of the user\'s question';

  test('the summary output contract: the transcript’s language, the one most of the talking is in when mixed, English keys', () {
    const c = SummaryPromptBuilder.outputContract;
    expect(c, contains('Write every value (the overview, the points, the decisions, the action items\' text and the gist) in the same language as the transcript'));
    expect(c, contains('if the transcript mixes languages, use the one most of the talking is in'));
    expect(c, contains('Only the key names are fixed: keep them exactly as shown, in English.'));
    expect(c, contains('{"overview": '), reason: 'the keys themselves are unchanged');
  });

  test('a recording’s chat answers in the language of the question; the neutral prompt (summary, tags) doesn’t', () {
    expect(ChatService.systemPrompt('[#1 0:00] Sarah: Hola.', citations: true), contains(answerRule));
    expect(ChatService.systemPrompt(''), isNot(contains(answerRule)));
  });

  test('Ask across recordings answers in the language of the question', () {
    final p = LibraryAsk.systemPrompt('=== Recording 1 of 1 ===', today: DateTime(2026, 11, 13), scopeLabel: 'All recordings');
    expect(p, contains(answerRule));
  });

  test('a Chinese summary parses: English keys, Chinese content, stored and read back', () {
    const raw = '```json\n{"overview": "团队决定把发布推迟到五月十二日。\\n质量保证需要一整周。", '
        '"points": ["测试还没有完成。", "设计已经定稿。"], '
        '"decisions": ["发布日期改为五月十二日。"], '
        '"actions": [{"owner": "Megan", "text": "今天通知团队。"}, {"owner": null, "text": "更新计划。"}]}\n```';
    final s = SummaryParser.parse(raw)!;
    expect(s.isStructured, isTrue);
    expect(s.firstLine, '团队决定把发布推迟到五月十二日。');
    expect(s.points, ['测试还没有完成。', '设计已经定稿。']);
    expect(s.decisions, ['发布日期改为五月十二日。']);
    expect(s.actions, [
      const SummaryAction(owner: 'Megan', text: '今天通知团队。'),
      const SummaryAction(text: '更新计划。'),
    ]);
    final back = SummaryParser.fromStored(summaryJson: s.toJsonString(), summaryText: s.toPlainText())!;
    expect(back.overview, s.overview);
    expect(back.actions.first.text, '今天通知团队。');
    expect(s.toPlainText(), contains('测试还没有完成。'));
  });
}
