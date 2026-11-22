// Live check of the models added 2026-11-22, through holo's own ChatService:
//  - Meta Muse Spark 1.3 and Muse Wonder 1.0 (preview) on Meta's own API
//    answer a one-off request with holo's request body.
//  - AWS Bedrock Claude Fable 5.2 needs the account opted in to AWS review
//    (data retention mode aws_review; model card, Data Retention). The test
//    prints what Bedrock returns and what holo shows for it: an answer when
//    the account is opted in, else the error and holo's wording.
// Keys from .env (never printed):
//   flutter test --no-pub --tags live --dart-define=HOLO_LIVE=1 test/live/new_models_live_test.dart
// Without HOLO_LIVE or a key it skips. A few cents (Wonder reasons at max).
@Tags(['live'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/ai_errors.dart';
import 'package:holo/core/api/bedrock_client.dart';
import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/chat/services/chat_service.dart';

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

const _timeout = Timeout(Duration(minutes: 4));

void main() {
  setUp(mockStorage);

  for (final model in ['muse-spark-1.3', 'muse-wonder-1.0']) {
    test('Meta $model answers a one-off request', () async {
      final keys = ProviderKeys(meta: _env['META_API_KEY']);
      try {
        final r = await ChatService().sendMessage('Reply with the single word OK.', '', const [], model: model, keys: keys);
        _say('$model: "${r.text.trim()}" · ${r.inputTokens} in / ${r.outputTokens} out · cached ${r.cacheReadTokens}');
        expect(r.text.trim(), isNotEmpty);
      } on OpenAIException catch (e) {
        _say('$model FAILED: HTTP ${e.statusCode} ${e.message} -> holo shows "${describeAiError(e)}"');
        rethrow;
      }
    }, skip: _skip('META_API_KEY'), timeout: _timeout);
  }

  // The opt-in is per AWS Region (docs.aws.amazon.com/bedrock/latest/
  // userguide/data-retention.html), so each region Settings offers is
  // tried: an opted-in one answers, another gives the real error.
  test('Bedrock Claude Fable 5.2: an answer, or the AWS review error and holo’s wording, per region', () async {
    for (final region in ApiConfig.bedrockRegions) {
      final keys = ProviderKeys(bedrock: _env['AWS_BEDROCK_API_KEY'], bedrockRegion: region);
      try {
        final r = await ChatService()
            .sendMessage('Reply with the single word OK.', '', const [], model: AppConstants.bedrockFable, keys: keys);
        _say('$region: answered "${r.text.trim()}" · ${r.inputTokens} in / ${r.outputTokens} out (opted in here)');
      } on BedrockException catch (e) {
        _say('$region: HTTP ${e.statusCode} ${e.message} -> holo shows "${describeAiError(e)}"');
        // Haiku needs no AWS review: if it answers here, the key and the
        // region are fine and the refusal is Fable's opt-in.
        try {
          await ChatService().sendMessage('Reply with the single word OK.', '', const [],
              model: 'global.anthropic.claude-haiku-5-5', keys: keys);
          _say('$region: Claude Haiku 5.5 answers with the same key');
        } on BedrockException catch (e) {
          _say('$region: Claude Haiku 5.5 also fails: HTTP ${e.statusCode} ${e.message}');
        }
      }
    }
  }, skip: _skip('AWS_BEDROCK_API_KEY'), timeout: _timeout);
}
