import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';

import 'package:holo/core/api/ai_http.dart';
import 'package:holo/core/api/bedrock_client.dart';
import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/config/app_text.dart';
import 'package:holo/core/config/provider_keys.dart';

/// Plain-English reason for a failed AI call, for the "didn't finish" card
/// and chat error toasts. Keeps the raw text out of the UI.
String describeAiError(Object error) {
  int? status;
  String message;
  bool retryable = false;
  switch (error) {
    case OpenAIException(notCompatible: true):
      return 'Not OpenAI-compatible';
    case OpenAIException(tlsFailure: true):
      return 'Certificate not valid';
    // A 400 about the key (Gemini's OpenAI-compatible endpoint) as well.
    case OpenAIException(keyRefused: true):
      return 'Key rejected';
    case AiProviderException(isRefusal: true):
      return 'Model declined to answer';
    case AiProviderException e:
      status = e.statusCode;
      message = e.message;
      retryable = e.isRetryable;
    case MissingKeyException _:
      return 'No API key';
    case ModelNotAvailableException _:
      return 'Model not found';
    case DioException e:
      status = e.response?.statusCode;
      message = e.message ?? e.toString();
      if (e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.receiveTimeout ||
          e.type == DioExceptionType.sendTimeout) {
        return 'Model timed out';
      }
      if (e.type == DioExceptionType.connectionError) return 'No connection';
    case SocketException _:
      return 'No connection';
    case TimeoutException _:
      return 'Model timed out';
    default:
      message = error.toString();
      // A plain error carrying MissingKeyException's sentence. Only here:
      // a provider's 401/403 text can mention both words too (Bedrock's
      // hint did, so every rejected Bedrock key read "No API key").
      final text = message.toLowerCase();
      if (text.contains('api key') && text.contains('settings')) return 'No API key';
  }

  final lower = message.toLowerCase();
  // Bedrock: the model (Claude Fable 5 and later) runs only on an account
  // opted in to AWS review in this region, and this one isn't. AWS's words
  // for it are in providers.json `awsReviewErrors`; checked first, since
  // the text also says "not available".
  if (error is BedrockException && ApiConfig.bedrockAwsReviewErrors.any(lower.contains)) {
    return AppText.awsReviewNeeded;
  }
  if (status == 401 || lower.contains('invalid api key') || lower.contains('unauthorized')) {
    return 'Key rejected';
  }
  if (status == 403) {
    return lower.contains('not available') || lower.contains('region')
        ? 'Model not available in this region'
        : 'Key rejected';
  }
  if (status == 429 || lower.contains('rate limit') || lower.contains('throttl')) {
    return 'Rate limited';
  }
  // OpenRouter: "x is not a valid model ID"; Bedrock: "The provided model
  // identifier is invalid." (a made-up custom model id).
  if (status == 404 ||
      lower.contains('model not found') ||
      lower.contains('invalid model') ||
      lower.contains('not a valid model') ||
      lower.contains('model identifier is invalid')) {
    return 'Model not found';
  }
  if (lower.contains('timed out') || lower.contains('timeout')) return 'Model timed out';
  if (lower.contains('socket') || lower.contains('connection') || lower.contains('network')) {
    return 'No connection';
  }
  if (lower.contains('refusal')) return 'Model declined to answer';
  if (status != null && status >= 500) return 'Provider error';
  if (retryable) return 'Provider error';
  // Short, already-human messages (e.g. "No transcript found") pass through.
  final cleaned = message
      .replaceFirst(RegExp(r'^(?:\w+Exception(?:\(\d*\))?|Bad state|Exception|Invalid argument(?:\(s\))?):\s*'), '')
      .trim();
  if (cleaned.isNotEmpty && cleaned.length <= 60 && !cleaned.contains('{')) return cleaned;
  return 'Something went wrong';
}
