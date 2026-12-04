// A cloud auto-tag after a new transcript (e.g. Both mode) stops a phone
// tag job still running on the same recording (it read the old text): the
// phone job saves nothing, even when it finishes last, and the cloud tags
// stay. Names: common American first names only (user rule).
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/local_llm_channel.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/transcription/providers/local_tag_jobs.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';
import 'package:holo/features/transcription/services/tag_service.dart';
import 'package:holo/features/transcription/services/tagging_action.dart';
import 'package:holo/core/services/network_status.dart';

import 'support/app_harness.dart';
import 'support/fakes.dart';
import 'support/platform_mocks.dart';
import 'support/seed.dart';

const _luna = AppConstants.openAiTextModel;

class _TagChat extends ChatService {
  _TagChat(this.reply);
  final String reply;
  var calls = 0;

  @override
  Future<ChatReply> sendMessage(
    String message,
    String transcriptContext,
    List<Map<String, String>> history, {
    required String model,
    ProviderKeys? keys,
    String? openaiKey,
    String? bedrockApiKey,
    String? bedrockRegion,
    String? summary,
    bool citations = false,
  }) async {
    calls++;
    return (text: reply, inputTokens: 10, outputTokens: 5, billedModel: model, cacheWriteTokens: 0, cacheReadTokens: 0);
  }
}

class _FixedSettings extends SettingsNotifier {
  _FixedSettings(this.value);
  final SettingsState value;

  @override
  Future<SettingsState> build() async => value;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('local job on X, then cloud auto-tag for X: local stopped, its tags not saved, cloud tags saved', () async {
    mockStorage(prefs: {'data_use_consent': true}, keys: {'openai_api_key': 'sk-test'});
    final db = memoryDb();
    final c = dbContainer(db, [
      connectivitySourceProvider.overrideWithValue(FakeConnectivity()),
      settingsProvider.overrideWith(() => _FixedSettings(const SettingsState(
            autoTag: true,
            defaultTagModel: _luna,
            configuredTags: ['budget', 'travel'],
          ))),
    ]);
    addTearDown(() async {
      c.dispose();
      await db.close();
    });
    await seedRecording(db, 'r1', title: 'Budget sync', audioPath: '/r.m4a');
    await seedTranscript(db, 'r1', id: 't1', lines: [
      ('A', 'Sarah', 0, 4000, 'We need a budget.'),
      ('B', 'Mike', 5000, 9000, 'The budget is approved.'),
    ]);
    await c.read(settingsProvider.future);

    // A phone Retag of the old transcript, its reply held back.
    final release = Completer<void>();
    LocalJobStop? localStop;
    final local = c.read(localTagJobsProvider.notifier).run(
          'r1',
          title: 'Budget sync',
          job: (onProgress, stop) {
            localStop = stop;
            return TaggingAction(
              db,
              TagService(localCall: (r, s) async {
                await release.future;
                return (
                  text: '{"tags": ["travel"], "gist": "Old gist"}',
                  inputTokens: 1,
                  outputTokens: 1,
                  billedModel: r.model,
                  cacheWriteTokens: 0,
                  cacheReadTokens: 0,
                );
              }),
            ).run('r1',
                settings: const SettingsState(defaultTagModel: AppConstants.tagModelQwen, configuredTags: ['budget', 'travel']),
                keys: ProviderKeys.none,
                withGist: true,
                cleanup: true,
                onProgress: onProgress,
                stop: stop);
          },
        );
    await pumpEventQueue();
    expect(c.read(localTagJobsProvider.notifier).isRunning('r1'), isTrue);

    final chat = _TagChat('{"tags": ["budget"], "gist": "Sarah gets the budget approved."}');
    await c.read(backgroundTranscriptionProvider.notifier).autoTagForTest('r1', chat);
    expect(chat.calls, 1);
    expect(localStop!.isStopped, isTrue, reason: 'the cloud auto-tag stops the phone job');

    // The phone job finishes last: it must not overwrite the cloud tags.
    release.complete();
    await expectLater(local, throwsA(isA<LocalLlmCancelled>()));
    expect({for (final t in await db.getTagsForRecording('r1')) t.tag}, {'budget'});
    expect((await db.getTranscriptForRecording('r1'))!.gist, 'Sarah gets the budget approved.');
    expect(c.read(localTagJobsProvider), isEmpty);
  });
}
