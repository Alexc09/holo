import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'package:holo/core/api/gemini_client.dart';
import 'package:holo/core/api/ai_http.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/api/speech_traits.dart';
import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/config/provider_facts.dart';
import 'package:holo/core/services/key_health.dart';

/// Deepgram Nova-3 (pre-recorded `POST /v1/listen`) with speaker labels.
///
/// The audio goes as the raw request body (no multipart, no conversion:
/// Deepgram reads m4a and the other import formats as they are). Turns are
/// built from the per-word speaker labels (see [parseResponse]).
class DeepgramClient implements TranscriptionClient {
  final Dio _dio;
  final String _apiKey;

  /// The Dio is shared per API key ([AiHttp]) so repeated calls reuse
  /// keep-alive connections rather than paying a TLS handshake each time.
  DeepgramClient({required String apiKey})
      : _dio = AiHttp.dio(
          baseUrl: ApiConfig.deepgramBaseUrl,
          apiKey: apiKey,
          headers: {'Authorization': 'Token $apiKey'},
          connectTimeout: ApiConfig.deepgramConnectTimeout,
          receiveTimeout: ApiConfig.deepgramTranscribeReceiveTimeout,
        ),
        _apiKey = apiKey;

  /// Sent with every request. `language=multi` is required: without it
  /// Deepgram assumes English. `diarize_model` turns speaker labels on by
  /// itself (the old `diarize=true` is deprecated, and a request that sets
  /// both is rejected). No `keyterm` (a paid add-on). `mip_opt_out` keeps the
  /// audio out of Deepgram's Model Improvement Program, so it's kept only
  /// while the request runs (user, 2026-11-20; no price change on pay as you
  /// go per Deepgram's 2026-03-05 changelog).
  static const Map<String, String> queryParameters = {
    'model': 'nova-3',
    'language': 'multi',
    'diarize_model': 'latest',
    'smart_format': 'true',
    'punctuate': 'true',
    'utterances': 'true',
    'mip_opt_out': 'true',
  };

  /// Content-Type for the raw body, from the file's extension. Deepgram also
  /// detects the format from the bytes; it only must not be JSON.
  static String contentTypeFor(String path) => switch (p.extension(path).toLowerCase()) {
        '.m4a' || '.mp4' => 'audio/mp4',
        '.aac' => 'audio/aac',
        '.mp3' => 'audio/mpeg',
        '.wav' => 'audio/wav',
        '.ogg' || '.oga' || '.opus' => 'audio/ogg',
        '.flac' => 'audio/flac',
        '.webm' => 'audio/webm',
        _ => 'audio/mp4',
      };

  @override
  Future<TranscriptionResult> transcribe(
    String filePath, {
    void Function(double progress)? onUploadProgress,
  }) async {
    try {
      final file = File(filePath);
      final length = await file.length();

      // Only whole-percent changes are reported: onSendProgress fires per
      // socket write and each call rebuilds UI through Riverpod.
      var lastPercent = -1;
      final response = await _dio.post(
        ApiConfig.deepgramListenPath,
        queryParameters: queryParameters,
        data: file.openRead(),
        options: Options(headers: {
          Headers.contentTypeHeader: contentTypeFor(filePath),
          Headers.contentLengthHeader: length,
        }),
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

      final result = parseResponse(response.data as Map<String, dynamic>);
      unawaited(KeyHealth.reportSuccess(ApiProvider.deepgram));
      return result;
    } on DioException catch (e) {
      throw _handleDioError(e);
    }
  }

  /// A `/v1/listen` answer → holo's turns, speaker 0 → "A", 1 → "B" (the
  /// letters the other providers use).
  ///
  /// Turns come from the words: consecutive words with the same `speaker`
  /// make one segment, which also ends at a pause of [wordPauseSeconds] or
  /// more and where an utterance starts (so segments stay sentence-sized).
  /// Not from `utterances` alone: an utterance runs on across a change of
  /// speaker, so its single label is wrong for part of it (live test,
  /// qa/voice-mech 2026-11-21: 77–89% of words right with utterances,
  /// 97.5–99.8% with the word labels of the same answer).
  ///
  /// Each segment from words carries the mean of its words'
  /// `speaker_confidence` (null when the words have none), which
  /// LeadInMapper uses to leave a doubtful voice match unnamed.
  ///
  /// Without words, one segment per utterance; without either (no speech,
  /// or none returned) the whole transcript is one "Unknown" segment.
  @visibleForTesting
  static TranscriptionResult parseResponse(Map<String, dynamic> data) {
    final results = data['results'] as Map<String, dynamic>? ?? const {};
    final channels = results['channels'] as List? ?? const [];
    final alternatives =
        channels.isEmpty ? const [] : (channels.first as Map)['alternatives'] as List? ?? const [];
    final alternative = alternatives.isEmpty ? const {} : alternatives.first as Map;
    final fullText = (alternative['transcript'] as String? ?? '').trim();
    final utterances = results['utterances'] as List? ?? const [];

    var segments = _fromWords(alternative['words'] as List? ?? const [], utterances);
    if (segments.isEmpty) segments = _fromUtterances(utterances);
    if (segments.isEmpty && fullText.isNotEmpty) {
      final metadata = data['metadata'] as Map<String, dynamic>? ?? const {};
      segments.add(TranscriptionSegment(
        speaker: 'Unknown',
        start: 0,
        end: ((metadata['duration'] as num?) ?? 0).toDouble(),
        text: fullText,
      ));
    }
    return TranscriptionResult(
      fullText: fullText.isNotEmpty ? fullText : segments.map((s) => s.text).join(' '),
      segments: segments,
    );
  }

  /// A pause between two words of the same speaker this long or longer
  /// starts a new segment (the live test's rule).
  static const wordPauseSeconds = 1.0;

  static List<TranscriptionSegment> _fromWords(List words, List utterances) {
    final utteranceStarts = {
      for (final u in utterances)
        if ((u as Map)['start'] is num) (u['start'] as num).toDouble(),
    };
    final segments = <TranscriptionSegment>[];
    String? speaker;
    double start = 0, end = 0;
    final tokens = <String>[];
    var confSum = 0.0, confCount = 0;
    void flush() {
      if (speaker != null && tokens.isNotEmpty) {
        segments.add(TranscriptionSegment(
            speaker: speaker,
            start: start,
            end: end,
            text: GeminiClient.joinTokens(tokens),
            speakerConfidence: confCount == 0 ? null : confSum / confCount));
      }
      tokens.clear();
      confSum = 0;
      confCount = 0;
    }

    for (final w in words) {
      final word = w as Map;
      final text = ((word['punctuated_word'] ?? word['word']) as String? ?? '').trim();
      if (text.isEmpty) continue;
      final s = ((word['start'] as num?) ?? 0).toDouble();
      final e = ((word['end'] as num?) ?? s).toDouble();
      final sp = word['speaker'];
      final label = sp is num ? _letter(sp.toInt()) : 'Unknown';
      if (tokens.isEmpty || label != speaker || s - end >= wordPauseSeconds || utteranceStarts.contains(s)) {
        flush();
        speaker = label;
        start = s;
      }
      tokens.add(text);
      final conf = word['speaker_confidence'];
      if (conf is num) {
        confSum += conf.toDouble();
        confCount++;
      }
      end = e;
    }
    flush();
    return segments;
  }

  static List<TranscriptionSegment> _fromUtterances(List utterances) => [
        for (final u in utterances)
          if (((u as Map)['transcript'] as String? ?? '').trim().isNotEmpty)
            TranscriptionSegment(
              speaker: u['speaker'] is num ? _letter((u['speaker'] as num).toInt()) : 'Unknown',
              start: ((u['start'] as num?) ?? 0).toDouble(),
              end: ((u['end'] as num?) ?? 0).toDouble(),
              text: (u['transcript'] as String).trim(),
            ),
      ];

  /// 0 → A … 25 → Z, 26 → AA …
  static String _letter(int i) {
    var n = i < 0 ? 0 : i;
    var out = '';
    do {
      out = String.fromCharCode(65 + n % 26) + out;
      n = n ~/ 26 - 1;
    } while (n >= 0);
    return out;
  }

  @override
  Future<PreparedAudio> prepareUpload(String sourcePath) async => PreparedAudio(sourcePath);

  // Deepgram's limits are 2 GB per file and 10 minutes of processing per
  // request. 30-minute parts stay far inside both (about 30 MB of recorded
  // m4a) and mean fewer cuts where speakers must be matched up again.
  @override
  int get maxChunkSeconds => _speech.maxChunkSeconds;

  // Pay as you go allows 50 concurrent diarized pre-recorded requests per
  // project; the app's own maximum (15) stays well inside it.
  @override
  int get maxConcurrentRequests => _speech.maxConcurrentRequests;

  // Far below Deepgram's 2 GB: a big imported WAV is cut into parts a phone
  // can upload (and retry) in reasonable time.
  @override
  int get maxUploadBytes => _speech.maxUploadBytes;

  static SpeechTraits get _speech => speechFactsOf(ApiProvider.deepgram);

  TranscriptionException _handleDioError(DioException e) {
    final statusCode = e.response?.statusCode;
    final retryable = isRetryableStatus(statusCode, e.type);
    final message = _errorMessage(e);

    // 401 = a bad key or one without permission. A 403 is "no access to the
    // requested model", which says nothing about the key itself.
    if (statusCode == 401) {
      unawaited(KeyHealth.reportRejected(
        ApiProvider.deepgram,
        statusCode: statusCode,
        serverMessage: message,
        apiKey: _apiKey,
      ));
    }

    return TranscriptionException(
      message,
      statusCode: statusCode,
      isRetryable: retryable,
      retryAfter: retryAfterOf(e.response),
    );
  }

  /// Deepgram errors come as `{"err_code", "err_msg"}` (most) or
  /// `{"category", "message", "details"}`; fall back to the raw text.
  String _errorMessage(DioException e) {
    final data = e.response?.data;
    if (data is Map) {
      for (final k in ['err_msg', 'message', 'details']) {
        final v = data[k];
        if (v is String && v.trim().isNotEmpty) return v.trim();
      }
    }
    if (data is String && data.trim().isNotEmpty) {
      final text = data.trim();
      return text.length > 200 ? '${text.substring(0, 200)}...' : text;
    }
    return e.message ?? 'Network error';
  }
}
