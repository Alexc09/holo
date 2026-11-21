// Live check that one-off requests pay for no prompt-cache write (user
// decision, 2026-11-21: only chat caches). Each case sends a prompt well over
// every provider's cache minimum twice, as holo sends a one-off request:
//  - OpenAI gpt-6-luna and OpenRouter openai/gpt-6-luna: a summary through
//    SummaryService (prompt_cache_options explicit, no breakpoints). Both
//    summaries must report 0 written and 0 read, and the usage row must
//    cost the plain input price.
//  - Claude on Anthropic and Bedrock: the client's one-off body (no
//    cache_control / cachePoint), with the cache tokens read off the reply.
// Keys from .env (never printed):
//   flutter test --no-pub --tags live --dart-define=HOLO_LIVE=1 test/live/one_off_no_cache_live_test.dart
// Without HOLO_LIVE or a key it skips. Well under a cent.
@Tags(['live'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/anthropic_client.dart';
import 'package:holo/core/api/bedrock_client.dart';
import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/services/usage_logger.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/transcription/services/summary_service.dart';

import '../support/app_harness.dart';
import '../support/platform_mocks.dart';
import 'live_kit.dart';

final _env = readLiveEnv();

void _say(String s) {
  // ignore: avoid_print
  print('[live] ${redactKeys(s, _env)}');
}

String? _skip(String envName) {
  if (!liveEnabled) return 'live API tests are opt-in: --dart-define=HOLO_LIVE=1';
  if ((_env[envName] ?? '').isEmpty) return '$envName missing from .env';
  return null;
}

/// The meeting, repeated until it is about 2,500 tokens: over OpenAI's
/// 1,024 and Claude's 512 cache minimums. [run] makes each test's prompt
/// new, so an earlier run's cache can't answer it.
String _longMeeting(String run) {
  final b = StringBuffer('Meeting $run\n');
  for (var i = 0; i < 12; i++) {
    for (final (spk, text) in meetingScript) {
      b.writeln('[${i * 7}] ${spk == 'A' ? 'Samantha' : 'Daniel'}: $text (minute ${i + 1})');
    }
  }
  return b.toString();
}

String _run() => DateTime.now().microsecondsSinceEpoch.toRadixString(36);

const _timeout = Timeout(Duration(minutes: 3));

void main() {
  setUp(mockStorage);

  Future<void> summaryTwice(String model, ProviderKeys keys) async {
    final db = memoryDb();
    final transcript = _longMeeting(_run());
    final template = SummaryPromptBuilder.template(
      preset: SummaryPreset.standard,
      savedSummaryPrompt: SettingsState.defaultSummaryPrompt,
    );
    for (final attempt in [1, 2]) {
      final SummaryResult r;
      try {
        r = await SummaryService().summarize(transcript, model: model, template: template, keys: keys);
      } on OpenAIException catch (e) {
        _say('$model summary FAILED: HTTP ${e.statusCode} ${e.message}');
        rethrow;
      }
      final cost = await UsageLogger.text(db, UsageOp.summary,
          billedModel: r.billedModel,
          inputTokens: r.inputTokens,
          outputTokens: r.outputTokens,
          cacheWriteTokens: r.cacheWriteTokens,
          cacheReadTokens: r.cacheReadTokens,
          recordingId: 'live');
      _say('$model summary $attempt: ${r.inputTokens} in, ${r.cacheWriteTokens} written, '
          '${r.cacheReadTokens} read, ${r.outputTokens} out = \$${cost.toStringAsFixed(7)}');
      expect(r.inputTokens, greaterThan(1024), reason: 'the prompt must be long enough to cache');
      expect(r.cacheWriteTokens, 0, reason: 'a one-off summary must not write the cache');
      expect(r.cacheReadTokens, 0, reason: 'explicit mode with no breakpoints neither reads nor writes');
      expect(cost, closeTo(ApiPricing.calculateChatCost(r.billedModel, r.inputTokens, r.outputTokens), 1e-12));
    }
    await db.close();
  }

  test('OpenAI: two one-off summaries write no cache', () async {
    await summaryTwice(AppConstants.openAiTextModel, ProviderKeys(openai: _env['OPENAI_API_KEY']));
  }, skip: _skip('OPENAI_API_KEY'), timeout: _timeout);

  test('OpenRouter openai/… custom model: two one-off summaries write no cache', () async {
    const model = CustomModel(
      id: 'openai/gpt-6-luna',
      displayName: 'Luna on OpenRouter',
      inputPricePerMillion: 0.1,
      outputPricePerMillion: 0.5,
      provider: CustomModel.providerOpenRouter,
    );
    CustomModelStore.setForTest(const [model]);
    addTearDown(() => CustomModelStore.setForTest(const []));
    await summaryTwice(model.id, ProviderKeys(openrouter: _env['OPENROUTER_API_KEY']));
  }, skip: _skip('OPENROUTER_API_KEY'), timeout: _timeout);

  /// [send] sends holo's one-off body twice and reports each reply's cache
  /// tokens.
  Future<void> claudeTwice(String name, Future<void> Function(String system, void Function(int, int) onCache) send) async {
    final system = _longMeeting(_run());
    for (final attempt in [1, 2]) {
      var written = -1, read = -1;
      await send(system, (w, r) {
        written = w;
        read = r;
      });
      _say('$name one-off $attempt: $written written, $read read');
      expect((written, read), (0, 0), reason: 'no cache marker, so nothing is written or read');
    }
  }

  test('Anthropic: a one-off request (no cache_control) writes no cache', () async {
    final client = AnthropicClient(apiKey: _env['CLAUDE_API_KEY']!);
    await claudeTwice('Anthropic', (system, onCache) => client.createMessage(const [
          {'role': 'user', 'content': 'Reply with OK.'}
        ], model: AppConstants.anthropicHaiku, systemPrompt: system, onCacheTokens: onCache));
  }, skip: _skip('CLAUDE_API_KEY'), timeout: _timeout);

  test('Bedrock: a one-off request (no cachePoint) writes no cache', () async {
    final client = BedrockClient(apiKey: _env['AWS_BEDROCK_API_KEY']!);
    await claudeTwice('Bedrock', (system, onCache) => client.invokeModel('global.anthropic.claude-haiku-5-5', const [
          {'role': 'user', 'content': 'Reply with OK.'}
        ], systemPrompt: system, onCacheTokens: onCache));
  }, skip: _skip('AWS_BEDROCK_API_KEY'), timeout: _timeout);
}
