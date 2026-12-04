// Voice profiles when a picked person is NOT in the recording (qa
// 2026-11-21: "dg two voices" with only Eric picked came back with the male
// voice named Eric). Runs the app's own pipeline (buildSpeechPipeline +
// TranscriptionService + VoiceLabelFinalizer's input, as
// voice_providers_live_test.dart) on the cases in qa/voice-mech/absent/cases
// (audio, picked people, their clips, ground truth) and scores words right /
// wrong / unnamed.
//
// By default it REPLAYS the cached answers in qa/voice-mech/absent/cache
// ($0; a case without a cached answer is skipped):
//   flutter test --no-pub --tags live test/live/voice_absent_live_test.dart
// Live (bills; only the missing answers are fetched), with HOLO_LIVE=1:
//   flutter test --no-pub --tags live --dart-define=HOLO_LIVE=1 \
//     --dart-define=HOLO_ABSENT_CASES=dg_eric,c4_only_laura --dart-define=HOLO_ABSENT_PROVIDERS=deepgram,gemini \
//     --dart-define=HOLO_ABSENT_REPS=2 test/live/voice_absent_live_test.dart
// Cases: HOLO_ABSENT_CASES (default: every case file); providers:
// HOLO_ABSENT_PROVIDERS (deepgram, meta, gemini; openai is live only and
// not cached); repeats HOLO_ABSENT_REPS from HOLO_ABSENT_REP0 (default all
// cached repeats in replay, 1 live). Deepgram answers keep the raw per-word
// speaker numbers and speaker_confidence; Gemini keeps Flash's own turns.
// Results: qa/voice-mech/absent/out/runs.json (scripts beside it study them).
// Needs the local qa/ data (not in git), ffmpeg, and keys in .env for live.
@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/api/deepgram_client.dart';
import 'package:holo/core/api/gemini_client.dart';
import 'package:holo/core/api/meta_client.dart';
import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/features/transcription/services/gemini_voice_names_client.dart';
import 'package:holo/features/transcription/services/speech_pipeline.dart';
import 'package:holo/features/transcription/services/transcription_service.dart';
import 'package:holo/features/voices/models/voice_models.dart';
import 'package:holo/features/voices/services/voice_labels.dart';

import '../support/audio_tools_fakes.dart';

const _live = String.fromEnvironment('HOLO_LIVE') != '';
const _dir = String.fromEnvironment('HOLO_ABSENT_DIR', defaultValue: 'qa/voice-mech/absent');
const _casesArg = String.fromEnvironment('HOLO_ABSENT_CASES');
const _providersArg = String.fromEnvironment('HOLO_ABSENT_PROVIDERS', defaultValue: 'deepgram,meta,gemini');
const _repsArg = int.fromEnvironment('HOLO_ABSENT_REPS', defaultValue: 0);
const _rep0 = int.fromEnvironment('HOLO_ABSENT_REP0', defaultValue: 0);

Map<String, String> _readEnv() {
  final file = File('.env');
  if (!file.existsSync()) return const {};
  final out = <String, String>{};
  for (final raw in file.readAsLinesSync()) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final eq = line.indexOf('=');
    if (eq <= 0) continue;
    var v = line.substring(eq + 1).trim();
    if (v.length >= 2 && (v.startsWith('"') && v.endsWith('"') || v.startsWith("'") && v.endsWith("'"))) {
      v = v.substring(1, v.length - 1);
    }
    out[line.substring(0, eq).trim()] = v;
  }
  return out;
}

final _env = _live ? _readEnv() : const <String, String>{};
final _keys = {
  ApiProvider.meta: _env['META_API_KEY'] ?? '',
  ApiProvider.deepgram: _env['DEEPGRAM_API_KEY'] ?? '',
  ApiProvider.openai: _env['OPENAI_API_KEY'] ?? '',
  ApiProvider.gemini: _env['GEMINI_API_KEY'] ?? '',
};

/// Replay needs no key; a placeholder keeps the clients constructible.
String _keyFor(ApiProvider p) => _live ? _keys[p]! : 'replay-no-key';

String _redact(Object? o) {
  var s = '$o';
  for (final k in _keys.values) {
    if (k.length >= 8) s = s.replaceAll(k, '<redacted>');
  }
  return s;
}

Map<String, dynamic> _segJson(TranscriptionSegment s) => {
      'speaker': s.speaker,
      'start': s.start,
      'end': s.end,
      'text': s.text,
      if (s.label != null) 'label': s.label,
      if (s.speakerConfidence != null) 'conf': s.speakerConfidence,
    };

/// A cached answer. Deepgram answers cached before segments kept their
/// confidence get it back from the cached raw words (mean over the words of
/// the segment's speaker inside it, as DeepgramClient computes it).
TranscriptionResult _fromJson(Map<String, dynamic> j) {
  final words = (j['raw_words'] as List?)?.cast<Map<String, dynamic>>();
  double? confOf(Map<String, dynamic> x) {
    if (x['conf'] != null) return (x['conf'] as num).toDouble();
    if (words == null) return null;
    final s = (x['start'] as num).toDouble(), e = (x['end'] as num).toDouble();
    final cs = [
      for (final w in words)
        if ((w['s'] as num) >= s - 1e-6 && (w['e'] as num) <= e + 1e-6 && w['spk_conf'] != null &&
            'ABCDEFGHIJKLMNOPQRSTUVWXYZ'[(w['spk'] as num).toInt()] == x['speaker'])
          (w['spk_conf'] as num).toDouble(),
    ];
    return cs.isEmpty ? null : cs.reduce((a, b) => a + b) / cs.length;
  }

  return TranscriptionResult(
    fullText: j['fullText'] as String,
    segments: [
      for (final x in (j['segments'] as List).cast<Map<String, dynamic>>())
        TranscriptionSegment(
          speaker: x['speaker'] as String,
          start: (x['start'] as num).toDouble(),
          end: (x['end'] as num).toDouble(),
          text: x['text'] as String,
          speakerConfidence: confOf(x),
        ),
    ],
  );
}

Map<String, dynamic>? _readCache(File f) =>
    f.existsSync() ? jsonDecode(f.readAsStringSync()) as Map<String, dynamic> : null;

void _writeCache(File f, String key, Object value) {
  final all = _readCache(f) ?? <String, dynamic>{};
  all[key] = value;
  f.parent.createSync(recursive: true);
  f.writeAsStringSync(const JsonEncoder.withIndent(' ').convert(all));
}

class _NoCache implements Exception {
  const _NoCache();
}

/// The provider's own answer, cached in [file]. Deepgram goes through a
/// plain POST with DeepgramClient's own query and DeepgramClient.parseResponse,
/// so the raw words (speaker numbers, speaker_confidence) are kept too.
class _Cached implements TranscriptionClient {
  _Cached(this.inner, this.file, {this.deepgramKey});

  final TranscriptionClient inner;
  final File file;
  final String? deepgramKey;
  bool fresh = false;
  TranscriptionResult? raw;
  List<Map<String, dynamic>>? rawWords;

  Future<TranscriptionResult> _deepgram(String path) async {
    final uri = Uri.https('api.deepgram.com', '/v1/listen', DeepgramClient.queryParameters);
    final http = HttpClient();
    try {
      final req = await http.postUrl(uri);
      req.headers.set('Authorization', 'Token $deepgramKey');
      req.headers.set('Content-Type', DeepgramClient.contentTypeFor(path));
      final bytes = await File(path).readAsBytes();
      req.contentLength = bytes.length;
      req.add(bytes);
      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode != 200) throw TranscriptionException('deepgram ${res.statusCode}: ${_redact(body)}');
      final data = jsonDecode(body) as Map<String, dynamic>;
      final words = ((((data['results'] as Map)['channels'] as List).first as Map)['alternatives'] as List).first['words'] as List;
      rawWords = [
        for (final w in words.cast<Map>())
          {
            'w': w['punctuated_word'] ?? w['word'],
            's': w['start'],
            'e': w['end'],
            'spk': w['speaker'],
            'spk_conf': w['speaker_confidence'],
            'conf': w['confidence'],
          },
      ];
      return DeepgramClient.parseResponse(data);
    } finally {
      http.close();
    }
  }

  @override
  Future<TranscriptionResult> transcribe(String filePath, {void Function(double progress)? onUploadProgress}) async {
    final hit = _readCache(file)?['answer'] as Map<String, dynamic>?;
    if (hit != null) {
      rawWords = (hit['raw_words'] as List?)?.cast<Map<String, dynamic>>();
      return raw = _fromJson(hit);
    }
    if (!_live) throw const _NoCache();
    final r = deepgramKey != null ? await _deepgram(filePath) : await inner.transcribe(filePath);
    fresh = true;
    raw = r;
    _writeCache(file, 'answer', {
      'fullText': r.fullText,
      'segments': [for (final s in r.segments) _segJson(s)],
      if (rawWords != null) 'raw_words': rawWords,
    });
    return r;
  }

  @override
  Future<PreparedAudio> prepareUpload(String sourcePath) => inner.prepareUpload(sourcePath);
  @override
  int get maxChunkSeconds => inner.maxChunkSeconds;
  @override
  int get maxConcurrentRequests => inner.maxConcurrentRequests;
  @override
  int get maxUploadBytes => inner.maxUploadBytes;
}

/// What the voice decorator handed TranscriptionService.
class _Tap implements TranscriptionClient {
  _Tap(this.inner);
  final TranscriptionClient inner;
  TranscriptionResult? decorated;
  @override
  Future<TranscriptionResult> transcribe(String filePath, {void Function(double progress)? onUploadProgress}) async =>
      decorated = await inner.transcribe(filePath, onUploadProgress: onUploadProgress);
  @override
  Future<PreparedAudio> prepareUpload(String sourcePath) => inner.prepareUpload(sourcePath);
  @override
  int get maxChunkSeconds => inner.maxChunkSeconds;
  @override
  int get maxConcurrentRequests => inner.maxConcurrentRequests;
  @override
  int get maxUploadBytes => inner.maxUploadBytes;
}

/// Gemini's speech answer, cached (GeminiVoiceNamesClient needs a
/// GeminiClient underneath, so this is a subclass, not a wrapper).
class _CachedGemini extends GeminiClient {
  _CachedGemini({required super.apiKey, required this.file});
  final File file;
  TranscriptionResult? raw;
  bool fresh = false;

  @override
  Future<TranscriptionResult> transcribe(String filePath, {void Function(double progress)? onUploadProgress}) async {
    final hit = _readCache(file)?['answer'] as Map<String, dynamic>?;
    if (hit != null) return raw = _fromJson(hit);
    if (!_live) throw const _NoCache();
    final r = await super.transcribe(filePath, onUploadProgress: onUploadProgress);
    fresh = true;
    _writeCache(file, 'answer', {'fullText': r.fullText, 'segments': [for (final s in r.segments) _segJson(s)]});
    return raw = r;
  }
}

/// Words right / wrong / unnamed against the case's ground truth (like
/// voice_providers_live_test.dart `_scoreWords`).
Map<String, double> _scoreWords(Map<String, dynamic> c, List<TranscriptionSegment> segs, String? Function(TranscriptionSegment) nameOf) {
  final picked = (c['picked'] as List).cast<String>().toSet();
  final gt = [...(c['gt'] as List).cast<Map<String, dynamic>>()]..sort((a, b) => (a['start'] as num).compareTo(b['start'] as num));
  final gw = <String>[], gs = <String>[];
  for (final g in gt) {
    for (final t in VoiceNameVote.tokens(g['text'] as String)) {
      gw.add(t);
      gs.add(g['speaker'] as String);
    }
  }
  final hw = <String>[], hn = <String?>[];
  for (final s in [...segs]..sort((a, b) => a.start.compareTo(b.start))) {
    final nm = nameOf(s);
    for (final w in VoiceNameVote.tokens(s.text)) {
      hw.add(w);
      hn.add(nm);
    }
  }
  var right = 0, wrong = 0, unnamed = 0, aligned = 0;
  for (final (a, b, n) in VoiceNameVote.matchingBlocks(gw, hw)) {
    for (var k = 0; k < n; k++) {
      final g = gs[a + k], nm = hn[b + k];
      aligned++;
      if (picked.contains(g)) {
        nm == g ? right++ : (nm == null ? unnamed++ : wrong++);
      } else {
        nm == null ? right++ : wrong++;
      }
    }
  }
  double pct(int v) => (1000 * v / (aligned == 0 ? 1 : aligned)).round() / 10;
  return {'right': pct(right), 'wrong': pct(wrong), 'unnamed': pct(unnamed)};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  final outFile = File('$_dir/out/runs.json');
  final results = <String, dynamic>{};
  if (outFile.existsSync()) results.addAll(jsonDecode(outFile.readAsStringSync()) as Map<String, dynamic>);
  var spend = 0.0;
  late Directory tmp;
  late void Function() restoreAudioTools;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = await Directory.systemTemp.createTemp('holo_absent_');
    restoreAudioTools = useAudioTools(HostAudioTools());
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => tmp.path,
    );
  });

  tearDownAll(() async {
    results['spend_total_usd'] = (((results['spend_total_usd'] as num?) ?? 0) * 10000 + spend * 10000).round() / 10000;
    if (Directory('$_dir/out').existsSync()) {
      outFile.writeAsStringSync(const JsonEncoder.withIndent(' ').convert(results));
    }
    // ignore: avoid_print
    print('spend this run ≈ \$${spend.toStringAsFixed(4)} (total ${results['spend_total_usd']})');
    restoreAudioTools();
    await tmp.delete(recursive: true);
  });

  final caseDir = Directory('$_dir/cases');
  final names = _casesArg.isNotEmpty
      ? _casesArg.split(',').map((s) => s.trim()).toList()
      : caseDir.existsSync()
          ? ([for (final f in caseDir.listSync()) p.basenameWithoutExtension(f.path)]..sort())
          : <String>[];
  if (names.isEmpty) {
    test('voice absent cases', () {}, skip: 'no case files in $_dir/cases (local qa data)');
  }
  final providers = _providersArg.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty);
  for (final name in names) {
    for (final provider in providers) {
      final apiProvider = ApiProvider.values.byName(provider);
      // Replay: every cached repeat; live: HOLO_ABSENT_REPS (default 1).
      final reps = _repsArg > 0
          ? [for (var r = _rep0; r < _rep0 + _repsArg; r++) r]
          : _live
              ? [_rep0]
              : [
                  for (var r = 0; r < 10; r++)
                    if (File('$_dir/cache/${provider}_${name}_r$r.json').existsSync()) r,
                ];
      for (final rep in reps) {
        final cacheFile = File('$_dir/cache/${provider}_${name}_r$rep.json');
        final skip = _live && _keys[apiProvider]!.isEmpty
            ? 'no key for $provider'
            : !_live && apiProvider == ApiProvider.openai
                ? 'openai answers are not cached: live only'
                : !_live && !cacheFile.existsSync()
                    ? 'no cached answer (pass HOLO_LIVE=1 to fetch it)'
                    : null;
        test('$provider $name rep $rep', () async {
          final c = jsonDecode(File('${caseDir.path}/$name.json').readAsStringSync()) as Map<String, dynamic>;
          final profiles = c['profiles'] as Map<String, dynamic>;
          final created = DateTime(2026, 11, 21);
          final clipFile = <String, String>{};
          final people = <VoicePerson>[
            for (final (pi, person) in (c['picked'] as List).cast<String>().indexed)
              VoicePerson(
                profile: VoiceProfile(id: 'id_$person', name: person, colorIndex: pi, sortOrder: pi, createdAt: created),
                clips: [
                  for (final (i, clip) in (profiles[person] as List).cast<Map<String, dynamic>>().indexed)
                    () {
                      final id = '${person}_$i';
                      clipFile[id] = clip['path'] as String;
                      return ProfileClip(
                        id: id,
                        profileId: 'id_$person',
                        fileName: '$id.m4a',
                        durationMs: ((clip['dur'] as num) * 1000).round(),
                        source: VoiceClipSource.file,
                        orderIndex: i,
                        createdAt: created,
                      );
                    }(),
                ],
              ),
          ];
          final byId = {for (final x in people) x.id: x.name};
          final key = _keyFor(apiProvider);
          _Cached? cached;
          _CachedGemini? gem;
          final pipe = await buildSpeechPipeline(
            people: people,
            provider: apiProvider,
            speech: (_) => switch (apiProvider) {
              ApiProvider.gemini => gem = _CachedGemini(apiKey: key, file: cacheFile),
              ApiProvider.deepgram => cached = _Cached(DeepgramClient(apiKey: key), cacheFile, deepgramKey: key),
              ApiProvider.meta => cached = _Cached(MetaClient(apiKey: key), cacheFile),
              _ => OpenAIClient(apiKey: key),
            },
            workDir: () async => p.join(tmp.path, 'voice_${provider}_${name}_$rep'),
            clipPath: (clip) async => clipFile[clip.id]!,
          );
          var client = pipe.client;
          GeminiVoiceNamesClient? namesClient;
          NamedTurns? flashAnswer;
          var flashFresh = false;
          if (client is GeminiVoiceNamesClient) {
            // The same client, with Flash's own answer cached and kept.
            final flash = client;
            namesClient = GeminiVoiceNamesClient(flash.inner, flash.people, askNames: (piece) async {
              final hit = _readCache(cacheFile)?['flash'] as Map<String, dynamic>?;
              if (hit != null) {
                return flashAnswer = (
                  turns: [
                    for (final t in (hit['turns'] as List).cast<Map<String, dynamic>>())
                      (speaker: t['speaker'] as String, text: t['text'] as String),
                  ],
                  inputTokens: (hit['input_tokens'] as num?)?.toInt() ?? 0,
                  outputTokens: (hit['output_tokens'] as num?)?.toInt() ?? 0,
                  cacheReadTokens: (hit['cache_read_tokens'] as num?)?.toInt() ?? 0,
                );
              }
              if (!_live) throw const _NoCache();
              final a = await flash.askNames(piece);
              flashFresh = true;
              _writeCache(cacheFile, 'flash', {
                'turns': [for (final t in a.turns) {'speaker': t.speaker, 'text': t.text}],
                'input_tokens': a.inputTokens,
                'output_tokens': a.outputTokens,
                'cache_read_tokens': a.cacheReadTokens,
              });
              return flashAnswer = a;
            });
            client = namesClient;
          }
          final tap = _Tap(client);
          final TranscriptionResult r;
          try {
            r = await TranscriptionService().transcribe(
              c['audio'] as String,
              tap,
              durationMs: ((c['duration'] as num) * 1000).round(),
              maxConcurrent: 15,
              voiceNames: pipe.voiceNames,
            );
          } catch (e) {
            fail('$provider refused: ${_redact(e)}');
          }
          final plan = pipe.leadIn?.plan;
          await pipe.dispose();
          if (namesClient != null && flashAnswer == null) fail('Flash gave no answer (failed or not cached)');
          final billedSec = (c['duration'] as num) + (plan?.seconds ?? 0);
          var usd = 0.0;
          if (cached?.fresh ?? false) {
            usd += ApiPricing.calculateTranscriptionCost(billedSec.ceil(),
                model: apiProvider == ApiProvider.deepgram ? AppConstants.transcriptionModelDeepgram : AppConstants.transcriptionModelMuse);
          }
          if (apiProvider == ApiProvider.openai) {
            usd += ApiPricing.calculateTranscriptionCost(billedSec.ceil(), model: AppConstants.transcriptionModelDiarize);
          }
          if (gem?.fresh ?? false) {
            usd += ApiPricing.calculateTranscriptionCost(billedSec.ceil(), model: AppConstants.transcriptionModelGemini);
          }
          if (flashFresh) usd += namesClient!.namesCostUsd;
          spend += usd;
          final score = _scoreWords(c, r.segments, (s) => s.label);
          final entry = <String, Object?>{
            'case': name,
            'provider': provider,
            'rep': rep,
            'picked': c['picked'],
            'names': byId,
            'score': score,
            if (plan != null) 'lead_in_s': plan.seconds,
            if (plan != null)
              'spans': [
                for (final s in plan.spans) {'person': byId[s.profileId], 'clip': s.clipIndex, 'start': s.start, 'end': s.end},
              ],
            'raw_segments': [
              for (final s in (cached?.raw ?? gem?.raw)?.segments ?? const <TranscriptionSegment>[]) _segJson(s),
            ],
            if (cached?.rawWords != null) 'raw_words': cached!.rawWords,
            'decorated_segments': [for (final s in tap.decorated?.segments ?? const <TranscriptionSegment>[]) _segJson(s)],
            'final_segments': [for (final s in r.segments) _segJson(s)],
            if (flashAnswer != null) 'flash_turns': [for (final t in flashAnswer!.turns) {'speaker': t.speaker, 'text': t.text}],
            'final_labels': {for (final s in r.segments) s.speaker: s.label ?? '-'},
            'usd': usd,
            'fresh': usd > 0,
          };
          (results['runs'] ??= <String, dynamic>{})['${provider}_${name}_r$rep'] = entry;
          String show(String l) {
            final id = VoiceLabels.profileOf(l);
            if (id != null) return byId[id] ?? l;
            final ids = VoiceLabels.lookAlikeOf(l);
            return ids == null ? l : 'look-alike(${[for (final i in ids) byId[i]].join('+')})';
          }

          // ignore: avoid_print
          print('$provider $name r$rep right/wrong/unnamed ${score['right']} / ${score['wrong']} / ${score['unnamed']} '
              'final ${entry['final_labels']} pinned '
              '${{for (final s in tap.decorated!.segments) if (VoiceLabels.isPinned(s.speaker)) show(s.speaker)}} '
              '\$${usd.toStringAsFixed(4)}${usd > 0 ? '' : ' (cached)'}');
          expect(r.segments, isNotEmpty);
          // The gate this test pinned (LeadInMapper, 2026-11-21): on Deepgram a
          // picked person who isn't there names nobody.
          final present = (c['speakers_in_audio'] as List).toSet();
          if (apiProvider == ApiProvider.deepgram && !(c['picked'] as List).any(present.contains)) {
            expect(score['wrong'], 0, reason: 'nobody picked is in the recording');
          }
        }, skip: skip, timeout: const Timeout(Duration(minutes: 10)));
      }
    }
  }
}
