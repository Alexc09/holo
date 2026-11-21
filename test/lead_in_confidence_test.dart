// LeadInMapper's speaker-confidence gate on real Deepgram answers
// (test/fixtures/deepgram/absent_runs.json: live answers of 2026-11-21, one
// per case, words with speaker_confidence + lead-in spans + ground truth).
// Each answer goes through DeepgramClient.parseResponse and LeadInMapper as
// in the app, and is scored by words (right / wrong / unnamed, like
// test/live/voice_providers_live_test.dart). The same answer without
// confidences is the mapper before the gate.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/deepgram_client.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/features/transcription/services/gemini_voice_names_client.dart' show VoiceNameVote;
import 'package:holo/features/voices/services/lead_in_mapper.dart';
import 'package:holo/features/voices/services/voice_labels.dart';
import 'package:holo/features/voices/services/voice_lead_in.dart';

typedef _Score = ({double right, double wrong, double unnamed});

final _runs = ((jsonDecode(File('test/fixtures/deepgram/absent_runs.json').readAsStringSync()) as Map)['runs'] as List)
    .cast<Map<String, dynamic>>();

Map<String, dynamic> _run(String name) => _runs.firstWhere((r) => r['case'] == name);

TranscriptionResult _answer(Map<String, dynamic> run) => DeepgramClient.parseResponse({
      'results': {
        'channels': [
          {
            'alternatives': [
              {
                'transcript': [for (final w in run['words'] as List) w[0]].join(' '),
                'words': [
                  for (final w in (run['words'] as List).cast<List>())
                    {'punctuated_word': w[0], 'start': w[1], 'end': w[2], 'speaker': w[3], 'speaker_confidence': w[4]},
                ],
              },
            ],
          },
        ],
        'utterances': const [],
      },
    });

LeadInPlan _plan(Map<String, dynamic> run) {
  final index = <String, int>{};
  return LeadInPlan(
    spans: [
      for (final s in (run['spans'] as List).cast<List>())
        LeadInSpan(
          profileId: 'id_${s[0]}',
          clipIndex: index[s[0] as String] = (index[s[0]] ?? -1) + 1,
          start: (s[1] as num).toDouble(),
          end: (s[2] as num).toDouble(),
        ),
    ],
    seconds: (run['lead_in_s'] as num).toDouble(),
    sampleRate: 24000,
  );
}

TranscriptionResult _withoutConfidence(TranscriptionResult r) => TranscriptionResult(
      fullText: r.fullText,
      segments: [for (final s in r.segments) TranscriptionSegment(speaker: s.speaker, start: s.start, end: s.end, text: s.text)],
    );

/// Names the mapped transcript gives (pinned people only).
Set<String> _named(TranscriptionResult mapped) => {
      for (final s in mapped.segments)
        if (VoiceLabels.profileOf(s.speaker) case final id?) id.substring(3),
    };

_Score _score(Map<String, dynamic> run, TranscriptionResult mapped) {
  final picked = (run['picked'] as List).cast<String>().toSet();
  final gw = <String>[], gs = <String>[];
  for (final g in (run['gt'] as List).cast<List>()) {
    for (final t in VoiceNameVote.tokens(g[1] as String)) {
      gw.add(t);
      gs.add(g[0] as String);
    }
  }
  final hw = <String>[], hn = <String?>[];
  for (final s in [...mapped.segments]..sort((a, b) => a.start.compareTo(b.start))) {
    final id = VoiceLabels.profileOf(s.speaker);
    for (final w in VoiceNameVote.tokens(s.text)) {
      hw.add(w);
      hn.add(id?.substring(3));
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
  double pct(int v) => (1000 * v / aligned).round() / 10;
  return (right: pct(right), wrong: pct(wrong), unnamed: pct(unnamed));
}

void main() {
  ({_Score before, _Score after, Set<String> namedBefore, Set<String> namedAfter}) both(String name) {
    final run = _run(name);
    final answer = _answer(run), plan = _plan(run);
    final after = LeadInMapper.apply(answer, plan);
    final before = LeadInMapper.apply(_withoutConfidence(answer), plan);
    final r = (before: _score(run, before), after: _score(run, after), namedBefore: _named(before), namedAfter: _named(after));
    // ignore: avoid_print
    print('$name  before ${r.before} ${r.namedBefore}  after ${r.after} ${r.namedAfter}');
    return r;
  }

  test('fixture: Deepgram gives a speaker confidence on every segment', () {
    for (final run in _runs) {
      expect(_answer(run).segments.every((s) => s.speakerConfidence != null), isTrue, reason: run['case'] as String);
    }
  });

  test('without voices nothing changes: the confidences never move a turn, a speaker or a word', () {
    for (final run in _runs) {
      final stripped = {...run, 'words': [for (final w in (run['words'] as List).cast<List>()) [...w.take(4), null]]};
      final a = _answer(run), b = _answer(stripped);
      expect(b.segments.every((s) => s.speakerConfidence == null), isTrue);
      expect([for (final s in a.segments) (s.speaker, s.start, s.end, s.text, s.label)],
          [for (final s in b.segments) (s.speaker, s.start, s.end, s.text, s.label)],
          reason: run['case'] as String);
      expect(a.fullText, b.fullText);
    }
  });

  group('only absent people picked: Deepgram joins their clips to someone present', () {
    for (final name in [
      'dg_eric', 'c1_only_ryan', 'c4_only_eric', 'c4_only_laura', //
      'dg_eric_decoy', 'c1_only_ryan_decoy', 'c4_only_laura_decoy',
    ]) {
      test('$name: wrong names before, none after (100 / 0 / 0)', () {
        final r = both(name);
        if (!name.endsWith('_decoy') || name == 'c1_only_ryan_decoy') {
          expect(r.before.wrong, greaterThan(20), reason: 'the bug this gate is for');
        }
        expect(r.after, (right: 100.0, wrong: 0.0, unnamed: 0.0));
        expect(r.namedAfter, isEmpty);
      });
    }
  });

  test('the 0.65 join (decoy Nicole over Ashley in c1_only_ryan_decoy) stays unnamed', () {
    final r = both('c1_only_ryan_decoy');
    expect(r.namedBefore, containsAll(['Ryan', 'Nicole']));
    expect(r.namedAfter, isNot(contains('Nicole')));
  });

  group('people who are there keep their names', () {
    for (final name in ['c1_2p_mf', 'c3_similar_ff', 'c4_absent_pick', 'c6_ami_meeting', 'c1_only_eric', 'c4_only_rachel']) {
      test('$name: unchanged', () {
        final r = both(name);
        expect(r.after, r.before);
        expect(r.namedAfter, r.namedBefore);
      });
    }
    for (final (name, person) in [('c1_only_eric_decoy', 'Eric'), ('c4_only_rachel_decoy', 'Rachel')]) {
      test('$name: $person kept, no decoy named', () {
        final r = both(name);
        expect(r.namedAfter, {person});
        // At most a word slipped across a turn (c1_2p_mf has the same 0.3%).
        expect(r.after.wrong, lessThanOrEqualTo(0.5));
        expect(r.after.right, greaterThanOrEqualTo(r.before.right));
      });
    }
  });
}
