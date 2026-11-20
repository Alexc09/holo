// Live check of voice profiles on Meta, Deepgram and OpenAI through the
// app's own code: the real provider clients (MetaClient, DeepgramClient,
// OpenAIClient) wired exactly as background_transcription_manager.dart wires
// them (VoiceLeadIn.build + VoiceLeadInClient for Meta / Deepgram, WAV
// pieces for Meta; VoiceReferencesClient.prepare + VoiceReferencesClient for
// OpenAI), run by TranscriptionService.transcribe with the picked people's
// names, so VoiceLabelFinalizer names the speakers as the app saves them.
// FFmpegKit is a device plugin: its method channel is answered here by the
// computer's ffmpeg with the app's own arguments (VoiceAudio.decodePcm /
// VoiceLeadIn.prependTo, MetaClient.prepareUpload run unchanged; OpenAI's
// reference cut runs the same ffmpeg arguments directly, see _prepareReferences).
// Cases: qa/voice-mech/data c1, c3, c4, c6 (recording.m4a + profiles/,
// ground truth in case.json); words scored like qa/voice-mech/report.py
// `score_words` (right / wrong / unnamed).
// Opt-in, about $0.2 for all three providers (answers cached in
// qa/voice-mech/cache/dart_<provider>_<case>.json, so a re-run is free):
//   flutter test --no-pub --tags live --dart-define=HOLO_LIVE=1 test/live/voice_providers_live_test.dart
// One provider: add --dart-define=HOLO_LIVE_PROVIDERS=meta (or deepgram,openai).
// --dart-define=HOLO_LIVE_KEEP=/some/dir keeps a copy of every uploaded file.
// Needs META_API_KEY / DEEPGRAM_API_KEY / OPENAI_API_KEY in .env (a provider
// without a key skips) and ffmpeg. Writes qa/voice-mech/out/live_dart_providers.json.
@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/api/deepgram_client.dart';
import 'package:holo/core/api/meta_client.dart';
import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/features/transcription/services/transcription_service.dart';
import 'package:holo/features/transcription/services/voice_lead_in_client.dart';
import 'package:holo/features/voices/models/voice_models.dart';
import 'package:holo/features/voices/services/voice_labels.dart';
import 'package:holo/features/voices/services/voice_lead_in.dart';
import 'package:holo/features/voices/voice_limits.dart';
import 'package:holo/features/transcription/services/gemini_voice_names_client.dart' show VoiceNameVote;

const _enabled = String.fromEnvironment('HOLO_LIVE') != '';
const _only = String.fromEnvironment('HOLO_LIVE_PROVIDERS');

/// A folder to keep a copy of each uploaded file in (to compare requests).
const _keep = String.fromEnvironment('HOLO_LIVE_KEEP');
const _cases = ['c1_2p_mf', 'c3_similar_ff', 'c4_absent_pick', 'c6_ami_meeting'];
const _data = 'qa/voice-mech/data';
const _cache = 'qa/voice-mech/cache';
const _out = 'qa/voice-mech/out/live_dart_providers.json';

/// The Python harness (qa/voice-mech/out/summary.txt / report.md, words
/// right) for the same method: Meta `leadin:main`, Deepgram per-word labels
/// `leadin:main` with overlap mapping, OpenAI `known_speaker_refs`.
const _harness = {
  'meta': {'c1_2p_mf': 100.0, 'c3_similar_ff': 100.0, 'c4_absent_pick': 100.0, 'c6_ami_meeting': 99.6},
  'deepgram': {'c1_2p_mf': 99.7, 'c3_similar_ff': 99.2, 'c4_absent_pick': 99.4, 'c6_ami_meeting': 85.3},
  'openai': {'c1_2p_mf': 100.0, 'c3_similar_ff': 100.0, 'c4_absent_pick': 100.0, 'c6_ami_meeting': 99.2},
};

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

final _env = _readEnv();
final _keys = {
  ApiProvider.meta: _env['META_API_KEY'] ?? '',
  ApiProvider.deepgram: _env['DEEPGRAM_API_KEY'] ?? '',
  ApiProvider.openai: _env['OPENAI_API_KEY'] ?? '',
};

String _redact(Object? o) {
  var s = '$o';
  for (final k in _keys.values) {
    if (k.length >= 8) s = s.replaceAll(k, '<redacted>');
  }
  return s;
}

/// The model each provider bills under (pricing.dart).
const _priceModel = {
  ApiProvider.meta: AppConstants.transcriptionModelMuse,
  ApiProvider.deepgram: AppConstants.transcriptionModelDeepgram,
  ApiProvider.openai: AppConstants.transcriptionModelDiarize,
};

// ---------------------------------------------------------------------------
// FFmpegKit on the computer

/// Answers FFmpegKit's method channel with the computer's ffmpeg: a session
/// keeps its arguments, `ffmpegSessionExecute` runs them, and the return
/// code is ffmpeg's exit code.
void _fakeFFmpegKit() {
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final args = <int, List<String>>{};
  final codes = <int, int>{};
  var next = 1;
  m.setMockMethodCallHandler(const MethodChannel('flutter.arthenica.com/ffmpeg_kit'), (call) async {
    final a = call.arguments is Map ? call.arguments as Map : const {};
    switch (call.method) {
      case 'ffmpegSession':
        final id = next++;
        args[id] = (a['arguments'] as List).cast<String>();
        final now = DateTime.now().millisecondsSinceEpoch;
        return {'type': 1, 'sessionId': id, 'createTime': now, 'startTime': now, 'command': args[id]!.join(' ')};
      case 'ffmpegSessionExecute':
        final id = a['sessionId'] as int;
        final r = await Process.run('ffmpeg', ['-hide_banner', '-loglevel', 'error', ...args[id]!]);
        codes[id] = r.exitCode;
        if (r.exitCode != 0) {
          // ignore: avoid_print
          print('ffmpeg failed: ${args[id]!.join(' ')}\n${r.stderr}');
        }
        return null;
      case 'abstractSessionGetReturnCode':
        return codes[a['sessionId']];
      case 'getPlatform':
        return 'macos';
      case 'getArch':
        return 'arm64';
      case 'getPackageName':
        return 'audio';
      case 'isLTSBuild':
        return false;
      default:
        return null;
    }
  });
  m.setMockMethodCallHandler(const MethodChannel('flutter.arthenica.com/ffmpeg_kit_event'), (_) async => null);
}

/// [VoiceReferencesClient.prepare] line for line, except the cut: its
/// VoiceAudio.trim measures the cut with just_audio (a device plugin whose
/// player never settles here), so VoiceAudio.cutRanges' own ffmpeg
/// arguments are run directly.
Future<List<VoiceReference>> _prepareReferences(
  List<VoicePerson> people, {
  required String workDir,
  required Future<String> Function(ProfileClip clip) clipPath,
}) async {
  final out = <VoiceReference>[];
  for (final person in people) {
    final clip = VoiceReferencesClient.clearestClip(person.clips);
    if (clip == null) continue;
    final source = await clipPath(clip);
    var path = source;
    if (clip.durationMs > VoiceReferencesClient.maxReferenceMs) {
      path = p.join(workDir, 'ref_${out.length}.m4a');
      await Directory(workDir).create(recursive: true);
      final r = await Process.run('ffmpeg', [
        '-y', '-loglevel', 'error', //
        '-ss', '0.000', '-t', (VoiceReferencesClient.maxReferenceMs / 1000).toStringAsFixed(3), '-i', source,
        '-filter_complex', '[0:a]concat=n=1:v=0:a=1[out]', '-map', '[out]', '-vn',
        '-ac', '1', '-ar', '24000', '-c:a', 'aac', '-b:a', '64k', path,
      ]);
      if (r.exitCode != 0) throw StateError('ffmpeg: ${r.stderr}');
    }
    out.add((profileId: person.id, path: path));
  }
  return out;
}

void _fakePathProvider(String tmp) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('plugins.flutter.io/path_provider'),
    (_) async => tmp,
  );
}

// ---------------------------------------------------------------------------
// Cached provider answers

/// The provider's own answer (before the voice decorators), cached in
/// [file] so a re-run doesn't bill; `fresh` = billed in this run.
class _Cached implements TranscriptionClient {
  _Cached(this.inner, this.file);

  final TranscriptionClient inner;
  final File file;
  bool fresh = false;
  int calls = 0;
  String? sentSha;
  String? cachedSha;
  int sentBytes = 0;
  TranscriptionResult? raw;

  static Map<String, dynamic> _toJson(TranscriptionResult r) => {
        'fullText': r.fullText,
        'segments': [
          for (final s in r.segments) {'speaker': s.speaker, 'start': s.start, 'end': s.end, 'text': s.text},
        ],
      };

  static TranscriptionResult _fromJson(Map<String, dynamic> j) => TranscriptionResult(
        fullText: j['fullText'] as String,
        segments: [
          for (final x in (j['segments'] as List).cast<Map<String, dynamic>>())
            TranscriptionSegment(
              speaker: x['speaker'] as String,
              start: (x['start'] as num).toDouble(),
              end: (x['end'] as num).toDouble(),
              text: x['text'] as String,
            ),
        ],
      );

  Map<String, dynamic>? _load() =>
      file.existsSync() ? jsonDecode(file.readAsStringSync()) as Map<String, dynamic> : null;

  Future<TranscriptionResult> cachedCall(
    String filePath,
    String key,
    Future<TranscriptionResult> Function() call, {
    Map<String, dynamic> extra = const {},
  }) async {
    calls++;
    if (_keep.isNotEmpty) {
      await Directory(_keep).create(recursive: true);
      await File(filePath).copy(p.join(_keep, p.basename(file.path).replaceAll('.json', p.extension(filePath))));
    }
    final bytes = await File(filePath).readAsBytes();
    sentBytes = bytes.length;
    sentSha = sha1.convert(bytes).toString();
    final all = _load() ?? <String, dynamic>{};
    final hit = all[key] as Map<String, dynamic>?;
    if (hit != null) {
      cachedSha = hit['sha1'] as String?;
      if (hit['error'] != null) {
        throw TranscriptionException(hit['error'] as String, statusCode: hit['status'] as int?);
      }
      return raw = _fromJson(hit);
    }
    try {
      final r = await call();
      fresh = true;
      all[key] = {'sha1': sentSha, 'bytes': sentBytes, ...extra, ..._toJson(r)};
      file.writeAsStringSync(const JsonEncoder.withIndent(' ').convert(all));
      return raw = r;
    } on TranscriptionException catch (e) {
      // A refusal is cached too (OpenAI's 400 for references), so the
      // fallback replays without a new request.
      if (e.statusCode == 400) {
        all[key] = {'sha1': sentSha, 'error': _redact(e.message), 'status': e.statusCode};
        file.writeAsStringSync(const JsonEncoder.withIndent(' ').convert(all));
      }
      rethrow;
    }
  }

  @override
  Future<TranscriptionResult> transcribe(String filePath, {void Function(double progress)? onUploadProgress}) =>
      cachedCall(filePath, 'answer', () => inner.transcribe(filePath, onUploadProgress: onUploadProgress));

  @override
  Future<PreparedAudio> prepareUpload(String sourcePath) => inner.prepareUpload(sourcePath);

  @override
  int get maxChunkSeconds => inner.maxChunkSeconds;

  @override
  int get maxConcurrentRequests => inner.maxConcurrentRequests;

  @override
  int get maxUploadBytes => inner.maxUploadBytes;
}

/// [_Cached] for OpenAI: the references are part of the cache key.
class _CachedRefs extends _Cached implements SpeakerReferenceTranscriptionClient {
  _CachedRefs(OpenAIClient super.inner, super.file);

  OpenAIClient get _openai => inner as OpenAIClient;
  List<String> refsSent = const [];

  @override
  int get maxSpeakerReferences => _openai.maxSpeakerReferences;

  @override
  Future<TranscriptionResult> transcribe(String filePath,
      {void Function(double progress)? onUploadProgress, List<SpeakerReference>? knownSpeakers}) async {
    final refs = knownSpeakers ?? const <SpeakerReference>[];
    final shas = [for (final r in refs) '${r.name}:${sha1.convert(await File(r.filePath).readAsBytes())}'];
    if (refs.isNotEmpty) refsSent = shas;
    return cachedCall(
      filePath,
      refs.isEmpty ? 'plain' : 'refs',
      () => _openai.transcribe(filePath, onUploadProgress: onUploadProgress, knownSpeakers: knownSpeakers),
      extra: {'refs': shas},
    );
  }
}

/// Keeps what the voice decorator handed TranscriptionService (pinned
/// `vp:` / `vpx:` labels, before VoiceLabelFinalizer).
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

// ---------------------------------------------------------------------------
// Scoring (report.py `score_words`)

Map<String, double> _scoreWords(Map<String, dynamic> c, List<TranscriptionSegment> segs,
    String? Function(TranscriptionSegment) nameOf) {
  final picked = (c['picked'] as List).cast<String>();
  final profiles = c['profiles'] as Map<String, dynamic>;
  final profiled = {
    for (final p in picked)
      if ((profiles[p] as List?)?.isNotEmpty ?? false) p,
  };
  final gt = [...(c['gt'] as List).cast<Map<String, dynamic>>()]
    ..sort((a, b) => (a['start'] as num).compareTo(b['start'] as num));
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
      if (profiled.contains(g)) {
        nm == g ? right++ : (nm == null ? unnamed++ : wrong++);
      } else {
        nm == null ? right++ : wrong++;
      }
    }
  }
  double pct(int v) => (1000 * v / (aligned == 0 ? 1 : aligned)).round() / 10;
  return {
    'right': pct(right),
    'wrong': pct(wrong),
    'unnamed': pct(unnamed),
    'aligned_pct': (1000 * aligned / (gw.isEmpty ? 1 : gw.length)).round() / 10,
  };
}

/// Per raw provider label: seconds overlapping each person's clips (the
/// numbers LeadInMapper votes on) and its words in the recording part.
Map<String, Object> _leadInLabels(TranscriptionResult raw, LeadInPlan plan, Map<String, String> nameOf) {
  final out = <String, Map<String, Object>>{};
  for (final s in raw.segments) {
    final row = out.putIfAbsent(s.speaker, () => {'overlap_s': <String, double>{}, 'rec_words': 0});
    final ov = row['overlap_s'] as Map<String, double>;
    for (final span in plan.spans) {
      final o = (s.end < span.end ? s.end : span.end) - (s.start > span.start ? s.start : span.start);
      if (o > 0) ov[nameOf[span.profileId]!] = ((ov[nameOf[span.profileId]!] ?? 0) + o);
    }
    if ((s.start + s.end) / 2 >= plan.seconds) row['rec_words'] = (row['rec_words'] as int) + s.text.split(' ').length;
  }
  return {
    for (final e in out.entries)
      e.key: {
        'overlap_s': {for (final o in (e.value['overlap_s'] as Map<String, double>).entries) o.key: (o.value * 100).round() / 100},
        'rec_words': e.value['rec_words']!,
      },
  };
}

String _rwu(Map<String, double> s) => '${s['right']} / ${s['wrong']} / ${s['unnamed']}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The test binding answers every HTTP request with a 400: real requests here.
  HttpOverrides.global = null;

  final results = <String, dynamic>{};
  final outFile = File(_out);
  if (outFile.existsSync()) results.addAll(jsonDecode(outFile.readAsStringSync()) as Map<String, dynamic>);
  var spend = 0.0;
  late Directory tmp;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = await Directory.systemTemp.createTemp('holo_vp_live_');
    _fakeFFmpegKit();
    _fakePathProvider(tmp.path);
  });

  tearDownAll(() async {
    if (_enabled) {
      results['spend_this_run_usd'] = (spend * 10000).round() / 10000;
      results['spend_total_usd'] =
          (((results['spend_total_usd'] as num?) ?? 0) * 10000 + spend * 10000).round() / 10000;
      outFile.writeAsStringSync(const JsonEncoder.withIndent(' ').convert(results));
      // ignore: avoid_print
      print('spend this run ≈ \$${spend.toStringAsFixed(4)}');
    }
    await tmp.delete(recursive: true);
  });

  for (final apiProvider in [ApiProvider.meta, ApiProvider.deepgram, ApiProvider.openai]) {
    final provider = apiProvider.name;
    final key = _keys[apiProvider]!;
    final skip = !_enabled
        ? 'live: pass --dart-define=HOLO_LIVE=1'
        : _only.isNotEmpty && !_only.split(',').map((s) => s.trim()).contains(provider)
            ? 'live: $provider not in HOLO_LIVE_PROVIDERS'
            : key.isEmpty
                ? 'live: no ${provider.toUpperCase()}_API_KEY in .env'
                : null;

    for (final name in _cases) {
      test('$provider $name: voice profiles through the app pipeline', () async {
        final dir = '$_data/$name';
        final c = jsonDecode(File('$dir/case.json').readAsStringSync()) as Map<String, dynamic>;
        final profiles = c['profiles'] as Map<String, dynamic>;
        final created = DateTime(2026, 11, 21);
        // The people picked, as the voice repository gives them (case.json's
        // paths point at the scratchpad it was built in: same file names
        // under profiles/).
        final clipFile = <String, String>{};
        final people = <VoicePerson>[
          for (final (pi, person) in (c['picked'] as List).cast<String>().indexed)
            if ((profiles[person] as List?)?.isNotEmpty ?? false)
              VoicePerson(
                profile: VoiceProfile(id: 'id_$person', name: person, colorIndex: pi, sortOrder: pi, createdAt: created),
                clips: [
                  for (final (i, clip) in (profiles[person] as List).cast<Map<String, dynamic>>().indexed)
                    () {
                      final id = '${person}_$i';
                      clipFile[id] = '$dir/profiles/${(clip['path'] as String).split('/').last}';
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
        Future<String> clipPath(ProfileClip clip) async => clipFile[clip.id]!;
        final voiceDir = Directory(p.join(tmp.path, 'voice_run_${provider}_$name'));

        // --- background_transcription_manager.dart, from "The people picked"
        final strategy = people.isEmpty ? null : voiceStrategyFor(apiProvider);
        final maxPeople = maxVoicePeopleFor(apiProvider);
        expect(maxPeople == null || people.length <= maxPeople, isTrue, reason: 'too many people for $provider');
        VoiceLeadIn? leadIn;
        List<VoiceReference>? references;
        switch (strategy!) {
          case VoiceStrategy.leadIn:
            leadIn = await VoiceLeadIn.build([
              for (final person in people)
                LeadInPersonInput(
                  profileId: person.id,
                  name: person.name,
                  clipPaths: [for (final c in person.clips) await clipPath(c)],
                ),
            ], workDir: voiceDir.path);
          case VoiceStrategy.nativeReferences:
            references = await _prepareReferences(people, workDir: voiceDir.path, clipPath: clipPath);
          case VoiceStrategy.namesFromGeneralModel:
            fail('not a provider for this test');
        }
        final voiceLeadIn = leadIn;
        final cacheFile = File('$_cache/dart_${provider}_$name.json');
        final _Cached inner = switch (apiProvider) {
          ApiProvider.meta => _Cached(MetaClient(apiKey: key), cacheFile),
          ApiProvider.deepgram => _Cached(DeepgramClient(apiKey: key), cacheFile),
          _ => _CachedRefs(OpenAIClient(apiKey: key), cacheFile),
        };
        VoiceLeadInClient? leadInClient;
        if (voiceLeadIn != null) {
          leadInClient = VoiceLeadInClient.wrap(inner, voiceLeadIn,
              workDir: voiceDir.path,
              // Meta converts every piece to WAV anyway: no AAC step between.
              extension: apiProvider == ApiProvider.meta ? '.wav' : '.m4a');
          expect(leadInClient, isNotNull, reason: 'the lead-in fits');
        }
        final TranscriptionClient client = leadInClient ??
            (references != null && references.isNotEmpty && inner is SpeakerReferenceTranscriptionClient
                ? VoiceReferencesClient(inner as SpeakerReferenceTranscriptionClient, references)
                : inner);
        final voiceNames = leadInClient != null || client is VoiceReferencesClient
            ? {for (final person in people) person.id: person.name}
            : null;
        // --- end of the manager's wiring

        final tap = _Tap(client);
        final TranscriptionResult r;
        final sw = Stopwatch()..start();
        try {
          r = await TranscriptionService().transcribe(
            '$dir/recording.m4a',
            tap,
            durationMs: ((c['duration'] as num) * 1000).round(),
            maxConcurrent: 15,
            voiceNames: voiceNames,
          );
        } catch (e) {
          fail('$provider refused: ${_redact(e)}');
        }
        final seconds = sw.elapsedMilliseconds / 1000;
        await voiceLeadIn?.dispose();

        final billedSec = (c['duration'] as num) + (voiceLeadIn?.plan.seconds ?? 0);
        final usd = ApiPricing.calculateTranscriptionCost(billedSec.ceil(), model: _priceModel[apiProvider]);
        if (inner.fresh) spend += usd;

        final s = _scoreWords(c, r.segments, (seg) => seg.label);
        final byId = {for (final p in people) p.id: p.name};
        String show(String label) {
          final id = VoiceLabels.profileOf(label);
          if (id != null) return byId[id] ?? label;
          final ids = VoiceLabels.lookAlikeOf(label);
          return ids == null ? label : 'look-alike(${[for (final i in ids) byId[i]].join('+')})';
        }

        final decorated = tap.decorated!;
        final labels = <String, String>{
          for (final seg in r.segments) seg.speaker: seg.label ?? '-',
        };
        final entry = <String, Object?>{
          ...s,
          'harness_right': _harness[provider]![name],
          'labels': labels,
          'pinned': {for (final seg in decorated.segments) if (VoiceLabels.isPinned(seg.speaker)) show(seg.speaker): true}.keys.toList(),
          'segments': r.segments.length,
          'raw_labels': inner.raw!.segments.map((x) => x.speaker).toSet().toList(),
          if (voiceLeadIn != null) 'lead_in_s': (voiceLeadIn.plan.seconds * 1000).round() / 1000,
          if (voiceLeadIn != null) 'lead_in_label_overlap': _leadInLabels(inner.raw!, voiceLeadIn.plan, byId),
          if (references != null)
            'references': [
              for (final ref in references) {'person': byId[ref.profileId], 'file': p.basename(ref.path)},
            ],
          if (inner is _CachedRefs) 'refs_sent': inner.refsSent,
          if (client is VoiceReferencesClient) 'references_rejected': client.referencesRejected,
          'upload_bytes': inner.sentBytes,
          'cache_audio_matches': inner.cachedSha == null ? null : inner.cachedSha == inner.sentSha,
          'billed_this_run': inner.fresh,
          'usd': (usd * 10000).round() / 10000,
          'seconds_this_run': seconds,
        };
        (results[provider] ??= <String, dynamic>{})[name] = entry;
        // ignore: avoid_print
        print('$provider $name words right / wrong / unnamed ${_rwu(s)} (aligned ${s['aligned_pct']}%) '
            'harness ${_harness[provider]![name]} labels $labels pinned ${entry['pinned']} '
            '\$${usd.toStringAsFixed(4)}${inner.fresh ? '' : ' (cached)'}');
        expect(r.segments, isNotEmpty);
      }, skip: skip, timeout: const Timeout(Duration(minutes: 10)));
    }
  }
}
