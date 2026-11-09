import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/api/bedrock_client.dart';

Uint8List _u32(int value) => Uint8List(4)..buffer.asByteData().setUint32(0, value);
Uint8List _u16(int value) => Uint8List(2)..buffer.asByteData().setUint16(0, value);

/// Encodes one event-stream header with a string (type 7) value.
Uint8List _stringHeader(String name, String value) {
  final valueBytes = utf8.encode(value);
  return (BytesBuilder()
        ..addByte(name.length)
        ..add(utf8.encode(name))
        ..addByte(7)
        ..add(_u16(valueBytes.length))
        ..add(valueBytes))
      .toBytes();
}

/// Encodes a header of a non-string type with a raw fixed-length value.
Uint8List _rawHeader(String name, int type, List<int> value) => (BytesBuilder()
      ..addByte(name.length)
      ..add(utf8.encode(name))
      ..addByte(type)
      ..add(value))
    .toBytes();

/// Builds a full message: prelude, headers, payload, trailing CRC. CRC fields
/// are zeroed since the decoder does not verify them.
Uint8List _frame(List<Uint8List> headers, String payload) {
  final headerBytes = (BytesBuilder()..addAll(headers)).toBytes();
  final payloadBytes = utf8.encode(payload);
  final totalLength = 12 + headerBytes.length + payloadBytes.length + 4;
  return (BytesBuilder()
        ..add(_u32(totalLength))
        ..add(_u32(headerBytes.length))
        ..add(_u32(0)) // prelude CRC
        ..add(headerBytes)
        ..add(payloadBytes)
        ..add(_u32(0))) // message CRC
      .toBytes();
}

extension on BytesBuilder {
  void addAll(List<Uint8List> parts) {
    for (final part in parts) {
      add(part);
    }
  }
}

void main() {
  const deltaPayload = '{"delta":{"text":"Hello"},"contentBlockIndex":0}';
  const metadataPayload = '{"usage":{"inputTokens":12,"outputTokens":34}}';
  const exceptionPayload = '{"message":"Too many requests"}';

  final delta = _frame([
    _stringHeader(':event-type', 'contentBlockDelta'),
    _stringHeader(':content-type', 'application/json'),
    _stringHeader(':message-type', 'event'),
  ], deltaPayload);

  // Mixes in non-string header types (int, timestamp, byte array, bool) to
  // check they are skipped by length and don't corrupt later headers.
  final metadata = _frame([
    _rawHeader('x-int', 4, [0, 0, 0, 42]),
    _rawHeader('x-timestamp', 8, List.filled(8, 1)),
    _rawHeader('x-bytes', 6, [..._u16(3), 9, 9, 9]),
    _rawHeader('x-true', 0, const []),
    _stringHeader(':event-type', 'metadata'),
    _stringHeader(':message-type', 'event'),
  ], metadataPayload);

  final exception = _frame([
    _stringHeader(':exception-type', 'throttlingException'),
    _stringHeader(':content-type', 'application/json'),
    _stringHeader(':message-type', 'exception'),
  ], exceptionPayload);

  final all = (BytesBuilder()..addAll([delta, metadata, exception])).toBytes();

  void expectDecoded(List<AwsEventStreamMessage> messages) {
    expect(messages, hasLength(3));

    expect(messages[0].headers, {
      ':event-type': 'contentBlockDelta',
      ':content-type': 'application/json',
      ':message-type': 'event',
    });
    expect(utf8.decode(messages[0].payload), deltaPayload);

    expect(messages[1].headers, {
      ':event-type': 'metadata',
      ':message-type': 'event',
    });
    expect(utf8.decode(messages[1].payload), metadataPayload);

    expect(messages[2].headers, {
      ':exception-type': 'throttlingException',
      ':content-type': 'application/json',
      ':message-type': 'exception',
    });
    expect(utf8.decode(messages[2].payload), exceptionPayload);
  }

  group('AwsEventStreamDecoder', () {
    test('decodes coalesced messages from a single feed', () {
      expectDecoded(AwsEventStreamDecoder().feed(all));
    });

    test('decodes messages split at arbitrary byte boundaries', () {
      final decoder = AwsEventStreamDecoder();
      final messages = <AwsEventStreamMessage>[];
      // Boundaries chosen to land inside the prelude, inside a header, inside
      // a payload, and inside the trailing CRC.
      final cuts = [5, delta.length - 2, delta.length + 20, delta.length + metadata.length + 3];
      var start = 0;
      for (final cut in [...cuts, all.length]) {
        messages.addAll(decoder.feed(all.sublist(start, cut)));
        start = cut;
      }
      expectDecoded(messages);
    });

    test('decodes messages fed one byte at a time', () {
      final decoder = AwsEventStreamDecoder();
      final messages = <AwsEventStreamMessage>[];
      for (final byte in all) {
        messages.addAll(decoder.feed([byte]));
      }
      expectDecoded(messages);
    });

    test('returns nothing until a message is complete', () {
      final decoder = AwsEventStreamDecoder();
      expect(decoder.feed(delta.sublist(0, delta.length - 1)), isEmpty);
      final messages = decoder.feed(delta.sublist(delta.length - 1));
      expect(messages, hasLength(1));
      expect(messages[0].headers[':event-type'], 'contentBlockDelta');
    });
  });
}
