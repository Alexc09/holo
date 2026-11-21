// R6 pin: the exact usage row each operation writes (operation, model,
// provider, tokens, audio seconds, cost, recording) and what each tagging
// caller leaves on the recording. Written before usage logging and tagging
// moved into one place each; it must stay green after.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/features/chat/providers/gist_backfill_provider.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/chat/view_models/chat_view_model.dart';
import 'package:holo/features/chat/view_models/library_chat_view_model.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/settings/providers/retag_provider.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/transcription/services/background_summary_manager.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';
import 'package:holo/features/transcription/services/tag_service.dart';
import 'package:holo/features/transcription/widgets/tag_chips.dart';
import 'package:holo/features/voices/providers/voice_providers.dart';
import 'package:holo/features/voices/services/voice_clip_store.dart';
import 'package:holo/features/voices/services/voice_repository.dart';
import 'package:holo/core/services/network_status.dart';
import 'package:holo/core/services/usage_logger.dart';

import 'support/app_harness.dart';
import 'support/fake_http.dart';
import 'support/fakes.dart';
import 'support/platform_mocks.dart';
import 'support/seed.dart';

const _luna = AppConstants.openAiTextModel;

/// A model that answered for another (Anthropic's server-side fallback):
/// rows are logged and priced under it, not the requested model.
const _billed = 'claude-opus-5';

typedef Row = (String op, String model, String provider, int input, int output, int audioSec, double cost, String? rec);

Row _row(UsageLog l) =>
    (l.operationType, l.model, l.provider, l.inputTokens, l.outputTokens, l.audioDurationSeconds, l.costUsd, l.recordingId);

Row _text(String op, String model, String provider, int input, int output, String? rec) =>
    (op, model, provider, input, output, 0, ApiPricing.calculateChatCost(model, input, output), rec);

Future<List<UsageLog>> _logs(AppDatabase db) =>
    (db.select(db.usageLogs)..orderBy([(t) => OrderingTerm.asc(t.id)])).get();

String _chatJson(String content, int input, int output) => jsonEncode({
      'choices': [
        {'message': {'content': content}}
      ],
      'usage': {'prompt_tokens': input, 'completion_tokens': output},
    });

/// Answers every tag call with [reply], billed as [_billed], and records the prompts.
class _TagChat extends ChatService {
  _TagChat(this.reply);
  final String reply;
  final prompts = <String>[];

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
    prompts.add(message);
    return (text: reply, inputTokens: 120, outputTokens: 7, billedModel: _billed, cacheWriteTokens: 0, cacheReadTokens: 0);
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
  final http = useFakeHttp();

  group('UsageLogger', () {
    // The speaker linker's row (long recordings only, so not reached by the
    // short jobs below) goes through the same call.
    test('text: billed model, its provider, tokens, the priced cost; returns the cost', () async {
      final db = memoryDb();
      final cost = await UsageLogger.text(db, UsageOp.speakerLink,
          billedModel: _billed, inputTokens: 900, outputTokens: 30, recordingId: 'r9');
      expect((await _logs(db)).map(_row), [_text('speaker_link', _billed, 'anthropic', 900, 30, 'r9')]);
      expect(cost, ApiPricing.calculateChatCost(_billed, 900, 30));
      expect(UsageLogger.textCost(_billed, 900, 30), cost);
      expect([for (final op in UsageOp.values) op.id], ['summary', 'chat', 'tagging', 'speaker_link']);
      await db.close();
    });

    test('speech: model, its provider, audio seconds, the priced cost; no tokens', () async {
      final db = memoryDb();
      final cost = await UsageLogger.speech(db, model: AppConstants.transcriptionModelDeepgram, audioSeconds: 61, recordingId: 'r9');
      final cost61 = ApiPricing.calculateTranscriptionCost(61, model: AppConstants.transcriptionModelDeepgram);
      expect((await _logs(db)).map(_row), [
        ('transcription', AppConstants.transcriptionModelDeepgram, 'deepgram', 0, 0, 61, cost61, 'r9'),
      ]);
      expect(cost, cost61);
      await db.close();
    });
  });

  group('text rows', () {
    late AppDatabase db;
    late ProviderContainer container;

    Future<void> seed() async {
      await seedRecording(db, 'r1', title: 'Budget sync', audioPath: '/r.m4a');
      await seedTranscript(db, 'r1', id: 't1', summary: 'Budget approved.', lines: [
        ('A', 'Ann', 0, 4000, 'We need a budget.'),
        ('B', 'Ben', 239000, 243000, 'The budget is approved.'),
      ]);
    }

    setUp(() {
      mockStorage(prefs: {'data_use_consent': true}, keys: {'openai_api_key': 'sk-r6'});
      KeyHealth.resetForTest();
      http.reset();
      db = memoryDb();
      container = dbContainer(db);
    });

    tearDown(() async {
      container.dispose();
      await db.close();
    });

    test('summary: one "summary" row with the reply’s tokens, on the recording', () async {
      await seed();
      http.handler = (_) => FakeReply(200,
          body: _chatJson(jsonEncode({'overview': 'Approved.', 'key_points': [], 'decisions': [], 'action_items': []}), 500, 80));
      await container.read(backgroundSummaryProvider.notifier).startSummary('r1', modelId: _luna);
      await container.read(backgroundSummaryProvider)['r1']!.future;
      expect((await _logs(db)).map(_row), [_text('summary', _luna, 'openai', 500, 80, 'r1')]);
    });

    Future<ChatViewModel> openChat() async {
      container.listen(chatViewModelProvider('r1'), (_, _) {});
      await container.read(chatViewModelProvider('r1').future);
      return container.read(chatViewModelProvider('r1').notifier);
    }

    test('chat: one "chat" row with the streamed usage, on the recording', () async {
      await seed();
      http.handler = (_) => FakeReply.sse(['It is approved.'], promptTokens: 1000, completionTokens: 200);
      await (await openChat()).sendMessage('Was it approved?');
      expect((await _logs(db)).map(_row), [_text('chat', _luna, 'openai', 1000, 200, 'r1')]);
    });

    test('chat: no usage numbers logs the estimate', () async {
      await seed();
      http.handler = (_) => FakeReply.sse(['It is approved.']);
      await (await openChat()).sendMessage('Was it approved?');
      final log = (await _logs(db)).single;
      expect((log.operationType, log.model, log.provider, log.recordingId), ('chat', _luna, 'openai', 'r1'));
      expect(log.outputTokens, ApiPricing.estimateTokens('It is approved.'));
      expect(log.inputTokens, greaterThan(0));
      expect(log.costUsd, ApiPricing.calculateChatCost(_luna, log.inputTokens, log.outputTokens));
    });

    test('chat: an empty answer the service billed still logs its prompt', () async {
      await seed();
      http.handler = (_) => FakeReply.sse(const [], promptTokens: 50, completionTokens: 0);
      await (await openChat()).sendMessage('Was it approved?');
      expect((await _logs(db)).map(_row), [_text('chat', _luna, 'openai', 50, ApiPricing.estimateTokens(''), 'r1')]);
    });

    test('auto-tag after transcription: "tagging" row under the billed model, tags swapped, gist saved', () async {
      container.dispose();
      container = dbContainer(db, [
        connectivitySourceProvider.overrideWithValue(FakeConnectivity()),
        settingsProvider.overrideWith(() => _FixedSettings(const SettingsState(
              autoTag: true,
              defaultTagModel: _luna,
              configuredTags: ['budget', 'travel'],
            ))),
      ]);
      await seed();
      await db.insertTagsForRecording('r1', ['mine'], isAutoGenerated: false);
      await db.insertTagsForRecording('r1', ['travel']);
      await container.read(settingsProvider.future);
      final chat = _TagChat('{"tags": ["budget"], "gist": "A budget meeting."}');
      await container.read(backgroundTranscriptionProvider.notifier).autoTagForTest('r1', chat);

      expect((await _logs(db)).map(_row), [_text('tagging', _billed, 'anthropic', 120, 7, 'r1')]);
      expect({for (final t in await db.getTagsForRecording('r1')) t.tag: t.isAutoGenerated}, {'mine': false, 'budget': true});
      expect((await db.getTranscriptForRecording('r1'))!.gist, 'A budget meeting.');
      // The manager's options: allowed tags, the effective prompt, new tags
      // per the switch, the summary, a gist in the Summary language.
      final settings = container.read(settingsProvider).requireValue;
      final golden = _TagChat('');
      await TagService(chatService: golden).generateTags(
        'We need a budget. The budget is approved.',
        model: _luna,
        allowedTags: const ['budget', 'travel'],
        customPrompt: settings.effectiveTagPrompt,
        allowAiSuggestedTags: settings.allowAiSuggestedTags,
        summary: 'Budget approved.',
        withGist: true,
      );
      expect(chat.prompts.single, golden.prompts.single);
      expect(chat.prompts.single, allOf(contains('Budget approved.'), contains('"gist"')));

      // Nothing back: the old text's AI tags and gist go (manual tags stay).
      await container.read(backgroundTranscriptionProvider.notifier).autoTagForTest('r1', _TagChat('[]'));
      expect({for (final t in await db.getTagsForRecording('r1')) t.tag: t.isAutoGenerated}, {'mine': false});
      expect((await db.getTranscriptForRecording('r1'))!.gist, isNull);
      expect((await _logs(db)).length, 2);
    });

    test('auto-tag: no consent, auto-tag off, nothing allowed or no key: no call and no row', () async {
      Future<int> runWith(SettingsState s, {bool consent = true, Map<String, String> keys = const {'openai_api_key': 'sk-r6'}}) async {
        mockStorage(prefs: {'data_use_consent': consent}, keys: keys);
        final c = dbContainer(db, [
          connectivitySourceProvider.overrideWithValue(FakeConnectivity()),
          settingsProvider.overrideWith(() => _FixedSettings(s)),
        ]);
        await c.read(settingsProvider.future);
        final chat = _TagChat('["budget"]');
        await c.read(backgroundTranscriptionProvider.notifier).autoTagForTest('r1', chat);
        c.dispose();
        return chat.prompts.length;
      }

      await seed();
      const on = SettingsState(autoTag: true, defaultTagModel: _luna, configuredTags: ['budget']);
      expect(await runWith(on, consent: false), 0);
      expect(await runWith(const SettingsState(autoTag: false, defaultTagModel: _luna, configuredTags: ['budget'])), 0);
      expect(await runWith(const SettingsState(autoTag: true, defaultTagModel: _luna, allowAiSuggestedTags: false)), 0);
      expect(await runWith(on, keys: const {}), 0);
      expect(await _logs(db), isEmpty);
      expect(await runWith(on), 1);
      expect((await _logs(db)).length, 1);
    });

    test('auto-tag: a failed call is swallowed, leaves the tags and logs nothing', () async {
      container.dispose();
      container = dbContainer(db, [
        connectivitySourceProvider.overrideWithValue(FakeConnectivity()),
        settingsProvider.overrideWith(() => _FixedSettings(const SettingsState(
              autoTag: true,
              defaultTagModel: _luna,
              configuredTags: ['budget'],
            ))),
      ]);
      await seed();
      await db.insertTagsForRecording('r1', ['budget']);
      await container.read(settingsProvider.future);
      http.handler = (_) => FakeReply.json(401, {'error': {'message': 'Incorrect API key provided'}});
      await container.read(backgroundTranscriptionProvider.notifier).autoTagForTest('r1', ChatService());
      expect((await db.getTagsForRecording('r1')).map((t) => t.tag), ['budget']);
      expect(await _logs(db), isEmpty);
    });

    group('retag all', () {
      Future<RetagNotifier> ready() async {
        SharedPreferences.setMockInitialValues({
          'configured_tags': ['budget', 'travel'],
          'allow_ai_suggested_tags': false,
          'auto_tag': true,
          'data_use_consent': true,
        });
        await container.read(settingsProvider.future);
        return container.read(retagProvider.notifier);
      }

      test('one "tagging" row per recording; the gist is saved; the total is the rows’ sum', () async {
        await seed();
        await seedRecording(db, 'r2', title: 'Trip');
        await seedTranscript(db, 'r2', id: 't2', fullText: 'We book the trip.', gist: 'Old gist.');
        await db.insertTagsForRecording('r1', ['mine'], isAutoGenerated: false);
        await db.insertTagsForRecording('r1', ['travel']);
        final retag = await ready();
        http.handler = (r) => r.body.contains('Budget approved.')
            ? FakeReply(200, body: _chatJson('{"tags": ["budget", "invented"], "gist": "Budget sync gist."}', 600, 10))
            : FakeReply(200, body: _chatJson('["travel"]', 300, 5));
        await retag.startRetag();

        final model = container.read(settingsProvider).requireValue.defaultTagModel;
        expect(model, _luna);
        final rows = (await _logs(db)).map(_row).toSet();
        expect(rows, {_text('tagging', _luna, 'openai', 600, 10, 'r1'), _text('tagging', _luna, 'openai', 300, 5, 'r2')});
        final s = container.read(retagProvider);
        expect((s.isDone, s.total, s.completed, s.failed), (true, 2, 2, 0));
        expect(s.totalCost, closeTo(rows.fold<double>(0, (a, r) => a + r.$7), 1e-15));
        expect({for (final t in await db.getTagsForRecording('r1')) t.tag: t.isAutoGenerated}, {'mine': false, 'budget': true});
        expect({for (final t in await db.getTagsForRecording('r2')) t.tag: t.isAutoGenerated}, {'travel': true});
        expect((await db.getTranscriptForRecording('r1'))!.gist, 'Budget sync gist.');
        expect((await db.getTranscriptForRecording('r2'))!.gist, 'Old gist.', reason: 'a reply without a gist keeps the old one');
        for (final r in http.requests) {
          expect(r.body, contains('gist'));
        }
      });

      test('a failed call: no row, the tags stay, the failure is described', () async {
        await seed();
        await db.insertTagsForRecording('r1', ['travel']);
        final retag = await ready();
        http.handler = (_) => FakeReply.json(401, {'error': {'message': 'Incorrect API key provided'}});
        await retag.startRetag();
        expect(await _logs(db), isEmpty);
        final s = container.read(retagProvider);
        expect((s.isDone, s.completed, s.failed, s.totalCost), (true, 0, 1, 0.0));
        expect(s.failureDetail, isNotNull);
        expect((await db.getTagsForRecording('r1')).map((t) => t.tag), ['travel']);
      });
    });

    test('gist backfill ("Prepare older"): one "tagging" row per recording prepared', () async {
      SharedPreferences.setMockInitialValues({PrefKeys.dataUseConsent: true, PrefKeys.defaultTagModel: _luna});
      await seedRecording(db, 'n', title: 'Needs one', transcribed: true);
      await seedTranscript(db, 'n', id: 't-n', lines: [('A', 'A', 0, 1000, 'Talk about the garden.')]);
      http.handler = (_) => FakeReply(200, body: _chatJson('"A chat about the garden."', 50, 9));
      await container.read(gistBackfillProvider.notifier).start();
      expect((await _logs(db)).map(_row), [_text('tagging', _luna, 'openai', 50, 9, 'n')]);
      expect((await db.getTranscriptForRecording('n'))!.gist, 'A chat about the garden.');
    });
  });

  group('library chat rows', () {
    late AppDatabase db;
    late ProviderContainer container;

    setUp(() {
      SharedPreferences.setMockInitialValues({PrefKeys.dataUseConsent: true, PrefKeys.defaultChatModel: _luna});
      FlutterSecureStorage.setMockInitialValues({'openai_api_key': 'sk-r6'});
      KeyHealth.resetForTest();
      http.reset();
      db = memoryDb();
      container = dbContainer(db, [clockProvider.overrideWithValue(() => DateTime(2026, 11, 13, 10))]);
    });

    tearDown(() async {
      container.dispose();
      await db.close();
    });

    test('the pick and the answer: two "chat" rows with no recording', () async {
      Future<void> add(String id, String title, DateTime at, String text, {String? fullText}) async {
        await seedRecording(db, id, title: title, durationMs: 600000, transcribed: true, createdAt: at);
        await seedTranscript(db, id, id: 't-$id', fullText: fullText, lines: [('A', 'A', 0, 10000, text)]);
      }

      await add('big', 'Huge archive', DateTime(2026, 11, 1), 'Old stuff.', fullText: List.filled(72000, 'blah ').join());
      await add('a', 'Weekly sync', DateTime(2026, 11, 7), 'The budget is tight.');
      http.handler = (r) => r.json['stream'] == true
          ? FakeReply.sse(['It is tight. [#1]'], promptTokens: 1000, completionTokens: 20)
          : FakeReply(200, body: _chatJson('{"recordings": [1]}', 500, 10));
      container.listen(libraryChatViewModelProvider, (_, _) {});
      await container.read(libraryChatViewModelProvider.future);
      await container.read(libraryChatViewModelProvider.notifier).sendMessage('How is the budget?');
      expect((await _logs(db)).map(_row), [
        _text('chat', _luna, 'openai', 500, 10, null),
        _text('chat', _luna, 'openai', 1000, 20, null),
      ]);
    });
  });

  group('speech rows', () {
    late Directory tmp;
    late AppDatabase db;
    late ProviderContainer container;
    late VoiceProfileRepository repo;

    final deepgramReply = jsonDecode(File('test/fixtures/deepgram/c3_baseline.json').readAsStringSync());
    final openAiReply = {
      'text': 'Hello there.',
      'segments': [
        {'speaker': 'A', 'start': 0.0, 'end': 1.0, 'text': 'Hello there.'},
      ],
    };
    Map<String, dynamic> word(String text, String spk, double s) =>
        {'type': 'word_info', 'text': text, 'speaker': spk, 'start_offset': '${s}s', 'end_offset': '${s + 0.4}s'};
    FakeReply gemini(FakeRequestLog r) {
      final path = r.uri.path;
      if (path == '/upload/v1beta/files' && !r.uri.hasQuery) {
        return FakeReply.json(200, {},
            headers: {'x-goog-upload-url': 'https://generativelanguage.googleapis.com/upload/v1beta/files?upload_id=u1'});
      }
      if (r.uri.hasQuery) {
        return FakeReply.json(200, {
          'file': {'name': 'files/abc', 'uri': 'https://generativelanguage.googleapis.com/v1beta/files/abc', 'state': 'ACTIVE'},
        });
      }
      if (path == '/v1beta/interactions') {
        return FakeReply.json(200, {
          'status': 'completed',
          'steps': [
            {
              'type': 'model_output',
              'content': [
                {
                  'type': 'text',
                  'text': 'Good morning everyone. I called three hotels.',
                  'annotations': [
                    for (final (i, w) in ['Good', 'morning', 'everyone.'].indexed) word(w, 'spk:0', i * 0.5),
                    for (final (i, w) in ['I', 'called', 'three', 'hotels.'].indexed) word(w, 'spk:1', 3 + i * 0.5),
                  ],
                },
              ],
            },
          ],
        });
      }
      if (path.endsWith(':generateContent')) {
        return FakeReply.json(200, {
          'candidates': [
            {
              'content': {
                'parts': [
                  {
                    'text': jsonEncode([
                      {'speaker': 'Person 1', 'start': 0, 'end': 2, 'text': 'Good morning everyone.'},
                      {'speaker': 'Unknown 1', 'start': 3, 'end': 5, 'text': 'I called three hotels.'},
                    ]),
                  },
                ],
              },
              'finishReason': 'STOP',
            },
          ],
          'usageMetadata': {'promptTokenCount': 300, 'candidatesTokenCount': 80, 'thoughtsTokenCount': 20},
        });
      }
      if (r.method == 'DELETE') return FakeReply.json(200, {});
      return FakeReply.json(404, {'error': 'unexpected ${r.method} ${r.uri}'});
    }

    Future<void> start(String model, Map<String, String> keys) async {
      mockStorage(prefs: {'data_use_consent': true, 'auto_tag': false, 'default_transcription_model': model}, keys: keys);
      KeyHealth.resetForTest();
      http.reset((r) => switch (r.uri.host) {
            'api.openai.com' => FakeReply.json(200, openAiReply),
            'api.deepgram.com' => FakeReply.json(200, deepgramReply),
            'generativelanguage.googleapis.com' => gemini(r),
            _ => FakeReply.json(404, {'error': 'unexpected ${r.uri}'}),
          });
      tmp = await Directory.systemTemp.createTemp('r6_speech_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => tmp.path,
      );
      final audio = File(p.join(tmp.path, 'r1.m4a'))..writeAsBytesSync(List.filled(512, 7));
      db = memoryDb();
      repo = VoiceProfileRepository(db, store: VoiceClipStore(root: () async => Directory(p.join(tmp.path, 'voices'))));
      container = dbContainer(db, [voiceRepositoryProvider.overrideWithValue(repo)]);
      await seedRecording(db, 'r1', title: 'Hi', audioPath: audio.path, durationMs: 3400, fileSize: 512);
    }

    tearDown(() async {
      container.dispose();
      await db.close();
      await tmp.delete(recursive: true);
    });

    Future<String?> run({List<String>? people}) async {
      final m = container.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('r1', voiceProfileIds: people);
      await m.getTask('r1')!.future;
      return container.read(backgroundTranscriptionProvider)['r1']?.error;
    }

    Row speech(String model, String provider, int sec) =>
        ('transcription', model, provider, 0, 0, sec, ApiPricing.calculateTranscriptionCost(sec, model: model), 'r1');

    test('OpenAI: one "transcription" row, whole seconds of audio', () async {
      await start(AppConstants.transcriptionModelDiarize, {'openai_api_key': 'sk-r6'});
      expect(await run(), isNull);
      expect((await _logs(db)).map(_row), [speech(AppConstants.transcriptionModelDiarize, 'openai', 3)]);
    });

    test('Deepgram: one "transcription" row', () async {
      await start(AppConstants.transcriptionModelDeepgram, {'deepgram_api_key': 'dg-r6-key-0123'});
      expect(await run(), isNull);
      expect((await _logs(db)).map(_row), [speech(AppConstants.transcriptionModelDeepgram, 'deepgram', 3)]);
    });

    test('Gemini: one "transcription" row, no Flash row without voices', () async {
      await start(AppConstants.transcriptionModelGemini, {'gemini_api_key': 'AIza${'g' * 35}'});
      expect(await run(), isNull);
      expect((await _logs(db)).map(_row), [speech(AppConstants.transcriptionModelGemini, 'gemini', 3)]);
    });

    test('Gemini with a person picked: the transcription row, then Flash as "speaker_link"', () async {
      await start(AppConstants.transcriptionModelGemini, {'gemini_api_key': 'AIza${'g' * 35}'});
      final sarah = await repo.createPerson('Sarah');
      final clip = File(p.join(tmp.path, 'clip.m4a'))..writeAsBytesSync(List.filled(64, 3));
      await repo.addClip(sarah.id, audioPath: clip.path, durationMs: 5000, source: VoiceClipSource.recording);
      expect(await run(people: [sarah.id]), isNull);
      expect((await _logs(db)).map(_row), [
        speech(AppConstants.transcriptionModelGemini, 'gemini', 3),
        _text('speaker_link', AppConstants.geminiFlash, 'gemini', 300, 100, 'r1'),
      ]);
    });
  });

  group('recording page Suggest tags / Retag', () {
    final theme = AppTheme.fromMode(HoloThemeId.pastel);

    Future<(AppDatabase, GlassToasts)> pump(WidgetTester tester, TagService tags) async {
      final db = memoryDb();
      await tester.runAsync(() async {
        await seedRecording(db, 'r1', title: 'Launch');
        await seedTranscript(db, 'r1', id: 't1', fullText: 'We launch Friday.', summary: 'Launch on Friday.');
        await db.insertTagsForRecording('r1', ['mine'], isAutoGenerated: false);
        await db.insertTagsForRecording('r1', ['old']);
      });
      final toasts = GlassToasts();
      await tester.pumpWidget(ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db), tagServiceProvider.overrideWithValue(tags)],
        child: MaterialApp(
          theme: theme,
          home: GlassToastsScope(
            controller: toasts,
            child: const Scaffold(body: TagChips(recordingId: 'r1', hasTranscript: true)),
          ),
        ),
      ));
      await settleAsync(tester);
      return (db, toasts);
    }

    Future<void> teardown(WidgetTester tester, AppDatabase db) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      await tester.runAsync(db.close);
    }

    testWidgets('one "tagging" row under the billed model, no gist asked, AI tags swapped, toast says what changed',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        'data_use_consent': true,
        'configured_tags': ['launch', 'work'],
        'allow_ai_suggested_tags': false,
        PrefKeys.defaultTagModel: _luna,
      });
      FlutterSecureStorage.setMockInitialValues({'openai_api_key': 'sk-r6'});
      final chat = _TagChat('["launch"]');
      final (db, toasts) = await pump(tester, TagService(chatService: chat));
      unawaited(tester.state<TagChipsState>(find.byType(TagChips)).runAutoTag());
      await settleAsync(tester);

      final before = DateTime.now();
      final logs = (await tester.runAsync(() => _logs(db)))!;
      expect(logs.map(_row), [_text('tagging', _billed, 'anthropic', 120, 7, 'r1')]);
      expect(before.difference(logs.single.createdAt).inSeconds.abs(), lessThan(30));
      final tags = (await tester.runAsync(() => db.getTagsForRecording('r1')))!;
      expect({for (final t in tags) t.tag: t.isAutoGenerated}, {'mine': false, 'launch': true});
      // The page's options: the scope's allowed tags, the effective prompt,
      // the summary, no gist.
      final golden = _TagChat('');
      await TagService(chatService: golden).generateTags(
        'We launch Friday.',
        model: _luna,
        allowedTags: const ['launch', 'work'],
        customPrompt: const SettingsState(allowAiSuggestedTags: false).effectiveTagPrompt,
        summary: 'Launch on Friday.',
      );
      expect(chat.prompts.single, golden.prompts.single);
      expect(chat.prompts.single, allOf(contains('Launch on Friday.'), isNot(contains('gist'))));
      expect((await tester.runAsync(() => db.getTranscriptForRecording('r1')))!.gist, isNull);
      expect(toasts.toasts.map((t) => (t.message, t.sub)), [('Added 1 tag, removed 1', 'Your own tags always stay')]);
      await teardown(tester, db);
    });

    testWidgets('a failed call: no row, the tags stay, the error toast', (tester) async {
      SharedPreferences.setMockInitialValues({
        'data_use_consent': true,
        'configured_tags': ['launch'],
        PrefKeys.defaultTagModel: _luna,
      });
      FlutterSecureStorage.setMockInitialValues({'openai_api_key': 'sk-r6'});
      http.reset((_) => FakeReply.json(401, {'error': {'message': 'Incorrect API key provided'}}));
      final (db, toasts) = await pump(tester, TagService());
      unawaited(tester.state<TagChipsState>(find.byType(TagChips)).runAutoTag());
      for (var i = 0; i < 4; i++) {
        await settleAsync(tester);
      }
      expect((await tester.runAsync(() => _logs(db)))!, isEmpty);
      final tags = (await tester.runAsync(() => db.getTagsForRecording('r1')))!;
      expect(tags.map((t) => t.tag).toSet(), {'mine', 'old'});
      expect(toasts.toasts.single.message, 'Couldn’t suggest tags');
      await teardown(tester, db);
    });
  });
}
