// 2026-11-13 model-list update: Claude Fable 5.2 (Anthropic + Bedrock),
// Gemini 4 Carbon + 4 Hydrogen, OpenRouter DeepSeek snapshot + Meta Muse
// Ember; remaps of the replaced ids (saved defaults, settings import, the
// removed gpt-transcribe speech model); dated Gemini price changes.
// 2026-12-25: Claude Opus / Sonnet 5.6 and Gemini Helium.
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/api/anthropic_client.dart';
import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/model_names.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/features/backup/services/backup_service.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/settings/widgets/model_select.dart';
import 'support/app_harness.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.reply);

  final Object Function(int call) reply;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(options);
    return ResponseBody.fromString(jsonEncode(reply(requests.length - 1)), 200, headers: {
      Headers.contentTypeHeader: ['application/json'],
    });
  }

  @override
  void close({bool force = false}) {}
}

/// The form fields (not the file) of a transcription request.
Map<String, List<String>> _fields(RequestOptions o) {
  final out = <String, List<String>>{};
  for (final e in (o.data as FormData).fields) {
    (out[e.key] ??= []).add(e.value);
  }
  return out;
}

const _old = {
  'claude-fable-5-1': 'claude-fable-5-2',
  'global.anthropic.claude-fable-5-1': 'global.anthropic.claude-fable-5-2',
  'deepseek/deepseek-v4.1-flash': 'deepseek/deepseek-v4.1-flash-1214',
  'deepseek/deepseek-v4.1-flash-1017': 'deepseek/deepseek-v4.1-flash-1214',
  'meta-llama/llama-4-maverick': AppConstants.metaMuseEmber,
  // Straight to Meta since 2026-11-21.
  'meta/muse-ember': AppConstants.metaMuseEmber,
  // Retired 2026-12-14.
  'muse-ember-1.0': AppConstants.metaMuseEmber,
  'gemini-4-argon': AppConstants.geminiCarbon,
  'gpt-6.2-astra': 'gpt-6.3-astra',
  // Retired 2026-12-25.
  'claude-opus-5-5': AppConstants.anthropicOpus,
  'claude-sonnet-5-5': AppConstants.anthropicSonnet,
  'global.anthropic.claude-sonnet-5-5': 'global.anthropic.claude-sonnet-5-6',
  'gemini-4-hydrogen': AppConstants.geminiHelium,
};

List<AIModel> _of(String provider) => AppConstants.availableModels.where((m) => m.provider == provider).toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() => ApiPricing.now = DateTime.now);

  group('model menus', () {
    test('Anthropic and Bedrock offer Claude Fable 5.2 at \$8 / \$40, not 5.1', () {
      for (final (provider, id) in [('anthropic', 'claude-fable-5-2'), ('bedrock', 'global.anthropic.claude-fable-5-2')]) {
        final fable = _of(provider).first;
        expect((fable.id, fable.displayName, fable.creature), (id, 'Claude Fable 5.2', ModelCreature.dragon));
        expect(ApiPricing.chatRates(id), (8.00, 40.00));
        expect(_of(provider).map((m) => m.displayName), isNot(contains('Claude Fable 5.1')));
      }
      expect(_of('anthropic').map((m) => m.displayName), ['Claude Fable 5.2', 'Claude Opus 5.6', 'Claude Sonnet 5.6', 'Claude Haiku 5.5']);
      expect(AnthropicClient.fallbackModels, contains('claude-fable-5-2'));
      expect(AnthropicClient.buildBody(const [{'role': 'user', 'content': 'q'}], model: 'claude-fable-5-2')['fallbacks'], 'default');
    });

    test('Bedrock: Claude Opus 5.6 before 5.5, both offered; 5.6 has Fable 5.2’s notice', () {
      final bedrock = {for (final m in _of('bedrock')) m.id: m};
      final ids = bedrock.keys.toList();
      const opus56 = 'global.anthropic.claude-opus-5-6';
      const opus55 = 'global.anthropic.claude-opus-5-5';
      expect(ids, containsAll([opus56, opus55]));
      expect(ids.indexOf(opus56), lessThan(ids.indexOf(opus55)));
      final notice = bedrock['global.anthropic.claude-fable-5-2']!.notice;
      expect(notice, isNotNull);
      expect(bedrock[opus56]!.notice, notice);
      expect(bedrock[opus55]!.notice, isNull);
    });

    test('Gemini: strongest to cheapest, with Carbon, Helium and Neon added and the old three kept', () {
      ApiPricing.now = () => DateTime.utc(2026, 11, 13);
      final gemini = _of('gemini');
      expect([for (final m in gemini) (m.id, m.displayName, m.strength)], [
        ('gemini-4-carbon', 'Gemini 4 Carbon', 'Strongest Gemini · deep reasoning'),
        ('gemini-4-neon', 'Gemini 4 Neon', 'Newest · fast, strong reasoning'),
        ('gemini-helium', 'Gemini Helium', 'Newest · everyday summaries'),
        ('gemini-3.8-flash', 'Gemini 3.8 Flash', 'Fast and low cost'),
        ('gemini-3.5-flash-lite', 'Gemini 3.5 Flash-Lite', 'Low cost · great for tags'),
        ('gemini-3.1-flash-lite', 'Gemini 3.1 Flash-Lite', 'Cheapest · older model'),
      ]);
      expect(ApiPricing.chatRates('gemini-4-carbon'), (2.00, 10.00));
      expect(ApiPricing.chatRates('gemini-helium'), (1.50, 7.50));
      final items = modelSelectItems(gemini);
      expect(items.map((i) => i.group).toSet(), {'Gemini'});
      expect(items.map((i) => i.sub).first, 'Strongest Gemini · deep reasoning');
    });

    test('Gemini 3.1 Flash-Lite: \$0.25 / \$1.50, "Ends May 2027", defaults unchanged', () {
      final m = _of('gemini').firstWhere((m) => m.id == AppConstants.geminiFlashLite31);
      expect((m.creature, m.notice), (ModelCreature.hummingbird, 'Ends May 2027'));
      expect(ApiPricing.chatRates('gemini-3.1-flash-lite'), (0.25, 1.50));
      expect(ApiPricing.calculateChatCost('gemini-3.1-flash-lite', 1000000, 1000000), closeTo(1.75, 1e-9));
      expect(ApiPricing.knownProvider('gemini-3.1-flash-lite'), 'gemini');
      expect(modelSelectItems([m]).single.sub, 'Ends May 2027 · Cheapest · older model');
      expect(AppConstants.defaultChatModel, AppConstants.geminiFlashLite);
      expect(AppConstants.defaultTextModelFor(ApiProvider.gemini), AppConstants.geminiFlashLite);
    });

    test('OpenRouter: Mistral Large 4 and the dated DeepSeek snapshot (default); Meta’s Muse models are Meta’s own', () {
      expect([for (final m in _of('openrouter')) (m.id, m.displayName)], [
        ('mistralai/mistral-large-4-0', 'Mistral Large 4'),
        ('deepseek/deepseek-v4.1-flash-1214', 'DeepSeek V4.1 Flash'),
      ]);
      expect([for (final m in _of('meta')) (m.id, m.displayName)], [
        ('muse-wonder-1.0', 'Meta Muse Wonder'),
        ('muse-spark-1.3', 'Meta Muse Spark 1.3'),
        (AppConstants.metaMuseEmber, 'Meta Muse Ember 1.1'),
      ]);
      expect(ApiPricing.chatRates('deepseek/deepseek-v4.1-flash-1214'), (0.30, 1.20));
      expect(ApiPricing.chatRates('meta/muse-ember'), (0.10, 0.50));
      expect(AppConstants.defaultTextModelFor(ApiProvider.openrouter), 'deepseek/deepseek-v4.1-flash-1214');
      expect(ApiPricing.knownProvider('meta/muse-ember'), 'openrouter');
    });

    test('speech menu: Gemini, GPT-4o Transcribe ("Ends Feb 2027") and Muse; no GPT Transcribe', () {
      final items = modelSelectItems(AppConstants.transcriptionModels, groups: kSpeechModelGroups);
      expect([for (final i in items) (i.label, i.sub, i.meta)], [
        ('Gemini 3.5 Transcribe', 'Low cost', '\$0.31/hr'),
        ('Gemini Transcribe 1', 'Newest · low cost', '\$0.19/hr'),
        ('GPT-4o Transcribe', 'Ends Feb 2027 · Most accurate', '\$0.36/hr'),
        ('Muse Voice Transcribe 1.0', 'Cheapest · quick drafts', '\$0.18/hr'),
        ('Deepgram Nova-3', 'Handles mixed languages', '\$0.31/hr'),
      ]);
      // The phone's models are in no menu yet; their price reads "Free".
      expect(items.map((i) => i.value.id), isNot(contains(AppConstants.transcriptionModelLocal)));
      expect(ApiPricing.formatCostPerHour(AppConstants.transcriptionModelLocal), ApiPricing.freeLabel);
      expect(ApiPricing.transcriptionPricing.keys, isNot(contains('gpt-transcribe')));
      // Gemini Transcribe 1 is the default; the other defaults are unchanged.
      expect(AppConstants.defaultTranscriptionModel, AppConstants.transcriptionModelGeminiTranscribe1);
      expect(AppConstants.defaultTranscriptionModelFor(ApiProvider.openai), AppConstants.transcriptionModelDiarize);
      expect(AppConstants.defaultChatModel, AppConstants.geminiFlashLite);
    });

    test('every "Cheapest" line is the cheapest model of its provider', () {
      ApiPricing.now = () => DateTime.utc(2026, 11, 13);
      for (final list in [AppConstants.availableModels, AppConstants.transcriptionModels]) {
        for (final m in list.where((m) => m.strength!.startsWith('Cheapest'))) {
          for (final other in list.where((o) => o.provider == m.provider && o != m)) {
            expect(ApiPricing.costPerHour(m.id)!, lessThan(ApiPricing.costPerHour(other.id)!), reason: '${m.id} vs ${other.id}');
          }
        }
      }
    });

    test('replaced models are never offered but still read and price properly', () {
      final offered = AppConstants.availableModels.map((m) => m.id).toSet();
      for (final old in _old.keys) {
        expect(offered, isNot(contains(old)), reason: old);
        expect(ApiPricing.chatRates(old), isNotNull, reason: old);
      }
      expect(modelDisplayName(AppConstants.availableModels, 'claude-fable-5-1'), 'Claude Fable 5.1');
      expect(modelDisplayName(AppConstants.availableModels, 'global.anthropic.claude-fable-5-1'), 'Claude Fable 5.1');
      expect(modelDisplayName(AppConstants.availableModels, 'meta-llama/llama-4-maverick'), 'Llama 4 Maverick');
      expect(modelDisplayName(AppConstants.availableModels, 'deepseek/deepseek-v4.1-flash'), 'DeepSeek V4.1 Flash');
      expect(modelDisplayName(AppConstants.availableModels, 'meta/muse-ember'), 'Meta Muse Ember');
    });
  });

  group('remaps', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
    });

    test('replacementModelId: each replaced id goes to its successor, a built-in', () {
      final offered = AppConstants.availableModels.map((m) => m.id).toSet();
      for (final MapEntry(key: old, value: now) in _old.entries) {
        expect(AppConstants.replacementModelId(old, 'fb'), now, reason: old);
        expect(offered, contains(now));
      }
    });

    test('saved defaults on a replaced id are moved and saved on load', () async {
      SharedPreferences.setMockInitialValues({
        PrefKeys.defaultChatModel: 'claude-fable-5-1',
        PrefKeys.defaultSummaryModel: 'global.anthropic.claude-fable-5-1',
        PrefKeys.defaultTagModel: 'meta-llama/llama-4-maverick',
      });
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final s = await c.read(settingsProvider.future);
      expect((s.defaultChatModel, s.defaultSummaryModel, s.defaultTagModel),
          ('claude-fable-5-2', 'global.anthropic.claude-fable-5-2', AppConstants.metaMuseEmber));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(PrefKeys.defaultTagModel), AppConstants.metaMuseEmber);

      SharedPreferences.setMockInitialValues({PrefKeys.defaultChatModel: 'deepseek/deepseek-v4.1-flash'});
      final c2 = ProviderContainer();
      addTearDown(c2.dispose);
      expect((await c2.read(settingsProvider.future)).defaultChatModel, 'deepseek/deepseek-v4.1-flash-1214');

      // Muse Ember picked on OpenRouter before 2026-11-21 moves to Meta's own.
      SharedPreferences.setMockInitialValues({PrefKeys.defaultSummaryModel: 'meta/muse-ember'});
      final c3 = ProviderContainer();
      addTearDown(c3.dispose);
      expect((await c3.read(settingsProvider.future)).defaultSummaryModel, AppConstants.metaMuseEmber);
    });

    test('a settings import with replaced ids lands on the new ones', () async {
      await BackupService().applySettingsMap({
        'version': 1,
        'default_chat_model': 'deepseek/deepseek-v4.1-flash',
        'default_summary_model': 'claude-fable-5-1',
        'default_tag_model': 'global.anthropic.claude-fable-5-1',
      });
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('default_chat_model'), 'deepseek/deepseek-v4.1-flash-1214');
      expect(prefs.getString('default_summary_model'), 'claude-fable-5-2');
      expect(prefs.getString('default_tag_model'), 'global.anthropic.claude-fable-5-2');
    });

    test('a saved pick on Bedrock Opus 5.5 or 5.6 stays on it, on load and on import', () async {
      for (final id in ['global.anthropic.claude-opus-5-5', 'global.anthropic.claude-opus-5-6']) {
        SharedPreferences.setMockInitialValues({PrefKeys.defaultChatModel: id});
        final c = ProviderContainer();
        addTearDown(c.dispose);
        expect((await c.read(settingsProvider.future)).defaultChatModel, id);
        expect((await SharedPreferences.getInstance()).getString(PrefKeys.defaultChatModel), id);

        SharedPreferences.setMockInitialValues({});
        await BackupService().applySettingsMap({'version': 1, 'default_summary_model': id});
        expect((await SharedPreferences.getInstance()).getString('default_summary_model'), id);
      }
    });

    test('a saved gpt-transcribe moves to GPT-4o Transcribe and is saved; other unknown speech ids read as the default', () async {
      expect(AppConstants.replacementModelId('gpt-transcribe', 'fb'), AppConstants.transcriptionModelDiarize);
      SharedPreferences.setMockInitialValues({PrefKeys.defaultTranscriptionModel: 'gpt-transcribe'});
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final s = await c.read(settingsProvider.future);
      expect((s.defaultTranscriptionModel, s.voiceProvider), (AppConstants.transcriptionModelDiarize, ApiProvider.openai));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(PrefKeys.defaultTranscriptionModel), AppConstants.transcriptionModelDiarize);

      // The plain gpt-4o-transcribe is not offered; it must not land on a text model.
      SharedPreferences.setMockInitialValues({PrefKeys.defaultTranscriptionModel: 'gpt-4o-transcribe'});
      final c2 = ProviderContainer();
      addTearDown(c2.dispose);
      expect((await c2.read(settingsProvider.future)).defaultTranscriptionModel, AppConstants.transcriptionModelGeminiTranscribe1);
    });

    test('a settings import with gpt-transcribe lands on GPT-4o Transcribe', () async {
      await BackupService().applySettingsMap({'version': 1, 'default_transcription_model': 'gpt-transcribe'});
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect((await c.read(settingsProvider.future)).defaultTranscriptionModel, AppConstants.transcriptionModelDiarize);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('default_transcription_model'), AppConstants.transcriptionModelDiarize);
    });
  });

  group('dated prices', () {
    test('Carbon and Argon go to \$4 / \$20 on 2026-12-01; 3.8 Flash to \$1.50 / \$7.50 on 2027-01-01', () {
      for (final id in ['gemini-4-carbon', 'gemini-4-argon']) {
        expect(ApiPricing.chatRates(id, at: DateTime.utc(2026, 11, 30, 23, 59)), (2.00, 10.00), reason: id);
        expect(ApiPricing.chatRates(id, at: DateTime.utc(2026, 12, 1)), (4.00, 20.00), reason: id);
        expect(ApiPricing.calculateChatCost(id, 1000000, 1000000, at: DateTime.utc(2026, 11, 30)), closeTo(12, 1e-9));
        expect(ApiPricing.calculateChatCost(id, 1000000, 1000000, at: DateTime.utc(2026, 12, 1)), closeTo(24, 1e-9));
      }
      expect(ApiPricing.chatRates('gemini-3.8-flash', at: DateTime.utc(2026, 12, 31, 23)), (0.75, 3.75));
      expect(ApiPricing.chatRates('gemini-3.8-flash', at: DateTime.utc(2027, 1, 1)), (1.50, 7.50));
      // Unchanged models.
      for (final id in ['gemini-helium', 'gemini-3.5-flash-lite', 'claude-fable-5-2']) {
        expect(ApiPricing.chatRates(id, at: DateTime.utc(2027, 6, 1)), ApiPricing.chatRates(id, at: DateTime.utc(2026, 11, 1)), reason: id);
      }
    });

    test('estimates and menu prices use the date of the request', () {
      ApiPricing.now = () => DateTime.utc(2026, 11, 30);
      final before = ApiPricing.estimateSummaryCost(modelId: 'gemini-4-argon', transcriptChars: 40000).costUsd;
      final perHourBefore = ApiPricing.formatCostPerHour('gemini-4-argon');
      ApiPricing.now = () => DateTime.utc(2026, 12, 1);
      expect(ApiPricing.estimateSummaryCost(modelId: 'gemini-4-argon', transcriptChars: 40000).costUsd, closeTo(before * 2, 1e-12));
      expect(perHourBefore, '\$0.03/hr');
      expect(ApiPricing.formatCostPerHour('gemini-4-argon'), '\$0.06/hr');
    });

    test('usage rows logged before a change keep the cost they were logged with', () async {
      final db = memoryDb();
      addTearDown(db.close);
      ApiPricing.now = () => DateTime.utc(2026, 11, 30);
      final nov = ApiPricing.calculateChatCost('gemini-4-carbon', 12000, 800);
      await db.insertUsageLog(UsageLogsCompanion.insert(
          operationType: 'summary', model: 'gemini-4-carbon', provider: 'gemini', costUsd: nov,
          inputTokens: const Value(12000), outputTokens: const Value(800)));
      ApiPricing.now = () => DateTime.utc(2026, 12, 2);
      final dec = ApiPricing.calculateChatCost('gemini-4-carbon', 12000, 800);
      expect(dec, closeTo(nov * 2, 1e-12));
      expect(await db.getTotalCost(), closeTo(nov, 1e-12));
      expect((await db.getAllUsageLogs()).single.costUsd, closeTo(nov, 1e-12));
    });
  });

  group('GPT-4o Transcribe', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('gpt4o_transcribe_'));
    tearDown(() => tmp.deleteSync(recursive: true));

    test('asks for diarized JSON and takes voice references', () async {
      final client = OpenAIClient(apiKey: 'sk-gpt4o-transcribe-1');
      final adapter = _FakeAdapter((_) => {'text': 'x', 'segments': []});
      client.dio.httpClientAdapter = adapter;
      final audio = File('${tmp.path}/b.m4a')..writeAsBytesSync(List.filled(64, 3));
      await client.transcribe(audio.path);
      expect(_fields(adapter.requests.single),
          {'model': ['gpt-4o-transcribe-diarize'], 'response_format': ['diarized_json'], 'chunking_strategy': ['auto']});
      expect(client.maxSpeakerReferences, 4);
    });
  });
}
