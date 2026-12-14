// QA 1.1.5: Groq tagged a Spanish recording in English, and no language
// repair ran. Cause: only summaries had a repair call
// (SummaryLanguageRepair); a cloud tagging reply was saved as it came,
// whatever its language. TagService now checks the reply on the phone and
// sends one rewrite call when the gist or new tags are clearly in another
// language, for every cloud model (the check runs before any provider).
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/transcription/services/tag_service.dart';

const _spanish = 'Bueno, ya están todos. Ahora vamos a ver el plan del lanzamiento. Pero eso también depende '
    'de los números. Nosotros tenemos que contratar más ingenieros, y ustedes tienen que revisar las fechas '
    'cuando hay tiempo. Ella puede hablar con el equipo de ventas ahora.';

/// Answers each call with the next canned reply and records the prompts.
class _CannedChat extends ChatService {
  _CannedChat(this.replies);
  final List<String> replies;
  final prompts = <String>[];
  final models = <String>[];

  @override
  Future<ChatReply> sendMessage(
    String message,
    String transcriptContext,
    List<Map<String, String>> history, {
    required String model,
    ProviderKeys? keys,
    String? summary,
    bool citations = false,
  }) async {
    prompts.add(message);
    models.add(model);
    final reply = replies[prompts.length - 1];
    return (text: reply, inputTokens: 100, outputTokens: 10, billedModel: model, cacheWriteTokens: 0, cacheReadTokens: 0);
  }
}

const _englishReply = '{"tags": ["product launch", "hiring"], '
    '"gist": "The team agreed to move the launch and that they will hire more engineers for it."}';
const _spanishFix = '{"tags": ["lanzamiento", "contratación"], '
    '"gist": "El equipo acordó mover el lanzamiento y que ya van a contratar más ingenieros."}';

void main() {
  // Gemini, Anthropic, OpenAI, Bedrock, Meta, OpenRouter and a custom Groq
  // model: the same check and the same one extra call for each.
  const models = [
    'gemini-3.5-flash-lite',
    'claude-haiku-5-5',
    'gpt-6-luna',
    'global.anthropic.claude-haiku-5-5',
    'muse-ember-1.0',
    'deepseek/deepseek-v4.1-flash-1017',
    'custom:groq:openai/gpt-oss-20b',
  ];
  for (final model in models) {
    test('$model: a Spanish recording tagged in English (Same as the recording) is rewritten in Spanish', () async {
      final chat = _CannedChat([_englishReply, _spanishFix]);
      final r = await TagService(chatService: chat)
          .generateTags(_spanish, model: model, withGist: true, allowAiSuggestedTags: true);
      expect(chat.prompts, hasLength(2));
      expect(chat.models, [model, model]);
      expect(chat.prompts[1], contains('in Spanish'));
      expect(chat.prompts[1], contains('"product launch"'));
      expect(r.tags, ['lanzamiento', 'contratación']);
      expect(r.gist, startsWith('El equipo acordó'));
      // Both calls on the one usage line.
      expect((r.inputTokens, r.outputTokens), (200, 20));
    });
  }

  test('a picked language (Language for AI notes: German) is the target, whatever the recording', () async {
    final chat = _CannedChat([
      _englishReply,
      '{"tags": ["produktstart", "einstellung"], "gist": "Das Team will den Start verschieben und mehr Leute einstellen."}',
    ]);
    final r = await TagService(chatService: chat)
        .generateTags(_spanish, model: 'custom:groq:openai/gpt-oss-20b', withGist: true, language: 'German');
    expect(chat.prompts[1], contains('in German'));
    expect(r.tags, ['produktstart', 'einstellung']);
  });

  test('a reply already in the recording’s language makes no extra call', () async {
    final chat = _CannedChat([_spanishFix]);
    final r = await TagService(chatService: chat)
        .generateTags(_spanish, model: 'custom:groq:openai/gpt-oss-20b', withGist: true);
    expect(chat.prompts, hasLength(1));
    expect(r.tags, ['lanzamiento', 'contratación']);
  });

  test('tags from the user’s list stay as written; only the new tag and the gist are rewritten', () async {
    final chat = _CannedChat([
      '{"tags": ["Work", "product launch"], "gist": "The team agreed to move the launch and that they will hire more engineers."}',
      '{"tags": ["lanzamiento"], "gist": "El equipo acordó mover el lanzamiento y que ya van a contratar más ingenieros."}',
    ]);
    final r = await TagService(chatService: chat).generateTags(_spanish,
        model: 'gpt-6-luna', withGist: true, allowedTags: ['Work'], allowAiSuggestedTags: true);
    expect(chat.prompts[1], contains('"tags":["product launch"]'));
    expect(chat.prompts[1], isNot(contains('"work"')));
    expect(r.tags, ['work', 'lanzamiento']);
  });

  test('no gist: English tags for a Chinese recording are caught by their script', () async {
    final chat = _CannedChat(['["budget", "meeting"]', '{"tags": ["预算", "会议"]}']);
    final r = await TagService(chatService: chat)
        .suggestTags('我们今天讨论一下明年的预算和团队的会议安排，大家都同意下个月再开一次会。', model: 'gemini-3.5-flash-lite');
    expect(chat.prompts, hasLength(2));
    expect(chat.prompts[1], contains('in Chinese'));
    expect(r.tags, ['预算', '会议']);
  });

  test('a repair reply that isn’t the JSON asked for keeps the first reply, and a failed call never fails tagging',
      () async {
    final bad = _CannedChat([_englishReply, 'Sure! Here you go: lanzamiento, contratación']);
    final r = await TagService(chatService: bad).generateTags(_spanish, model: 'gpt-6-luna', withGist: true);
    expect(r.tags, ['product launch', 'hiring']);

    final short = _CannedChat([_englishReply, '{"tags": ["lanzamiento"], "gist": "El equipo acordó algo."}']);
    final r2 = await TagService(chatService: short).generateTags(_spanish, model: 'gpt-6-luna', withGist: true);
    expect(r2.tags, ['product launch', 'hiring'], reason: 'one tag missing: the whole fix is dropped');

    final throws = _CannedChat([_englishReply]); // the second call has no reply: RangeError
    final r3 = await TagService(chatService: throws).generateTags(_spanish, model: 'gpt-6-luna', withGist: true);
    expect(r3.tags, ['product launch', 'hiring']);
  });

  group('TagLanguageRepair.plan', () {
    test('mixed or short text names no target, so nothing is repaired', () {
      expect(
          TagLanguageRepair.plan(
              tags: ['meeting'], gist: 'A short chat.', listTags: const [], language: null, source: 'ok thanks'),
          isNull);
    });

    test('Spanish tags for a Spanish recording with no gist: nothing to repair', () {
      expect(
          TagLanguageRepair.plan(
              tags: ['lanzamiento'], gist: null, listTags: const [], language: null, source: _spanish),
          isNull);
    });
  });
}
