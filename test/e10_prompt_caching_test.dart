// E10 "Save on follow-up questions": Claude prompt caching for the recording
// chat and Ask across recordings. On (the default) with a Claude model, the
// system prompt's stable start (instructions, summary, transcript) goes as
// a cached block (Anthropic `cache_control`, Bedrock `cachePoint`); the
// answer-language line follows. The cache tokens the answer reports are
// priced at the model's cache rates in the answer's cost and its usage row.
// Off, or any other model: today's request and numbers exactly (the off
// path is also pinned by text_golden_requests_test).
import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/anthropic_client.dart';
import 'package:holo/core/api/bedrock_client.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/key_health.dart' show hasKeyProvider;
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/services/usage_logger.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/core/widgets/glass_switch.dart';
import 'package:holo/core/widgets/rich_select.dart';
import 'package:holo/features/backup/services/settings_transfer.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/chat/services/library_ask.dart';
import 'package:holo/features/chat/view_models/chat_view_model.dart';
import 'package:holo/features/chat/view_models/library_chat_view_model.dart';
import 'package:holo/features/chat/widgets/chat_composer.dart' show ChatModelChip;
import 'package:holo/features/chat/widgets/save_on_follow_ups.dart';
import 'package:holo/features/home/providers/recordings_provider.dart' show clockProvider;
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_harness.dart';
import 'support/fake_http.dart';
import 'support/platform_mocks.dart';
import 'support/seed.dart';

const _sonnet = AppConstants.anthropicSonnet;
const _bedrockOpus = 'global.anthropic.claude-opus-5-5';
const _context = '[#1 0:00] Ann: We need a budget.\n[#2 0:04] Ben: Approved.';
const _keys = ProviderKeys(anthropic: 'sk-ant-e10', bedrock: 'ABSKe10', openai: 'sk-e10', bedrockRegion: 'us-west-2');

String _event(Map<String, dynamic> json) => 'event: ${json['type']}\ndata: ${jsonEncode(json)}\n\n';

/// An Anthropic stream whose `message_start` reports [input] uncached
/// tokens plus [written] / [read] cache tokens.
FakeReply _claudeStream(String text, {int input = 40, int output = 12, int written = 0, int read = 0}) => FakeReply(200,
    contentType: 'text/event-stream',
    body: _event({
          'type': 'message_start',
          'message': {
            'model': _sonnet,
            'usage': {
              'input_tokens': input,
              'cache_creation_input_tokens': written,
              'cache_read_input_tokens': read,
              'output_tokens': 1,
            },
          },
        }) +
        _event({
          'type': 'content_block_delta',
          'index': 0,
          'delta': {'type': 'text_delta', 'text': text},
        }) +
        _event({
          'type': 'message_delta',
          'delta': {'stop_reason': 'end_turn'},
          'usage': {'output_tokens': output},
        }) +
        _event({'type': 'message_stop'}));

Uint8List _u32(int v) => Uint8List(4)..buffer.asByteData().setUint32(0, v);
Uint8List _u16(int v) => Uint8List(2)..buffer.asByteData().setUint16(0, v);

Uint8List _frame(String type, Map<String, dynamic> payload) {
  final h = BytesBuilder();
  ({':event-type': type, ':content-type': 'application/json', ':message-type': 'event'}).forEach((name, value) {
    final v = utf8.encode(value);
    h
      ..addByte(name.length)
      ..add(utf8.encode(name))
      ..addByte(7)
      ..add(_u16(v.length))
      ..add(v);
  });
  final headers = h.toBytes();
  final body = utf8.encode(jsonEncode(payload));
  return (BytesBuilder()
        ..add(_u32(12 + headers.length + body.length + 4))
        ..add(_u32(headers.length))
        ..add(_u32(0))
        ..add(headers)
        ..add(body)
        ..add(_u32(0)))
      .toBytes();
}

FakeReply _bedrockStream({int written = 0, int read = 0}) => FakeReply(200,
    contentType: 'application/vnd.amazon.eventstream',
    stream: Stream<List<int>>.fromIterable([
      _frame('contentBlockDelta', {
        'delta': {'text': 'Approved.'},
        'contentBlockIndex': 0,
      }),
      _frame('messageStop', {'stopReason': 'end_turn'}),
      _frame('metadata', {
        'usage': {'inputTokens': 30, 'outputTokens': 5, 'cacheWriteInputTokens': written, 'cacheReadInputTokens': read},
      }),
    ]));

Future<List<UsageLog>> _logs(AppDatabase db) =>
    (db.select(db.usageLogs)..orderBy([(t) => OrderingTerm.asc(t.id)])).get();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();

  /// Streams one question through ChatService and returns the cache tokens reported.
  Future<List<List<int>>> ask(String model, {bool cache = true, String? system, int stable = 0}) async {
    final cacheUsage = <List<int>>[];
    await ChatService()
        .sendMessageStream('What was decided?', _context, const [],
            model: model,
            keys: _keys,
            summary: 'Budget talk.',
            citations: true,
            system: system,
            systemStable: stable,
            cache: cache,
            onCacheUsage: (w, r) => cacheUsage.add([w, r]))
        .drain<void>();
    return cacheUsage;
  }

  group('requests', () {
    setUp(() {
      mockStorage();
      http.reset((_) => _claudeStream('Approved.', written: 900));
    });

    test('Anthropic, on: system = the cached stable start, then the language line; the text is unchanged', () async {
      final usage = await ask(_sonnet);
      final full = ChatService.systemPrompt(_context, summary: 'Budget talk.', citations: true, question: 'What was decided?');
      final parts = ChatService.systemPromptParts(_context, summary: 'Budget talk.', citations: true, question: 'What was decided?');
      expect(parts.text, full);
      final system = http.requests.single.json['system'] as List;
      expect(system, [
        {'type': 'text', 'text': full.substring(0, parts.stable), 'cache_control': {'type': 'ephemeral'}},
        {'type': 'text', 'text': full.substring(parts.stable)},
      ]);
      expect((system[0]['text'] as String).endsWith('Transcript:\n$_context'), isTrue);
      expect((system[1]['text'] as String).trim(), startsWith('Answer in'));
      expect(usage, [
        [900, 0],
      ]);
    });

    test('Anthropic, off: system is today’s single string, no cache_control anywhere', () async {
      final usage = await ask(_sonnet, cache: false);
      final body = http.requests.single.body;
      expect(http.requests.single.json['system'],
          ChatService.systemPrompt(_context, summary: 'Budget talk.', citations: true, question: 'What was decided?'));
      expect(body.contains('cache_control'), isFalse);
      expect(usage, isEmpty);
    });

    test('Bedrock Claude, on: a cachePoint after the stable start; off: one text block', () async {
      http.reset((_) => _bedrockStream(written: 700));
      final usage = await ask(_bedrockOpus);
      final parts = ChatService.systemPromptParts(_context, summary: 'Budget talk.', citations: true, question: 'What was decided?');
      expect(http.requests.single.json['system'], [
        {'text': parts.text.substring(0, parts.stable)},
        {
          'cachePoint': {'type': 'default'},
        },
        {'text': parts.text.substring(parts.stable)},
      ]);
      expect(usage, [
        [700, 0],
      ]);

      http.reset((_) => _bedrockStream());
      await ask(_bedrockOpus, cache: false);
      expect(http.requests.single.json['system'], [
        {'text': parts.text},
      ]);
    });

    test('a non-Claude model is sent exactly as with the switch off', () async {
      http.reset((_) => FakeReply.sse(['Approved.'], promptTokens: 100, completionTokens: 5));
      final usage = await ask(AppConstants.openAiTextModel);
      final on = http.requests.single.body;
      http.reset((_) => FakeReply.sse(['Approved.'], promptTokens: 100, completionTokens: 5));
      await ask(AppConstants.openAiTextModel, cache: false);
      expect(on, http.requests.single.body);
      expect(usage, isEmpty);
    });

    test('Ask across recordings: the stable start runs through the transcripts; the picked-recordings note moves after them only when cacheable',
        () async {
      final today = DateTime(2026, 11, 21);
      String prompt({required bool followUp, bool cacheable = false}) => LibraryAsk.systemPromptParts('CTX',
              today: today, scopeLabel: 'All', lookedIn: 3, scopeCount: 9, followUp: followUp, question: 'Q', cacheable: cacheable)
          .text;
      // Off: exactly the old prompt, note before the transcripts.
      final old = LibraryAsk.systemPrompt('CTX',
          today: today, scopeLabel: 'All', lookedIn: 3, scopeCount: 9, followUp: false, question: 'Q');
      expect(prompt(followUp: false), old);
      expect(old.indexOf('You were given'), lessThan(old.indexOf('Transcripts:')));
      // On: the first question and a follow-up share the same stable start.
      final first = LibraryAsk.systemPromptParts('CTX',
          today: today, scopeLabel: 'All', lookedIn: 3, scopeCount: 9, followUp: false, question: 'Q', cacheable: true);
      final next = LibraryAsk.systemPromptParts('CTX',
          today: today, scopeLabel: 'All', lookedIn: 3, scopeCount: 9, followUp: true, question: 'Q2', cacheable: true);
      expect(first.text.substring(0, first.stable), next.text.substring(0, next.stable));
      expect(first.text.substring(0, first.stable).endsWith('Transcripts:\nCTX'), isTrue);
      expect(first.text.indexOf('You were given'), greaterThan(first.stable));
      // Same sentences, only the order differs.
      String words(String s) => (s.split(RegExp(r'\s+'))..sort()).join(' ');
      expect(words(first.text), words(old));

      http.reset((_) => _claudeStream('Tight.', read: 800));
      final usage = await ask(_sonnet, system: next.text, stable: next.stable);
      expect((http.requests.single.json['system'] as List).first,
          {'type': 'text', 'text': next.text.substring(0, next.stable), 'cache_control': {'type': 'ephemeral'}});
      expect(usage, [
        [0, 800],
      ]);
    });

    test('non-streamed Anthropic and Bedrock report cache tokens too', () async {
      http.reset((_) => FakeReply.json(200, {
            'model': _sonnet,
            'content': [
              {'type': 'text', 'text': 'Hi'}
            ],
            'stop_reason': 'end_turn',
            'usage': {'input_tokens': 5, 'output_tokens': 2, 'cache_creation_input_tokens': 10, 'cache_read_input_tokens': 600},
          }));
      final got = <List<int>>[];
      await AnthropicClient(apiKey: 'sk-ant-e10').createMessage(const [
        {'role': 'user', 'content': 'q'}
      ], model: _sonnet, systemPrompt: 'abc', cachePrefix: 2, onCacheTokens: (w, r) => got.add([w, r]));
      expect(http.requests.single.json['system'], [
        {'type': 'text', 'text': 'ab', 'cache_control': {'type': 'ephemeral'}},
        {'type': 'text', 'text': 'c'},
      ]);
      http.reset((_) => FakeReply.json(200, {
            'output': {
              'message': {
                'content': [
                  {'text': 'Hi'}
                ],
              },
            },
            'stopReason': 'end_turn',
            'usage': {'inputTokens': 5, 'outputTokens': 2, 'cacheWriteInputTokens': 0, 'cacheReadInputTokens': 640},
          }));
      await BedrockClient(apiKey: 'ABSKe10').invokeModel(_bedrockOpus, const [
        {'role': 'user', 'content': 'q'}
      ], systemPrompt: 'abc', cachePrefix: 3, onCacheTokens: (w, r) => got.add([w, r]));
      expect(http.requests.single.json['system'], [
        {'text': 'abc'},
        {
          'cachePoint': {'type': 'default'},
        },
      ]);
      expect(got, [
        [10, 600],
        [0, 640],
      ]);
    });
  });

  group('pricing', () {
    test('cache rates: writes 1.25x input on every model; reads per Anthropic’s table', () {
      // Both rates on the same day: before any price change, and on the day
      // of each one, so the test means the same whenever it runs.
      final days = {DateTime.utc(2026, 11, 13), for (final c in ApiPricing.priceChanges) c.from};
      final gemini4Writes = DateTime.utc(2027, 1, 12);
      for (final id in ApiPricing.promptCachePricing.keys) {
        for (final day in days) {
          // Meta (dev.meta.ai/docs/prompt-caching) and Gemini's implicit cache
          // (aistudio.google.com/docs/caching) bill no cache write: their write
          // rate is the input rate. Gemini 4 bills it from 2027-01-12.
          final free = switch (ApiPricing.knownProvider(id)) {
            'meta' => true,
            'gemini' => !(id.startsWith('gemini-4-') || id == AppConstants.geminiHelium) || day.isBefore(gemini4Writes),
            _ => false,
          };
          expect(ApiPricing.cacheRates(id, at: day)!.$1,
              closeTo(ApiPricing.chatRates(id, at: day)!.$1 * (free ? 1.0 : 1.25), 1e-9),
              reason: '$id on $day');
        }
      }
      expect(ApiPricing.cacheReadShare(AppConstants.anthropicFable), closeTo(0.025, 1e-9));
      expect(ApiPricing.cacheReadShare(AppConstants.anthropicOpus), closeTo(0.05, 1e-9));
      expect(ApiPricing.cacheReadShare(AppConstants.anthropicSonnet), closeTo(0.05, 1e-9));
      expect(ApiPricing.cacheReadShare(AppConstants.anthropicHaiku), closeTo(0.1, 1e-9));
      expect(ApiPricing.cacheReadShare('claude-opus-5'), closeTo(0.1, 1e-9));
      expect(ApiPricing.cacheReadShare('global.anthropic.claude-sonnet-5-6'), closeTo(0.05, 1e-9));
      expect(cacheSharePercent(0.025), '2.5%');
      expect(cacheSharePercent(0.05), '5%');
      expect(cacheSharePercent(0.1), '10%');
    });

    test('only Claude models (Anthropic, built-in Bedrock) cache', () {
      for (final m in AppConstants.availableModels) {
        final claude = m.provider == 'anthropic' || (m.provider == 'bedrock' && m.id.contains('anthropic.claude'));
        expect(ApiPricing.supportsPromptCache(m.id), claude, reason: m.id);
      }
    });

    test('textCost: cache tokens at the cache rates; none = exactly the old cost', () {
      expect(UsageLogger.textCost(_sonnet, 1000, 200), ApiPricing.calculateChatCost(_sonnet, 1000, 200));
      expect(UsageLogger.textCost(_sonnet, 1000, 200, cacheWriteTokens: 0, cacheReadTokens: 0),
          ApiPricing.calculateChatCost(_sonnet, 1000, 200));
      // Sonnet 5.6: $2 in, $10 out, $2.50 write, $0.10 read per 1M.
      expect(UsageLogger.textCost(_sonnet, 1000, 200, cacheWriteTokens: 10000),
          closeTo((1000 * 2 + 200 * 10 + 10000 * 2.5) / 1e6, 1e-12));
      expect(UsageLogger.textCost(_sonnet, 1000, 200, cacheReadTokens: 10000),
          closeTo((1000 * 2 + 200 * 10 + 10000 * 0.1) / 1e6, 1e-12));
      expect(ApiPricing.calculateCacheCost(AppConstants.anthropicFable, 1000000, 1000000), closeTo(10.20, 1e-9));
      // A model without cache rates bills reported cache tokens at its input rate.
      expect(ApiPricing.calculateCacheCost('mistralai/mistral-large-4-0', 1000, 1000), closeTo(2000 * 0.70 / 1e6, 1e-12));
    });

    test('a usage row: all input tokens, the cache-priced cost', () async {
      final db = memoryDb();
      final cost = await UsageLogger.text(db, UsageOp.chat,
          billedModel: _sonnet, inputTokens: 50, outputTokens: 20, cacheWriteTokens: 0, cacheReadTokens: 8000, recordingId: 'r1');
      final row = (await _logs(db)).single;
      expect((row.inputTokens, row.outputTokens, row.costUsd), (8050, 20, cost));
      expect(cost, closeTo((50 * 2 + 20 * 10 + 8000 * 0.1) / 1e6, 1e-12));
      await db.close();
    });
  });

  group('chats', () {
    late AppDatabase db;
    late ProviderContainer container;

    Future<void> seed() async {
      await seedRecording(db, 'r1', title: 'Budget sync', audioPath: '/r.m4a');
      await seedTranscript(db, 'r1', id: 't1', summary: 'Budget approved.', lines: [
        ('A', 'Ann', 0, 4000, 'We need a budget.'),
        ('B', 'Ben', 239000, 243000, 'The budget is approved.'),
      ]);
    }

    void setUpWith(Map<String, Object> prefs) {
      mockStorage(
        prefs: {PrefKeys.dataUseConsent: true, PrefKeys.defaultChatModel: _sonnet, ...prefs},
        keys: {ApiProvider.anthropic.secureStorageKey: 'sk-ant-e10'},
      );
      db = memoryDb();
      container = dbContainer(db, [clockProvider.overrideWithValue(() => DateTime(2026, 11, 21, 10))]);
    }

    tearDown(() async {
      container.dispose();
      await db.close();
    });

    Future<ChatViewModel> openChat() async {
      container.listen(chatViewModelProvider('r1'), (_, _) {});
      await container.read(chatViewModelProvider('r1').future);
      return container.read(chatViewModelProvider('r1').notifier);
    }

    test('recording chat, default on: 2 questions; write then read, priced and logged', () async {
      setUpWith({});
      await seed();
      var n = 0;
      http.reset((_) => n++ == 0 ? _claudeStream('Yes.', written: 3000) : _claudeStream('Ben.', read: 3000));
      final chat = await openChat();
      await chat.sendMessage('Was it approved?');
      await chat.sendMessage('Who approved it?');
      for (final r in http.requests) {
        expect((r.json['system'] as List).first['cache_control'], {'type': 'ephemeral'});
      }
      final rows = await _logs(db);
      expect([for (final r in rows) (r.inputTokens, r.outputTokens)], [(3040, 12), (3040, 12)]);
      expect(rows[0].costUsd, closeTo((40 * 2 + 12 * 10 + 3000 * 2.5) / 1e6, 1e-12));
      expect(rows[1].costUsd, closeTo((40 * 2 + 12 * 10 + 3000 * 0.1) / 1e6, 1e-12));
      // Each answer's cost is its row's.
      final answers = (await db.getChatMessages('r1')).where((m) => m.role == 'assistant').toList();
      expect([for (final a in answers) a.costUsd], [rows[0].costUsd, rows[1].costUsd]);
    });

    test('recording chat, switched off: today’s request and row', () async {
      setUpWith({PrefKeys.saveOnFollowUps: false});
      await seed();
      http.reset((_) => _claudeStream('Yes.'));
      await (await openChat()).sendMessage('Was it approved?');
      expect(http.requests.single.json['system'], isA<String>());
      final row = (await _logs(db)).single;
      expect((row.inputTokens, row.outputTokens, row.costUsd), (40, 12, ApiPricing.calculateChatCost(_sonnet, 40, 12)));
    });

    test('Ask across recordings, on: cached transcripts, read priced', () async {
      setUpWith({});
      await seedRecording(db, 'a', title: 'Weekly sync', durationMs: 600000, transcribed: true, createdAt: DateTime(2026, 11, 7));
      await seedTranscript(db, 'a', id: 't-a', lines: [('A', 'A', 0, 10000, 'The budget is tight.')]);
      http.reset((_) => _claudeStream('It is tight. [#1]', read: 2000));
      container.listen(libraryChatViewModelProvider, (_, _) {});
      await container.read(libraryChatViewModelProvider.future);
      await container.read(libraryChatViewModelProvider.notifier).sendMessage('How is the budget?');
      final system = http.requests.single.json['system'] as List;
      expect(system.first['cache_control'], {'type': 'ephemeral'});
      expect((system.first['text'] as String).contains('Transcripts:\n'), isTrue);
      final row = (await _logs(db)).single;
      expect((row.inputTokens, row.recordingId), (2040, null));
      expect(row.costUsd, closeTo((40 * 2 + 12 * 10 + 2000 * 0.1) / 1e6, 1e-12));
    });
  });

  group('the setting', () {
    setUp(() => mockStorage());

    test('default on; the switch saves it', () async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect((await c.read(settingsProvider.future)).saveOnFollowUps, isTrue);
      expect(const SettingsState().saveOnFollowUps, isTrue);
      await c.read(settingsProvider.notifier).setSaveOnFollowUps(false);
      expect(c.read(settingsProvider).value!.saveOnFollowUps, isFalse);
      expect((await SharedPreferences.getInstance()).getBool(PrefKeys.saveOnFollowUps), isFalse);
    });

    test('export / import: exported (true by default), restored, a wrong type ignored', () async {
      final t = SettingsTransfer();
      expect((await t.buildSettingsMap())['save_on_follow_ups'], isTrue);
      await t.applySettingsMap({'version': 1, 'save_on_follow_ups': false});
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(PrefKeys.saveOnFollowUps), isFalse);
      expect((await t.buildSettingsMap())['save_on_follow_ups'], isFalse);
      await t.applySettingsMap({'version': 1, 'save_on_follow_ups': 'yes'});
      expect(prefs.getBool(PrefKeys.saveOnFollowUps), isFalse);
    });
  });

  group('Chat model menu', () {
    final claude = AppConstants.availableModels.firstWhere((m) => m.id == _sonnet);
    final bedrockClaude = AppConstants.availableModels.firstWhere((m) => m.id == _bedrockOpus);
    final gpt = AppConstants.availableModels.firstWhere((m) => m.id == AppConstants.openAiTextModel);

    setUp(() => mockStorage());

    Future<void> openMenu(WidgetTester tester, AIModel model, {double scale = 1, TextDirection dir = TextDirection.ltr}) async {
      tester.view.physicalSize = const Size(412, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      // The builder wraps the Navigator, so the menu route gets the scale
      // and direction too.
      await tester.pumpWidget(ProviderScope(
        overrides: [hasKeyProvider.overrideWith((ref, p) => true)],
        child: MaterialApp(
          theme: AppTheme.fromMode(HoloThemeId.pastel),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
            child: Directionality(textDirection: dir, child: child!),
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: ChatModelChip(model: model, onChanged: (_) {}, transcriptChars: 40000),
            ),
          ),
        ),
      ));
      await tester.pump();
      await tester.tap(find.byType(ChatModelChip));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
    }

    testWidgets('shows the switch for Claude (Anthropic and Bedrock), not for others', (tester) async {
      await openMenu(tester, claude);
      expect(find.text('Chat model'), findsOneWidget);
      expect(find.text(saveOnFollowUpsLabel), findsOneWidget);
      expect(find.text(saveOnFollowUpsHelp), findsOneWidget);
      expect(find.text(saveOnFollowUpsLink), findsOneWidget);
      expect(tester.widget<GlassSwitch>(find.byType(GlassSwitch)).value, isTrue);
      await tester.tapAt(const Offset(5, 5)); // the scrim closes it
      await tester.pump(const Duration(milliseconds: 600));

      await openMenu(tester, bedrockClaude);
      expect(find.text(saveOnFollowUpsLabel), findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pump(const Duration(milliseconds: 600));

      await openMenu(tester, gpt);
      expect(find.byType(RichMenuRow<AIModel>), findsWidgets);
      expect(find.text(saveOnFollowUpsLabel), findsNothing);
    });

    testWidgets('a tap on the row turns it off and saves; the menu stays open', (tester) async {
      await openMenu(tester, claude);
      await tester.tap(find.text(saveOnFollowUpsLabel));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.widget<GlassSwitch>(find.byType(GlassSwitch)).value, isFalse);
      expect((await SharedPreferences.getInstance()).getBool(PrefKeys.saveOnFollowUps), isFalse);
      expect(find.text('Chat model'), findsOneWidget);
    });

    testWidgets('How it works: the model’s own figures', (tester) async {
      await openMenu(tester, claude);
      await tester.tap(find.text(saveOnFollowUpsLink));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('about 25% more'), findsOneWidget);
      expect(find.textContaining('about 5% of the normal price'), findsOneWidget);
      expect(find.textContaining('Very short transcripts'), findsOneWidget);
      expect(find.textContaining('Your question and the answer'), findsOneWidget);
      await tester.tap(find.text('Got it'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Got it'), findsNothing);
      expect(find.text(saveOnFollowUpsLabel), findsOneWidget);
    });

    testWidgets('48 dp targets, one switch node for screen readers, text scale 2 and RTL fit', (tester) async {
      final semantics = tester.ensureSemantics();
      await openMenu(tester, claude, scale: 2, dir: TextDirection.rtl);
      expect(tester.takeException(), isNull);
      final row = find.ancestor(of: find.text(saveOnFollowUpsLabel), matching: find.byType(MergeSemantics)).first;
      expect(tester.getSize(row).height, greaterThanOrEqualTo(48));
      final link = find.ancestor(of: find.text(saveOnFollowUpsLink), matching: find.byType(ConstrainedBox)).first;
      expect(tester.getSize(link).height, greaterThanOrEqualTo(48));
      // RTL: the switch sits on the left of its label.
      expect(tester.getCenter(find.byType(GlassSwitch)).dx, lessThan(tester.getCenter(find.text(saveOnFollowUpsLabel)).dx));
      final node = tester.getSemantics(find.byType(GlassSwitch));
      expect(node.label, contains(saveOnFollowUpsLabel));
      semantics.dispose();
    });
  });
}
