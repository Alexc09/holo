import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/deepgram_client.dart';

/// Shaped like Deepgram's pre-recorded `/v1/listen` answer with
/// `utterances=true` and `diarize_model` (docs: listen-pre-recorded,
/// diarization), trimmed to the fields holo reads.
Map<String, dynamic> _response(
        {List<Map<String, dynamic>>? utterances, String transcript = '', List<Map<String, dynamic>> words = const []}) =>
    {
      'metadata': {
        'request_id': 'r1',
        'duration': 12.5,
        'channels': 1,
        'diarize_info': {'model_uuid': 'u', 'arch': 'v2'},
      },
      'results': {
        'channels': [
          {
            'alternatives': [
              {'transcript': transcript, 'confidence': 0.98, 'languages': ['en', 'es'], 'words': words},
            ],
          },
        ],
        'utterances': ?utterances,
      },
    };

void main() {
  test('without words, utterances become segments: speaker 0/1 → A/B, times and text kept', () {
    final r = DeepgramClient.parseResponse(_response(
      transcript: 'Hello, thanks for calling. Hola, ¿qué tal? Fine.',
      utterances: [
        {'start': 0.08, 'end': 2.4, 'speaker': 0, 'transcript': ' Hello, thanks for calling. ', 'languages': ['en']},
        {'start': 2.6, 'end': 4.1, 'speaker': 1, 'transcript': 'Hola, ¿qué tal?', 'languages': ['es']},
        {'start': 4.2, 'end': 4.3, 'speaker': 1, 'transcript': '   '},
        {'start': 4.5, 'end': 5.0, 'speaker': 0, 'transcript': 'Fine.'},
      ],
    ));

    expect([for (final s in r.segments) (s.speaker, s.start, s.end, s.text)], [
      ('A', 0.08, 2.4, 'Hello, thanks for calling.'),
      ('B', 2.6, 4.1, 'Hola, ¿qué tal?'),
      ('A', 4.5, 5.0, 'Fine.'),
    ]);
    expect(r.fullText, 'Hello, thanks for calling. Hola, ¿qué tal? Fine.');
  });

  test('no speaker on an utterance reads as Unknown', () {
    final r = DeepgramClient.parseResponse(_response(utterances: [
      {'start': 0, 'end': 1, 'transcript': 'Hi.'},
    ]));
    expect(r.segments.single.speaker, 'Unknown');
    expect(r.fullText, 'Hi.');
  });

  test('without utterances the whole transcript is one Unknown segment', () {
    final r = DeepgramClient.parseResponse(_response(transcript: 'Just one block.'));
    expect([for (final s in r.segments) (s.speaker, s.start, s.end, s.text)], [('Unknown', 0.0, 12.5, 'Just one block.')]);
  });

  test('silence: no segments, empty text', () {
    final r = DeepgramClient.parseResponse(_response(utterances: const []));
    expect(r.segments, isEmpty);
    expect(r.fullText, '');
  });

  Map<String, dynamic> w(String word, double start, double end, int? speaker, {String? punctuated}) => {
        'word': word,
        'start': start,
        'end': end,
        'confidence': 0.99,
        'speaker': ?speaker,
        'speaker_confidence': 0.8,
        'punctuated_word': ?punctuated,
      };

  group('per-word speakers', () {
    test('a change of speaker inside one utterance splits it', () {
      // Deepgram's utterance says speaker 0 for all of it; the words say B
      // answered at 1.6 s.
      final r = DeepgramClient.parseResponse(_response(
        transcript: 'How are you? Fine, thanks.',
        utterances: [
          {'start': 0.1, 'end': 2.5, 'speaker': 0, 'transcript': 'How are you? Fine, thanks.'},
        ],
        words: [
          w('how', 0.1, 0.3, 0, punctuated: 'How'),
          w('are', 0.3, 0.5, 0),
          w('you', 0.5, 0.9, 0, punctuated: 'you?'),
          w('fine', 1.6, 1.9, 1, punctuated: 'Fine,'),
          w('thanks', 2.0, 2.5, 1, punctuated: 'thanks.'),
        ],
      ));
      expect([for (final s in r.segments) (s.speaker, s.start, s.end, s.text)], [
        ('A', 0.1, 0.9, 'How are you?'),
        ('B', 1.6, 2.5, 'Fine, thanks.'),
      ]);
      expect(r.fullText, 'How are you? Fine, thanks.');
    });

    test('same speaker: a pause of 1 s or more, or a new utterance, starts a new segment', () {
      final r = DeepgramClient.parseResponse(_response(
        utterances: [
          {'start': 0.0, 'end': 4.0, 'speaker': 0, 'transcript': 'One two three'},
          {'start': 4.5, 'end': 5.0, 'speaker': 0, 'transcript': 'four'},
        ],
        words: [
          w('one', 0.0, 0.5, 0),
          w('two', 1.4, 2.0, 0), // 0.9 s pause: same segment
          w('three', 3.0, 4.0, 0), // 1.0 s pause: new segment
          w('four', 4.5, 5.0, 0), // utterance starts here: new segment
        ],
      ));
      expect([for (final s in r.segments) (s.start, s.end, s.text)], [
        (0.0, 2.0, 'one two'),
        (3.0, 4.0, 'three'),
        (4.5, 5.0, 'four'),
      ]);
    });

    test('each segment carries the mean speaker_confidence of its words; none given → null', () {
      Map<String, dynamic> c(Map<String, dynamic> word, double? conf) =>
          {...word}..['speaker_confidence'] = conf;
      final r = DeepgramClient.parseResponse(_response(words: [
        c(w('a', 0.0, 0.2, 0), 0.75),
        c(w('b', 0.2, 0.4, 0), 0.25),
        c(w('c', 0.5, 0.7, 1), 0.3),
        ({...w('d', 0.7, 0.9, 1)}..remove('speaker_confidence')),
        ({...w('e', 2.0, 2.2, 1)}..remove('speaker_confidence')),
      ]));
      expect([for (final s in r.segments) (s.text, s.speakerConfidence)], [
        ('a b', 0.5),
        ('c d', 0.3),
        ('e', null),
      ]);
    });

    test('no speaker on a word reads as Unknown; Chinese words join without spaces', () {
      final r = DeepgramClient.parseResponse(_response(words: [
        w('我', 0.0, 0.2, null),
        w('觉得', 0.2, 0.5, null),
        w('ok', 0.5, 0.8, null, punctuated: 'OK.'),
      ]));
      expect([for (final s in r.segments) (s.speaker, s.text)], [('Unknown', '我觉得 OK.')]);
    });

    test('real reply (qa/voice-mech c3, two similar women): each label is one person', () {
      final data = jsonDecode(File('test/fixtures/deepgram/c3_baseline.json').readAsStringSync()) as Map<String, dynamic>;
      final truth = (data['_holo_test'] as Map)['truth'] as List;

      /// Share of speech time right under the best label → person map.
      double accuracy(Map<String, dynamic> reply) {
        final byLabel = <String, Map<String, double>>{};
        for (final s in DeepgramClient.parseResponse(reply).segments) {
          for (final t in truth) {
            final ts = (t['start'] as num).toDouble(), te = (t['end'] as num).toDouble();
            final o = (s.end < te ? s.end : te) - (s.start > ts ? s.start : ts);
            if (o <= 0) continue;
            final m = byLabel.putIfAbsent(s.speaker, () => {});
            m[t['speaker'] as String] = (m[t['speaker'] as String] ?? 0) + o;
          }
        }
        var best = 0.0, total = 0.0;
        for (final m in byLabel.values) {
          best += m.values.reduce((a, b) => a > b ? a : b);
          total += m.values.fold(0.0, (a, b) => a + b);
        }
        return best / total;
      }

      final r = DeepgramClient.parseResponse(data);
      expect(r.segments.map((s) => s.speaker).toSet(), {'A', 'B'});
      expect(r.segments.every((s) => s.end - s.start < 20), isTrue, reason: 'sentence-sized');
      expect(accuracy(data), greaterThan(0.97));

      // The same reply read by its utterances only (the old way): ~83%.
      final utterancesOnly = jsonDecode(jsonEncode(data)) as Map<String, dynamic>;
      ((utterancesOnly['results']['channels'] as List).first['alternatives'] as List).first['words'] = [];
      expect(accuracy(utterancesOnly), lessThan(0.9));
    });
  });

  test('request asks for Nova-3 multilingual with speakers, no paid add-ons, out of training', () {
    expect(DeepgramClient.queryParameters, {
      'model': 'nova-3',
      'language': 'multi',
      'diarize_model': 'latest',
      'smart_format': 'true',
      'punctuate': 'true',
      'utterances': 'true',
      'mip_opt_out': 'true',
    });
    expect(DeepgramClient.contentTypeFor('/x/chunk_0.m4a'), 'audio/mp4');
    expect(DeepgramClient.contentTypeFor('/x/Lecture.MP3'), 'audio/mpeg');
  });
}
