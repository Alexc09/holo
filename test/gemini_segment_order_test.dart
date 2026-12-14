// Gemini transcripts whose turn start times ran backwards (0:00, 0:05,
// 0:02). Two paths in parseTranscript could do it: a word without a
// readable start_offset read as 0:00, and turns the provider wrote out of
// time order. Both are now fixed there, so the merged transcript of a long
// recording (860 s parts) is in time order too.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/gemini_client.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/features/transcription/services/transcription_service.dart';

/// An Interactions answer with one word_info annotation per (text, start,
/// end, speaker); a null start leaves start_offset out.
Map<String, dynamic> _answer(List<(String, String?, String, String)> words) {
  final text = StringBuffer();
  final annotations = <Map<String, dynamic>>[];
  for (final (w, start, end, spk) in words) {
    if (text.isNotEmpty) text.write(' ');
    final at = text.length;
    text.write(w);
    annotations.add({
      'type': 'word_info',
      'text': w,
      'start_index': at,
      'end_index': at + w.length,
      'start_offset': ?start,
      'end_offset': end,
      'speaker': spk,
    });
  }
  return {
    'status': 'completed',
    'steps': [
      {
        'type': 'model_output',
        'content': [
          {'type': 'text', 'text': text.toString(), 'annotations': annotations},
        ],
      },
    ],
  };
}

List<double> _starts(TranscriptionResult r) => [for (final s in r.segments) s.start];

void _expectInOrder(List<double> starts) {
  for (var i = 1; i < starts.length; i++) {
    expect(starts[i], greaterThanOrEqualTo(starts[i - 1]), reason: 'start $i ran backwards: $starts');
  }
}

/// Answers each part with the parsed Gemini answer for that part.
class _PerPartGemini extends GeminiClient {
  _PerPartGemini(this.answers) : super(apiKey: 'AIzaORDER${'0' * 30}', transcriptionModel: 'gemini-transcribe-1');

  final Map<String, Map<String, dynamic>> answers;

  @override
  Future<TranscriptionResult> transcribe(String filePath, {void Function(double progress)? onUploadProgress}) async =>
      GeminiClient.parseTranscript(answers[filePath.split('/').last]!);
}

void main() {
  group('parseTranscript', () {
    test('a turn whose first word has no start_offset starts where the last word ended, not at 0:00', () {
      final r = GeminiClient.parseTranscript(_answer([
        ('Morning', '0s', '0.5s', 'spk:0'),
        ('everyone.', '0.5s', '1.2s', 'spk:0'),
        ('Hi', '5.0s', '5.3s', 'spk:1'),
        ('Sarah.', '5.3s', '5.9s', 'spk:1'),
        ('So', null, '6.4s', 'spk:0'),
        ('the', '6.4s', '6.6s', 'spk:0'),
        ('plan.', '6.6s', '7.0s', 'spk:0'),
      ]));
      expect([for (final s in r.segments) s.text], ['Morning everyone.', 'Hi Sarah.', 'So the plan.']);
      expect(_starts(r), [0, 5.0, 5.9]);
      expect(r.segments.last.end, 7.0);
    });

    test('a word with an unreadable offset counts as missing, not as 0:00', () {
      expect(GeminiClient.offsetOrNull('abc'), isNull);
      expect(GeminiClient.offsetOrNull(null), isNull);
      expect(GeminiClient.offsetOrNull('1:02.5s'), 62.5);
      final r = GeminiClient.parseTranscript(_answer([
        ('One', '3.0s', '3.4s', 'spk:0'),
        ('two', 'later', '3.9s', 'spk:1'),
      ]));
      expect(_starts(r), [3.0, 3.4]);
    });

    test('turns written out of time order come back sorted by start, each turn word for word', () {
      // As seen: 0:00, 0:05, 0:02 (the provider wrote Mike's interjection
      // after Sarah's next turn).
      final r = GeminiClient.parseTranscript(_answer([
        ('Welcome', '0s', '0.6s', 'spk:0'),
        ('back.', '0.6s', '1.0s', 'spk:0'),
        ('Thanks', '5.0s', '5.4s', 'spk:1'),
        ('Sarah.', '5.4s', '5.9s', 'spk:1'),
        ('Right,', '2.0s', '2.3s', 'spk:2'),
        ('sure.', '2.3s', '2.7s', 'spk:2'),
      ]));
      expect(_starts(r), [0, 2.0, 5.0]);
      expect([for (final s in r.segments) s.text], ['Welcome back.', 'Right, sure.', 'Thanks Sarah.']);
      expect([for (final s in r.segments) s.speaker], ['A', 'C', 'B']);
      // The provider's own text is kept as it came.
      expect(r.fullText, 'Welcome back. Thanks Sarah. Right, sure.');
    });

    test('turns already in order are returned as they are', () {
      final segs = [
        TranscriptionSegment(speaker: 'A', start: 0, end: 1, text: 'a'),
        TranscriptionSegment(speaker: 'B', start: 1, end: 2, text: 'b'),
      ];
      expect(identical(GeminiClient.inTimeOrder(segs), segs), isTrue);
    });

    test('equal starts keep the provider order', () {
      final out = GeminiClient.inTimeOrder([
        TranscriptionSegment(speaker: 'A', start: 4, end: 5, text: 'late'),
        TranscriptionSegment(speaker: 'B', start: 1, end: 2, text: 'first'),
        TranscriptionSegment(speaker: 'C', start: 1, end: 2, text: 'second'),
      ]);
      expect([for (final s in out) s.text], ['first', 'second', 'late']);
    });
  });

  test('a 30-minute recording in three 860 s parts: the merged transcript is in time order', () async {
    final tmp = Directory.systemTemp.createTempSync('gemini_order');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final audio = File('${tmp.path}/rec.m4a')..writeAsBytesSync(List.filled(4096, 1));
    final client = _PerPartGemini({
      'part0.m4a': _answer([
        ('Welcome', '0s', '0.6s', 'spk:0'),
        ('Thanks', '5.0s', '5.4s', 'spk:1'),
        ('Right', '3.0s', '3.3s', 'spk:0'),
      ]),
      'part1.m4a': _answer([
        ('Next', '1.0s', '1.5s', 'spk:0'),
        ('item', null, '2.0s', 'spk:1'),
      ]),
      'part2.m4a': _answer([
        ('Done.', '10s', '10.5s', 'spk:0'),
      ]),
    });
    int? chunk;
    final service = TranscriptionService(splitAudioForTest: (path, durationSec, chunkSec) async {
      chunk = chunkSec;
      return [
        for (var i = 0; i < (durationSec / chunkSec).ceil(); i++)
          (File('${tmp.path}/part$i.m4a')..writeAsBytesSync([i])).path,
      ];
    });
    final r = await service.transcribe(audio.path, client, durationMs: 30 * 60 * 1000);
    expect(chunk, 860);
    _expectInOrder(_starts(r));
    expect([for (final s in r.segments) s.text], ['Welcome', 'Right', 'Thanks', 'Next', 'item', 'Done.']);
    expect(_starts(r), [0, 3.0, 5.0, 861.0, 861.5, 1730.0]);
  });
}
