// T1: Bedrock refusals. Claude on Bedrock returns a refusal as HTTP 200 with
// `stopReason: "refusal"`, so a client that only
// looks at the status saves the refusal as a summary / tags or shows it as a
// normal answer. These pin that a refusal surfaces as an error, on both the
// Converse and the converse-stream paths, and that normal replies still pass.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesper/core/api/bedrock_client.dart';
import 'package:vesper/core/config/provider_keys.dart';
import 'package:vesper/features/transcription/services/summary_service.dart';
import 'package:vesper/features/transcription/services/tag_service.dart';

import 't1_fake_http.dart';

const _haiku = 'global.anthropic.claude-haiku-5-5';

Map<String, dynamic> _converse(String text, String stopReason) => {
      'output': {
        'message': {
          'role': 'assistant',
          'content': [if (text.isNotEmpty) {'text': text}],
        }
      },
      'stopReason': stopReason,
      'usage': {'inputTokens': 50, 'outputTokens': 7},
    };

// --- minimal AWS event-stream encoder (CRCs zeroed; the decoder skips them)
Uint8List _u32(int v) => Uint8List(4)..buffer.asByteData().setUint32(0, v);
Uint8List _u16(int v) => Uint8List(2)..buffer.asByteData().setUint16(0, v);
Uint8List _header(String name, String value) {
  final v = utf8.encode(value);
  return (BytesBuilder()
        ..addByte(name.length)
        ..add(utf8.encode(name))
        ..addByte(7)
        ..add(_u16(v.length))
        ..add(v))
      .toBytes();
}

Uint8List _event(String type, Object payload) {
  final headers = (BytesBuilder()
        ..add(_header(':message-type', 'event'))
        ..add(_header(':event-type', type)))
      .toBytes();
  final body = utf8.encode(jsonEncode(payload));
  return (BytesBuilder()
        ..add(_u32(12 + headers.length + body.length + 4))
        ..add(_u32(headers.length))
        ..add(_u32(0))
        ..add(headers)
        ..add(body)
        ..add(_u32(0)))
      .toBytes();
}

FakeReply _stream(List<String> deltas, String stopReason) {
  final bytes = BytesBuilder()
    ..add(_event('messageStart', {'role': 'assistant'}));
  for (final d in deltas) {
    bytes.add(_event('contentBlockDelta', {
      'delta': {'text': d},
      'contentBlockIndex': 0,
    }));
  }
  bytes
    ..add(_event('messageStop', {'stopReason': stopReason}))
    ..add(_event('metadata', {
      'usage': {'inputTokens': 40, 'outputTokens': 6}
    }));
  return FakeReply(200, body: null, stream: Stream.value(bytes.toBytes()), contentType: 'application/vnd.amazon.eventstream');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = FakeHttp();
  setUpAll(() => HttpOverrides.global = http);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    http.requests.clear();
  });

  BedrockClient client() => BedrockClient(apiKey: 'ABSK-test', region: 'ap-southeast-1');
  const keys = ProviderKeys(bedrock: 'ABSK-test', bedrockRegion: 'ap-southeast-1');
  final msgs = [
    {'role': 'user', 'content': 'hi'}
  ];

  group('Converse (summary, tags, key check)', () {
    test('a normal reply still returns its text and usage', () async {
      http.handler = (_) => FakeReply.json(200, _converse('Hello.', 'end_turn'));
      final r = await client().invokeModel(_haiku, msgs);
      expect((r.text, r.inputTokens, r.outputTokens), ('Hello.', 50, 7));
      final sent = http.requests.single;
      expect(sent.uri.toString(),
          'https://bedrock-runtime.ap-southeast-1.amazonaws.com/model/$_haiku/converse');
    });

    test('a 200 with stopReason "refusal" is an error, not a reply, and is not retried', () async {
      http.handler = (_) => FakeReply.json(200, _converse("I can't help with that.", 'refusal'));
      await expectLater(
        client().invokeModel(_haiku, msgs),
        throwsA(isA<BedrockException>().having((e) => e.isRetryable, 'isRetryable', isFalse)),
      );
      expect(http.requests.length, 1);
    });

    test('a refusal with no content is still reported as a refusal', () async {
      http.handler = (_) => FakeReply.json(200, _converse('', 'refusal'));
      await expectLater(
        client().invokeModel(_haiku, msgs),
        throwsA(isA<BedrockException>().having((e) => e.message.toLowerCase(), 'message', contains('declined'))),
      );
    });

    test('a refused summary fails in plain English instead of saving the refusal', () async {
      http.handler = (_) => FakeReply.json(200, _converse('I cannot summarize this content.', 'refusal'));
      Object? error;
      try {
        await SummaryService().summarize('A: hello', model: _haiku, template: '{{transcript}}', keys: keys);
      } catch (e) {
        error = e;
      }
      expect(error, isNotNull, reason: 'the refusal text must not become the summary');
      expect(describeAiError(error!), 'The model declined this request');
    });

    test('refused tags fail instead of coming back empty', () async {
      http.handler = (_) => FakeReply.json(200, _converse('I won’t tag this.', 'refusal'));
      await expectLater(TagService().suggestTags('text', model: _haiku, keys: keys), throwsA(isA<BedrockException>()));
    });
  });

  group('converse-stream (chat)', () {
    test('a normal stream yields every delta and reports usage', () async {
      http.handler = (_) => _stream(['Hel', 'lo.'], 'end_turn');
      (int, int)? usage;
      final text = await client()
          .invokeModelStream(_haiku, msgs, onUsage: (i, o) => usage = (i, o))
          .join();
      expect(text, 'Hello.');
      expect(usage, (40, 6));
      expect(http.requests.single.uri.path, '/model/$_haiku/converse-stream');
    });

    test('a stream that ends with stopReason "refusal" ends in an error', () async {
      http.handler = (_) => _stream(["I can't", ' help with that.'], 'refusal');
      await expectLater(
        client().invokeModelStream(_haiku, msgs).join(),
        throwsA(isA<BedrockException>().having((e) => e.message.toLowerCase(), 'message', contains('declined'))),
      );
    });
  });
}
