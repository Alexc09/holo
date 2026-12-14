// Live check of Gemini Transcribe 1 (gemini-transcribe-1, added 2026-12-14)
// through holo's own GeminiClient: one request on a short two-voice clip
// (m4a, as the app records), with the same body as Gemini 3.5 Transcribe.
// It prints the speaker ids Google sent, the letters holo made of them and
// the usage tokens with their cost at the models.json rates.
//   flutter test --no-pub --tags live --dart-define=HOLO_LIVE=1 \
//     --dart-define=HOLO_LIVE_CLIP=<path to an m4a> test/live/gemini_transcribe_1_live_test.dart
// With --dart-define=HOLO_LIVE_SAVE=1 it also saves the raw answer as
// test/fixtures/gemini/transcribe1_two_voices.json. Key from .env (never
// printed). Without HOLO_LIVE, a key or a clip it skips. Under $0.01.
@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/gemini_client.dart';
import 'package:holo/core/config/api_config.dart';

import 'live_kit.dart';

final _env = readLiveEnv();
const _clip = String.fromEnvironment('HOLO_LIVE_CLIP');
const _save = String.fromEnvironment('HOLO_LIVE_SAVE') != '';
const _model = 'gemini-transcribe-1';
const _fixture = 'test/fixtures/gemini/transcribe1_two_voices.json';

void _say(String s) {
  // ignore: avoid_print
  print('[live] ${redactKeys(s, _env)}');
}

String? _skip() {
  if (!liveEnabled) return 'live API tests are opt-in: --dart-define=HOLO_LIVE=1';
  if ((_env['GEMINI_API_KEY'] ?? '').isEmpty) return 'GEMINI_API_KEY missing from .env';
  if (_clip.isEmpty || !File(_clip).existsSync()) return 'no clip: --dart-define=HOLO_LIVE_CLIP=<m4a>';
  return null;
}

void main() {
  test('Gemini Transcribe 1 transcribes a two-voice clip with speaker labels', () async {
    final client = GeminiClient(apiKey: _env['GEMINI_API_KEY']!, transcriptionModel: _model);
    Map<String, dynamic>? raw;
    client.dio.interceptors.add(InterceptorsWrapper(onResponse: (r, h) {
      if (r.requestOptions.path == ApiConfig.geminiInteractionsPath && r.data is Map<String, dynamic>) {
        raw = r.data as Map<String, dynamic>;
      }
      h.next(r);
    }));
    try {
      final result = await client.transcribe(_clip);
      final answer = raw!;
      final ids = <String>{
        for (final step in (answer['steps'] as List? ?? const []))
          for (final c in ((step as Map)['content'] as List? ?? const []))
            for (final a in ((c as Map)['annotations'] as List? ?? const []))
              if ((a as Map)['speaker'] != null) '${a['speaker']}',
      };
      final (input, output) = GeminiClient.interactionUsageOf(answer);
      final cost = input / 1e6 * 1.25 + output / 1e6 * 7.50;
      _say('model ${answer['model']} · raw speaker ids $ids → ${result.segments.map((s) => s.speaker).toSet()}');
      _say('usage ${jsonEncode(answer['usage'])} · \$${cost.toStringAsFixed(5)} at \$1.25 / \$7.50 per 1M');
      for (final s in result.segments) {
        _say('${s.speaker} ${s.start.toStringAsFixed(1)}–${s.end.toStringAsFixed(1)}: ${s.text}');
      }
      if (_save) {
        File(_fixture).writeAsStringSync('${const JsonEncoder.withIndent(' ').convert(answer)}\n');
        _say('saved $_fixture');
      }
      expect(result.segments, isNotEmpty);
      expect(result.segments.map((s) => s.speaker).toSet(), containsAll(['A', 'B']));
    } catch (e) {
      _say('FAILED: ${e is DioException ? 'HTTP ${e.response?.statusCode} ${e.response?.data}' : e}');
      rethrow;
    }
  }, skip: _skip(), timeout: const Timeout(Duration(minutes: 4)));
}
