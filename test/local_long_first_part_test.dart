// Settings › Local inference › Long recordings (1.1.9, user request):
// - Whole recording (the default, also when unset): a long recording is
//   tagged in parts, then merged (Qwen) or voted (LFM), as before.
// - First 15 minutes only: ONE request, byte for byte the request a short
//   recording gets for the first excerpt (localExcerpt); no parts, no
//   combining step; on Qwen and LFM, with and without the gist, a list and a
//   language.
// - Every tag path honours it: the recording page's Suggest tags / Retag
//   and auto-tag (both TaggingAction.run) and Settings › Tags › Re-tag all,
//   whose time estimate counts one request per recording under it.
// - The setting loads (unset = Whole recording), saves, and travels in the
//   settings file.
// Names: common American first names only (user rule).
import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/text_model_client.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/local_llm_channel.dart' show localExcerpt;
import 'package:holo/core/services/local_text_parts.dart' show splitLocalParts;
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/backup/services/settings_transfer.dart';
import 'package:holo/features/settings/providers/retag_provider.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/transcription/services/tag_service.dart';
import 'package:holo/features/transcription/services/tagging_action.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_harness.dart';
import 'support/phone_ai_fakes.dart';
import 'support/platform_mocks.dart';

class _Recorder {
  final users = <String>[];
  final systems = <String>[];

  Future<TextReply> call(TextRequest r, LocalJobStop? stop) async {
    users.add(r.messages.single['content']!);
    systems.add(r.system ?? '');
    return (
      text: users.last.startsWith('Here are notes')
          ? '{"tags": ["launch"], "gist": "Sarah and Mike settle the launch"}'
          : '{"tags": ["budget"], "gist": "Sarah moves the launch"}',
      inputTokens: 1,
      outputTokens: 1,
      billedModel: r.model,
      cacheWriteTokens: 0,
      cacheReadTokens: 0,
    );
  }
}

/// [lines] lines of about 20 estimate tokens (400: several parts).
List<String> _talk(int lines) => List.generate(
  lines,
  (i) =>
      '${['Sarah', 'Mike'][i % 2]}: We went over the launch budget, item $i, and agreed on the next step.',
);

Future<void> _recording(
  AppDatabase db,
  String id,
  List<String> segments,
) async {
  await db.insertRecording(
    RecordingsCompanion(
      id: Value(id),
      title: Value('Planning with Emily $id'),
      audioFilePath: Value('/nowhere/$id.m4a'),
      durationMs: const Value(3 * 3600 * 1000),
      isTranscribed: const Value(true),
    ),
  );
  await db.insertTranscript(
    TranscriptsCompanion(
      id: Value('t$id'),
      recordingId: Value(id),
      fullText: Value(segments.join('\n')),
    ),
  );
  await db.insertSegments([
    for (var i = 0; i < segments.length; i++)
      TranscriptSegmentsCompanion.insert(
        transcriptId: 't$id',
        speakerId: 'A',
        speakerLabel: 'Sarah',
        startMs: i * 1000,
        endMs: i * 1000 + 900,
        segmentText: segments[i],
        orderIndex: i,
      ),
  ]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final long = _talk(400).join('\n');
  final models = {
    'Qwen': AppConstants.tagModelQwen,
    'LFM': AppConstants.tagModelLocal,
  };

  group(
    'TagService: First 15 minutes only sends the short request for the excerpt',
    () {
      test('the transcript is long enough for parts', () {
        expect(splitLocalParts(long).length, greaterThan(2));
        expect(localExcerpt(long).length, lessThan(long.length));
      });

      for (final m in models.entries) {
        for (final gist in [false, true]) {
          for (final list in [
            null,
            const ['budget', 'launch'],
          ]) {
            for (final language in [null, 'French']) {
              final name =
                  '${m.key} · gist ${gist ? 'on' : 'off'} · ${list == null ? 'no list' : 'a list'} · '
                  '${language ?? 'same language'}';
              test(name, () async {
                Future<(_Recorder, TagReply, List<(int, int)>)> run(
                  String text, {
                  bool first = false,
                }) async {
                  final rec = _Recorder();
                  final progress = <(int, int)>[];
                  final r = await TagService(localCall: rec.call).generateTags(
                    text,
                    model: m.value,
                    allowedTags: list,
                    allowAiSuggestedTags: list == null,
                    withGist: gist,
                    language: language,
                    recordingLength: const Duration(hours: 3),
                    onProgress: (d, t) => progress.add((d, t)),
                    localFirstPartOnly: first,
                  );
                  return (rec, r, progress);
                }

                final (firstOnly, reply, progress) = await run(
                  long,
                  first: true,
                );
                // The request a short recording made of just the excerpt gets.
                final (short, shortReply, _) = await run(localExcerpt(long));
                expect(firstOnly.users, hasLength(1));
                expect(
                  firstOnly.users.single,
                  short.users.single,
                  reason: 'same request bytes',
                );
                expect(firstOnly.systems.single, short.systems.single);
                expect(firstOnly.users.single, contains(localExcerpt(long)));
              expect(firstOnly.users.single, isNot(contains(_talk(400).last)), reason: 'nothing after the excerpt');
                expect(progress, [
                  (0, 1),
                  (1, 1),
                ], reason: 'no part line, no combining step');
                expect(reply.tags, shortReply.tags);
                expect(reply.gist, shortReply.gist);

                // Whole recording (the default): every part, then Qwen's merge.
                final (whole, _, wholeProgress) = await run(long);
                final parts = splitLocalParts(long).length;
                expect(
                  whole.users,
                  hasLength(m.key == 'Qwen' ? parts + 1 : parts),
                );
                expect(wholeProgress.first, (0, parts));
              });
            }
          }
        }
      }
    },
  );

  group(
    'TaggingAction (Suggest tags / Retag, auto-tag) follows the setting',
    () {
      late AppDatabase db;
      setUp(() => db = memoryDb());
      tearDown(() => db.close());

      for (final m in models.entries) {
        for (final first in [false, true]) {
          test(
            '${m.key} · ${first ? 'First 15 minutes only' : 'Whole recording'}',
            () async {
              await _recording(db, 'a', _talk(400));
              final s = SettingsState(
                defaultTagModel: m.value,
                configuredTags: const ['budget'],
                localTagsFirstPartOnly: first,
              );
              final parts = splitLocalParts(
                localTagText(await db.getSegments('ta')),
              ).length;
              // The recording page's Suggest tags / Retag (no gist) and auto-tag
              // after a transcription (gist, cleanup).
              for (final auto in [false, true]) {
                final rec = _Recorder();
                final progress = <(int, int)>[];
                await TaggingAction(db, TagService(localCall: rec.call)).run(
                  'a',
                  settings: s,
                  keys: ProviderKeys.none,
                  withGist: auto,
                  cleanup: auto,
                  onProgress: (d, t) => progress.add((d, t)),
                );
                if (first) {
                  expect(rec.users, hasLength(1), reason: 'auto $auto');
                  expect(progress.map((p) => p.$2).toSet(), {1});
                } else {
                  expect(
                    rec.users.length,
                    greaterThanOrEqualTo(parts),
                    reason: 'auto $auto',
                  );
                  expect(progress.first, (0, parts));
                }
              }
            },
          );
        }
      }

      test('unset is Whole recording', () {
        expect(const SettingsState().localTagsFirstPartOnly, isFalse);
      });
    },
  );

  group('Re-tag all', () {
    final ai = PhoneAi.use();

    for (final first in [false, true]) {
      test(
        'runs ${first ? 'one request per recording' : 'the parts'} and estimates the same',
        () async {
          mockStorage(
            prefs: {
              PrefKeys.aiPlace: 'both',
              PrefKeys.defaultTagModel: AppConstants.tagModelQwen,
              PrefKeys.configuredTags: ['budget'],
              PrefKeys.allowAiSuggestedTags: false,
              if (first) PrefKeys.localTagsFirstPartOnly: true,
            },
          );
          ai.ready(tagsPackIds);
          final db = memoryDb();
          final rec = _Recorder();
          final c = dbContainer(db, [
            tagServiceProvider.overrideWithValue(
              TagService(localCall: rec.call),
            ),
          ]);
          addTearDown(() async {
            c.dispose();
            await db.close();
          });
          await _recording(db, 'a', _talk(400));
          await _recording(db, 'b', const ['Sarah: The budget is due Monday.']);
          final s = await c.read(settingsProvider.future);
          expect(s.localTagsFirstPartOnly, first);

          await c.read(retagProvider.notifier).startRetag();
          expect(c.read(retagProvider).isDone, isTrue);
          final parts = splitLocalParts(
            localTagText(await db.getSegments('ta')),
          ).length;
          expect(rec.users, hasLength(first ? 2 : parts + 1 + 1));

          final targets = await retagTargets(db, const {});
          final seconds = await localRetagSeconds(
            db,
            targets,
            AppConstants.tagModelQwen,
            firstPartOnly: s.localTagsFirstPartOnly,
          );
          // phone_models.json Qwen: 20 s whole, 32 s a part, 13 s the merge.
          expect(seconds, first ? 2 * 20 : parts * 32 + 13 + 20);
          final t = (await db.getTranscriptForRecording('a'))!;
          expect(
            localTagRequests(
              t,
              await db.getSegments(t.id),
              AppConstants.tagModelQwen,
              firstPartOnly: first,
            ),
            first ? (parts: 1, merge: false) : (parts: parts, merge: true),
          );
        },
      );
    }
  });

  group('the setting itself', () {
    setUp(() => mockStorage());

    test('loads unset as Whole recording; the setter saves it', () async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect(
        (await c.read(settingsProvider.future)).localTagsFirstPartOnly,
        isFalse,
      );
      await c.read(settingsProvider.notifier).setLocalTagsFirstPartOnly(true);
      expect(c.read(settingsProvider).value!.localTagsFirstPartOnly, isTrue);
      expect(
        (await SharedPreferences.getInstance()).getBool(
          PrefKeys.localTagsFirstPartOnly,
        ),
        isTrue,
      );
    });

    test(
      'Export settings carries it (default false); Import restores it',
      () async {
        final transfer = SettingsTransfer();
        expect(
          (await transfer.buildSettingsMap())['local_tags_first_part_only'],
          isFalse,
        );
        mockStorage(prefs: {PrefKeys.localTagsFirstPartOnly: true});
        final file =
            jsonDecode(jsonEncode(await transfer.buildSettingsMap()))
                as Map<String, dynamic>;
        expect(file['local_tags_first_part_only'], isTrue);
        mockStorage();
        await transfer.applySettingsMap(file);
        expect(
          (await SharedPreferences.getInstance()).getBool(
            PrefKeys.localTagsFirstPartOnly,
          ),
          isTrue,
        );
        // A value that isn't a switch keeps this phone's.
        await transfer.applySettingsMap({
          ...file,
          'local_tags_first_part_only': 'yes',
        });
        expect(
          (await SharedPreferences.getInstance()).getBool(
            PrefKeys.localTagsFirstPartOnly,
          ),
          isTrue,
        );
      },
    );
  });
}
