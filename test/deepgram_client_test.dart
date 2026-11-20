import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/deepgram_client.dart';

/// Shaped like Deepgram's pre-recorded `/v1/listen` answer with
/// `utterances=true` and `diarize_model` (docs: listen-pre-recorded,
/// diarization), trimmed to the fields holo reads.
Map<String, dynamic> _response({List<Map<String, dynamic>>? utterances, String transcript = ''}) => {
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
              {'transcript': transcript, 'confidence': 0.98, 'languages': ['en', 'es'], 'words': []},
            ],
          },
        ],
        'utterances': ?utterances,
      },
    };

void main() {
  test('utterances become segments: speaker 0/1 → A/B, times and text kept', () {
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
