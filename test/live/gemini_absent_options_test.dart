// Investigation (2026-11-21, NOT committed): ways to stop Gemini Flash from
// naming a picked person who isn't in the recording. Re-asks Flash with a
// changed request over the cached Transcribe answers and votes with the
// app's VoiceNameVote; scores words right / wrong / unnamed.
//   flutter test --no-pub --tags live [--dart-define=HOLO_LIVE=1] test/live/gemini_absent_options_test.dart
// Without HOLO_LIVE only cached Flash answers are used.
// Variants: `conf` = the app's prompt plus a per-turn `match` (0–1) and
// "if unsure, Unknown"; `contrast` = two extra known people who are never in
// the recordings (Lauren F, Brian M, LibriSpeech), whose label means unnamed.
@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/gemini_client.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/features/transcription/services/gemini_voice_names_client.dart';
import 'package:holo/features/voices/services/voice_labels.dart';

const _live = String.fromEnvironment('HOLO_LIVE') != '';
const _dir = 'qa/voice-mech/absent';
const _cases = ['c4_only_laura', 'c4_only_rachel', 'c1_only_eric', 'c3_similar_ff', 'c4_absent_pick'];
const _contrast = {
  'Lauren': ['qa/voice-mech/data/c2_3p_mfm/profiles/Lauren_0.m4a', 'qa/voice-mech/data/c2_3p_mfm/profiles/Lauren_1.m4a'],
  'Brian': ['qa/voice-mech/data/c2_3p_mfm/profiles/Brian_0.m4a', 'qa/voice-mech/data/c2_3p_mfm/profiles/Brian_1.m4a'],
};

String _key() {
  for (final l in File('.env').readAsLinesSync()) {
    if (l.startsWith('GEMINI_API_KEY=')) return l.substring(15).trim().replaceAll('"', '');
  }
  return '';
}

TranscriptionResult _transcribe(String name) {
  final mine = File('$_dir/cache/gemini_${name}_r0.json');
  final j = mine.existsSync()
      ? (jsonDecode(mine.readAsStringSync()) as Map)['answer'] as Map<String, dynamic>
      : jsonDecode(File('qa/voice-mech/cache/dart_${name}_transcribe.json').readAsStringSync()) as Map<String, dynamic>;
  return TranscriptionResult(fullText: j['fullText'] as String, segments: [
    for (final x in (j['segments'] as List).cast<Map<String, dynamic>>())
      TranscriptionSegment(
          speaker: x['speaker'] as String,
          start: (x['start'] as num).toDouble(),
          end: (x['end'] as num).toDouble(),
          text: x['text'] as String),
  ]);
}

const _schemaConf = {
  'type': 'ARRAY',
  'items': {
    'type': 'OBJECT',
    'properties': {
      'speaker': {'type': 'STRING'},
      'match': {'type': 'NUMBER'},
      'start': {'type': 'NUMBER'},
      'end': {'type': 'NUMBER'},
      'text': {'type': 'STRING'},
    },
    'required': ['speaker', 'match', 'start', 'end', 'text'],
  },
};

const _schemaPlain = {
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
};

/// The app's prompt (GeminiVoiceNamesClient.buildParts), plus [extra].
List<Map<String, dynamic>> _parts(List<String> labels, List<List<Map<String, dynamic>>> clips, Map<String, dynamic> piece, String extra) => [
      {'text': 'Voice samples of known people. Each sample is one person speaking alone.'},
      for (var i = 0; i < labels.length; i++)
        for (var j = 0; j < clips[i].length; j++) ...[
          {'text': 'Voice sample ${j + 1} of ${labels[i]}:'},
          clips[i][j],
        ],
      {'text': 'The recording to transcribe:'},
      piece,
      {
        'text': 'Transcribe the recording verbatim in its original language(s), split into speaker turns (a new '
            'turn whenever the speaker changes). Label each turn with the person\'s label (${labels.join(', ')}) when '
            'the voice matches that person\'s samples. Anyone whose voice does not match a sample gets "Unknown 1", '
            '"Unknown 2" and so on. Not every known person necessarily speaks; never give a person\'s label to a voice that '
            'doesn\'t match its samples. start and end are seconds from the start of the recording (not counting '
            'the samples).$extra',
      },
    ];

Map<String, double> _score(Map<String, dynamic> c, List<TranscriptionSegment> segs, List<String?> names) {
  final picked = (c['picked'] as List).cast<String>().toSet();
  final gt = [...(c['gt'] as List).cast<Map<String, dynamic>>()]..sort((a, b) => (a['start'] as num).compareTo(b['start'] as num));
  final gw = <String>[], gs = <String>[];
  for (final g in gt) {
    for (final t in VoiceNameVote.tokens(g['text'] as String)) {
      gw.add(t);
      gs.add(g['speaker'] as String);
    }
  }
  final order = [for (var i = 0; i < segs.length; i++) i]..sort((a, b) => segs[a].start.compareTo(segs[b].start));
  final hw = <String>[], hn = <String?>[];
  for (final i in order) {
    for (final w in VoiceNameVote.tokens(segs[i].text)) {
      hw.add(w);
      hn.add(names[i]);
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
  var spend = 0.0;
  final out = <String, dynamic>{};

  tearDownAll(() {
    File('$_dir/out/gemini_options.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(out));
    // ignore: avoid_print
    print('spend this run ≈ \$${spend.toStringAsFixed(4)}');
  });

  for (final variant in ['conf', 'contrast']) {
    for (final name in _cases) {
      test('$variant $name', () async {
        final c = jsonDecode(File('$_dir/cases/$name.json').readAsStringSync()) as Map<String, dynamic>;
        final picked = (c['picked'] as List).cast<String>();
        final profiles = c['profiles'] as Map<String, dynamic>;
        final people = [
          for (final p in picked) (p, [for (final x in profiles[p] as List) x['path'] as String]),
          if (variant == 'contrast') for (final e in _contrast.entries) (e.key, e.value),
        ];
        final labels = [for (var i = 0; i < people.length; i++) GeminiVoiceNamesClient.labelFor(i)];
        final cache = File('$_dir/cache/flashvar_${variant}_$name.json');
        Map<String, dynamic> answer;
        if (cache.existsSync()) {
          answer = jsonDecode(cache.readAsStringSync()) as Map<String, dynamic>;
        } else {
          if (!_live) {
            markTestSkipped('no cached answer');
            return;
          }
          final gemini = GeminiClient(apiKey: _key());
          final clips = [
            for (final (_, paths) in people)
              [
                for (final path in paths)
                  {
                    'inline_data': {'mime_type': GeminiClient.mimeTypeFor(path), 'data': base64Encode(File(path).readAsBytesSync())},
                  },
              ],
          ];
          final extra = variant == 'conf'
              ? ' For every turn also give match: how sure you are, from 0 to 1, that the voice is the same person as '
                  'the samples of the label you gave (0 for an Unknown label). If you are not sure a voice is that person, '
                  'label it Unknown.'
              : '';
          final r = await gemini.withUploadedFile(c['audio'] as String, (uri, mime) => gemini.generateFromParts(
                _parts(labels, clips, {'file_data': {'mime_type': mime, 'file_uri': uri}}, extra),
                model: AppConstants.geminiFlash,
                generationConfig: {
                  'temperature': 0,
                  'responseMimeType': 'application/json',
                  'responseSchema': variant == 'conf' ? _schemaConf : _schemaPlain,
                },
              ));
          final usd = ApiPricing.calculateChatCost(AppConstants.geminiFlash, r.inputTokens, r.outputTokens);
          spend += usd;
          answer = {'turns': jsonDecode(r.text), 'input_tokens': r.inputTokens, 'output_tokens': r.outputTokens, 'usd': usd};
          cache.writeAsStringSync(const JsonEncoder.withIndent(' ').convert(answer));
        }
        final turns = (answer['turns'] as List).cast<Map<String, dynamic>>();
        final raw = _transcribe(name);
        final ids = {for (var i = 0; i < people.length; i++) labels[i]: 'id_${people[i].$1}'};
        String? nameOf(String speaker) {
          final id = VoiceLabels.profileOf(speaker);
          final n = id?.substring(3);
          return n == null || _contrast.containsKey(n) ? null : n;
        }

        final row = <String, Object>{};
        for (final t in variant == 'conf' ? [0.0, 0.5, 0.7, 0.8, 0.9] : [0.0]) {
          final named = [
            for (final x in turns)
              (
                speaker: (x['match'] as num? ?? 1) < t ? 'Unknown gated' : '${x['speaker']}',
                text: '${x['text']}',
              ),
          ];
          final speakers = VoiceNameVote.speakersFor(raw.segments, named, ids);
          row['t=$t'] = _score(c, raw.segments, [for (final s in speakers) nameOf(s)]);
        }
        final matchByLabel = <String, List<double>>{};
        for (final x in turns) {
          (matchByLabel['${x['speaker']}'] ??= []).add((x['match'] as num? ?? -1).toDouble());
        }
        row['labels'] = {for (final e in matchByLabel.entries) e.key: '${e.value.length} turns, match ${e.value.toSet().toList()..sort()}'};
        out['${variant}_$name'] = row;
        // ignore: avoid_print
        print('$variant $name $row');
      }, timeout: const Timeout(Duration(minutes: 5)));
    }
  }
}
