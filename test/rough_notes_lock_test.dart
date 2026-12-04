// Phone summaries send the fine-tuned local model its training requests byte
// for byte (plan P1): the summary cases of test/fixtures/phone_prompt_lock.json
// (real training rows, made-up recordings) run through rough_notes.dart's
// writeRoughNotes with the training answers as the model's replies, and every
// part request and the overview request must equal the training row's.
// Then R10: a part reply stopped by the output cap mid-point loses that
// point. No model runs.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/app_tuning.dart';
import 'package:holo/core/config/prompt_texts.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/features/local_ai/services/rough_notes.dart';

const _retrain = 'Phone prompts must match the fine-tune\'s training data; changing them needs a retrain.';

TranscriptSegment _seg(int i, Map<String, dynamic> s) => TranscriptSegment(
      id: i,
      transcriptId: 't',
      speakerId: s['speaker'] as String,
      speakerLabel: s['speaker'] as String,
      segmentText: s['text'] as String,
      startMs: s['start_ms'] as int,
      endMs: (s['start_ms'] as int) + 1000,
      orderIndex: i,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the summary requests equal the training rows', () {
    final fixture = jsonDecode(File('test/fixtures/phone_prompt_lock.json').readAsStringSync()) as Map<String, dynamic>;
    final cases = [
      for (final c in fixture['cases'] as List)
        if ((c as Map<String, dynamic>)['kind'] == 'summary') c,
    ];

    test('the fixture has summary cases', () => expect(cases, hasLength(greaterThanOrEqualTo(10))));

    for (final c in cases) {
      final row = c['row'] as Map<String, dynamic>;
      test('${c['combo']} (${row['slice']} ${row['id']})', () async {
        final segments = [
          for (final (i, s) in (c['segments'] as List).indexed) _seg(i, s as Map<String, dynamic>),
        ];
        final replies = (c['part_replies'] as List).cast<String>();
        final sent = <String>[];
        await writeRoughNotes(
          segments,
          language: c['language'] as String?,
          call: (prompt, maxOutputTokens) async {
            sent.add(prompt);
            return sent.length <= replies.length ? replies[sent.length - 1] : 'Overview: Done.\nGist: Done.';
          },
        );
        final partUsers = (c['part_users'] as List).cast<String>();
        expect(sent, hasLength(partUsers.length + 1));
        for (var i = 0; i < partUsers.length; i++) {
          expect(sent[i], partUsers[i], reason: 'part ${i + 1}. $_retrain');
        }
        expect(sent.last, c['overview_user'], reason: 'overview. $_retrain');
        expect(Prompts.phoneRoughNotesSystem.text, c['system'], reason: 'system. $_retrain');
      });
    }
  });

  group('a part reply cut off by the output cap (R10)', () {
    final cap = appTuning.phoneAi.roughNotes.partOutputTokens;
    // About 0.7 of the cap by estimateTokensLfm: near the cap.
    final long = List.filled((cap * 0.7 / 11).ceil(), 'Daniel will send Sarah the budget by Friday.').toList();

    test('a long reply whose last point stops mid-sentence loses that point', () {
      final points = [...long, 'Megan asked whether the venue'];
      final reply = points.map((p) => '- $p').join('\n');
      expect(dropUnfinishedLastPoint(points, reply, cap), long);
    });

    test('a long reply that ends a sentence keeps every point', () {
      for (final last in ['Megan booked the venue.', 'Was it booked?', 'Megan said "yes."', '梅根订了场地。', 'Megan **agreed**.']) {
        final points = [...long, last];
        expect(dropUnfinishedLastPoint(points, points.map((p) => '- $p').join('\n'), cap), points, reason: last);
      }
    });

    test('a short reply without a full stop is kept (it ended on its own)', () {
      const points = ['Daniel sends the budget', 'Sarah books the room'];
      expect(dropUnfinishedLastPoint(points, '- Daniel sends the budget\n- Sarah books the room', cap), points);
    });

    test('a lone point is kept even when cut', () {
      const reply = '- Megan asked whether the venue';
      expect(dropUnfinishedLastPoint(const ['Megan asked whether the venue'], reply, cap), ['Megan asked whether the venue']);
    });

    test('writeRoughNotes drops the cut point before the overview', () async {
      // 10 long points (near the cap) from a 10-minute part (up to
      // 10 points kept), the last one cut.
      final points = [
        for (var i = 1; i <= 9; i++)
          'Daniel will send Sarah budget item $i by Friday, after Mike checks the numbers with the venue, the caterer and the team in Denver.',
        'Emily will',
      ];
      final segments = [
        for (var i = 0; i < 20; i++)
          _seg(i, {'speaker': i.isEven ? 'Daniel' : 'Sarah', 'start_ms': i * 30000, 'text': 'We need budget item $i by Friday.'}),
      ];
      final reply = points.map((p) => '- $p').join('\n');
      expect(estimateTokensLfm(reply), greaterThan(cap * 0.6));
      final sent = <String>[];
      final notes = await writeRoughNotes(
        segments,
        call: (prompt, _) async {
          sent.add(prompt);
          return sent.length == 1 ? reply : 'Overview: Daniel and Sarah planned the budget.\nGist: Budget plan';
        },
      );
      expect(sent, hasLength(2));
      expect(notes.points, points.take(9).toList());
      expect(sent.last, isNot(contains('Emily will')));
    });
  });
}
