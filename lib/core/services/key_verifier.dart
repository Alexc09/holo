import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/api_config.dart';
import 'key_health.dart';

enum KeyCheckStatus {
  /// The service accepted the key.
  ok,

  /// The service refused the key (401/403), or nothing was pasted.
  invalid,

  /// The service couldn't be reached (offline, DNS, timeout).
  network,

  /// The service answered with something else (rate limit, outage). The key
  /// may be fine; try again later.
  unavailable,
}

/// Result of [KeyVerifier.verify], with a sentence to show the user.
@immutable
class KeyCheckResult {
  final ApiProvider provider;
  final KeyCheckStatus status;

  /// Plain-English sentence for the key tray ("Key works. Connected to
  /// OpenAI." or the red reason under the field).
  final String message;
  final int? statusCode;

  /// The service's own error text, for logs; never shown as-is.
  final String? serverMessage;

  /// A gentle caveat on a working key (Bedrock: the key works but Claude
  /// isn't turned on for the account). Shown under "Key works".
  final String? note;

  const KeyCheckResult({
    required this.provider,
    required this.status,
    required this.message,
    this.statusCode,
    this.serverMessage,
    this.note,
  });

  bool get isOk => status == KeyCheckStatus.ok;

  @override
  String toString() => 'KeyCheckResult(${provider.id}, ${status.name}, $statusCode, $message)';
}

/// Real, cheap checks that a pasted key works (decision D-S3):
/// - OpenAI: `GET /v1/models` (free).
/// - Anthropic: `GET /v1/models` with `x-api-key` + `anthropic-version`
///   (free; no tokens).
/// - Google Gemini: `GET /v1beta/models` with `x-goog-api-key` (free).
/// - OpenRouter: `GET /api/v1/key` (free; the key's own label and limits).
/// - Bedrock: a 1-word Converse call to Claude Haiku 5.5 in the chosen
///   region (a tiny fraction of a cent). The control plane rejects bearer API
///   keys, so there is no free endpoint. AWS checks the key before the model,
///   so "Claude isn't enabled / allowed / offered here" still means the key
///   works: it is saved with a note (QA: a Nova-only account couldn't save).
/// - Meta: half a second of silent WAV to Muse. Meta bills whole seconds
///   rounded down, so this costs nothing.
/// - Deepgram: `GET /v1/projects` (free; every console key's role, even the
///   lowest, "member", may read its project).
class KeyVerifier {
  final Dio _dio;

  static const timeout = Duration(seconds: 15);

  /// Model used for the Bedrock check: the cheapest built-in.
  static const bedrockCheckModel = 'global.anthropic.claude-haiku-5-5';

  KeyVerifier({Dio? dio})
      : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: timeout,
              sendTimeout: timeout,
              receiveTimeout: timeout,
            ));

  /// Checks [key] against [provider]. [region] is only used for Bedrock and
  /// defaults to `ApiConfig.defaultBedrockRegion`; pass the region the user
  /// has selected. Never throws.
  ///
  /// On success, a "rejected" mark for this provider is cleared.
  Future<KeyCheckResult> verify(
    ApiProvider provider,
    String key, {
    String? region,
  }) async {
    final trimmed = key.trim();
    if (trimmed.isEmpty) {
      return KeyCheckResult(
        provider: provider,
        status: KeyCheckStatus.invalid,
        message: 'Paste your ${provider.label} key first.',
      );
    }
    // The wrong provider's key (an OpenAI key pasted into the Gemini row):
    // say so without a request. Length is left to the service, and so is
    // everything for providers whose key shape is only a hint (OpenRouter).
    if (provider.keyFormatStrict && provider.hasWrongPrefix(trimmed)) {
      return KeyCheckResult(
        provider: provider,
        status: KeyCheckStatus.invalid,
        message: provider.keyFormatError(trimmed) ?? provider.keyRejectedMessage,
      );
    }
    final result = switch (provider) {
      ApiProvider.openai => await _verifyOpenAI(trimmed),
      ApiProvider.anthropic => await _verifyAnthropic(trimmed),
      ApiProvider.gemini => await _verifyGemini(trimmed),
      ApiProvider.openrouter => await _verifyOpenRouter(trimmed),
      ApiProvider.bedrock => await _verifyBedrock(
          trimmed, (region == null || region.isEmpty) ? ApiConfig.defaultBedrockRegion : region),
      ApiProvider.meta => await _verifyMeta(trimmed),
      ApiProvider.deepgram => await _verifyDeepgram(trimmed),
      // Checked per model with "Test connection" in the custom-model tray.
      ApiProvider.openaiCompatible => KeyCheckResult(
          provider: provider,
          status: KeyCheckStatus.unavailable,
          message: 'Use Test connection in Settings › Custom models.',
        ),
    };
    if (result.isOk) await KeyHealth.reportSuccess(provider);
    return result;
  }

  Future<KeyCheckResult> _verifyOpenAI(String key) => _run(
        ApiProvider.openai,
        () => _dio.get(
          '${ApiConfig.openAiBaseUrl}/v1/models',
          options: Options(headers: {'Authorization': 'Bearer $key'}),
        ),
        ok: 'Key works. Connected to OpenAI.',
        invalid: 'OpenAI didn’t accept this key. Check that you copied all of it. '
            'It starts with “sk-”.',
      );

  Future<KeyCheckResult> _verifyAnthropic(String key) => _run(
        ApiProvider.anthropic,
        () => _dio.get(
          '${ApiConfig.anthropicBaseUrl}${ApiConfig.anthropicModelsPath}',
          queryParameters: const {'limit': 1},
          options: Options(headers: {
            'x-api-key': key,
            'anthropic-version': ApiConfig.anthropicVersion,
          }),
        ),
        ok: 'Key works. Connected to Anthropic.',
        invalid: ApiProvider.anthropic.keyRejectedMessage,
      );

  Future<KeyCheckResult> _verifyGemini(String key) => _run(
        ApiProvider.gemini,
        () => _dio.get(
          '${ApiConfig.geminiBaseUrl}${ApiConfig.geminiModelsPath}',
          queryParameters: const {'pageSize': 1},
          options: Options(headers: {'x-goog-api-key': key}),
        ),
        ok: 'Key works. Connected to Gemini.',
        invalid: ApiProvider.gemini.keyRejectedMessage,
        // Google answers a wrong key with 400 "API key not valid …", not 401.
        invalidWhen: (code, server) => code == 400 && server.toLowerCase().contains('api key'),
      );

  Future<KeyCheckResult> _verifyOpenRouter(String key) => _run(
        ApiProvider.openrouter,
        () => _dio.get(
          '${ApiConfig.openRouterBaseUrl}${ApiConfig.openRouterKeyPath}',
          options: Options(headers: {'Authorization': 'Bearer $key'}),
        ),
        ok: 'Key works. Connected to OpenRouter.',
        invalid: ApiProvider.openrouter.keyRejectedMessage,
      );

  Future<KeyCheckResult> _verifyBedrock(String key, String region) => _run(
        ApiProvider.bedrock,
        () => _dio.post(
          ApiConfig.bedrockConverseUrl(region, bedrockCheckModel),
          data: {
            'messages': [
              {
                'role': 'user',
                'content': [
                  {'text': 'Hi'}
                ],
              }
            ],
            'inferenceConfig': {'maxTokens': 8},
          },
          options: Options(headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $key',
          }),
        ),
        ok: 'Key works. Bedrock is reachable in $region.',
        invalid: 'AWS didn’t accept this key. Check the key and that Bedrock is enabled '
            'in the selected region.',
        region: region,
      );

  Future<KeyCheckResult> _verifyMeta(String key) => _run(
        ApiProvider.meta,
        () => _dio.post(
          '${ApiConfig.metaBaseUrl}/v1/asr/transcribe',
          data: FormData.fromMap({
            'request': MultipartFile.fromString(
              '{"mode":"DIARIZATION","model":"muse-voice-transcribe-1.0","audioEncoding":"WAV"}',
              contentType: DioMediaType('application', 'json'),
            ),
            'audio': MultipartFile.fromBytes(
              silentWav(),
              filename: 'check.wav',
              contentType: DioMediaType('audio', 'wav'),
            ),
          }),
          options: Options(
            contentType: 'multipart/form-data',
            headers: {'Authorization': 'Bearer $key'},
          ),
        ),
        ok: 'Key works. Connected to Meta.',
        invalid: 'Meta didn’t accept this key. Create a new one at dev.meta.ai and paste it here.',
        // Auth is checked before the body, so a 400/422 ("no speech", bad
        // audio) still means the key got through.
        okStatuses: const {400, 422},
      );

  Future<KeyCheckResult> _verifyDeepgram(String key) => _run(
        ApiProvider.deepgram,
        () => _dio.get(
          '${ApiConfig.deepgramBaseUrl}/v1/projects',
          options: Options(headers: {'Authorization': 'Token $key'}),
        ),
        ok: 'Key works. Connected to Deepgram.',
        invalid: ApiProvider.deepgram.keyRejectedMessage,
      );

  Future<KeyCheckResult> _run(
    ApiProvider provider,
    Future<Response<dynamic>> Function() request, {
    required String ok,
    required String invalid,
    String? region,
    Set<int> okStatuses = const {},
    bool Function(int code, String server)? invalidWhen,
  }) async {
    KeyCheckResult result(KeyCheckStatus status, String message, {int? code, String? server, String? note}) =>
        KeyCheckResult(
          provider: provider,
          status: status,
          message: message,
          statusCode: code,
          serverMessage: server,
          note: note,
        );

    try {
      final response = await request();
      return result(KeyCheckStatus.ok, ok, code: response.statusCode);
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      final server = serverMessageOf(e);
      if (code == null) {
        return result(
          KeyCheckStatus.network,
          'Couldn’t reach ${provider.label}. Check your connection and try again.',
          server: server ?? e.message,
        );
      }
      if (okStatuses.contains(code)) return result(KeyCheckStatus.ok, ok, code: code, server: server);
      if (invalidWhen != null && invalidWhen(code, server ?? '')) {
        return result(KeyCheckStatus.invalid, invalid, code: code, server: server);
      }

      if (provider == ApiProvider.bedrock) {
        if (code == 401 || _isBedrockAuthFailure(server ?? '')) {
          return result(KeyCheckStatus.invalid, invalid, code: code, server: server);
        }
        final note = bedrockNote(code, server ?? '', region ?? 'this region');
        if (note != null) return result(KeyCheckStatus.ok, ok, code: code, server: server, note: note);
      }
      // Bedrock: any other answer can't be read, so it falls through to
      // "couldn't check" (with Save without checking), never "rejected".
      if (provider != ApiProvider.bedrock && KeyHealth.classify(provider, code, server ?? '') != null) {
        return result(KeyCheckStatus.invalid, invalid, code: code, server: server);
      }
      if (code == 429) {
        return result(
          KeyCheckStatus.unavailable,
          '${provider.label} is busy right now. Try again in a minute.',
          code: code,
          server: server,
        );
      }
      return result(
        KeyCheckStatus.unavailable,
        '${provider.label} couldn’t check the key right now (error $code). Try again in a minute.',
        code: code,
        server: server,
      );
    } catch (e) {
      return result(
        KeyCheckStatus.network,
        'Couldn’t reach ${provider.label}. Check your connection and try again.',
        server: e.toString(),
      );
    }
  }

  /// Bedrock's words for a key AWS didn't accept: a bad, expired or
  /// malformed token, or a bad signature. Only these mean "rejected".
  static bool _isBedrockAuthFailure(String server) {
    final m = server.toLowerCase();
    return const ['security token', 'api key', 'bearer token', 'token is expired', 'expired token', 'signature', 'unrecognized client', 'credential']
        .any(m.contains);
  }

  /// The note for a Bedrock check that AWS answered only after accepting the
  /// key (QA: a Nova-only account's key couldn't be saved), or null when the
  /// answer isn't one of those. Call after [_isBedrockAuthFailure].
  @visibleForTesting
  static String? bedrockNote(int code, String server, String region) {
    const others = 'Other Bedrock models still work: add one in Settings › Custom models.';
    final m = server.toLowerCase();
    if (KeyHealth.classify(ApiProvider.bedrock, code, server) == KeyIssueKind.wrongRegion) {
      return 'Claude isn’t turned on for this AWS account in $region. $others';
    }
    if (code == 403 && m.contains('not authorized to perform')) {
      return 'This key isn’t allowed to use Claude in $region. $others';
    }
    // An unknown model id / profile for this region: 400 or 404.
    if (code == 400 || code == 404) {
      return 'Claude Haiku 5.5 isn’t offered in $region. $others';
    }
    return null;
  }

  /// Error text from an OpenAI / Anthropic / Google / OpenRouter / AWS / Meta / Deepgram error body,
  /// whichever shape.
  @visibleForTesting
  static String? serverMessageOf(DioException e) {
    final data = e.response?.data;
    String? fromMap(Map m) {
      for (final k in ['message', 'Message', 'errorMessage', 'err_msg']) {
        final v = m[k];
        if (v is String && v.trim().isNotEmpty) return v.trim();
      }
      final err = m['error'];
      if (err is Map) return fromMap(err);
      if (err is String && err.trim().isNotEmpty) return err.trim();
      return null;
    }

    if (data is Map) return fromMap(data);
    if (data is String && data.trim().isNotEmpty) {
      final t = data.trim();
      return t.length > 300 ? '${t.substring(0, 300)}...' : t;
    }
    return null;
  }

  /// Half a second of silence as RIFF/WAVE mono 16-bit PCM at 24 kHz, the
  /// only format Meta's HTTP endpoint accepts.
  @visibleForTesting
  static Uint8List silentWav({int sampleRate = 24000, int milliseconds = 500}) {
    final dataBytes = sampleRate * milliseconds ~/ 1000 * 2;
    final bytes = ByteData(44 + dataBytes);
    void ascii(int offset, String s) {
      for (var i = 0; i < s.length; i++) {
        bytes.setUint8(offset + i, s.codeUnitAt(i));
      }
    }

    ascii(0, 'RIFF');
    bytes.setUint32(4, 36 + dataBytes, Endian.little);
    ascii(8, 'WAVE');
    ascii(12, 'fmt ');
    bytes.setUint32(16, 16, Endian.little); // fmt chunk size
    bytes.setUint16(20, 1, Endian.little); // PCM
    bytes.setUint16(22, 1, Endian.little); // mono
    bytes.setUint32(24, sampleRate, Endian.little);
    bytes.setUint32(28, sampleRate * 2, Endian.little); // byte rate
    bytes.setUint16(32, 2, Endian.little); // block align
    bytes.setUint16(34, 16, Endian.little); // bits per sample
    ascii(36, 'data');
    bytes.setUint32(40, dataBytes, Endian.little);
    return bytes.buffer.asUint8List();
  }
}

/// One shared verifier for the Settings key tray and onboarding.
final keyVerifierProvider = Provider<KeyVerifier>((ref) => KeyVerifier());
