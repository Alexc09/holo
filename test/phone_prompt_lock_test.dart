// The local text model gets its training requests byte for byte (plan P2):
// every case of test/fixtures/phone_prompt_lock.json (real rows of the
// fine-tune's training data, made-up recordings) is rebuilt through holo's
// own Dart and must equal the row's system and user message.
// - whole: TagService.generateTags on the local Qwen pick.
// - part: the recording through generateTags; part n's request.
// - merge: the same, with the training's part replies as the model's
//   answers; the last request. Also: the app's parse of those replies gives
//   the training's part notes (R15).
// - summary: rough_notes.dart's writeRoughNotes with the fixture segments.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/text_model_client.dart';
import 'package:holo/core/config/prompt_texts.dart';
import 'package:holo/core/services/local_llm_channel.dart' show localExcerpt;
import 'package:holo/core/services/local_text_parts.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/local_ai/services/rough_notes.dart';
import 'package:holo/features/settings/providers/settings_state.dart';
import 'package:holo/features/transcription/services/tag_service.dart';

const _retrain = "Phone prompts must match the fine-tune's training data; changing them needs a retrain.";

/// "" when equal, else where they first differ.
String _diff(String got, String want) {
  if (got == want) return '';
  var i = 0;
  while (i < got.length && i < want.length && got[i] == want[i]) {
    i++;
  }
  String around(String s) => jsonEncode(s.substring(i, (i + 60).clamp(0, s.length)));
  return 'first difference at character $i (of ${got.length} sent, ${want.length} trained):\n'
      '  sent:    ${around(got)}\n  trained: ${around(want)}\n'
      '  before:  ${jsonEncode(want.substring((i - 40).clamp(0, i), i))}\n$_retrain';
}

void _same(String got, String want, String what) {
  final d = _diff(got, want);
  if (d.isNotEmpty) fail('$what: $d');
}

/// Records each local request and answers from [replies] (then '[]').
class _Recorder {
  _Recorder([this.replies = const []]);
  final List<String> replies;
  final requests = <TextRequest>[];

  Future<TextReply> call(TextRequest r, LocalJobStop? stop) async {
    requests.add(r);
    final i = requests.length - 1;
    return (
      text: i < replies.length ? replies[i] : '[]',
      inputTokens: 1,
      outputTokens: 1,
      billedModel: r.model,
      cacheWriteTokens: 0,
      cacheReadTokens: 0,
    );
  }

  String get system => requests.map((r) => r.system).toSet().single!;
  List<String> get users => [for (final r in requests) r.messages.single['content']!];
}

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
  final fixture = jsonDecode(File('test/fixtures/phone_prompt_lock.json').readAsStringSync()) as Map<String, dynamic>;
  final recordings = (fixture['recordings'] as Map).cast<String, Map<String, dynamic>>();
  final cases = (fixture['cases'] as List).cast<Map<String, dynamic>>();

  Future<_Recorder> tag(Map<String, dynamic> c, String text, {String? summary, List<String> replies = const []}) async {
    final rec = _Recorder(replies);
    final allowNew = c['allow_new'] as bool;
    await TagService(localCall: rec.call).generateTags(
      text,
      model: AppConstants.tagModelQwen,
      allowedTags: (c['allowed_tags'] as List).cast<String>(),
      customPrompt: allowNew ? SettingsState.defaultTagPromptWithSuggestions : SettingsState.defaultTagPrompt,
      allowAiSuggestedTags: allowNew,
      summary: summary,
      withGist: c['with_gist'] as bool,
      language: c['language'] as String?,
      recordingLength: c['recording'] == null
          ? null
          : Duration(milliseconds: recordings[c['recording']]!['duration_ms'] as int),
    );
    return rec;
  }

  test('the fixture has every kind', () {
    final kinds = cases.map((c) => c['kind']).toSet();
    expect(kinds, containsAll(['whole', 'part', 'merge', 'summary']));
    expect(cases.length, 90);
  });

  for (final c in cases) {
    final row = c['row'] as Map<String, dynamic>;
    final name = '${c['combo']} (${row['slice']} ${row['id']}${row['part'] == null ? '' : ' part ${row['part']}'})';
    switch (c['kind']) {
      case 'whole':
        test(name, () async {
          // A transcript too long for one request: training's whole rows
          // with the first-3,000 excerpt are what the gist backfill sends
          // (R8: it passes the excerpt, so the text is one request).
          final text = c['text'] as String;
          final rec = await tag(c, needsLocalParts(text) ? localExcerpt(text) : text, summary: c['summary'] as String?);
          expect(rec.requests, hasLength(1), reason: 'a whole recording is one request');
          _same(rec.system, c['system'] as String, 'system');
          _same(rec.users.single, c['user'] as String, 'user');
        });
      case 'part':
        test(name, () async {
          final rec = await tag(c, recordings[c['recording']]!['transcript'] as String);
          final parts = c['parts'] as int;
          final learned = rec.users.length == parts + 1;
          expect(learned, isTrue, reason: 'Qwen: $parts part requests, then the merge');
          _same(rec.system, c['system'] as String, 'system');
          _same(rec.users[(c['part'] as int) - 1], c['user'] as String, 'user');
        });
      case 'merge':
        test(name, () async {
          final replies = (c['part_replies'] as List).cast<String>();
          final rec = await tag(c, recordings[c['recording']]!['transcript'] as String, replies: replies);
          expect(rec.users, hasLength((c['parts'] as int) + 1));
          _same(rec.system, c['system'] as String, 'system');
          _same(rec.users.last, c['user'] as String, 'user');
          // R15: the app reads each part reply as training did.
          final notes = (c['part_notes'] as List).cast<Map<String, dynamic>>();
          final allowNew = c['allow_new'] as bool;
          for (var i = 0; i < replies.length; i++) {
            final r = TagService.parseTagReply(
              replies[i],
              allowedTags: allowNew ? null : (c['allowed_tags'] as List).cast<String>(),
              cutGist: false,
            );
            expect(r.tags, notes[i]['tags'], reason: 'part ${i + 1} tags');
            if (c['with_gist'] as bool) expect(r.gist, notes[i]['gist'], reason: 'part ${i + 1} gist');
          }
        });
      case 'summary':
        test(name, () async {
          final segments = [for (final (i, s) in (c['segments'] as List).indexed) _seg(i, s as Map<String, dynamic>)];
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
          _same(Prompts.phoneRoughNotesSystem.text, c['system'] as String, 'system');
          for (var i = 0; i < partUsers.length; i++) {
            _same(sent[i], partUsers[i], 'part ${i + 1}');
          }
          _same(sent.last, c['overview_user'] as String, 'overview');
        });
    }
  }

  test('a failing case names the retrain rule', () {
    expect(_diff('abc', 'abd'), contains(_retrain));
  });
}
