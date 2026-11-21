// Live check, after the 2026-11-21 config refactor, that every provider and
// model type works through holo's own code with the keys in .env:
//  - speech: each listed speech model on the meeting clip, routed as the
//    transcription manager routes it (ProviderRegistry.speech →
//    buildSpeechPipeline → TranscriptionService), plus each provider's
//    voice-profile path on qa/voice-mech c1_2p_mf (fresh, no cache);
//  - text: summary, one streamed chat turn with citations (AnswerStreamer,
//    as the chat screen) and tags for each provider's default and the
//    newest models;
//  - custom models added as the custom-model tray adds them: OpenRouter
//    (price lookup + save check), OpenAI-compatible Groq and Fireworks
//    (Test connection, own key) and a Bedrock one;
//  - KeyVerifier: every real key accepted, a made-up one refused;
//  - usage: every call's cost row through UsageLogger, and OpenAI's
//    automatic prompt cache read from prompt_tokens_details.
// Keys come from mocked secure storage filled from .env, read back with
// loadProviderKeys() as the app's jobs read them. Opt-in, about $0.2:
//   flutter test --no-pub --tags live --dart-define=HOLO_LIVE=1 test/live/all_providers_live_test.dart
// Needs macOS `say`, ffmpeg, and (for the voice tests) the local qa/ data.
@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/api/anthropic_client.dart';
import 'package:holo/core/api/bedrock_client.dart';
import 'package:holo/core/api/gemini_client.dart';
import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/api/openai_compatible_client.dart';
import 'package:holo/core/api/openrouter_client.dart';
import 'package:holo/core/api/provider_registry.dart';
import 'package:holo/core/api/speech_traits.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/key_verifier.dart';
import 'package:holo/core/services/usage_logger.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/core/utils/transcript_context.dart';
import 'package:holo/features/chat/services/answer_streamer.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/transcription/services/speech_pipeline.dart';
import 'package:holo/features/transcription/services/summary_service.dart';
import 'package:holo/features/transcription/services/tag_service.dart';
import 'package:holo/features/transcription/services/transcription_service.dart';
import 'package:holo/features/voices/models/voice_models.dart';
import 'package:holo/features/voices/voice_limits.dart';

import '../support/app_harness.dart';
import '../support/audio_tools_fakes.dart';
import '../support/platform_mocks.dart';
import '../support/seed.dart';
import 'live_kit.dart';

final _env = readLiveEnv();

/// The .env name of each provider's key.
const _envName = {
  ApiProvider.openai: 'OPENAI_API_KEY',
  ApiProvider.anthropic: 'CLAUDE_API_KEY',
  ApiProvider.gemini: 'GEMINI_API_KEY',
  ApiProvider.openrouter: 'OPENROUTER_API_KEY',
  ApiProvider.bedrock: 'AWS_BEDROCK_API_KEY',
  ApiProvider.meta: 'META_API_KEY',
  ApiProvider.deepgram: 'DEEPGRAM_API_KEY',
};

String _keyOf(ApiProvider p) => _env[_envName[p]] ?? '';

/// Keys shaped like the real ones (so the format check lets them through to
/// the service), but made up.
final _madeUpKey = {
  ApiProvider.openai: 'sk-holoLiveNotARealKey00000000000000000000',
  ApiProvider.anthropic: 'sk-ant-api03-holoLiveNotARealKey0000000000000',
  ApiProvider.gemini: 'AIzaSyHoloLiveNotARealKey00000000000000',
  ApiProvider.openrouter: 'sk-or-v1-${'0' * 64}',
  ApiProvider.bedrock: 'ABSKholoLiveNotARealKey00000000000000000000',
  ApiProvider.meta: 'holo-live-not-a-real-meta-key-0000',
  ApiProvider.deepgram: 'holo-live-not-a-real-deepgram-key-0000',
};

void _say(String s) {
  // ignore: avoid_print
  print('[live] ${redactKeys(s, _env)}');
}

String? _skip(Iterable<String> envNames) {
  if (!liveEnabled) return 'live API tests are opt-in: --dart-define=HOLO_LIVE=1';
  for (final n in envNames) {
    if ((_env[n] ?? '').isEmpty) return '$n missing from .env';
  }
  return null;
}

/// Runs [body]; an error is printed redacted (status and the service's
/// words), then rethrown.
Future<T> _api<T>(String what, Future<T> Function() body) async {
  try {
    return await body();
  } on OpenAIException catch (e) {
    _say('$what FAILED: HTTP ${e.statusCode} ${e.message}');
    rethrow;
  } on BedrockException catch (e) {
    _say('$what FAILED: HTTP ${e.statusCode} ${e.message}');
    rethrow;
  } on AnthropicException catch (e) {
    _say('$what FAILED: HTTP ${e.statusCode} ${e.type ?? ''} ${e.message}');
    rethrow;
  } on TranscriptionException catch (e) {
    _say('$what FAILED: HTTP ${e.statusCode} ${e.message}');
    rethrow;
  } catch (e) {
    _say('$what FAILED: ${e.runtimeType} $e');
    rethrow;
  }
}

String _usd(double c) => '\$${c.toStringAsFixed(6)}';

const _timeout = Timeout(Duration(minutes: 5));
const _question = 'What is the launch date and the agreed price, and who is booking the venue?';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The test binding answers every HTTP request with a 400: real requests here.
  HttpOverrides.global = null;

  final db = memoryDb();
  final wavPath = defaultMeetingWav;
  final m4aPath = '${File(wavPath).parent.path}/meeting.m4a';
  late Directory root;
  late void Function() restoreAudioTools;
  var spend = 0.0;
  // Each test's line for the report: provider · feature · model · cost.
  final report = <String>[];
  String? bedrockRegion;

  setUpAll(() async {
    if (!liveEnabled) return;
    await makeMeetingClip(wavPath);
    mockStorage(keys: {
      for (final p in _envName.keys)
        if (_keyOf(p).isNotEmpty) p.secureStorageKey: _keyOf(p),
    });
    final (dir, _, _) = await mockAppDirs('holo_live_all_');
    root = dir;
    restoreAudioTools = useAudioTools(HostAudioTools());
  });

  tearDownAll(() async {
    if (!liveEnabled) return;
    restoreAudioTools();
    await db.close();
    await root.delete(recursive: true);
    for (final line in report) {
      _say(line);
    }
    _say('TOTAL app-computed cost: ${_usd(spend)}');
  });

  void note(String provider, String feature, String model, double cost, [String extra = '']) {
    spend += cost;
    report.add('$provider · $feature · $model · ${_usd(cost)}${extra.isEmpty ? '' : ' · $extra'}');
  }

  /// The last usage row written.
  Future<UsageLog> lastRow() async => (await db.select(db.usageLogs).get()).last;

  // -------------------------------------------------------------------------
  group('KeyVerifier', () {
    for (final provider in _envName.keys) {
      test('accepts the real ${provider.id} key', () async {
        if (provider == ApiProvider.bedrock) {
          // The app's default region first, then each one Settings offers.
          for (final r in [
            ApiConfig.defaultBedrockRegion,
            ...ApiConfig.bedrockRegions.where((r) => r != ApiConfig.defaultBedrockRegion),
          ]) {
            final res = await KeyVerifier().verify(provider, _keyOf(provider), region: r);
            _say('bedrock $r: ${res.status.name} HTTP ${res.statusCode} ${res.note ?? ''}');
            // Haiku 5.5 bills a few tokens per check.
            spend += ApiPricing.calculateChatCost(KeyVerifier.bedrockCheckModel, 20, 5);
            if (res.isOk && res.note == null) {
              bedrockRegion = r;
              break;
            }
            if (res.status == KeyCheckStatus.invalid) break;
          }
          expect(bedrockRegion, isNotNull, reason: 'no region accepted the key with Claude on');
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(PrefKeys.bedrockRegion, bedrockRegion!);
          return;
        }
        final r = await KeyVerifier().verify(provider, _keyOf(provider));
        _say('${provider.id}: ${r.status.name} HTTP ${r.statusCode} "${r.message}"'
            '${r.serverMessage == null ? '' : ' server: ${r.serverMessage}'}');
        expect(r.status, KeyCheckStatus.ok);
      }, skip: _skip([_envName[provider]!]), timeout: _timeout);

      test('refuses a made-up ${provider.id} key', () async {
        final r = await KeyVerifier().verify(provider, _madeUpKey[provider]!);
        _say('${provider.id} made-up key: ${r.status.name} HTTP ${r.statusCode} "${r.message}"'
            '${r.serverMessage == null ? '' : ' server: ${r.serverMessage}'}');
        expect(r.status, KeyCheckStatus.invalid);
        // Sent to the service, not stopped by the format check.
        expect(r.statusCode, isNotNull, reason: 'the made-up key should reach ${provider.label}');
      }, skip: _skip(const []), timeout: _timeout);
    }

    test('OpenAI-compatible keys are checked per model (Test connection), not here', () async {
      final r = await KeyVerifier().verify(ApiProvider.openaiCompatible, 'anything');
      expect(r.status, KeyCheckStatus.unavailable);
      expect(r.message, contains('Test connection'));
    }, skip: _skip(const []));
  });

  // -------------------------------------------------------------------------
  // Each listed speech model on the meeting clip, as the transcription
  // manager runs a recording with nobody picked.
  group('speech', () {
    for (final model in AppConstants.transcriptionModels.map((m) => m.id)) {
      final provider = ApiProvider.fromId(ApiPricing.getProvider(model))!;
      test('${provider.id} $model transcribes the meeting with speakers and logs its cost', () async {
        final id = 'rec_${provider.id}';
        final wavBytes = File(wavPath).lengthSync();
        final durationMs = (wavBytes - 44) * 1000 ~/ (24000 * 2);
        await seedRecording(db, id, title: 'Live ${provider.id}', audioPath: m4aPath, durationMs: durationMs);
        final keys = await loadProviderKeys();
        final audioSec = math.max(1, durationMs ~/ 1000);
        final pipe = await buildSpeechPipeline(
          people: const [],
          provider: provider,
          speech: (turnBreaks) => ProviderRegistry.speech(
            model,
            keys,
            SpeechOptions(parts: GeminiClient.partsFor(audioSec), turnBreaks: turnBreaks),
          ),
          workDir: () async => p.join(root.path, 'voice_run_$id'),
          clipPath: (_) async => throw StateError('nobody is picked'),
          linkModel: AppConstants.defaultTagModel,
          keys: keys,
        );
        final sw = Stopwatch()..start();
        final r = await _api('$model transcribe', () => TranscriptionService().transcribe(
              m4aPath,
              pipe.client,
              database: db,
              recordingId: id,
              durationMs: durationMs,
            ));
        sw.stop();
        final cost = await UsageLogger.speech(db,
            model: model, audioSeconds: durationMs ~/ 1000 + pipe.extraSentSeconds.round(), recordingId: id);
        await pipe.dispose();
        final speakers = r.segments.map((s) => s.speaker).toSet();
        final text = r.fullText.toLowerCase();
        final hits = meetingWords.where(text.contains).toList();
        _say('$model: ${sw.elapsedMilliseconds} ms, ${r.segments.length} turns, speakers $speakers, words $hits');
        for (final s in r.segments.take(3)) {
          _say('    [${s.speaker} ${s.start.toStringAsFixed(1)}-${s.end.toStringAsFixed(1)}s] ${s.text}');
        }
        note(provider.label, 'transcribe (speakers)', model, cost);

        expect(r.segments, isNotEmpty);
        expect(hits.length, greaterThanOrEqualTo(4), reason: r.fullText);
        expect(speakers.length, greaterThanOrEqualTo(2), reason: 'two voices: $speakers');
        expect(cost, greaterThan(0));
        final row = await lastRow();
        expect(row.operationType, 'transcription');
        expect(row.provider, provider.id);
        expect(row.costUsd, cost);
        expect((await db.getTranscriptForRecording(id))?.fullText, isNotEmpty, reason: 'saved as the app saves it');
      }, skip: _skip([_envName[provider]!]), timeout: _timeout);
    }
  });

  // -------------------------------------------------------------------------
  // Each provider's voice-profile path (lead-in, references or Gemini's
  // names) on c1_2p_mf with Eric and Ashley picked, sent fresh.
  group('voices', () {
    const caseDir = 'qa/voice-mech/data/c1_2p_mf';
    final haveCase = File('$caseDir/case.json').existsSync();
    for (final provider in [ApiProvider.meta, ApiProvider.deepgram, ApiProvider.openai, ApiProvider.gemini]) {
      final model = provider.defaultSpeechModel!;
      test('${provider.id} names the picked people (${voiceStrategyFor(provider).name})', () async {
        final c = jsonDecode(File('$caseDir/case.json').readAsStringSync()) as Map<String, dynamic>;
        final profiles = c['profiles'] as Map<String, dynamic>;
        final created = DateTime(2026, 11, 21);
        final clipFile = <String, String>{};
        final people = [
          for (final (pi, person) in (c['picked'] as List).cast<String>().indexed)
            VoicePerson(
              profile: VoiceProfile(id: 'id_$person', name: person, colorIndex: pi, sortOrder: pi, createdAt: created),
              clips: [
                for (final (i, clip) in (profiles[person] as List).cast<Map<String, dynamic>>().indexed)
                  () {
                    final id = '${person}_$i';
                    clipFile[id] = '$caseDir/profiles/${(clip['path'] as String).split('/').last}';
                    return ProfileClip(
                      id: id,
                      profileId: 'id_$person',
                      fileName: '$id.m4a',
                      durationMs: ((clip['dur'] as num) * 1000).round(),
                      source: VoiceClipSource.file,
                      orderIndex: i,
                      createdAt: created,
                    );
                  }(),
              ],
            ),
        ];
        final keys = await loadProviderKeys();
        final durationMs = ((c['duration'] as num) * 1000).round();
        final pipe = await buildSpeechPipeline(
          people: people,
          provider: provider,
          speech: (turnBreaks) => ProviderRegistry.speech(
            model,
            keys,
            SpeechOptions(parts: GeminiClient.partsFor(durationMs ~/ 1000), turnBreaks: turnBreaks),
          ),
          workDir: () async => p.join(root.path, 'voices_${provider.id}'),
          clipPath: (clip) async => clipFile[clip.id]!,
          linkModel: AppConstants.defaultTagModel,
          keys: keys,
        );
        expect(pipe.voiceNames, isNotNull, reason: 'the voices were sent');
        final r = await _api('${provider.id} voices', () => TranscriptionService().transcribe(
              '$caseDir/recording.m4a',
              pipe.client,
              durationMs: durationMs,
              voiceNames: pipe.voiceNames,
            ));
        var cost = ApiPricing.calculateTranscriptionCost(
            durationMs ~/ 1000 + pipe.extraSentSeconds.round(),
            model: model);
        final names = pipe.names;
        if (names != null) {
          cost += await UsageLogger.text(db, UsageOp.speakerLink,
              billedModel: names.namesModel,
              inputTokens: names.namesInputTokens,
              outputTokens: names.namesOutputTokens,
              recordingId: null);
          expect(names.namesInputTokens, greaterThan(0), reason: 'the names request reports usage');
        }
        await pipe.dispose();
        final picked = (c['picked'] as List).cast<String>().toSet();
        final named = <String, int>{};
        for (final s in r.segments) {
          final label = s.label;
          if (label != null) named[label] = (named[label] ?? 0) + s.text.split(' ').length;
        }
        _say('${provider.id} voices: ${r.segments.length} turns, words by name $named'
            '${pipe.extraSentSeconds > 0 ? ', lead-in ${pipe.extraSentSeconds.toStringAsFixed(1)} s' : ''}');
        note(provider.label, 'voice profiles', model, cost, 'named ${named.keys.where(picked.contains).toList()}');

        expect(r.segments, isNotEmpty);
        expect(named.keys.where(picked.contains), isNotEmpty, reason: 'nobody was named: $named');
      }, skip: _skip([_envName[provider]!]) ?? (haveCase ? null : 'no local qa data at $caseDir'), timeout: _timeout);
    }
  });

  // -------------------------------------------------------------------------
  // Summary, one chat turn and tags on each text model, each cost row
  // through UsageLogger as the summary manager, chat screen and auto-tag
  // write them.
  group('text', () {
    final meeting = scriptedMeeting();
    final segments = toTranscriptSegments(meeting.segments);
    final models = <(ApiProvider, String)>[
      (ApiProvider.gemini, ApiProvider.gemini.defaultTextModel!),
      (ApiProvider.gemini, 'gemini-4-neon'),
      (ApiProvider.openai, ApiProvider.openai.defaultTextModel!),
      (ApiProvider.openai, 'gpt-6.2-sol'),
      (ApiProvider.openai, 'gpt-6.2-astra'),
      (ApiProvider.anthropic, ApiProvider.anthropic.defaultTextModel!),
      (ApiProvider.bedrock, ApiProvider.bedrock.defaultTextModel!),
      (ApiProvider.openrouter, ApiProvider.openrouter.defaultTextModel!),
      // Meta's text model: holo offers it through OpenRouter only.
      (ApiProvider.openrouter, AppConstants.openRouterMuseEmber),
    ];

    for (final (provider, model) in models) {
      String? needs() => _skip([_envName[provider]!]);
      String? needRegion() => provider == ApiProvider.bedrock && bedrockRegion == null
          ? 'no Bedrock region accepted the key (KeyVerifier test)'
          : null;

      test('$model routes to ${provider.id}', () {
        expect(ChatService.providerOf(model), provider);
        expect(ApiPricing.chatRates(model), isNotNull, reason: 'listed with a price');
      }, skip: needs());

      test('$model summary parses and logs its cost', () async {
        final skip = needRegion();
        if (skip != null) return markTestSkipped(skip);
        final input = TranscriptContext.speakerLabeledText(segments) ?? meeting.fullText;
        final template = SummaryPromptBuilder.template(
          preset: SummaryPreset.standard,
          savedSummaryPrompt: SettingsState.defaultSummaryPrompt,
        );
        final keys = await loadProviderKeys();
        final result = await _api('$model summary', () => SummaryService().summarize(
              input,
              model: model,
              template: template,
              speakers: TranscriptContext.speakers(segments),
              keys: keys,
            ));
        final cost = await UsageLogger.text(db, UsageOp.summary,
            billedModel: result.billedModel,
            inputTokens: result.inputTokens,
            outputTokens: result.outputTokens,
            cacheWriteTokens: result.cacheWriteTokens,
            cacheReadTokens: result.cacheReadTokens,
            recordingId: 'live');
        final s = result.summary;
        _say('$model summary: structured=${s.isStructured}, ${s.points.length} points, '
            '${s.actions.length} actions; ${result.inputTokens} in / ${result.outputTokens} out'
            '${result.cacheReadTokens > 0 ? ' / ${result.cacheReadTokens} cached' : ''} = ${_usd(cost)}');
        _say('    Overview: ${s.overview}');
        note(provider.label, 'summary', model, cost);

        expect(s.isStructured, isTrue, reason: 'raw reply: ${result.raw}');
        expect(s.overview, isNotEmpty);
        expect(s.actions, isNotEmpty, reason: 'the meeting has clear action items');
        expect(result.inputTokens, greaterThan(0));
        expect(result.outputTokens, greaterThan(0));
        expect(cost, greaterThan(0));
        expect((await lastRow()).provider, provider.id);
      }, skip: needs(), timeout: _timeout);

      test('$model one streamed chat turn with citations logs its cost', () async {
        final skip = needRegion();
        if (skip != null) return markTestSkipped(skip);
        final citable = TranscriptContext.citable(segments);
        final keys = await loadProviderKeys();
        final streamer = AnswerStreamer(onText: (_) {});
        streamer.begin(model);
        final answer = await _api('$model chat', () => streamer.collect(
              () => streamer.open(ChatService(), _question, citable.text, const [],
                  model: model, keys: keys, citations: true),
              estimateInputTokens: () => ApiPricing.estimateTokens(citable.text),
            ));
        final cost = await answer.logUsage(db, recordingId: 'live');
        final sourceIds = [for (final h in answer.handles) ?citable.segmentIdFor(h)];
        _say('$model chat: ${answer.text}');
        _say('    handles ${answer.handles} -> ids $sourceIds; ${answer.inputTokens} in / ${answer.outputTokens} out'
            '${answer.cacheReadTokens > 0 ? ' / ${answer.cacheReadTokens} cached' : ''} = ${_usd(cost)}');
        note(provider.label, 'chat (stream, citations)', model, cost);

        final a = answer.text.toLowerCase();
        expect(a, contains('march'));
        expect(a.contains('149') || a.contains('forty'), isTrue, reason: answer.text);
        expect(answer.handles, isNotEmpty, reason: 'no citations in: ${answer.raw}');
        expect(sourceIds.length, answer.handles.length, reason: 'a cited handle does not exist');
        expect(answer.inputReported, isTrue, reason: 'the stream reported no usage');
        expect(cost, greaterThan(0));
      }, skip: needs(), timeout: _timeout);

      test('$model tags log their cost', () async {
        final skip = needRegion();
        if (skip != null) return markTestSkipped(skip);
        const settings = SettingsState();
        final keys = await loadProviderKeys();
        final result = await _api('$model tags', () => TagService().suggestTags(
              meeting.fullText,
              model: model,
              keys: keys,
              allowedTags: settings.configuredTags.isNotEmpty ? settings.configuredTags : null,
              customPrompt: settings.effectiveTagPrompt,
              allowAiSuggestedTags: settings.allowAiSuggestedTags,
            ));
        final cost = await UsageLogger.text(db, UsageOp.tagging,
            billedModel: result.billedModel,
            inputTokens: result.inputTokens,
            outputTokens: result.outputTokens,
            cacheWriteTokens: result.cacheWriteTokens,
            cacheReadTokens: result.cacheReadTokens,
            recordingId: 'live');
        _say('$model tags: ${result.tags}; ${result.inputTokens} in / ${result.outputTokens} out = ${_usd(cost)}');
        note(provider.label, 'tags', model, cost);
        expect(result.tags, isNotEmpty);
        expect(result.tags.every((t) => t == t.toLowerCase() && t.isNotEmpty), isTrue);
        expect(cost, greaterThan(0));
      }, skip: needs(), timeout: _timeout);
    }
  });

  // -------------------------------------------------------------------------
  // Custom models, added the way the custom-model tray adds them
  // (custom_models_page.dart): the id and address checks, then its check on
  // Save (OpenRouter / Bedrock: ChatService.checkModel; OpenAI-compatible:
  // ChatService.testCompatible, "Test connection"), then the store and the
  // key, then one chat turn.
  group('custom models', () {
    Future<StreamedAnswer> chatTurn(String model) async {
      final keys = await loadProviderKeys();
      final citable = TranscriptContext.citable(toTranscriptSegments(scriptedMeeting().segments));
      final streamer = AnswerStreamer(onText: (_) {});
      streamer.begin(model);
      return _api('$model chat', () => streamer.collect(
            () => streamer.open(ChatService(), _question, citable.text, const [],
                model: model, keys: keys, citations: true),
            estimateInputTokens: () => ApiPricing.estimateTokens(citable.text),
          ));
    }

    void expectAnswer(StreamedAnswer answer) {
      final a = answer.text.toLowerCase();
      expect(a, contains('march'), reason: answer.text);
      expect(a.contains('149') || a.contains('forty'), isTrue, reason: answer.text);
    }

    tearDown(() async {
      if (!liveEnabled) return;
      await CustomModelStore.save(const []);
      await CustomModelKeys.prune(const []);
      OpenAICompatibleClient.resetForTest();
    });

    test('OpenRouter custom model: price lookup, save check, one chat turn', () async {
      const id = 'mistralai/mistral-small-2603';
      expect(CustomModel.idError(CustomModel.providerOpenRouter, id), isNull);
      expect(AppConstants.availableModels.any((m) => m.id == id), isFalse, reason: 'must not be built in');
      // The tray's lookupPrices: OpenRouter's public model list.
      final prices = await _api('OpenRouter price lookup', () => OpenRouterClient(apiKey: '').fetchModelPricing(id));
      expect(prices, isNotNull, reason: '$id is not on openrouter.ai/models any more');
      final model = CustomModel(
        id: id,
        displayName: 'Mistral Small (custom)',
        inputPricePerMillion: prices!.$1,
        outputPricePerMillion: prices.$2,
        provider: CustomModel.providerOpenRouter,
      );
      final keys = await loadProviderKeys();
      await _api('OpenRouter save check', () => ChatService().checkModel(id, ApiProvider.openrouter, keys));
      await CustomModelStore.save([model]);
      await CustomModelStore.load();
      expect(ChatService.providerOf(id), ApiProvider.openrouter);

      final answer = await chatTurn(id);
      final cost = await answer.logUsage(db, recordingId: 'live');
      _say('custom $id (\$${prices.$1}/\$${prices.$2} per M): ${answer.text}');
      _say('    ${answer.inputTokens} in / ${answer.outputTokens} out = ${_usd(cost)}');
      note('OpenRouter (custom)', 'save check + chat', id, cost);
      expectAnswer(answer);
      expect(answer.inputReported, isTrue);
      expect(cost, closeTo(answer.inputTokens * prices.$1 / 1e6 + answer.outputTokens * prices.$2 / 1e6, 1e-12));
      expect(cost, greaterThan(0));
    }, skip: _skip(const ['OPENROUTER_API_KEY']), timeout: _timeout);

    /// An OpenAI-compatible model at [rawUrl] with [key], saved with
    /// [prices] (null: left blank, so its cost is unknown).
    Future<void> compatible(String label, String rawUrl, String id, String key, {(double, double)? prices}) async {
      final parsed = CustomModel.parseBaseUrl(rawUrl);
      expect(parsed.error, isNull, reason: 'the tray would refuse this address');
      final baseUrl = parsed.url!;
      expect(CustomModel.idError(CustomModel.providerOpenAiCompatible, id), isNull);
      expect(OpenAICompatibleClient.testMaxTokens, 16, reason: 'app.json outputTokenCaps.openaiCompatibleTest');
      // "Test connection" (and the check on Save), with the typed key.
      await _api('$label Test connection', () => ChatService().testCompatible(baseUrl, key, id));
      // A wrong key is refused with the tray's sentence.
      Object? refused;
      try {
        await ChatService().testCompatible(baseUrl, 'holo-live-not-a-real-key-0000', id);
      } catch (e) {
        refused = e;
      }
      expect(refused, isNotNull, reason: 'a made-up key was accepted');
      expect(OpenAICompatibleClient.describeTestFailure(refused!), OpenAICompatibleClient.keyRefusedMessage,
          reason: redactKeys(refused, _env));

      final model = CustomModel(
        id: id,
        displayName: '$label (custom)',
        inputPricePerMillion: prices?.$1 ?? 0,
        outputPricePerMillion: prices?.$2 ?? 0,
        provider: CustomModel.providerOpenAiCompatible,
        baseUrl: baseUrl,
        priced: prices != null,
      );
      await CustomModelKeys.save(baseUrl, key);
      await CustomModelStore.save([model]);
      await CustomModelStore.load();
      expect(ChatService.providerOf(id), ApiProvider.openaiCompatible);
      expect(ChatService.hasKeyFor(id, await loadProviderKeys()), isTrue, reason: 'its own key signs it');

      final answer = await chatTurn(id);
      final cost = await answer.logUsage(db, recordingId: 'live');
      _say('custom $label $id: ${answer.text}');
      _say('    ${answer.inputTokens} in / ${answer.outputTokens} out, reported=${answer.inputReported} = ${_usd(cost)}');
      note('$label (OpenAI-compatible)', 'Test connection + chat', id, cost, prices == null ? 'unpriced' : 'priced');
      expectAnswer(answer);
      if (prices == null) {
        expect(ApiPricing.chatRates(id), isNull, reason: 'unpriced: its cost is unknown, not \$0');
      } else {
        expect(answer.inputReported, isTrue);
        expect(cost, closeTo(answer.inputTokens * prices.$1 / 1e6 + answer.outputTokens * prices.$2 / 1e6, 1e-12));
        expect(cost, greaterThan(0));
      }
    }

    test('Groq (OpenAI-compatible, prices left blank)', () async {
      await compatible('Groq', 'https://api.groq.com/openai/v1', 'openai/gpt-oss-20b', _env['GROQ_API_KEY']!);
    }, skip: _skip(const ['GROQ_API_KEY']), timeout: _timeout);

    test('Fireworks (OpenAI-compatible, priced)', () async {
      // Rates as a user would type them in the tray (per 1M tokens).
      await compatible('Fireworks', _env['FIREWORKS_OPENAI_ENDPOINT']!, _env['FIREWORKS_MODEL_NAME']!,
          _env['FIREWORKS_API_KEY']!,
          prices: (0.1, 0.4));
    }, skip: _skip(const ['FIREWORKS_API_KEY', 'FIREWORKS_OPENAI_ENDPOINT', 'FIREWORKS_MODEL_NAME']), timeout: _timeout);

    test('Bedrock custom model (Amazon Nova Micro): save check, one chat turn', () async {
      final region = bedrockRegion;
      if (region == null) return markTestSkipped('no Bedrock region accepted the key (KeyVerifier test)');
      // Nova Micro's cross-region profile for the region's geography.
      final geo = region.startsWith('us-') ? 'us' : region.startsWith('eu-') ? 'eu' : 'apac';
      final id = '$geo.amazon.nova-micro-v1:0';
      expect(CustomModel.idError(CustomModel.providerBedrock, id), isNull);
      final model = CustomModel(id: id, displayName: 'Nova Micro (custom)', inputPricePerMillion: 0.035, outputPricePerMillion: 0.14);
      try {
        await ChatService().checkModel(id, ApiProvider.bedrock, await loadProviderKeys());
      } on BedrockException catch (e) {
        _say('Bedrock custom $id in $region: HTTP ${e.statusCode} ${e.message}');
        if (e.statusCode == 403 || e.statusCode == 400 || e.statusCode == 404) {
          note('Bedrock (custom)', 'save check', id, 0, 'refused by AWS: HTTP ${e.statusCode}');
          return markTestSkipped('AWS refused $id for this account/region (HTTP ${e.statusCode})');
        }
        rethrow;
      }
      await CustomModelStore.save([model]);
      await CustomModelStore.load();
      expect(ChatService.providerOf(id), ApiProvider.bedrock);
      final answer = await chatTurn(id);
      final cost = await answer.logUsage(db, recordingId: 'live');
      _say('custom bedrock $id: ${answer.text}; ${answer.inputTokens} in / ${answer.outputTokens} out = ${_usd(cost)}');
      note('Bedrock (custom)', 'save check + chat', id, cost);
      expectAnswer(answer);
      expect(cost, greaterThan(0));
    }, skip: _skip(const ['AWS_BEDROCK_API_KEY']), timeout: _timeout);
  });

  // -------------------------------------------------------------------------
  // OpenAI caches prompts of 1,024 tokens or more by itself: the second and
  // third question on one long transcript should read it, reported in
  // prompt_tokens_details and priced at the cache rate.
  test('OpenAI automatic prompt cache: the cache split is read and priced', () async {
    const model = AppConstants.openAiTextModel;
    expect(ApiPricing.automaticCacheModels, contains(model));
    final long = StringBuffer();
    for (var i = 0; i < 16; i++) {
      for (final (spk, text) in meetingScript) {
        long.writeln('[${i * 7}] ${spk == 'A' ? 'Samantha' : 'Daniel'}: $text (minute ${i + 1})');
      }
    }
    final context = long.toString();
    final keys = await loadProviderKeys();
    final rows = <(String, int, int, int, int, double)>[];

    Future<void> streamed(String q) async {
      final streamer = AnswerStreamer(onText: (_) {});
      streamer.begin(model);
      final a = await _api('OpenAI cache stream', () => streamer.collect(
            () => streamer.open(ChatService(), q, context, const [], model: model, keys: keys),
            estimateInputTokens: () => ApiPricing.estimateTokens(context),
          ));
      final cost = await a.logUsage(db, recordingId: 'live');
      rows.add(('stream', a.inputTokens, a.cacheWriteTokens, a.cacheReadTokens, a.outputTokens, cost));
    }

    await streamed('When is the launch date?');
    await streamed('Who books the venue?');
    // A one-off (non-streamed) request opts out of the cache: 0 written, 0 read.
    final whole = await _api('OpenAI cache send',
        () => ChatService().sendMessage('What price was agreed?', context, const [], model: model, keys: keys));
    final wholeCost = await UsageLogger.text(db, UsageOp.chat,
        billedModel: whole.billedModel,
        inputTokens: whole.inputTokens,
        outputTokens: whole.outputTokens,
        cacheWriteTokens: whole.cacheWriteTokens,
        cacheReadTokens: whole.cacheReadTokens,
        recordingId: 'live');
    rows.add(('send', whole.inputTokens, whole.cacheWriteTokens, whole.cacheReadTokens, whole.outputTokens, wholeCost));

    for (final (how, input, written, read, output, cost) in rows) {
      _say('OpenAI cache $how: $input uncached in, $written written, $read read, $output out = ${_usd(cost)}');
      note('OpenAI', 'chat, automatic cache ($how)', model, cost, 'read $read, written $written');
    }
    final read = rows.skip(1).map((r) => r.$4).fold(0, (a, b) => a + b);
    expect(read, greaterThan(0), reason: 'no cached_tokens reported on a ${rows.first.$2}-token prompt');
    for (final (_, input, written, readTokens, output, cost) in rows) {
      expect(cost, closeTo(UsageLogger.textCost(model, input, output, cacheWriteTokens: written, cacheReadTokens: readTokens), 1e-12));
      if (readTokens > 0) {
        expect(cost, lessThan(ApiPricing.calculateChatCost(model, input + written + readTokens, output)),
            reason: 'a cache hit is cheaper than the full input price');
      }
    }
  }, skip: _skip(const ['OPENAI_API_KEY']), timeout: _timeout);
}
