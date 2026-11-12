import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/gemini_client.dart';

/// Gemini (gemini-3.5-transcribe) gives one `word_info` per Han character
/// ("我", "看", "了", "計，"), so joining tokens with spaces turned
/// "我看了那些設計，整體很好。" into "我 看 了 那 些 設 計， 整 體 很 好。".
/// The fixture is a real response (synthetic TTS meeting, English with
/// Mandarin lines, captured 2026-11-12).
void main() {
  Map<String, dynamic> fixture() =>
      jsonDecode(File('test/fixtures/gemini/transcribe_mixed_zh.json').readAsStringSync()) as Map<String, dynamic>;

  /// The same response with the byte offsets removed, so only the CJK rule
  /// decides the spacing.
  Map<String, dynamic> withoutOffsets() {
    final json = fixture();
    for (final step in json['steps'] as List) {
      for (final c in (step as Map)['content'] as List) {
        for (final a in (c as Map)['annotations'] as List) {
          (a as Map)
            ..remove('start_index')
            ..remove('end_index');
        }
      }
    }
    return json;
  }

  group('Gemini Chinese lines keep Google\'s spacing', () {
    test('Chinese turns have no spaces between characters', () {
      final r = GeminiClient.parseTranscript(fixture());
      final c = r.segments.where((s) => s.speaker == 'C').map((s) => s.text).toList();
      expect(c, [
        '我看了那些設計，整體很好。',
        '還有一個問題，我們的服務器預算 is almost used up for this quarter.',
        '大概還剩 3000美元。',
        '沒問題，我下午發給大家。',
      ]);
    });

    test('English turns are still spaced word by word', () {
      final r = GeminiClient.parseTranscript(fixture());
      expect(r.segments.first.text, "Morning, everyone. Let's start with the launch plan for the new reading app.");
      expect(r.segments.last.text, 'Great, and I will update the launch checklist after this call.');
      expect(r.segments.map((s) => s.speaker).toSet(), {'A', 'B', 'C', 'D'});
    });

    test('without byte offsets, CJK characters and punctuation still join with no space', () {
      final r = GeminiClient.parseTranscript(withoutOffsets());
      final c = r.segments.where((s) => s.speaker == 'C').map((s) => s.text).toList();
      expect(c[0], '我看了那些設計，整體很好。');
      expect(c[1], '還有一個問題，我們的服務器預算 is almost used up for this quarter.');
      expect(c[3], '沒問題，我下午發給大家。');
      expect(r.segments.first.text, "Morning, everyone. Let's start with the launch plan for the new reading app.");
    });

    test('no model text: the full text is built from the turns with the same rule', () {
      final json = fixture();
      final content = ((json['steps'] as List).first as Map)['content'] as List;
      (content.first as Map)['text'] = '';
      final words = ((content.first as Map)['annotations'] as List).where((a) => (a as Map)['speaker'] == 'spk:2').take(11);
      (content.first as Map)['annotations'] = words.toList();
      final r = GeminiClient.parseTranscript(json);
      expect(r.fullText, '我看了那些設計，整體很好。');
    });
  });

  group('GeminiClient.joinTokens', () {
    test('Chinese, Japanese kana and CJK punctuation join with no space', () {
      expect(GeminiClient.joinTokens(['好', '的，', '我', '們']), '好的，我們');
      expect(GeminiClient.joinTokens(['こんにちは', '世界', '。']), 'こんにちは世界。');
      expect(GeminiClient.joinTokens(['カタカナ', 'です']), 'カタカナです');
    });

    test('English, Korean and mixed English-Chinese keep their spaces', () {
      expect(GeminiClient.joinTokens(['Hello', 'world.']), 'Hello world.');
      expect(GeminiClient.joinTokens(['안녕하세요', '여러분']), '안녕하세요 여러분');
      expect(GeminiClient.joinTokens(['我們', 'review', '一下']), '我們 review 一下');
      expect(GeminiClient.joinTokens(['好。', 'But']), '好。 But');
    });
  });
}
