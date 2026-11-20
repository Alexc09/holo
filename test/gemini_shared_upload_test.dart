// E8: with Gemini plus voice profiles each piece goes to two models
// (gemini-3.5-transcribe for the text, gemini-3.8-flash for the names). The
// piece is uploaded to the Files API once and both requests use that file;
// it is deleted once both have finished, also when one fails, the job is
// stopped, or the speech request is retried. Pinned over fake HTTP with the
// real GeminiClient and GeminiVoiceNamesClient.flash, as the manager builds
// them; the request bodies are pinned too (only the file URI is shared).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:holo/core/api/gemini_client.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/transcription/services/gemini_voice_names_client.dart';
import 'package:holo/features/voices/services/voice_labels.dart';

import 'support/fake_http.dart';
import 'support/platform_mocks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();
  final key = 'AIzaSHARED${'x' * 29}';
  const base = 'https://generativelanguage.googleapis.com';

  late Directory tmp;
  late String piece;
  late List<VoiceNamesPerson> people;
  late List<int> clipBytes;

  // Per test: how the fake answers.
  late String fileState; // state of a fresh upload: ACTIVE or PROCESSING
  late FutureOr<FakeReply> Function(FakeRequestLog r) onInteraction;
  late FutureOr<FakeReply> Function(FakeRequestLog r) onGenerate;
  late FutureOr<FakeReply> Function(FakeRequestLog r)? onUploadStart;
  late void Function(FakeRequestLog r) onFilesGet;
  var uploads = 0;

  Map<String, dynamic> word(String text, String spk, double s) => {
    'type': 'word_info',
    'text': text,
    'speaker': spk,
    'start_offset': '${s}s',
    'end_offset': '${s + 0.4}s',
  };

  final transcript = FakeReply.json(200, {
    'status': 'completed',
    'steps': [
      {
        'type': 'model_output',
        'content': [
          {
            'type': 'text',
            'text': 'Good morning everyone. I called three hotels.',
            'annotations': [
              for (final (i, w) in ['Good', 'morning', 'everyone.'].indexed) word(w, 'spk:0', i * 0.5),
              for (final (i, w) in ['I', 'called', 'three', 'hotels.'].indexed) word(w, 'spk:1', 3 + i * 0.5),
            ],
          },
        ],
      },
    ],
  });

  final names = FakeReply.json(200, {
    'candidates': [
      {
        'content': {
          'parts': [
            {
              'text': jsonEncode([
                {'speaker': 'Person 1', 'start': 40, 'end': 42, 'text': 'Good morning everyone.'},
                {'speaker': 'Unknown 1', 'start': 43, 'end': 45, 'text': 'I called three hotels.'},
              ]),
            },
          ],
        },
        'finishReason': 'STOP',
      },
    ],
    'usageMetadata': {'promptTokenCount': 300, 'candidatesTokenCount': 80},
  });

  FutureOr<FakeReply> gemini(FakeRequestLog r) {
    final path = r.uri.path;
    if (path == '/upload/v1beta/files' && !r.uri.hasQuery) {
      final start = onUploadStart;
      if (start != null) return start(r);
      uploads++;
      return FakeReply.json(200, {}, headers: {'x-goog-upload-url': '$base/upload/v1beta/files?upload_id=u$uploads'});
    }
    if (path == '/upload/v1beta/files') {
      final n = r.uri.queryParameters['upload_id']!.substring(1);
      return FakeReply.json(200, {
        'file': {'name': 'files/f$n', 'uri': '$base/v1beta/files/f$n', 'state': fileState},
      });
    }
    if (path.startsWith('/v1beta/files/') && r.method == 'GET') {
      onFilesGet(r);
      final id = path.split('/').last;
      return FakeReply.json(200, {'name': 'files/$id', 'uri': '$base/v1beta/files/$id', 'state': fileState});
    }
    if (path.startsWith('/v1beta/files/') && r.method == 'DELETE') return FakeReply.json(200, {});
    if (path == '/v1beta/interactions') return onInteraction(r);
    if (path.endsWith(':generateContent')) return onGenerate(r);
    return FakeReply.json(404, {'error': 'unexpected ${r.method} ${r.uri}'});
  }

  setUp(() async {
    mockStorage(prefs: {}, keys: {});
    uploads = 0;
    fileState = 'ACTIVE';
    onInteraction = (_) => transcript;
    onGenerate = (_) => names;
    onUploadStart = null;
    onFilesGet = (_) {};
    http.reset(gemini);
    tmp = await Directory.systemTemp.createTemp('gemini_shared_');
    piece = p.join(tmp.path, 'piece1.m4a');
    File(piece).writeAsBytesSync(List.filled(256, 7));
    clipBytes = List.filled(48, 3);
    final clip = p.join(tmp.path, 'sarah.m4a');
    File(clip).writeAsBytesSync(clipBytes);
    people = [
      (profileId: 's1', name: 'Sarah', clipPaths: [clip]),
    ];
  });

  tearDown(() => tmp.delete(recursive: true));

  GeminiClient client({TranscriptionStop? stop}) =>
      GeminiClient(apiKey: key, filePollInterval: const Duration(milliseconds: 5), stop: stop);

  // Request views.
  List<FakeRequestLog> starts() =>
      http.requests.where((r) => r.uri.path == '/upload/v1beta/files' && !r.uri.hasQuery).toList();
  List<String> deletes() => [
    for (final r in http.requests)
      if (r.method == 'DELETE') r.uri.path,
  ];
  List<FakeRequestLog> interactions() => http.requests.where((r) => r.uri.path == '/v1beta/interactions').toList();
  List<FakeRequestLog> generates() => http.requests.where((r) => r.uri.path.endsWith(':generateContent')).toList();
  int lastIndexOf(bool Function(FakeRequestLog r) test) => http.requests.lastIndexWhere(test);

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 500 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(done(), isTrue, reason: 'timed out waiting');
  }

  /// The Transcribe body, as before E8, for the file at [uri].
  Map<String, dynamic> transcribeBody(String uri) => {
    'model': AppConstants.transcriptionModelGemini,
    'store': false,
    'input': [
      {'type': 'audio', 'uri': uri, 'mime_type': 'audio/m4a'},
    ],
    'generation_config': {
      'transcription_config': {
        'mode': {
          'type': 'verbatim',
          'diarization_mode': 'speaker',
          'timestamp_granularities': ['word'],
        },
      },
    },
  };

  /// The Flash body, as before E8, for the file at [uri].
  Map<String, dynamic> flashBody(String uri) => {
    'contents': [
      {
        'role': 'user',
        'parts': GeminiVoiceNamesClient.buildParts(
          people,
          [
            [
              {
                'inline_data': {'mime_type': 'audio/m4a', 'data': base64Encode(clipBytes)},
              },
            ],
          ],
          {
            'file_data': {'mime_type': 'audio/m4a', 'file_uri': uri},
          },
        ),
      },
    ],
    'generationConfig': {
      'temperature': 0,
      'responseMimeType': 'application/json',
      'responseSchema': {
        'type': 'ARRAY',
        'items': {
          'type': 'OBJECT',
          'properties': {
            'speaker': {'type': 'STRING'},
            'start': {'type': 'NUMBER'},
            'end': {'type': 'NUMBER'},
            'text': {'type': 'STRING'},
          },
          'required': ['speaker', 'start', 'end', 'text'],
        },
      },
    },
  };

  test('plain Gemini (no voices): upload, wait, transcribe, delete — unchanged', () async {
    fileState = 'PROCESSING';
    onFilesGet = (_) => fileState = 'ACTIVE';
    final r = await client().transcribe(piece);
    expect(r.segments.map((s) => s.speaker), ['A', 'B']);
    expect(
      [for (final x in http.requests) '${x.method} ${x.uri.path}${x.uri.hasQuery ? '?' : ''}'],
      [
        'POST /upload/v1beta/files',
        'POST /upload/v1beta/files?',
        'GET /v1beta/files/f1',
        'POST /v1beta/interactions',
        'DELETE /v1beta/files/f1',
      ],
    );
    expect(interactions().single.json, transcribeBody('$base/v1beta/files/f1'));
  });

  test('voices: one upload per piece; both requests use that file; one delete after both', () async {
    fileState = 'PROCESSING';
    onFilesGet = (_) => fileState = 'ACTIVE';
    final g = client();
    final names = GeminiVoiceNamesClient.flash(g, people);
    final progress = <double>[];
    final r = await names.transcribe(piece, onUploadProgress: progress.add);
    expect(r.segments.map((s) => s.speaker), [VoiceLabels.person('s1'), 'B']);

    expect(starts(), hasLength(1), reason: 'the piece is uploaded once');
    expect(http.requests.where((x) => x.method == 'GET'), hasLength(1), reason: 'and polled once');
    const uri = '$base/v1beta/files/f1';
    expect(interactions().single.json, transcribeBody(uri));
    expect(generates().single.json, flashBody(uri));
    expect(generates().single.uri.path, contains(AppConstants.geminiFlash));
    expect(deletes(), ['/v1beta/files/f1']);
    expect(http.requests.last.method, 'DELETE', reason: 'deleted after both requests');
    expect(progress, isNotEmpty);
    expect(progress.last, 1.0);
    expect(names.namesRequests, 1);
  });

  test('voices, two pieces at once: one upload each, each deleted once', () async {
    final second = p.join(tmp.path, 'piece2.m4a');
    File(second).writeAsBytesSync(List.filled(256, 9));
    final names = GeminiVoiceNamesClient.flash(client(), people);
    await Future.wait([names.transcribe(piece), names.transcribe(second)]);
    expect(starts(), hasLength(2));
    expect({for (final s in starts()) jsonDecode(s.body)['file']['display_name']}, {'piece1.m4a', 'piece2.m4a'});
    expect(deletes()..sort(), ['/v1beta/files/f1', '/v1beta/files/f2']);
    String uriOf(FakeRequestLog r) => r.uri.path.endsWith(':generateContent')
        ? (r.json['contents'][0]['parts'] as List).firstWhere((x) => x['file_data'] != null)['file_data']['file_uri']
        : r.json['input'][0]['uri'];
    expect({for (final x in interactions()) uriOf(x)}, {'$base/v1beta/files/f1', '$base/v1beta/files/f2'});
    expect({for (final x in generates()) uriOf(x)}, {for (final x in interactions()) uriOf(x)});
  });

  test('Flash refusing (400): the transcript comes back unnamed; the file is still deleted once', () async {
    onGenerate = (_) => FakeReply.json(400, {
      'error': {'code': 400, 'message': 'bad request', 'status': 'FAILED_PRECONDITION'},
    });
    final names = GeminiVoiceNamesClient.flash(client(), people);
    final r = await names.transcribe(piece);
    expect(r.segments.map((s) => s.speaker), ['A', 'B']);
    expect(names.namesFailures, 1);
    expect(starts(), hasLength(1));
    expect(deletes(), ['/v1beta/files/f1']);
    expect(http.requests.last.method, 'DELETE');
  });

  test('Transcribe failing: the file stays while Flash still uses it, then is deleted once', () async {
    final flash = Completer<void>();
    onInteraction = (_) => FakeReply.json(400, {
      'error': {'code': 400, 'message': 'audio too long', 'status': 'FAILED_PRECONDITION'},
    });
    onGenerate = (_) async {
      await flash.future;
      return names;
    };
    final names0 = GeminiVoiceNamesClient.flash(client(), people);
    await expectLater(names0.transcribe(piece), throwsA(isA<TranscriptionException>()));
    expect(deletes(), isEmpty, reason: 'Flash is still reading the file');
    flash.complete();
    await until(() => deletes().isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(starts(), hasLength(1));
    expect(deletes(), ['/v1beta/files/f1']);
    expect(lastIndexOf((r) => r.method == 'DELETE'), greaterThan(lastIndexOf((r) => r.uri.path.endsWith(':generateContent'))));
  });

  test('a retried Transcribe while Flash still runs reuses the same upload', () async {
    final flash = Completer<void>();
    var calls = 0;
    onInteraction = (_) => ++calls == 1
        ? FakeReply.json(500, {
            'error': {'code': 500, 'message': 'internal', 'status': 'INTERNAL'},
          })
        : transcript;
    onGenerate = (_) async {
      await flash.future;
      return names;
    };
    final names0 = GeminiVoiceNamesClient.flash(client(), people);
    await expectLater(
      names0.transcribe(piece),
      throwsA(isA<TranscriptionException>().having((e) => e.isRetryable, 'retryable', isTrue)),
    );
    // The service's retry.
    final retry = names0.transcribe(piece);
    await until(() => interactions().length == 2);
    expect(starts(), hasLength(1), reason: 'no second upload');
    expect(interactions()[1].json, transcribeBody('$base/v1beta/files/f1'));
    expect(deletes(), isEmpty);
    flash.complete();
    final r = await retry;
    expect(r.segments.first.speaker, VoiceLabels.person('s1'));
    expect(generates(), hasLength(1), reason: 'Flash asked once');
    expect(deletes(), ['/v1beta/files/f1']);
  });

  test('a stop while the upload is processing: nothing sent to either model; the file is deleted once', () async {
    final stop = TranscriptionStop();
    fileState = 'PROCESSING';
    onFilesGet = (_) => stop.stop();
    final names = GeminiVoiceNamesClient.flash(client(stop: stop), people);
    await expectLater(names.transcribe(piece), throwsA(isA<TranscriptionStoppedException>()));
    await until(() => deletes().isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(interactions(), isEmpty);
    expect(generates(), isEmpty);
    expect(starts(), hasLength(1));
    expect(deletes(), ['/v1beta/files/f1']);
  });

  test('a stop after the upload is ready: neither model is asked; the file is deleted once', () async {
    final stop = TranscriptionStop();
    // Stopped as the file becomes ACTIVE (before either request is sent).
    fileState = 'PROCESSING';
    onFilesGet = (_) {
      fileState = 'ACTIVE';
      scheduleMicrotask(stop.stop);
    };
    final names = GeminiVoiceNamesClient.flash(client(stop: stop), people);
    await expectLater(names.transcribe(piece), throwsA(isA<TranscriptionStoppedException>()));
    await until(() => deletes().isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(interactions(), isEmpty);
    expect(generates(), isEmpty);
    expect(starts(), hasLength(1));
    expect(deletes(), ['/v1beta/files/f1']);
  });

  test('the upload failing: both requests see it, nothing to delete, a retry uploads again', () async {
    var failing = true;
    onUploadStart = (r) {
      if (failing) {
        return FakeReply.json(500, {
          'error': {'code': 500, 'message': 'internal', 'status': 'INTERNAL'},
        });
      }
      uploads++;
      return FakeReply.json(200, {}, headers: {'x-goog-upload-url': '$base/upload/v1beta/files?upload_id=u$uploads'});
    };
    final names = GeminiVoiceNamesClient.flash(client(), people);
    await expectLater(names.transcribe(piece), throwsA(isA<TranscriptionException>()));
    await until(() => names.namesFailures == 1);
    expect(starts(), hasLength(1), reason: 'one failed upload start, shared by Flash');
    expect(deletes(), isEmpty);
    failing = false;
    final r = await names.transcribe(piece);
    expect(r.segments.map((s) => s.speaker), ['A', 'B'], reason: 'the names failure is kept for the piece');
    expect(starts(), hasLength(2));
    expect(deletes(), ['/v1beta/files/f1']);
  });
}
