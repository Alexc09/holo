// QA (settings, live) bug: a working Bedrock key couldn't be saved
// unless the AWS account had Claude Haiku 5.5 turned on (the check calls
// it). Any answer that proves AWS accepted the key now counts as "Key works",
// with a note when Claude itself isn't usable; only a real auth failure
// (bad, expired or unsigned token) is "rejected"; anything the check can't
// read offers "Save without checking". One request per check, never more.
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/services/key_verifier.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.status, this.body);
  final int status;
  final Object body;
  int calls = 0;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    calls++;
    return ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: ['application/json'],
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    KeyHealth.resetForTest();
  });

  Future<(KeyCheckResult, int)> check(int status, Object body) async {
    final adapter = _Adapter(status, body);
    final verifier = KeyVerifier(dio: Dio()..httpClientAdapter = adapter);
    final r = await verifier.verify(ApiProvider.bedrock, 'ABSKkey', region: 'us-east-1');
    return (r, adapter.calls);
  }

  test('200: key works, no note', () async {
    final (r, calls) = await check(200, {'output': {}});
    expect(r.status, KeyCheckStatus.ok);
    expect(r.note, isNull);
    expect(calls, 1);
  });

  test('403 "not available for this account": the key works, Claude isn’t turned on', () async {
    final (r, calls) =
        await check(403, {'message': 'Model anthropic.claude-haiku-5-5 is not available for this account.'});
    expect(r.status, KeyCheckStatus.ok, reason: 'AWS only says this after accepting the key');
    expect(r.message, 'Key works. Bedrock is reachable in us-east-1.');
    expect(r.note, 'Claude isn’t turned on for this AWS account in us-east-1. '
        'Other Bedrock models still work: add one in Settings › Custom models.');
    expect(calls, 1, reason: 'no second paid call');
  });

  test('403 "don’t have access to the model": the key works', () async {
    final (r, _) = await check(403, {'message': 'You don\'t have access to the model with the specified model ID.'});
    expect(r.status, KeyCheckStatus.ok);
    expect(r.note, contains('Claude isn’t turned on'));
  });

  test('403 "not authorized to perform": the key authenticated, Claude isn’t allowed', () async {
    final (r, _) = await check(403, {
      'Message': 'User: arn:aws:iam::123456789012:user/BedrockAPIKey-ab12 is not authorized to perform: '
          'bedrock:InvokeModel on resource: arn:aws:bedrock:us-east-1::foundation-model/anthropic.claude-haiku-5-5',
    });
    expect(r.status, KeyCheckStatus.ok);
    expect(r.note, startsWith('This key isn’t allowed to use Claude in us-east-1.'));
  });

  test('400 / 404 model not offered here: the key works', () async {
    final (r400, _) = await check(400, {'message': 'The provided model identifier is invalid.'});
    expect(r400.status, KeyCheckStatus.ok);
    expect(r400.note, startsWith('Claude Haiku 5.5 isn’t offered in us-east-1.'));
    final (r404, _) = await check(404, {'message': 'Not found'});
    expect(r404.status, KeyCheckStatus.ok);
  });

  test('a real auth failure is rejected', () async {
    for (final (code, msg) in [
      (403, 'The security token included in the request is invalid.'),
      (403, 'Invalid API Key format: Must start with pre-defined prefix'),
      (403, 'The security token included in the request is expired'),
      (403, 'The request signature we calculated does not match the signature you provided.'),
      (401, 'Unauthorized'),
      (400, 'Bearer token is malformed'),
    ]) {
      final (r, _) = await check(code, {'message': msg});
      expect(r.status, KeyCheckStatus.invalid, reason: msg);
      expect(r.message, startsWith('AWS didn’t accept this key'));
    }
  });

  test('anything the check can’t read leaves "Save without checking" (network / unavailable)', () async {
    for (final code in [429, 500, 503, 403]) {
      final (r, _) = await check(code, {'message': 'Service unavailable'});
      expect(r.status, KeyCheckStatus.unavailable, reason: '$code: an odd answer isn’t a rejection');
    }
    final verifier = KeyVerifier(
      dio: Dio()..httpClientAdapter = _ThrowingAdapter(),
    );
    final r = await verifier.verify(ApiProvider.bedrock, 'ABSKkey', region: 'us-east-1');
    expect(r.status, KeyCheckStatus.network);
  });

  test('a key that works without Claude clears an old "rejected" or "wrong region" mark', () async {
    await KeyHealth.reportRejected(ApiProvider.bedrock,
        statusCode: 403, serverMessage: 'Model x is not available for this account.', apiKey: 'ABSKkey', region: 'us-east-1');
    expect(KeyHealth.issues.value, isNotEmpty);
    await check(403, {'message': 'Model anthropic.claude-haiku-5-5 is not available for this account.'});
    expect(KeyHealth.issues.value, isEmpty);
  });
}

class _ThrowingAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      throw DioException(requestOptions: options, type: DioExceptionType.connectionError);

  @override
  void close({bool force = false}) {}
}
