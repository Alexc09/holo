// Ask across recordings reads every pick whole (user rule, 2026-11-22).
// Only when the picks together don't fit the budget (the smaller of Ask's own
// cap, app.json maxPickTokens, and the chosen model's input limit,
// models.json maxInputTokens, minus app.json's reserves) does it read them in
// pick order, each whole, as many as fit and always the top one, and the
// thread keeps how many it left out and which limit it was (the model, or
// Ask's cap), so the line over the conversation names the real reason. A scope small enough to read whole is still
// picked from when it doesn't fit the model. The limits come from app.json
// and models.json.

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/app_tuning.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/model_catalog.dart';
import 'package:holo/features/chat/services/library_ask.dart';
import 'package:holo/features/chat/view_models/library_chat_view_model.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_harness.dart';
import 'support/fake_http.dart';
import 'support/seed.dart';

final _now = DateTime(2026, 11, 13, 10);

/// The room app.json keeps for the instructions, question, history and answer.
int get _reserve => appTuning.ask.promptReserveTokens + appTuning.ask.answerReserveTokens;

/// GPT-6 Luna as if it took only [budget] tokens of transcripts.
AIModel _luna(int budget) => AIModel(
    id: AppConstants.openAiTextModel, displayName: 'GPT-6 Luna', provider: 'openai', maxInputTokens: _reserve + budget);

/// A recording whose transcript counts about [tokens] tokens
/// ([LibraryAsk.transcriptTokens]: 4 characters a token, plus 8 for its one
/// line).
Future<void> _add(AppDatabase db, String id, {required int tokens, required DateTime at}) async {
  await seedRecording(db, id, title: 'Rec $id', transcribed: true, createdAt: at);
  final text = 'x' * ((tokens - 8) * 4);
  await db.insertTranscript(TranscriptsCompanion.insert(id: 't-$id', recordingId: id, fullText: text));
  await db.insertSegments([
    TranscriptSegmentsCompanion.insert(
        transcriptId: 't-$id', speakerId: 'A', speakerLabel: 'A', startMs: 0, endMs: 1000, segmentText: text, orderIndex: 0),
  ]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('fitPicks', () {
    final tokens = {'a': 1000, 'b': 10000, 'c': 1000, 'd': 3000};

    test('picks that fit together are all read, in pick order', () {
      final fit = LibraryAsk.fitPicks(['b', 'a', 'd', 'c'], tokens, 15000);
      expect({'kept': fit.kept, 'dropped': fit.dropped}, {'kept': ['b', 'a', 'd', 'c'], 'dropped': 0});
    });

    test('over the budget: pick order, each whole; a pick that no longer fits is left out, later ones may still fit', () {
      final fit = LibraryAsk.fitPicks(['a', 'b', 'c', 'd'], tokens, 6000);
      expect({'kept': fit.kept, 'dropped': fit.dropped}, {'kept': ['a', 'c', 'd'], 'dropped': 1});
    });

    test('the top pick is always read, even alone over the budget', () {
      final fit = LibraryAsk.fitPicks(['b', 'a', 'c'], tokens, 5000);
      expect({'kept': fit.kept, 'dropped': fit.dropped}, {'kept': ['b'], 'dropped': 2});
    });

    test('the budget: the smaller of Ask\'s cap and the model input limit minus both reserves; no limit uses the app.json default', () {
      final ask = appTuning.ask;
      expect(LibraryAsk.transcriptBudget(1000000), (tokens: 200000, isAsksCap: true), reason: 'every catalogue model is over the cap');
      expect(LibraryAsk.transcriptBudget(_reserve + 150000), (tokens: 150000, isAsksCap: false));
      expect(LibraryAsk.transcriptBudget(_reserve + 200000), (tokens: 200000, isAsksCap: false), reason: 'a tie names the model');
      expect(LibraryAsk.transcriptBudget(null), (tokens: ask.defaultMaxInputTokens - _reserve, isAsksCap: false));
    });
  });

  group('config', () {
    test('app.json gives the Ask numbers; LibraryAsk reads them', () {
      final ask = parseAppTuning(File(appAsset).readAsStringSync()).ask;
      expect(ask, (
        maxPicks: 5,
        readAllUnderTokens: 80000,
        maxCitations: 5,
        maxPickTokens: 200000,
        promptReserveTokens: 20000,
        answerReserveTokens: 65536,
        defaultMaxInputTokens: 128000,
      ));
      expect((LibraryAsk.maxPicks, LibraryAsk.readAllUnderTokens, LibraryAsk.maxCitations), (5, 80000, 5));
    });

    test('models.json: every offered text model has its input limit; a bad one is named and left out', () {
      for (final m in AppConstants.availableModels) {
        expect(m.maxInputTokens, isNotNull, reason: m.id);
        expect(m.maxInputTokens, greaterThan(_reserve), reason: m.id);
      }
      expect(AppConstants.availableModels.firstWhere((m) => m.id == 'claude-haiku-5-5').maxInputTokens, 1000000);
      expect(AppConstants.availableModels.firstWhere((m) => m.id == AppConstants.openAiTextModel).maxInputTokens, 922000);

      final problems = <String>[];
      const bad = '{"textModels": ['
          '{"id": "a", "name": "A", "provider": "openai", "description": "d", "creature": "fox", "maxInputTokens": 0, "price": {"input": 1, "output": 1}},'
          '{"id": "b", "name": "B", "provider": "openai", "description": "d", "creature": "fox", "maxInputTokens": 1.5e5, "price": {"input": 1, "output": 1}},'
          '{"id": "c", "name": "C", "provider": "openai", "description": "d", "creature": "fox", "price": {"input": 1, "output": 1}}]}';
      final catalog = parseModelCatalog(bad, problem: problems.add);
      expect(problems.where((p) => p.contains('maxInputTokens')), [
        'textModels "a": "maxInputTokens" must be a whole number of 1 or more, not "0"',
        'textModels "b": "maxInputTokens" must be a whole number of 1 or more, not "150000.0"',
      ]);
      expect([for (final m in catalog.textModels) m.maxInputTokens], [null, null, null]);
    });
  });

  group('the flow', () {
    final http = useFakeHttp();
    late AppDatabase db;
    late ProviderContainer container;

    setUp(() {
      SharedPreferences.setMockInitialValues({
        PrefKeys.dataUseConsent: true,
        PrefKeys.defaultChatModel: AppConstants.openAiTextModel,
      });
      FlutterSecureStorage.setMockInitialValues({'openai_api_key': 'sk-test-openai'});
      KeyHealth.resetForTest();
      http.reset();
      db = memoryDb();
      container = dbContainer(db, [clockProvider.overrideWithValue(() => _now)]);
    });

    tearDown(() async {
      container.dispose();
      await db.close();
    });

    bool isStream(FakeRequestLog r) => r.json['stream'] == true;
    List<FakeRequestLog> pickCalls() => http.requests.where((r) => !isStream(r)).toList();
    String answerSystem() => (((http.requests.where(isStream).single.json['messages'] as List).first as Map)['content']) as String;

    void reply(String pickReply) {
      http.handler = (r) => isStream(r)
          ? FakeReply.sse(['Fine. [#1]'], promptTokens: 1000, completionTokens: 20)
          : FakeReply.json(200, {
              'choices': [
                {'message': {'content': pickReply}}
              ],
              'usage': {'prompt_tokens': 500, 'completion_tokens': 10},
            });
    }

    Future<LibraryChatViewModel> open(AIModel model) async {
      container.listen(libraryChatViewModelProvider, (_, _) {});
      await container.read(libraryChatViewModelProvider.future);
      final vm = container.read(libraryChatViewModelProvider.notifier)..selectModel(model);
      return vm;
    }

    LibraryChatState state() => container.read(libraryChatViewModelProvider).requireValue;

    /// Newest first, so the index numbers them a=1, b=2, c=3, d=4.
    Future<void> seedFour() async {
      await _add(db, 'a', tokens: 1000, at: DateTime(2026, 11, 10));
      await _add(db, 'b', tokens: 10000, at: DateTime(2026, 11, 9));
      await _add(db, 'c', tokens: 1000, at: DateTime(2026, 11, 8));
      await _add(db, 'd', tokens: 3000, at: DateTime(2026, 11, 7));
    }

    test('a scope under readAllUnderTokens that fits the model is read whole, without picking', () async {
      await seedFour();
      reply('{"recordings": [1]}');
      final vm = await open(_luna(20000));
      await vm.sendMessage('What happened?');
      expect(pickCalls(), isEmpty);
      final thread = state().threads.single;
      expect((thread.picked, thread.droppedPicks, thread.droppedForModel, thread.droppedForCapTokens), (false, 0, null, null));
      expect(AppDatabase.decodeIdList(thread.recordingIds), ['a', 'b', 'c', 'd']);
    });

    test('a small scope that doesn\'t fit the model is picked from instead of read whole', () async {
      await seedFour();
      reply('{"recordings": [1, 3]}');
      final vm = await open(_luna(6000));
      await vm.sendMessage('What happened?');
      expect(pickCalls(), hasLength(1), reason: '15k tokens is under 80k, but over the model\'s 6k');
      final thread = state().threads.single;
      expect((thread.picked, thread.droppedPicks), (true, 0), reason: 'the two picks fit: both read');
      expect(AppDatabase.decodeIdList(thread.recordingIds), ['a', 'c']);
    });

    test('picks over the budget: pick order, each whole, the dropped count and model kept; the line says so', () async {
      await seedFour();
      reply('{"recordings": [1, 2, 3]}');
      final vm = await open(_luna(6000));
      await vm.sendMessage('What happened?');
      final thread = state().threads.single;
      expect(AppDatabase.decodeIdList(thread.recordingIds), ['a', 'c'], reason: 'b (10k) no longer fits; c still does');
      expect((thread.picked, thread.scopeCount, thread.droppedPicks, thread.droppedForModel, thread.droppedForCapTokens),
          (true, 4, 1, AppConstants.openAiTextModel, null));
      final system = answerSystem();
      expect(system, contains('"Rec a"'));
      expect(system, contains('"Rec c"'));
      expect(system, isNot(contains('"Rec b"')));
      expect(system, contains('x' * 3968), reason: 'each pick whole, never cut');
      expect(state().messages.last.lookedIn, 2);
      expect(
          const LibraryScope.all().readLine(
              read: 2, of: thread.scopeCount, picked: true, tooLong: (count: thread.droppedPicks, model: 'GPT-6 Luna', capTokens: null)),
          'Read 2 of 4 recordings · 1 more picked was too long for GPT-6 Luna · Follow-ups use these 2');

      // A follow-up reads the same two.
      await vm.sendMessage('And then?');
      expect(pickCalls(), hasLength(1));
      expect(AppDatabase.decodeIdList(state().threads.single.recordingIds), ['a', 'c']);
    });

    test('picks over Ask\'s 200,000-token cap on a model that takes more: the cap is kept as the reason, not the model', () async {
      await _add(db, 'a', tokens: 150000, at: DateTime(2026, 11, 10));
      await _add(db, 'b', tokens: 100000, at: DateTime(2026, 11, 9));
      await _add(db, 'c', tokens: 40000, at: DateTime(2026, 11, 8));
      reply('{"recordings": [1, 2, 3]}');
      final luna = AppConstants.availableModels.firstWhere((m) => m.id == AppConstants.openAiTextModel);
      expect(LibraryAsk.transcriptBudget(luna.maxInputTokens).isAsksCap, isTrue);
      final vm = await open(luna);
      await vm.sendMessage('What happened?');
      expect(pickCalls(), hasLength(1), reason: '290k tokens: over readAllUnderTokens');
      final thread = state().threads.single;
      expect(AppDatabase.decodeIdList(thread.recordingIds), ['a', 'c'], reason: 'b no longer fits in 200k; c does');
      expect((thread.droppedPicks, thread.droppedForModel, thread.droppedForCapTokens), (1, null, 200000));
      expect(
          const LibraryScope.all().readLine(
              read: 2, of: 3, picked: true, tooLong: (count: 1, model: null, capTokens: thread.droppedForCapTokens)),
          'Read 2 of 3 recordings · 1 more picked didn’t fit in Ask’s 200,000-token limit · Follow-ups use these 2');
    });

    test('the top pick is read even when it alone is over the budget', () async {
      await seedFour();
      reply('{"recordings": [2, 1, 4]}');
      final vm = await open(_luna(5000));
      await vm.sendMessage('What happened?');
      final thread = state().threads.single;
      expect(AppDatabase.decodeIdList(thread.recordingIds), ['b']);
      expect(thread.droppedPicks, 2);
    });
  });

  test('the line: one or more picks too long, after what it read; none says nothing more', () {
    const budget = LibraryScope.filters(tag: 'budget');
    expect(budget.readParts(read: 2, of: 12, picked: true, tooLong: (count: 3, model: 'Claude Haiku 5.5', capTokens: null)),
        (what: 'Read 2 of 12 recordings tagged #budget · 3 more picked were too long for Claude Haiku 5.5', followUps: 'Follow-ups use these 2'));
    expect(const LibraryScope.all().readLine(read: 1, of: 12, picked: true, tooLong: (count: 1, model: 'Claude Haiku 5.5', capTokens: null)),
        'Read 1 of 12 recordings · 1 more picked was too long for Claude Haiku 5.5 · Follow-ups use this one');
    expect(const LibraryScope.all().readLine(read: 2, of: 12, picked: true, tooLong: (count: 3, model: null, capTokens: 200000)),
        'Read 2 of 12 recordings · 3 more picked didn’t fit in Ask’s 200,000-token limit · Follow-ups use these 2');
    expect(const LibraryScope.all().readLine(read: 4, of: 12, picked: true), 'Read 4 of 12 recordings · Follow-ups use these 4');
  });
}
