// Live end-to-end check for cross-chunk speaker linking. Skipped unless
// HOLO_LIVE=1 (it spends real money: a few gpt-6-luna calls).
//
//   HOLO_LIVE=1 flutter test test/speaker_linker_live_test.dart
//   (HOLO_SPK_DIR=<dir> scores another clip; default: <system temp>/holo-spkexp2)
//
// Inputs come from a capture script that isn't in this repo (provider replies
// for each chunk of a ~12 min, 3-speaker `say` clip) plus a truth.json.
// It reports, per path, how many ground-truth turns carry a consistent global
// label: baseline (today's merge), OpenAI references, Meta + SpeakerLinker.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/api/transcription_client.dart';
import 'package:vesper/features/transcription/services/speaker_linker.dart';

final _dir = Platform.environment['HOLO_SPK_DIR'] ??
    '${Directory.systemTemp.path}/holo-spkexp2';
const _env = '.env';

Map<String, dynamic> _json(String name) =>
    jsonDecode(File('$_dir/$name.json').readAsStringSync()) as Map<String, dynamic>;

TranscriptionResult _openai(Map<String, dynamic> d) => TranscriptionResult(
      fullText: d['text'] as String? ?? '',
      segments: [
        for (final s in d['segments'] as List)
          TranscriptionSegment(
            speaker: s['speaker'] as String,
            start: (s['start'] as num).toDouble(),
            end: (s['end'] as num).toDouble(),
            text: s['text'] as String,
          ),
      ],
    );

TranscriptionResult _meta(Map<String, dynamic> d) => TranscriptionResult(
      fullText: d['transcript'] as String? ?? '',
      segments: [
        for (final t in d['turns'] as List)
          if ((t['transcript'] as String).trim().isNotEmpty)
            TranscriptionSegment(
              speaker: t['speaker'] as String? ?? 'Unknown',
              start: (t['startMs'] as num) / 1000,
              end: (t['endMs'] as num) / 1000,
              text: t['transcript'] as String,
            ),
      ],
    );

/// Shifts chunk-local times by the chunk start (what `_mergeResults` does).
List<TranscriptionSegment> _merge(List<TranscriptionResult> chunks, int chunkSec) => [
      for (var i = 0; i < chunks.length; i++)
        for (final s in chunks[i].segments)
          TranscriptionSegment(
            speaker: s.speaker,
            start: s.start + i * chunkSec,
            end: s.end + i * chunkSec,
            text: s.text,
          ),
    ];

/// Fraction of truth turns whose label is consistent with the single
/// best global label for that person (i.e. one person ↔ one letter). A
/// turn counts as correct when the merged label at its midpoint equals the
/// majority label of that person over the whole recording.
({double accuracy, int total, Map<String, String> majority, List<String> wrongAt}) _score(
    List<TranscriptionSegment> merged, List<dynamic> truth) {
  String? labelAt(double t) {
    TranscriptionSegment? best;
    for (final s in merged) {
      if (s.start - 0.3 <= t && t <= s.end + 0.3) {
        best = s;
        break;
      }
    }
    return best?.speaker;
  }

  final votes = <String, Map<String, int>>{};
  final perTurn = <(String person, String? label, double t)>[];
  for (final turn in truth) {
    final person = turn['speaker'] as String;
    final t = ((turn['start'] as num) + (turn['end'] as num)) / 2;
    final label = labelAt(t.toDouble());
    perTurn.add((person, label, t.toDouble()));
    if (label != null && label != 'Unknown') {
      votes.putIfAbsent(person, () => {});
      votes[person]![label] = (votes[person]![label] ?? 0) + 1;
    }
  }
  final majority = <String, String>{};
  for (final e in votes.entries) {
    majority[e.key] = (e.value.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
  }
  // Two people sharing a majority letter means the merge collapsed them.
  var correct = 0;
  final wrongAt = <String>[];
  for (final (person, label, t) in perTurn) {
    final ok = label != null && majority[person] == label && majority.values.where((v) => v == label).length == 1;
    if (ok) {
      correct++;
    } else {
      wrongAt.add('${t.toStringAsFixed(0)}s $person→${label ?? '-'}');
    }
  }
  return (accuracy: correct / perTurn.length, total: perTurn.length, majority: majority, wrongAt: wrongAt);
}

Future<({String text, int inputTokens, int outputTokens})> _luna(String prompt) async {
  final key = File(_env)
      .readAsLinesSync()
      .firstWhere((l) => l.startsWith('OPENAI_API_KEY='))
      .substring('OPENAI_API_KEY='.length)
      .trim();
  final client = HttpClient();
  final req = await client.postUrl(Uri.parse('https://api.openai.com/v1/chat/completions'));
  req.headers.set('Authorization', 'Bearer $key');
  req.headers.contentType = ContentType.json;
  req.write(jsonEncode({
    'model': 'gpt-6-luna',
    'messages': [
      {'role': 'user', 'content': prompt}
    ],
  }));
  final res = await req.close();
  final body = jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, dynamic>;
  client.close();
  if (body['error'] != null) throw Exception(body['error']);
  final usage = body['usage'] as Map<String, dynamic>? ?? {};
  final text = (body['choices'] as List).first['message']['content'] as String;
  // Raw replies, to check the cues the model quoted.
  File('$_dir/linker_replies.txt').writeAsStringSync('$text\n---\n', mode: FileMode.append);
  return (
    text: text,
    inputTokens: (usage['prompt_tokens'] as num?)?.toInt() ?? 0,
    outputTokens: (usage['completion_tokens'] as num?)?.toInt() ?? 0,
  );
}

void main() {
  final live = Platform.environment['HOLO_LIVE'] == '1' && File('$_dir/truth.json').existsSync();

  test('cross-chunk speaker accuracy on the 12-minute clip', () async {
    if (!live) {
      markTestSkipped('set HOLO_LIVE=1 and put the captured replies in HOLO_SPK_DIR first');
      return;
    }
    final truth = _json('truth')['turns'] as List;
    final report = StringBuffer('\n=== Live speaker-link report ===\n');

    // --- OpenAI path -------------------------------------------------------
    final oaiPlain = <TranscriptionResult>[];
    for (var i = 0; File('$_dir/oai_plain_c$i.json').existsSync(); i++) {
      oaiPlain.add(_openai(_json('oai_plain_c$i')));
    }
    final baseline = _score(_merge(oaiPlain, 300), truth);
    report.writeln('OpenAI, today (no fix), ${oaiPlain.length} chunks: '
        '${(baseline.accuracy * 100).toStringAsFixed(1)}% of ${baseline.total} turns consistent; majority ${baseline.majority}');
    if (baseline.wrongAt.isNotEmpty) report.writeln('  wrong: ${baseline.wrongAt.take(12).join(', ')}${baseline.wrongAt.length > 12 ? ' …' : ''}');

    if (File('$_dir/oai_refs_c1.json').existsSync()) {
      final withRefs = [oaiPlain.first];
      for (var i = 1; File('$_dir/oai_refs_c$i.json').existsSync(); i++) {
        withRefs.add(_openai(_json('oai_refs_c$i')));
      }
      final refs = _score(_merge(withRefs, 300), truth);
      report.writeln('OpenAI, references (two-wave): '
          '${(refs.accuracy * 100).toStringAsFixed(1)}% consistent; majority ${refs.majority}');
      if (refs.wrongAt.isNotEmpty) report.writeln('  wrong: ${refs.wrongAt.take(12).join(', ')}${refs.wrongAt.length > 12 ? ' …' : ''}');
    }

    // Linker on the OpenAI plain chunks too (what happens with >4 speakers).
    final linker = SpeakerLinker(model: 'gpt-6-luna', send: _luna);
    final oaiLinked = await linker.link(oaiPlain, chunkSeconds: 300);
    final oaiL = _score(_merge(oaiLinked.chunks, 300), truth);
    report.writeln('OpenAI, SpeakerLinker only: ${(oaiL.accuracy * 100).toStringAsFixed(1)}% consistent; '
        'boundaries ${oaiLinked.links.boundaries.map((b) => '${b.startSec.toInt()}s ${b.mapping} conf ${b.confidence}${b.uncertain ? ' UNCERTAIN' : ''}').join(' | ')}; '
        'tokens ${oaiLinked.inputTokens}/${oaiLinked.outputTokens}');

    // --- Meta path ---------------------------------------------------------
    final metaPlain = <TranscriptionResult>[];
    for (var i = 0; File('$_dir/meta_plain_c$i.json').existsSync(); i++) {
      metaPlain.add(_meta(_json('meta_plain_c$i')));
    }
    if (metaPlain.isNotEmpty) {
      final mBase = _score(_merge(metaPlain, 540), truth);
      report.writeln('Meta, today (no fix), ${metaPlain.length} chunks: '
          '${(mBase.accuracy * 100).toStringAsFixed(1)}% consistent; majority ${mBase.majority}');
      final linked = await linker.link(metaPlain, chunkSeconds: 540);
      final mL = _score(_merge(linked.chunks, 540), truth);
      report.writeln('Meta + SpeakerLinker: ${(mL.accuracy * 100).toStringAsFixed(1)}% consistent; '
          'boundaries ${linked.links.boundaries.map((b) => '${b.startSec.toInt()}s ${b.mapping} conf ${b.confidence}${b.uncertain ? ' UNCERTAIN' : ''}  "${b.evidence}"').join(' | ')}; '
          'unlinked ${linked.links.unlinked}; tokens ${linked.inputTokens}/${linked.outputTokens}');
      if (mL.wrongAt.isNotEmpty) report.writeln('  wrong: ${mL.wrongAt.take(12).join(', ')}${mL.wrongAt.length > 12 ? ' …' : ''}');
    }

    // ignore: avoid_print
    print(report);
    File('$_dir/report.txt').writeAsStringSync(report.toString());
  }, timeout: const Timeout(Duration(minutes: 5)));
}
