// Live check of the Gemini voice-names flow (VoiceStrategy
// .namesFromGeneralModel) on real voices: GeminiVoiceNamesClient.flash over
// GeminiClient, exactly as the app builds it, on the qa/voice-mech cases
// (LibriSpeech / AMI, recording.m4a + profiles/, ground truth in case.json).
// Words are scored like qa/voice-mech/report.py `score_words`: returned
// words aligned to the ground truth by text, then right / wrong / unnamed.
// Opt-in, about $0.1 for the four cases (answers cached in qa/voice-mech/cache/
// dart_<case>_*.json, so a re-run re-scores for free):
//   flutter test --no-pub --tags live --dart-define=HOLO_LIVE=1 test/live/gemini_voice_names_live_test.dart
// Needs GEMINI_API_KEY in .env. Writes qa/voice-mech/out/live_dart_names.json.
// Every run also scores the label-only vote (VoiceNameVote.labelsFor, as
// before look-alike labels were split per segment) on the same answers.
// Fresh (E8 proof, ~$0.1, no cache): add --dart-define=HOLO_LIVE_FRESH=1 to
// run GeminiVoiceNamesClient.flash exactly as the app builds it and count the
// Files API calls (one upload, one delete per piece; both models get the same
// file). Writes qa/voice-mech/out/live_dart_names_fresh.json.
//
// Long piece (c8_ami_long: ~20 min of AMI ES2002b as ONE piece, profiles from
// ES2002a, about $0.2 a mode), separately opt-in:
//   flutter test --no-pub --tags live --dart-define=HOLO_LIVE=1 --dart-define=HOLO_LIVE_LONG=full,windows \
//     --plain-name c8_ami_long test/live/gemini_voice_names_live_test.dart
// `full` = the client as the app builds it (one Flash request for the piece);
// `windows` = the same Transcribe answer named by Flash in 5-minute windows
// (the same clips with each). Answers are cached in qa/voice-mech/cache/
// (dart_long_*.json) so a re-run only pays for what's missing. Also scores
// Transcribe alone with its best label -> person map (diarization ceiling).
// Writes qa/voice-mech/out/live_long.json.
@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/api/gemini_client.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/features/transcription/services/gemini_voice_names_client.dart';
import 'package:holo/features/voices/services/voice_labels.dart';

const _enabled = String.fromEnvironment('HOLO_LIVE') != '';
const _longModes = String.fromEnvironment('HOLO_LIVE_LONG');
const _fresh = String.fromEnvironment('HOLO_LIVE_FRESH') != '';
const _cases = ['c1_2p_mf', 'c3_similar_ff', 'c4_absent_pick', 'c6_ami_meeting'];
const _data = 'qa/voice-mech/data';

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

final _key = _readEnv()['GEMINI_API_KEY'] ?? '';

String _redact(Object? o) {
  var s = '$o';
  if (_key.length >= 8) s = s.replaceAll(_key, '<redacted>');
  return s;
}

/// report.py `score_words`: % of aligned ground-truth words named right
/// (or rightly left unnamed for someone without a profile), wrong, unnamed.
Map<String, double> _scoreWords(
  Map<String, dynamic> c,
  List<TranscriptionSegment> segs,
  String? Function(String) nameOf, {
  Map<String, Map<String, int>>? confusion,
}) {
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
    final nm = nameOf(s.speaker);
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
      if (confusion != null) {
        final row = confusion.putIfAbsent(g, () => {});
        row[nm ?? '-'] = (row[nm ?? '-'] ?? 0) + 1;
      }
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

// ---------------------------------------------------------------------------
// Long piece (c8_ami_long)

const _long = 'c8_ami_long';
const _windowSec = 300;
const _cache = 'qa/voice-mech/cache';

/// Transcribe for the long case: [GeminiClient.transcribe], its answer cached
/// so another mode reuses (and doesn't bill) it; times the request.
class _CachedTranscribe implements TranscriptionClient {
  _CachedTranscribe(this.gemini, this.cache);

  final GeminiClient gemini;
  final File cache;
  double seconds = 0;
  bool fresh = false;
  TranscriptionResult? raw;

  @override
  Future<TranscriptionResult> transcribe(String filePath, {void Function(double progress)? onUploadProgress}) async {
    if (cache.existsSync()) {
      final j = jsonDecode(cache.readAsStringSync()) as Map<String, dynamic>;
      seconds = (j['seconds'] as num).toDouble();
      return raw = TranscriptionResult(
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
    }
    final sw = Stopwatch()..start();
    final r = await gemini.transcribe(filePath, onUploadProgress: onUploadProgress);
    seconds = sw.elapsedMilliseconds / 1000;
    fresh = true;
    cache.writeAsStringSync(
      jsonEncode({
        'seconds': seconds,
        'fullText': r.fullText,
        'segments': [
          for (final x in r.segments) {'speaker': x.speaker, 'start': x.start, 'end': x.end, 'text': x.text},
        ],
      }),
    );
    return raw = r;
  }

  @override
  Future<PreparedAudio> prepareUpload(String sourcePath) => gemini.prepareUpload(sourcePath);

  @override
  int get maxChunkSeconds => gemini.maxChunkSeconds;

  @override
  int get maxConcurrentRequests => gemini.maxConcurrentRequests;

  @override
  int get maxUploadBytes => gemini.maxUploadBytes;
}

/// One Flash request ([GeminiVoiceNamesClient.flashRequest], as the app
/// sends it), cached; `seconds` is its wall time, `fresh` whether it was
/// billed in this run, `error` why it failed (e.g. a cut-off JSON answer).
typedef _FlashRun = ({NamedTurns? answer, double seconds, bool fresh, String? error});

Future<_FlashRun> _flash(
  GeminiClient gemini,
  List<VoiceNamesPerson> people,
  List<List<Map<String, dynamic>>> clips,
  String piece,
  File cache,
) async {
  if (cache.existsSync()) {
    final j = jsonDecode(cache.readAsStringSync()) as Map<String, dynamic>;
    return (
      answer: (
        turns: [
          for (final t in (j['turns'] as List).cast<Map<String, dynamic>>())
            (speaker: t['speaker'] as String, text: t['text'] as String),
        ],
        inputTokens: j['inputTokens'] as int,
        outputTokens: j['outputTokens'] as int,
        cacheReadTokens: (j['cacheReadTokens'] as num?)?.toInt() ?? 0,
      ),
      seconds: (j['seconds'] as num).toDouble(),
      fresh: false,
      error: null,
    );
  }
  final sw = Stopwatch()..start();
  try {
    final a = await GeminiVoiceNamesClient.flashRequest(gemini, AppConstants.geminiFlash, people, clips, piece);
    final seconds = sw.elapsedMilliseconds / 1000;
    cache.writeAsStringSync(
      jsonEncode({
        'seconds': seconds,
        'inputTokens': a.inputTokens,
        'outputTokens': a.outputTokens,
        'cacheReadTokens': a.cacheReadTokens,
        'turns': [
          for (final t in a.turns) {'speaker': t.speaker, 'text': t.text},
        ],
      }),
    );
    return (answer: a, seconds: seconds, fresh: true, error: null);
  } catch (e) {
    final msg = _redact(e);
    return (
      answer: null,
      seconds: sw.elapsedMilliseconds / 1000,
      fresh: true,
      error: msg.length > 300 ? msg.substring(0, 300) : msg,
    );
  }
}

/// Clip parts exactly as GeminiVoiceNamesClient.flash reads them.
Future<List<List<Map<String, dynamic>>>> _clipParts(List<VoiceNamesPerson> people) async => [
  for (final person in people)
    [
      for (final path in person.clipPaths)
        {
          'inline_data': {
            'mime_type': GeminiClient.mimeTypeFor(path),
            'data': base64Encode(await File(path).readAsBytes()),
          },
        },
    ],
];

/// Flash's own named turns scored against the ground truth, plus how far
/// into the recording (s) its last aligned word is.
/// [nameOf]: the label Flash was told (lower case) → the person's name.
Map<String, Object> _scoreFlashTurns(Map<String, dynamic> c, List<NamedTurn> turns, Map<String, String> nameOf) {
  final segs = [
    for (var i = 0; i < turns.length; i++)
      TranscriptionSegment(speaker: turns[i].speaker, start: i.toDouble(), end: i + 1.0, text: turns[i].text),
  ];
  final s = _scoreWords(c, segs, (sp) => nameOf[sp.trim().toLowerCase()]);
  final gt = [...(c['gt'] as List).cast<Map<String, dynamic>>()]
    ..sort((a, b) => (a['start'] as num).compareTo(b['start'] as num));
  final gw = <String>[], gt0 = <double>[];
  for (final g in gt) {
    for (final t in VoiceNameVote.tokens(g['text'] as String)) {
      gw.add(t);
      gt0.add((g['start'] as num).toDouble());
    }
  }
  final fw = [for (final t in turns) ...VoiceNameVote.tokens(t.text)];
  var last = 0.0;
  for (final (a, _, n) in VoiceNameVote.matchingBlocks(gw, fw)) {
    if (n > 0) last = gt0[a + n - 1];
  }
  return {...s, 'reach_s': last, 'turns': turns.length};
}

/// The same answers named label by label only ([VoiceNameVote.labelsFor]:
/// a look-alike label stays unnamed), as before the per-segment split.
Map<String, double> _scoreLabelOnly(
  Map<String, dynamic> c,
  TranscriptionResult raw,
  List<NamedTurn> turns,
  Map<String, String> idOf,
  Map<String, String> byId,
) {
  final mapping = VoiceNameVote.labelsFor(raw.segments, turns, idOf);
  return _scoreWords(c, [
    for (final x in raw.segments)
      TranscriptionSegment(speaker: mapping[x.speaker] ?? x.speaker, start: x.start, end: x.end, text: x.text),
  ], (label) => byId[label]);
}

String _rwu(Map<String, double> s) => '${s['right']} / ${s['wrong']} / ${s['unnamed']}';

/// One case through [GeminiVoiceNamesClient.flash] as the app builds it, no
/// cache, counting the Files API calls on [gemini]'s connection.
Future<void> _freshCase(
  String name,
  Map<String, dynamic> c,
  List<VoiceNamesPerson> people,
  GeminiClient gemini,
  Map<String, Object> results,
  void Function(double usd) addSpend,
) async {
  var starts = 0;
  final deletes = <String>[], fileUris = <String, String>{};
  final counter = InterceptorsWrapper(
    onRequest: (o, h) {
      final data = o.data;
      if (o.method == 'POST' && o.uri.path == '/upload/v1beta/files' && o.uri.query.isEmpty) starts++;
      if (o.method == 'DELETE') deletes.add(o.uri.path);
      if (data is Map && o.uri.path.endsWith('/interactions')) fileUris['transcribe'] = '${data['input'][0]['uri']}';
      if (data is Map && o.uri.path.endsWith(':generateContent')) {
        final parts = data['contents'][0]['parts'] as List;
        fileUris['flash'] = '${parts.firstWhere((x) => x is Map && x['file_data'] != null)['file_data']['file_uri']}';
      }
      h.next(o);
    },
  );
  gemini.dio.interceptors.add(counter);
  final client = GeminiVoiceNamesClient.flash(gemini, people);
  final TranscriptionResult r;
  try {
    r = await client.transcribe('$_data/$name/recording.m4a');
  } catch (e) {
    fail('Gemini refused: ${_redact(e)}');
  } finally {
    gemini.dio.interceptors.remove(counter);
  }
  final transcribeUsd = ApiPricing.calculateTranscriptionCost(
    (c['duration'] as num).ceil(),
    model: gemini.transcriptionModel,
  );
  final flashUsd = client.namesCostUsd;
  addSpend(transcribeUsd + flashUsd);
  final byId = {for (final p in people) VoiceLabels.person(p.profileId): p.name};
  final s = _scoreWords(c, r.segments, (label) => byId[label]);
  final sameFile = fileUris['transcribe'] != null && fileUris['transcribe'] == fileUris['flash'];
  results[name] = {
    ...s,
    'upload_starts': starts,
    'deletes': deletes.length,
    'same_file': sameFile,
    'flash_failed': client.namesFailures,
    'flash_tokens': [client.namesInputTokens, client.namesOutputTokens],
    'flash_usd': flashUsd,
    'transcribe_usd': transcribeUsd,
  };
  // ignore: avoid_print
  print(
    '$name FRESH words right / wrong / unnamed ${_rwu(s)} (aligned ${s['aligned_pct']}%) uploads $starts '
    'deletes ${deletes.length} same file $sameFile flash ${client.namesInputTokens}/${client.namesOutputTokens} tok '
    'cost \$${(transcribeUsd + flashUsd).toStringAsFixed(4)}',
  );
  expect(client.namesFailures, 0, reason: 'the Flash request was answered');
  expect(starts, 1, reason: 'the piece is uploaded once');
  expect(deletes, hasLength(1), reason: 'and deleted once');
  expect(sameFile, isTrue, reason: 'both models read the same file');
}

void main() {
  final skip = !_enabled
      ? 'live: pass --dart-define=HOLO_LIVE=1'
      : _key.isEmpty
      ? 'live: no GEMINI_API_KEY in .env'
      : null;
  final results = <String, Object>{};
  var spend = 0.0;

  setUpAll(() => SharedPreferences.setMockInitialValues({}));

  tearDownAll(() {
    if (skip != null || results.isEmpty) return;
    results['spend_usd'] = spend;
    File(
      'qa/voice-mech/out/live_dart_names${_fresh ? '_fresh' : ''}.json',
    ).writeAsStringSync(const JsonEncoder.withIndent(' ').convert(results));
    // ignore: avoid_print
    print('total spend ≈ \$${spend.toStringAsFixed(4)}');
  });

  for (final name in _cases) {
    test(
      '$name: Transcribe + Flash names',
      () async {
        final dir = '$_data/$name';
        final c = jsonDecode(File('$dir/case.json').readAsStringSync()) as Map<String, dynamic>;
        final profiles = c['profiles'] as Map<String, dynamic>;
        // case.json's paths point at the scratchpad it was built in: same
        // file names under profiles/.
        final people = [
          for (final person in (c['picked'] as List).cast<String>())
            if ((profiles[person] as List?)?.isNotEmpty ?? false)
              (
                profileId: 'id_$person',
                name: person,
                clipPaths: [
                  for (final clip in profiles[person] as List)
                    '$dir/profiles/${(clip['path'] as String).split('/').last}',
                ],
              ),
        ];
        final gemini = GeminiClient(apiKey: _key);
        if (_fresh) {
          await _freshCase(name, c, people, gemini, results, (usd) => spend += usd);
          return;
        }
        Directory(_cache).createSync(recursive: true);
        // Cached like the long case: the client as the app builds it, its two
        // requests answered from the cache when there.
        final speech = _CachedTranscribe(gemini, File('$_cache/dart_${name}_transcribe.json'));
        final clips = await _clipParts(people);
        _FlashRun? run;
        final client = GeminiVoiceNamesClient(
          speech,
          people,
          askNames: (piece) async {
            run = await _flash(gemini, people, clips, piece, File('$_cache/dart_${name}_flash_neutral.json'));
            if (run!.answer == null) throw StateError(run!.error ?? 'failed');
            return run!.answer!;
          },
        );
        final TranscriptionResult r;
        try {
          r = await client.transcribe('$dir/recording.m4a');
        } catch (e) {
          fail('Gemini refused: ${_redact(e)}');
        }
        final transcribeUsd = ApiPricing.calculateTranscriptionCost(
          (c['duration'] as num).ceil(),
          model: gemini.transcriptionModel,
        );
        final a = run?.answer;
        final flashUsd = a == null
            ? 0.0
            : ApiPricing.calculateChatCost(AppConstants.geminiFlash, a.inputTokens, a.outputTokens);
        if (speech.fresh) spend += transcribeUsd;
        if (run?.fresh ?? false) spend += flashUsd;
        final byId = {for (final p in people) VoiceLabels.person(p.profileId): p.name};
        final idOf = {for (final (i, p) in people.indexed) GeminiVoiceNamesClient.labelFor(i): p.profileId};
        final s = _scoreWords(c, r.segments, (label) => byId[label]);
        final before = a == null ? null : _scoreLabelOnly(c, speech.raw!, a.turns, idOf, byId);
        final labels = {
          for (final seg in r.segments)
            seg.speaker: byId[seg.speaker] ?? (VoiceLabels.isPinned(seg.speaker) ? seg.speaker : '-'),
        };
        results[name] = {
          ...s,
          'label_only': ?before,
          'labels': labels,
          'flash_failed': client.namesFailures,
          'flash_tokens': a == null ? null : [a.inputTokens, a.outputTokens],
          'flash_usd': flashUsd,
          'transcribe_usd': transcribeUsd,
          'billed_this_run': speech.fresh || (run?.fresh ?? false),
        };
        // ignore: avoid_print
        print(
          '$name words right / wrong / unnamed ${_rwu(s)} (label only ${before == null ? '-' : _rwu(before)}) '
          '(aligned ${s['aligned_pct']}%) labels $labels flash ${a?.inputTokens}/${a?.outputTokens} '
          'tok \$${flashUsd.toStringAsFixed(4)} failed ${client.namesFailures}',
        );
        expect(client.namesFailures, 0, reason: 'the Flash request was answered');
      },
      skip: skip,
      timeout: const Timeout(Duration(minutes: 10)),
    );
  }

  test(
    'c8_ami_long: one 20-minute piece (Transcribe + Flash names)',
    () async {
      const dir = '$_data/$_long';
      final c = jsonDecode(File('$dir/case.json').readAsStringSync()) as Map<String, dynamic>;
      final profiles = c['profiles'] as Map<String, dynamic>;
      final people = <VoiceNamesPerson>[
        for (final person in (c['picked'] as List).cast<String>())
          if ((profiles[person] as List?)?.isNotEmpty ?? false)
            (
              profileId: 'id_$person',
              name: person,
              clipPaths: [
                for (final clip in profiles[person] as List)
                  '$dir/profiles/${(clip['path'] as String).split('/').last}',
              ],
            ),
      ];
      final byId = {for (final p in people) VoiceLabels.person(p.profileId): p.name};
      final duration = (c['duration'] as num).toDouble();
      const rec = '$dir/recording.m4a';
      Directory(_cache).createSync(recursive: true);
      final gemini = GeminiClient(apiKey: _key);
      final transcribeUsd = ApiPricing.calculateTranscriptionCost(duration.ceil(), model: gemini.transcriptionModel);
      final clips = await _clipParts(people);
      // Which prompt the client sends (people's names, or neutral Person 1…):
      // keys the cached Flash answers and the result entries.
      final tag =
          jsonEncode(
            GeminiVoiceNamesClient.buildParts(people, [for (final _ in people) []], {}),
          ).contains(people.first.name)
          ? 'names'
          : 'neutral';
      // The label Flash knows each person by (lower case) → name / profile id.
      final nameOf = {
        for (final (i, p) in people.indexed)
          (tag == 'names' ? p.name : GeminiVoiceNamesClient.labelFor(i)).toLowerCase(): p.name,
      };
      final idOf = {
        for (final (i, p) in people.indexed)
          (tag == 'names' ? p.name : GeminiVoiceNamesClient.labelFor(i)): p.profileId,
      };
      final modes = _longModes.split(',').map((m) => m.trim()).toSet();
      final outFile = File('qa/voice-mech/out/live_long.json');
      final out = outFile.existsSync()
          ? jsonDecode(outFile.readAsStringSync()) as Map<String, dynamic>
          : <String, dynamic>{};
      var spentNow = 0.0;
      double flashUsd(int i, int o) => ApiPricing.calculateChatCost(AppConstants.geminiFlash, i, o);
      out['case'] = {
        'name': _long,
        'meeting': c['meeting'],
        'window_start_s': c['window_start'],
        'duration_s': duration,
        'speech_seconds_per_person': c['speech_seconds_per_person'],
        'clip_seconds': {
          for (final e in profiles.entries) e.key: [for (final x in e.value as List) x['dur']],
        },
        'gt_words': [for (final g in c['gt'] as List) ...VoiceNameVote.tokens(g['text'] as String)].length,
      };

      // The speech model alone (and, cached, under every mode).
      final speech = _CachedTranscribe(gemini, File('$_cache/dart_long_transcribe.json'));

      if (modes.contains('full')) {
        _FlashRun? run;
        final client = GeminiVoiceNamesClient(
          speech,
          people,
          askNames: (piece) async {
            run = await _flash(gemini, people, clips, piece, File('$_cache/dart_long_flash_full_$tag.json'));
            if (run!.answer == null) throw StateError(run!.error ?? 'failed');
            return run!.answer!;
          },
        );
        final sw = Stopwatch()..start();
        final r = await client.transcribe(rec);
        final wall = sw.elapsedMilliseconds / 1000;
        final s = _scoreWords(c, r.segments, (label) => byId[label]);
        final a = run!.answer;
        if (speech.fresh) spentNow += transcribeUsd;
        if (run!.fresh && a != null) spentNow += flashUsd(a.inputTokens, a.outputTokens);
        out['full_$tag'] = {
          ...s,
          'labels': {for (final seg in r.segments) seg.speaker: byId[seg.speaker] ?? seg.speaker},
          'flash_failed': client.namesFailures,
          'flash_error': run!.error,
          'flash_seconds': run!.seconds,
          'transcribe_seconds': speech.seconds,
          'wall_seconds_this_run': wall,
          'flash_tokens': a == null ? null : [a.inputTokens, a.outputTokens],
          'flash_usd': a == null ? 0 : flashUsd(a.inputTokens, a.outputTokens),
          'transcribe_usd': transcribeUsd,
          if (a != null) 'flash_direct': _scoreFlashTurns(c, a.turns, nameOf),
          if (a != null) 'label_only': _scoreLabelOnly(c, speech.raw!, a.turns, idOf, byId),
        };
        // ignore: avoid_print
        print(
          'full ($tag): right ${s['right']} / wrong ${s['wrong']} / unnamed ${s['unnamed']} (aligned ${s['aligned_pct']}%) '
          '${a == null ? '' : 'label only ${_rwu(_scoreLabelOnly(c, speech.raw!, a.turns, idOf, byId))} '}'
          'flash ${run!.seconds}s transcribe ${speech.seconds}s tokens ${a?.inputTokens}/${a?.outputTokens} '
          'error ${run!.error}',
        );
      }

      final raw = await speech.transcribe(rec);
      if (speech.fresh && !modes.contains('full')) spentNow += transcribeUsd;
      // Diarization ceiling: each Transcribe label → the person most of its
      // aligned words belong to.
      final conf = <String, Map<String, int>>{};
      _scoreWords(c, raw.segments, (label) => label, confusion: conf);
      final perLabel = <String, Map<String, int>>{};
      conf.forEach(
        (person, row) => row.forEach((label, n) {
          if (label == '-') return;
          final d = perLabel.putIfAbsent(label, () => {});
          d[person] = (d[person] ?? 0) + n;
        }),
      );
      final oracle = {
        for (final e in perLabel.entries) e.key: e.value.entries.reduce((x, y) => y.value > x.value ? y : x).key,
      };
      final base = _scoreWords(c, raw.segments, (label) => oracle[label]);
      out['transcribe_only_best_map'] = {
        ...base,
        'map': oracle,
        'label_words': perLabel,
        'transcribe_seconds': speech.seconds,
        'segments': raw.segments.length,
      };
      // ignore: avoid_print
      print(
        'transcribe alone, best map $oracle: right ${base['right']} / wrong ${base['wrong']} / unnamed ${base['unnamed']}',
      );

      if (modes.contains('windows')) {
        final tmp = Directory.systemTemp.createTempSync('holo_long_');
        final starts = [for (var st = 0; st < duration; st += _windowSec) st];
        final sw = Stopwatch()..start();
        final runs = await Future.wait([
          for (final st in starts)
            () async {
              final piece = '${tmp.path}/w$st.m4a';
              final cache = File('$_cache/dart_long_flash_w${_windowSec}_${st}_$tag.json');
              if (!cache.existsSync()) {
                final p = await Process.run('ffmpeg', [
                  '-y', '-loglevel', 'error', '-ss', '$st', '-t', '$_windowSec', '-i', rec, //
                  '-ac', '1', '-c:a', 'aac', '-b:a', '128k', piece,
                ]);
                if (p.exitCode != 0) throw StateError('ffmpeg: ${p.stderr}');
              }
              return _flash(gemini, people, clips, piece, cache);
            }(),
        ]);
        final wall = sw.elapsedMilliseconds / 1000;
        tmp.deleteSync(recursive: true);
        final turns = [for (final r in runs) ...?r.answer?.turns];
        final inTok = runs.fold(0, (a, r) => a + (r.answer?.inputTokens ?? 0));
        final outTok = runs.fold(0, (a, r) => a + (r.answer?.outputTokens ?? 0));
        for (final r in runs) {
          if (r.fresh && r.answer != null) spentNow += flashUsd(r.answer!.inputTokens, r.answer!.outputTokens);
        }
        final mapping = VoiceNameVote.labelsFor(raw.segments, turns, idOf);
        final speakers = VoiceNameVote.speakersFor(raw.segments, turns, idOf);
        final named = [
          for (final (i, x) in raw.segments.indexed)
            TranscriptionSegment(speaker: speakers[i], start: x.start, end: x.end, text: x.text),
        ];
        final s = _scoreWords(c, named, (label) => byId[label]);
        out['windows_${_windowSec}s_$tag'] = {
          ...s,
          'label_only': _scoreLabelOnly(c, raw, turns, idOf, byId),
          'labels': {for (final e in mapping.entries) e.key: byId[e.value] ?? e.value},
          'flash_failed': runs.where((r) => r.answer == null).length,
          'flash_errors': [for (final r in runs) r.error],
          'flash_seconds_each': [for (final r in runs) r.seconds],
          'flash_wall_seconds_this_run': wall,
          'flash_tokens': [inTok, outTok],
          'flash_tokens_each': [
            for (final r in runs) [r.answer?.inputTokens, r.answer?.outputTokens],
          ],
          'flash_usd': flashUsd(inTok, outTok),
          'flash_direct': _scoreFlashTurns(c, turns, nameOf),
        };
        // ignore: avoid_print
        print(
          'windows ($tag): right ${s['right']} / wrong ${s['wrong']} / unnamed ${s['unnamed']} labels $mapping '
          'flash ${[for (final r in runs) r.seconds]}s tokens $inTok/$outTok errors ${[for (final r in runs) r.error]}',
        );
      }
      out['spent_this_run_usd'] = spentNow;
      out['spent_total_usd'] = ((out['spent_total_usd'] as num?) ?? 0) + spentNow;
      outFile.writeAsStringSync(const JsonEncoder.withIndent(' ').convert(out));
      // ignore: avoid_print
      print('spent this run ≈ \$${spentNow.toStringAsFixed(4)}');
    },
    skip: skip ?? (_longModes.isEmpty ? 'live long: pass --dart-define=HOLO_LIVE_LONG=full,windows' : null),
    timeout: const Timeout(Duration(minutes: 30)),
  );
}
