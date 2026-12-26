// Q1: describeAiError must classify a provider's rejected key by its status,
// never by words in the message. Bedrock appends a hint to every 401/403 that
// says "API key", "Settings" and "region"; the old text match read that as
// "No API key" (and a 403 as a region problem).
import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/api/ai_errors.dart';
import 'package:holo/core/api/anthropic_client.dart';
import 'package:holo/core/api/bedrock_client.dart';
import 'package:holo/core/api/gemini_client.dart';
import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/features/chat/view_models/chat_view_model.dart';
import 'package:holo/features/transcription/services/summary_service.dart';

import 'support/fake_http.dart';

const _haiku = 'global.anthropic.claude-haiku-5-5';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    http.requests.clear();
  });

  final msgs = [
    {'role': 'user', 'content': 'hi'}
  ];

  Future<Object?> bedrockError(int status, String serverMessage) async {
    http.handler = (_) => FakeReply.json(status, {'message': serverMessage});
    try {
      await BedrockClient(apiKey: 'ABSK-test', region: 'ap-southeast-1').invokeModel(_haiku, msgs);
    } catch (e) {
      return e;
    }
    return null;
  }

  group('rejected keys', () {
    test('a Bedrock 403 with the hint is "Key rejected"', () async {
      final error = await bedrockError(403, 'Authentication failed: Please make sure your API Key is valid.');
      expect(error, isA<BedrockException>());
      // The hint is still there for the chat error detail.
      expect(error.toString(), contains('Settings -> Bedrock region'));
      expect(describeAiError(error!), 'Key rejected');
    });

    test('a Bedrock 401 with the hint is "Key rejected"', () async {
      final error = await bedrockError(401, 'Invalid API Key format.');
      expect(describeAiError(error!), 'Key rejected');
    });

    test('a Bedrock 403 about the region still reads as a region problem', () async {
      final error = await bedrockError(403, 'This model is not available for this account in this region.');
      expect(describeAiError(error!), 'Model not available in this region');
    });

    test('an OpenAI 401 is "Key rejected"', () async {
      http.handler = (_) => FakeReply.json(401, {
            'error': {
              'message': 'Incorrect API key provided: sk-x****. You can find your API key at '
                  'https://platform.openai.com/settings/organization/api-keys.',
              'type': 'invalid_request_error',
            }
          });
      Object? error;
      try {
        await OpenAIClient(apiKey: 'sk-q1-openai-test-key-000').chatCompletion(msgs, model: 'gpt-5.5-mini');
      } catch (e) {
        error = e;
      }
      expect(error, isA<OpenAIException>());
      expect((error as OpenAIException).statusCode, 401);
      expect(describeAiError(error), 'Key rejected');
    });

    test('provider exceptions built by hand classify by status, not text', () {
      const settingsText = 'Check your API key in Settings';
      expect(describeAiError(BedrockException(settingsText, statusCode: 403)), 'Key rejected');
      expect(describeAiError(OpenAIException(settingsText, statusCode: 401)), 'Key rejected');
    });
  });

  group('missing key', () {
    test('MissingKeyException is "No API key"', () {
      expect(describeAiError(MissingKeyException(ApiProvider.bedrock)), 'No API key');
      expect(describeAiError(MissingKeyException(ApiProvider.openai)), 'No API key');
    });

    test('its sentence as a plain error is still "No API key"', () {
      final message = MissingKeyException(ApiProvider.anthropic).message;
      expect(message, 'No Anthropic API key yet. Add one in Settings.');
      expect(describeAiError(Exception(message)), 'No API key');
    });
  });

  group('network failures classify as before', () {
    final options = RequestOptions(path: '/');

    test('a declined answer, not a prompt or model that only mentions declining', () {
      final declined = GeminiClient.blockedReason({
        'candidates': [
          {'finishReason': 'SAFETY'}
        ],
      });
      for (final e in [
        declined!,
        AnthropicClient.refusalOf('refusal', {'category': 'cyber'})!,
        BedrockException(BedrockClient.refusalMessage, isRefusal: true),
      ]) {
        expect(describeAiError(e), 'Model declined to answer');
        expect(ChatViewModel.describeFailure(e, e.provider).title, 'The model declined to answer');
      }
      expect(describeAiError(OpenAIException('Your card was declined', statusCode: 402)), 'Your card was declined');
    });

    test('timeouts', () {
      expect(describeAiError(TimeoutException('slow')), 'Model timed out');
      expect(describeAiError(Exception('Connection timed out after 30s')), 'Model timed out');
      for (final type in [
        DioExceptionType.connectionTimeout,
        DioExceptionType.receiveTimeout,
        DioExceptionType.sendTimeout,
      ]) {
        expect(describeAiError(DioException(requestOptions: options, type: type)), 'Model timed out');
      }
    });

    test('no connection', () {
      expect(describeAiError(const SocketException('Failed host lookup')), 'No connection');
      expect(describeAiError(Exception('SocketException: Failed host lookup')), 'No connection');
      expect(
        describeAiError(DioException(requestOptions: options, type: DioExceptionType.connectionError)),
        'No connection',
      );
      expect(describeAiError(BedrockException('Network error', isRetryable: true)), 'No connection');
    });
  });
}
