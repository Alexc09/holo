import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:holo/core/api/ai_http.dart';
import 'package:holo/core/audio/audio_tools.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/api/speech_traits.dart';
import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/config/provider_facts.dart';
import 'package:holo/core/services/key_health.dart';

/// The cache folder [MetaClient.prepareUpload] writes its WAV files to.
const metaWavFolder = 'meta_wav';

/// Meta "Muse Voice Transcribe" diarizing ASR.
///
/// The endpoint only accepts RIFF/WAVE mono 16-bit PCM at 24 kHz (the engine's
/// native rate), so [prepareUpload] transcodes each chunk with ffmpeg and the
/// caller disposes the temp WAV once the upload is done.
class MetaClient implements TranscriptionClient {
  final Dio _dio;
  final String _apiKey;

  /// The Dio is shared per API key ([AiHttp]) so repeated calls reuse
  /// keep-alive connections rather than paying a TLS handshake each time.
  MetaClient({required String apiKey})
      : _dio = AiHttp.dio(
          baseUrl: ApiConfig.metaBaseUrl,
          apiKey: apiKey,
          headers: {
            'Authorization': 'Bearer $apiKey',
          },
          connectTimeout: ApiConfig.metaConnectTimeout,
          receiveTimeout: ApiConfig.metaTranscribeReceiveTimeout,
        ),
        _apiKey = apiKey;

  @override
  Future<TranscriptionResult> transcribe(
    String filePath, {
    void Function(double progress)? onUploadProgress,
  }) async {
    try {
      final formData = FormData.fromMap({
        'request': MultipartFile.fromString(
          jsonEncode({
            'mode': 'DIARIZATION',
            'model': 'muse-voice-transcribe-1.0',
            'audioEncoding': 'WAV',
          }),
          contentType: DioMediaType('application', 'json'),
        ),
        'audio': await MultipartFile.fromFile(filePath),
      });

      // Only whole-percent changes are reported: onSendProgress fires per
      // socket write and each call rebuilds UI through Riverpod.
      var lastPercent = -1;
      final response = await _dio.post(
        ApiConfig.metaTranscribePath,
        data: formData,
        options: Options(contentType: 'multipart/form-data'),
        onSendProgress: onUploadProgress != null
            ? (sent, total) {
                if (total <= 0) return;
                final percent = (sent * 100) ~/ total;
                if (percent == lastPercent) return;
                lastPercent = percent;
                onUploadProgress(sent / total);
              }
            : null,
      );

      final data = response.data as Map<String, dynamic>;
      final fullText = data['transcript'] as String? ?? '';
      final segments = <TranscriptionSegment>[];

      final turns = data['turns'] as List?;
      if (turns != null && turns.isNotEmpty) {
        for (final turn in turns) {
          segments.add(TranscriptionSegment(
            // Meta returns plain 'A'/'B', matching the diarization ids the
            // OpenAI path already renders verbatim in the transcript viewer.
            speaker: turn['speaker'] as String? ?? 'Unknown',
            start: ((turn['startMs'] as num?) ?? 0).toDouble() / 1000.0,
            end: ((turn['endMs'] as num?) ?? 0).toDouble() / 1000.0,
            text: turn['transcript'] as String? ?? '',
          ));
        }
      } else if (fullText.isNotEmpty) {
        segments.add(TranscriptionSegment(
          speaker: 'Unknown',
          start: 0,
          end: ((data['audioDurationMs'] as num?) ?? 0).toDouble() / 1000.0,
          text: fullText,
        ));
      }

      unawaited(KeyHealth.reportSuccess(ApiProvider.meta));
      return TranscriptionResult(fullText: fullText, segments: segments);
    } on DioException catch (e) {
      throw _handleDioError(e);
    }
  }

  @override
  Future<PreparedAudio> prepareUpload(String sourcePath) async {
    final tempDir = await getTemporaryDirectory();
    final wavDir = Directory('${tempDir.path}/$metaWavFolder');
    if (!await wavDir.exists()) await wavDir.create(recursive: true);

    final outputPath =
        '${wavDir.path}/${p.basenameWithoutExtension(sourcePath)}.wav';

    if (!await AudioTools.instance
        .ffmpegArgs(['-y', '-i', sourcePath, '-ac', '1', '-ar', '24000', '-c:a', 'pcm_s16le', outputPath])) {
      throw TranscriptionException(
        'Could not convert audio to the WAV format Meta requires '
        '(mono 16-bit PCM at 24 kHz).',
      );
    }

    return PreparedAudio(outputPath, onDispose: () async {
      final file = File(outputPath);
      if (await file.exists()) await file.delete();
    });
  }

  // 10 minutes is the documented per-request cap, but Meta's gateway answers
  // 504 after about 2 minutes of work: a 9-minute part failed, a 5-minute
  // part answers in about 75 s (tested 2026-11-23). So parts are 5 minutes.
  @override
  int get maxChunkSeconds => _speech.maxChunkSeconds;

  // Meta allows 256 concurrent transcription streams per team
  // (dev.meta.ai/docs/pricing-rate-limits, checked 2026-11-23); holo uses
  // the same 15 as OpenAI.
  @override
  int get maxConcurrentRequests => _speech.maxConcurrentRequests;

  @override
  int get maxUploadBytes => _speech.maxUploadBytes;

  static SpeechTraits get _speech => speechFactsOf(ApiProvider.meta);

  TranscriptionException _handleDioError(DioException e) {
    final statusCode = e.response?.statusCode;
    final retryable = isRetryableStatus(statusCode, e.type);
    final message = _errorMessage(e);

    // 401/403 marks the key as rejected (Home banner, Settings "Rejected").
    unawaited(KeyHealth.reportRejected(
      ApiProvider.meta,
      statusCode: statusCode,
      serverMessage: message,
      apiKey: _apiKey,
    ));

    return TranscriptionException(
      message,
      statusCode: statusCode,
      isRetryable: retryable,
      retryAfter: retryAfterOf(e.response),
    );
  }

  /// The error body shape isn't documented for this endpoint, so try the two
  /// common nestings and fall back to the raw text.
  String _errorMessage(DioException e) {
    final data = e.response?.data;
    if (data is Map) {
      final error = data['error'];
      if (error is Map && error['message'] is String) {
        return error['message'] as String;
      }
      if (data['message'] is String) return data['message'] as String;
    }
    if (data is String && data.trim().isNotEmpty) {
      final text = data.trim();
      return text.length > 200 ? '${text.substring(0, 200)}...' : text;
    }
    return e.message ?? 'Network error';
  }
}
