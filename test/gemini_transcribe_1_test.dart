// Gemini Transcribe 1 (gemini-transcribe-1, added 2026-12-14), the second
// Gemini speech model. Google labels speakers only on up to 15 minutes of
// audio per request (Gemini 3.5 Transcribe: 30), so the model has its own
// part length in models.json (`maxChunkSeconds` 860) and no request may be
// longer than 900 s. Gemini 3.5 Transcribe keeps its 20-minute parts.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/gemini_client.dart';
import 'package:holo/core/api/provider_registry.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/app_tuning.dart';
import 'package:holo/core/config/provider_facts.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/model_catalog.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/features/transcription/services/gemini_voice_names_client.dart';
import 'package:holo/features/transcription/services/transcription_service.dart';
import 'package:holo/features/voices/services/who_is_in_rules.dart' show speechChunkSecondsFor;

const _t1 = 'gemini-transcribe-1';
const _t35 = AppConstants.transcriptionModelGemini;

/// Google's per-request limit for speaker labels on Gemini Transcribe 1.
const _t1DiarizationCap = 15 * 60;

/// A raw gemini-transcribe-1 answer (live, 2026-12-14): a 63 s clip made with
/// macOS `say`, Samantha ("Sarah") and Daniel ("Mike") taking turns.
Map<String, dynamic> _liveAnswer() =>
    jsonDecode(File('test/fixtures/gemini/transcribe1_two_voices.json').readAsStringSync()) as Map<String, dynamic>;

/// Answers the Files API and the interaction with [interaction].
class _Adapter implements HttpClientAdapter {
  _Adapter(this.interaction);

  final Map<String, dynamic> interaction;
  final requests = <RequestOptions>[];

  static const _uploadUrl = 'https://generativelanguage.googleapis.com/upload/v1beta/files?upload_id=u1';
  static const _file = {
    'name': 'files/t1',
    'uri': 'https://generativelanguage.googleapis.com/v1beta/files/t1',
    'state': 'ACTIVE',
  };

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(o);
    ResponseBody json(Object body, {Map<String, List<String>> headers = const {}}) =>
        ResponseBody.fromString(jsonEncode(body), 200, headers: {
          Headers.contentTypeHeader: ['application/json'],
          ...headers,
        });
    if (o.uri.toString() == _uploadUrl) return json({'file': _file});
    if (o.uri.path == '/upload/v1beta/files') return json({}, headers: {'x-goog-upload-url': [_uploadUrl]});
    if (o.uri.path == '/v1beta/interactions') return json(interaction);
    return json(_file);
  }

  @override
  void close({bool force = false}) {}
}

/// The real GeminiClient part length, with a canned answer instead of the API.
class _CannedGemini extends GeminiClient {
  _CannedGemini(String model) : super(apiKey: 'AIzaCANNED${'0' * 29}', transcriptionModel: model);

  @override
  Future<TranscriptionResult> transcribe(String filePath, {void Function(double progress)? onUploadProgress}) async =>
      TranscriptionResult(fullText: 'hi', segments: [TranscriptionSegment(speaker: 'A', start: 0, end: 1, text: 'hi')]);
}

void main() {
  group('models.json', () {
    test('Gemini Transcribe 1 is a second Gemini speech model, right after 3.5 Transcribe', () {
      final ids = AppConstants.transcriptionModels.map((m) => m.id).toList();
      expect(ids.indexOf(_t1), ids.indexOf(_t35) + 1);
      final m = AppConstants.transcriptionModels.firstWhere((m) => m.id == _t1);
      expect((m.displayName, m.provider), ('Gemini Transcribe 1', 'gemini'));
      expect(ProviderRegistry.speechProviderOf(_t1), ApiProvider.gemini);
    });

    test('its own part length; 3.5 Transcribe has none and keeps the provider’s 20 minutes', () {
      expect(modelCatalog.speechChunkSeconds, {_t1: 860});
      expect(speechChunkSecondsOf(ApiProvider.gemini, _t1), 860);
      expect(speechChunkSecondsOf(ApiProvider.gemini, _t35), 1200);
      expect(speechChunkSecondsOf(ApiProvider.gemini, null), 1200);
    });

    test('maxChunkSeconds is checked: speech models only, a whole number of 60 or more', () {
      final problems = <String>[];
      parseModelCatalog(
          jsonEncode({
            'speechModels': [
              {'id': 's1', 'name': 'S', 'provider': 'gemini', 'perMinute': 0.01, 'maxChunkSeconds': 30},
              {'id': 's2', 'name': 'S', 'provider': 'gemini', 'perMinute': 0.01, 'maxChunkSeconds': 90.5},
            ],
            'textModels': [
              {'id': 't', 'name': 'T', 'provider': 'gemini', 'price': {'input': 1, 'output': 1}, 'maxChunkSeconds': 600},
            ],
          }),
          problem: problems.add);
      expect(problems.where((p) => p.contains('maxChunkSeconds')).length, 3, reason: '$problems');
    });

    test('cost: \$0.0032 a minute (Google’s 25 audio tokens/s at \$1.25 + 175 text tokens/min at \$7.50 per 1M)', () {
      expect(ApiPricing.transcriptionPricing[_t1], 0.0032);
      expect(ApiPricing.calculateTranscriptionCost(60, model: _t1), closeTo(0.0032, 1e-9));
      expect(ApiPricing.calculateTranscriptionCost(3600, model: _t1), closeTo(0.192, 1e-9));
      expect(ApiPricing.calculateTranscriptionCost(60, model: _t35), closeTo(0.0051, 1e-9), reason: 'unchanged');
      expect(ApiPricing.getProvider(_t1), 'gemini');
    });
  });

  group('part plan', () {
    test('no request to Gemini Transcribe 1 can be longer than 15 minutes', () {
      final c = GeminiClient(apiKey: 'AIzaPLAN${'0' * 31}', transcriptionModel: _t1);
      expect(c.maxChunkSeconds, 860);
      expect(c.maxChunkSeconds + appTuning.singleRequestSlackSeconds, lessThanOrEqualTo(_t1DiarizationCap - 10),
          reason: 'the longest single request, with 10 s spare for rounding and cut points');
      // What the job's client reports, through the registry and the voice-names wrapper.
      const keys = ProviderKeys(gemini: 'AIza-g');
      expect(ProviderRegistry.speech(_t1, keys).maxChunkSeconds, 860);
      final named = GeminiVoiceNamesClient(c, const [], askNames: (_) async => throw StateError('unused'));
      expect(named.maxChunkSeconds, 860);
      expect(speechChunkSecondsFor(ApiProvider.gemini, _t1), 860, reason: 'the "Any known speakers?" cost line');
      expect(GeminiClient(apiKey: 'AIzaPLAN${'0' * 31}').maxChunkSeconds, 1200, reason: '3.5 Transcribe unchanged');
    });

    test('partsFor: 14 min = 1 request, 16 min = 2, 60 min = 5; 3.5 Transcribe unchanged', () {
      expect(GeminiClient.partsFor(14 * 60, model: _t1), 1);
      expect(GeminiClient.partsFor(890, model: _t1), 1);
      expect(GeminiClient.partsFor(891, model: _t1), 2);
      expect(GeminiClient.partsFor(16 * 60, model: _t1), 2);
      expect(GeminiClient.partsFor(60 * 60, model: _t1), 5);
      expect(GeminiClient.partsFor(16 * 60, model: _t35), 1);
      expect(GeminiClient.partsFor(60 * 60, model: _t35), 3);
      expect(GeminiClient.partsFor(60 * 60), 3, reason: 'the default is 3.5 Transcribe');
    });

    // The service plans the split from the client's maxChunkSeconds: every
    // piece it asks for must be at most 15 minutes.
    for (final (minutes, model, parts, chunk) in [
      (14, _t1, 1, null),
      (16, _t1, 2, 860),
      (60, _t1, 5, 860),
      (16, _t35, 1, null),
      (60, _t35, 3, 1200),
    ]) {
      test('the service sends $minutes min through $model in $parts request(s)', () async {
        final tmp = Directory.systemTemp.createTempSync('t1_plan');
        addTearDown(() => tmp.deleteSync(recursive: true));
        final audio = File('${tmp.path}/rec.m4a')..writeAsBytesSync(List.filled(4096, 1));
        int? splitChunk;
        final service = TranscriptionService(splitAudioForTest: (path, durationSec, chunkSec) async {
          splitChunk = chunkSec;
          return [
            for (var i = 0; i < (durationSec / chunkSec).ceil(); i++)
              (File('${tmp.path}/part$i.m4a')..writeAsBytesSync([i])).path,
          ];
        });
        await service.transcribe(audio.path, _CannedGemini(model), durationMs: minutes * 60 * 1000);
        expect(splitChunk, chunk);
        final pieces = chunk == null ? 1 : (minutes * 60 / chunk).ceil();
        expect(pieces, parts);
        if (model == _t1) {
          final longest = chunk ?? minutes * 60;
          expect(longest, lessThanOrEqualTo(_t1DiarizationCap));
        }
      });
    }
  });

  group('request and answer', () {
    test('the request carries gemini-transcribe-1 with the same body as 3.5; the live answer becomes A/B turns',
        () async {
      final file = File('${Directory.systemTemp.path}/t1_body_${DateTime.now().microsecondsSinceEpoch}.m4a')
        ..writeAsBytesSync([0, 1, 2, 3]);
      addTearDown(file.deleteSync);
      final client = GeminiClient(apiKey: 'AIzaBODY${'0' * 31}', transcriptionModel: _t1, filePollInterval: Duration.zero);
      final adapter = _Adapter(_liveAnswer());
      client.dio.httpClientAdapter = adapter;
      final r = await client.transcribe(file.path);

      final req = adapter.requests.firstWhere((o) => o.uri.path == '/v1beta/interactions');
      final body = (req.data is String ? jsonDecode(req.data as String) : req.data) as Map<String, dynamic>;
      expect(body['model'], _t1);
      final same = GeminiClient.buildTranscribeBody(
          fileUri: 'https://generativelanguage.googleapis.com/v1beta/files/t1', mimeType: 'audio/m4a');
      expect({...body}..remove('model'), {...same}..remove('model'));
      expect(r.segments.map((s) => s.speaker).toList(), ['A', 'B', 'A', 'B', 'A', 'B', 'A', 'B', 'A', 'B']);
    });

    // Live 2026-12-14: Transcribe 1 answers "spk:0" / "spk:1" like 3.5.
    test('the live answer: "spk:0" / "spk:1" become A and B; usage tokens read', () {
      final json = _liveAnswer();
      expect(json['model'], _t1);
      final r = GeminiClient.parseTranscript(json);
      expect(r.segments, hasLength(10));
      expect(r.segments.every((s) => !s.speaker.contains('spk')), isTrue);
      expect(r.segments.first.text, startsWith('Hi Mike, thanks for joining.'));
      expect(r.segments.first.speaker, 'A');
      expect(r.segments[1].text, startsWith('Sure, Sarah.'));
      expect(r.segments[1].speaker, 'B');
      expect(r.segments.last.text, endsWith('let you know tomorrow.'));
      expect(r.segments.last.end, closeTo(62.3, 0.1));
      expect(GeminiClient.speakerLabel('spk:0'), 'A');
      expect(GeminiClient.speakerLabel('spk:1'), 'B');
      expect(GeminiClient.interactionUsageOf(json), (1581, 213));
    });
  });
}
