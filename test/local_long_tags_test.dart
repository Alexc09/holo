// Local tags in 1.1.9 (plan R1, R4–R9, R12–R14):
// - LFM2.5 1.2B still gets its 1.1.8 requests byte for byte (golden captured
//   from the 1.1.8 code before the change).
// - The part cutter and part times equal the Python cutter the model was
//   fine-tuned with, the vote equals its vote merge (cases made by Python:
//   test/fixtures/local_parts_parity.json).
// - The fine-tuned Qwen never gets "gist off + a language" (R12) nor a long
//   no-list request without a gist (R9); the gist is dropped from the answer.
// - LFM votes; Qwen merges and votes when the merge reply can't be read.
// - Stop ends the job, nothing comes back; progress counts the parts (the
//   merge is "combining", not a part); a failed merge request votes the parts.
// - No request passes the window for other scripts (R14).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/text_model_client.dart';
import 'package:holo/core/config/app_tuning.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/local_llm_channel.dart';
import 'package:holo/core/services/local_text_parts.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/settings/providers/settings_state.dart';
import 'package:holo/features/transcription/services/local_long_tags.dart';
import 'package:holo/features/transcription/services/tag_service.dart';

import 'support/phone_lfm_tag_cases.dart';

class _Recorder {
  _Recorder([this.reply = _reply]);
  final String Function(int i, String prompt) reply;
  final requests = <TextRequest>[];
  static String _reply(int i, String prompt) => '{"tags": ["budget"], "gist": "Sarah moves the launch"}';

  Future<TextReply> call(TextRequest r, LocalJobStop? stop) async {
    requests.add(r);
    final user = r.messages.single['content']!;
    return (
      text: reply(requests.length - 1, user),
      inputTokens: 2,
      outputTokens: 1,
      billedModel: r.model,
      cacheWriteTokens: 0,
      cacheReadTokens: 0,
    );
  }

  List<String> get users => [for (final r in requests) r.messages.single['content']!];
}

/// A transcript of about [lines] × 20 estimate tokens.
String _talk(int lines) => List.generate(
  lines,
  (i) => '${['Sarah', 'Mike'][i % 2]}: We went over the launch budget, item $i, and agreed on the next step.',
).join('\n');

void main() {
  final parity = jsonDecode(File('test/fixtures/local_parts_parity.json').readAsStringSync()) as Map<String, dynamic>;
  final lock = jsonDecode(File('test/fixtures/phone_prompt_lock.json').readAsStringSync()) as Map<String, dynamic>;
  const noFactors = <String, double>{};

  group('LFM2.5 1.2B keeps its 1.1.8 requests', () {
    final golden =
        jsonDecode(File('test/fixtures/phone_lfm_tag_requests.golden.json').readAsStringSync()) as Map<String, dynamic>;
    final cases = lfmTagCases();
    test('every golden case is built', () => expect(cases.map((c) => c.id).toSet(), golden.keys.toSet()));
    for (final c in cases) {
      test(c.id, () async {
        final rec = _Recorder();
        await TagService(localCall: rec.call).generateTags(
          c.text,
          model: AppConstants.tagModelLocal,
          allowedTags: c.allowedTags,
          customPrompt: c.customPrompt,
          allowAiSuggestedTags: c.allowNew,
          summary: c.summary,
          withGist: c.withGist,
          language: c.language,
        );
        final want = golden[c.id] as Map<String, dynamic>;
        expect(rec.requests, hasLength(1));
        expect(rec.requests.single.system, want['system']);
        expect(rec.users.single, want['user']);
      });
    }
  });

  group('parts equal the Python cutter and part times of the fine-tune', () {
    final recordings = (lock['recordings'] as Map).cast<String, Map<String, dynamic>>();
    for (final c in (parity['split'] as List).cast<Map<String, dynamic>>()) {
      test(c['name'] as String, () {
        final text = c['text'] as String? ?? recordings[(c['name'] as String).split(' ')[1]]!['transcript'] as String;
        final runes = text.runes.toList();
        final got = localPartsWithTimes(
          text,
          c['duration_ms'] as int,
          maxTokens: c['max_tokens'] as int,
          factors: noFactors,
        );
        final want = (c['parts'] as List).cast<List>();
        expect(got.length, want.length, reason: 'part count');
        for (var i = 0; i < want.length; i++) {
          final [a, b, start, end] = want[i];
          expect(got[i].text, String.fromCharCodes(runes, a as int, b as int), reason: 'part ${i + 1} text');
          expect((got[i].startMs, got[i].endMs), (start, end), reason: 'part ${i + 1} times');
        }
        expect(splitLocalParts(text, maxTokens: c['max_tokens'] as int, factors: noFactors), [
          for (final p in got) p.text,
        ]);
      });
    }
    test('times read m:ss, or h:mm:ss from an hour', () {
      expect(localPartClock(0), '0:00');
      expect(localPartClock(524489), '8:44');
      expect(localPartClock(3599999), '59:59');
      expect(localPartClock(3900000), '1:05:00');
    });
  });

  group('the vote equals vote_merge', () {
    for (final (i, c) in (parity['vote'] as List).cast<Map<String, dynamic>>().indexed) {
      test('case $i', () {
        final parts = [
          for (final p in (c['parts'] as List).cast<List>())
            (tags: (p[0] as List).cast<String>(), gist: p[1] as String?),
        ];
        final r = localVoteMerge(parts, (c['est'] as List).cast<int>());
        expect(r.tags, c['tags']);
        expect(r.gist, c['gist']);
      });
    }
  });

  group('the fine-tuned model only gets trained combinations', () {
    test('R12: gist off with a language picked asks with the gist and drops it', () async {
      final rec = _Recorder();
      final r = await TagService(localCall: rec.call).generateTags(
        'Sarah: The launch moves to March.',
        model: AppConstants.tagModelQwen,
        allowedTags: const ['budget'],
        customPrompt: SettingsState.defaultTagPrompt,
        language: 'French',
      );
      expect(rec.users.single, contains('Also write a gist of this recording'));
      expect(rec.users.single, contains('Write it in French.'));
      expect(r.tags, ['budget']);
      expect(r.gist, isNull);
    });

    test('R12 is Qwen only: LFM keeps gist off', () async {
      final rec = _Recorder();
      await TagService(localCall: rec.call).generateTags(
        'Sarah: The launch moves to March.',
        model: AppConstants.tagModelLocal,
        allowedTags: const ['budget'],
        language: 'French',
      );
      expect(rec.users.single, isNot(contains('gist')));
    });

    test('a short no-list request with gist off and no language stays as it is (trained)', () async {
      final rec = _Recorder();
      await TagService(
        localCall: rec.call,
      ).generateTags('Sarah: The launch moves to March.', model: AppConstants.tagModelQwen, allowAiSuggestedTags: true);
      expect(rec.users.single, isNot(contains('gist')));
    });

    test('R9: a long no-list request asks parts and merge for the gist and drops it', () async {
      final rec = _Recorder((i, p) => '{"tags": ["budget"], "gist": "Part $i"}');
      final r = await TagService(localCall: rec.call).generateTags(
        _talk(400),
        model: AppConstants.tagModelQwen,
        allowAiSuggestedTags: true,
        recordingLength: const Duration(hours: 1),
      );
      expect(rec.users.length, greaterThan(2));
      expect(rec.users.every((u) => u.contains('Also write a gist of')), isTrue);
      expect(rec.users.last, startsWith('Here are notes on each part'));
      expect(r.gist, isNull);
      expect(r.tags, ['budget']);
    });
  });

  // The fine-tuned model now and then adds a tag that isn't on the list
  // under 'list tags only' (3 of 132 such requests in its new-language test):
  // with 'Let AI suggest new tags' off, every phone path keeps list tags only.
  group('list tags only drops tags off the list', () {
    String offList(int i, String p) => '{"tags": ["budget", "marketing"], "gist": "Sarah moves the launch"}';
    final cases = <(String, String, String, Duration?)>[
      ('Qwen, short', AppConstants.tagModelQwen, 'Sarah: The launch moves to March.', null),
      ('Qwen, parts + merge', AppConstants.tagModelQwen, _talk(400), const Duration(minutes: 50)),
      ('LFM, parts + vote', AppConstants.tagModelLocal, _talk(400), const Duration(minutes: 50)),
    ];
    for (final (name, model, text, length) in cases) {
      test(name, () async {
        final rec = _Recorder(offList);
        final r = await TagService(localCall: rec.call).generateTags(
          text,
          model: model,
          allowedTags: const ['budget', 'hiring'],
          withGist: true,
          recordingLength: length,
        );
        expect(r.tags, ['budget']);
      });
    }
  });

  group('long recordings', () {
    test('Qwen: parts, then the merge; its gist is the answer; progress counts the parts', () async {
      final rec = _Recorder(
        (i, p) => p.startsWith('Here are notes')
            ? '{"tags": ["launch", "budget"], "gist": "Sarah and Mike settle the launch budget"}'
            : '{"tags": ["budget"], "gist": "Part $i"}',
      );
      final progress = <(int, int)>[];
      final r = await TagService(localCall: rec.call).generateTags(
        _talk(400),
        model: AppConstants.tagModelQwen,
        allowAiSuggestedTags: true,
        withGist: true,
        recordingLength: const Duration(minutes: 50),
        onProgress: (d, t) => progress.add((d, t)),
      );
      final parts = splitLocalParts(_talk(400));
      expect(parts.length, greaterThan(1));
      expect(rec.users, hasLength(parts.length + 1));
      expect(rec.users.first, startsWith('Transcript:\n${parts.first}\n\n'));
      expect(rec.users.last, contains('Part 1 (0:00–'));
      expect(rec.users.last, contains('| gist: Part 0'));
      expect(r.tags, ['launch', 'budget']);
      expect(r.gist, 'Sarah and Mike settle the launch budget');
      // "Tagging part n of N" counts the parts; (N, N) while they are combined.
      expect(progress.first, (0, parts.length));
      expect(progress.last, (parts.length, parts.length));
      expect(progress.map((p) => p.$2).toSet(), {parts.length});
      expect(r.inputTokens, 2 * (parts.length + 1));
    });

    test('Qwen: a merge reply that cannot be read falls back to the vote', () async {
      final rec = _Recorder(
        (i, p) => p.startsWith('Here are notes') ? 'Sorry, no.' : '{"tags": ["budget", "plan $i"], "gist": "Part $i"}',
      );
      final r = await TagService(
        localCall: rec.call,
      ).generateTags(_talk(400), model: AppConstants.tagModelQwen, allowAiSuggestedTags: true, withGist: true);
      expect(r.tags.first, 'budget');
      expect(r.gist, startsWith('Part '));
    });

    test('Qwen: a merge request that fails (say over the window) votes the parts, gist by the vote rule', () async {
      final rec = _Recorder((i, p) {
        if (p.startsWith('Here are notes')) {
          throw const LocalLlmException(LocalLlmException.failedMessage, detail: 'prompt too long');
        }
        return i == 0 ? '{"tags": ["budget", "trip"], "gist": "First part"}' : '{"tags": ["budget"], "gist": "Later part $i"}';
      });
      final text = _talk(400);
      final r = await TagService(
        localCall: rec.call,
      ).generateTags(text, model: AppConstants.tagModelQwen, allowAiSuggestedTags: true, withGist: true);
      expect(rec.users.last, startsWith('Here are notes'), reason: 'the merge was asked');
      final parts = splitLocalParts(text);
      final vote = localVoteMerge([
        for (var i = 0; i < parts.length; i++)
          (tags: i == 0 ? ['budget', 'trip'] : ['budget'], gist: i == 0 ? 'First part' : 'Later part $i'),
      ], [for (final p in parts) localTokenEstimate(p)]);
      expect(r.tags, vote.tags);
      expect(r.gist, vote.gist);
    });

    test('Qwen: a Stop during the merge request still ends the job', () async {
      final rec = _Recorder((i, p) {
        if (p.startsWith('Here are notes')) throw const LocalLlmCancelled();
        return '{"tags": ["budget"], "gist": "Part $i"}';
      });
      await expectLater(
        TagService(localCall: rec.call)
            .generateTags(_talk(400), model: AppConstants.tagModelQwen, allowAiSuggestedTags: true, withGist: true),
        throwsA(isA<LocalLlmCancelled>()),
      );
    });

    test('LFM: parts and a vote, no merge request', () async {
      final rec = _Recorder(
        (i, p) => i == 0 ? '{"tags": ["budget", "trip"], "gist": "First"}' : '{"tags": ["budget"], "gist": "Later"}',
      );
      final r = await TagService(
        localCall: rec.call,
      ).generateTags(_talk(400), model: AppConstants.tagModelLocal, allowAiSuggestedTags: true, withGist: true);
      expect(rec.users, hasLength(splitLocalParts(_talk(400)).length));
      expect(rec.users.any((u) => u.startsWith('Here are notes')), isFalse);
      expect(r.tags, contains('budget'));
      expect(r.gist, isNotNull);
    });

    test('a summary is never cut into parts: its excerpt is one request', () async {
      final rec = _Recorder();
      await TagService(
        localCall: rec.call,
      ).generateTags(_talk(400), summary: _talk(400), model: AppConstants.tagModelQwen, allowAiSuggestedTags: true);
      expect(rec.users, hasLength(1));
      expect(rec.users.single, startsWith('Summary:\n'));
    });

    test('Stop ends the job: no more requests, and it throws', () async {
      final stop = LocalJobStop();
      late _Recorder rec;
      rec = _Recorder((i, p) {
        if (i == 1) stop.stop();
        return '["budget"]';
      });
      await expectLater(
        TagService(
          localCall: rec.call,
        ).generateTags(_talk(400), model: AppConstants.tagModelQwen, allowAiSuggestedTags: true, stop: stop),
        throwsA(isA<LocalLlmCancelled>()),
      );
      expect(rec.requests, hasLength(2));
    });
  });

  group('R13 and R14', () {
    test('localTagText joins segments like the phone (no space between CJK pieces)', () {
      TranscriptSegment seg(int i, String t) => TranscriptSegment(
        id: i,
        transcriptId: 't',
        speakerId: 's',
        speakerLabel: 'S',
        startMs: i,
        endMs: i + 1,
        segmentText: t,
        orderIndex: i,
      );
      expect(localTagText([seg(0, '我们开会。'), seg(1, '好的'), seg(2, 'OK then'), seg(3, ',')]), '我们开会。好的 OK then,');
    });

    test('Latin, Chinese, Japanese and Korean text count exactly as before', () {
      expect(localTokenEstimate('abcd' * 10), 10);
      expect(localTokenEstimate('abcde'), 2);
      expect(localTokenEstimate('我们下周'), 4);
      expect(localTokenEstimate('회의 来週 Sarah'), 4 + 2);
      expect(localTokenEstimate('Мы обсудили', factors: noFactors), 3);
    });

    test('other scripts count with their factor, so no excerpt or part passes the window', () {
      final factors = appTuning.phoneAi.llm.scriptTokenFactors;
      expect(factors['devanagari'], greaterThan(1));
      const hindi = 'हमने अगली तिमाही के बजट पर चर्चा की और लॉन्च को मार्च तक टालने का फैसला किया। ';
      final text = List.generate(800, (i) => 'Sarah: $hindi').join('\n');
      final budget = appTuning.phoneAi.llm.inputTokens;
      // Plain quarter-token counting would let ~1.8 times as much Hindi in.
      expect(localTokenEstimate(text), greaterThan(localTokenEstimate(text, factors: noFactors)));
      final excerpt = localExcerpt(text);
      expect(localTokenEstimate(excerpt), lessThanOrEqualTo(budget));
      expect(localTokenEstimate(excerpt, factors: noFactors), lessThan(budget * 0.7));
      for (final p in splitLocalParts(text)) {
        expect(localTokenEstimate(p), lessThanOrEqualTo(budget));
      }
    });

    test('an excerpt that fits comes back unchanged and is never split', () {
      final text = _talk(400);
      final x = localExcerpt(text);
      expect(localExcerpt(x), x);
      expect(needsLocalParts(x), isFalse);
      expect(splitLocalParts(x), [x]);
      expect(needsLocalParts(text), isTrue);
    });
  });
}
