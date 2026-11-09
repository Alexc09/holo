import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;

import 'package:vesper/core/api/transcription_client.dart';
import 'package:vesper/core/config/api_config.dart';
import 'package:vesper/core/services/key_health.dart';
import 'package:vesper/core/utils/constants.dart';

class GeminiException implements Exception {
  final int? statusCode;
  final String message;

  /// True for transient failures worth retrying: timeouts, dropped
  /// connections, rate limits (429) and server errors (5xx, 503 "overloaded").
  final bool isRetryable;

  GeminiException(this.message, {this.statusCode, this.isRetryable = false});

  @override
  String toString() => 'GeminiException($statusCode): $message';
}

/// A Files API resource: `files/abc123`, its `uri` for requests and `state`
/// (PROCESSING → ACTIVE, or FAILED).
class GeminiFile {
  final String name;
  final String uri;
  final String state;

  const GeminiFile({required this.name, required this.uri, required this.state});

  /// The id after `files/`, for `files.get` / `files.delete` paths.
  String get shortName => shortNameOf(name);

  static String shortNameOf(String name) => name.startsWith('files/') ? name.substring(6) : name;

  static GeminiFile? fromJson(Map<String, dynamic>? json) {
    final name = json?['name'] as String?;
    if (name == null || name.isEmpty) return null;
    return GeminiFile(
      name: name,
      uri: json!['uri'] as String? ?? '',
      state: json['state'] as String? ?? 'PROCESSING',
    );
  }
}

/// Google Gemini over REST with the user's own AI Studio key
/// (`x-goog-api-key`). Text: `generateContent` / `streamGenerateContent?alt=sse`
/// (Google's supported production path; the Interactions API is still beta).
/// Speech to text: `gemini-3.5-transcribe` through the Interactions API with
/// speaker diarization and word timestamps. Each audio chunk is uploaded with
/// the Files API (inline requests are capped at 20 MB), polled until ACTIVE,
/// transcribed by `uri`, then deleted from Google's side. The word
/// annotations are grouped into speaker turns.
class GeminiClient implements TranscriptionClient {
  final Dio _dio;
  final String _apiKey;

  /// Model id used by [transcribe] (the app's `:audio` entry).
  final String transcriptionModel;

  /// Pause between `files.get` polls while an upload is PROCESSING.
  final Duration filePollInterval;

  /// Shared per API key so repeated calls reuse keep-alive connections (same
  /// as [OpenAIClient]).
  static final _dioByKey = <String, Dio>{};

  GeminiClient({
    required String apiKey,
    this.transcriptionModel = AppConstants.transcriptionModelGemini,
    this.filePollInterval = ApiConfig.geminiFilePollInterval,
  })  : _dio = _dioFor(apiKey),
        _apiKey = apiKey;

  static Dio _dioFor(String apiKey) => _dioByKey.putIfAbsent(
        apiKey,
        () => Dio(BaseOptions(
          baseUrl: ApiConfig.geminiBaseUrl,
          headers: {
            'x-goog-api-key': apiKey,
            'Content-Type': 'application/json',
          },
          connectTimeout: ApiConfig.geminiConnectTimeout,
          receiveTimeout: ApiConfig.geminiReceiveTimeout,
        )),
      );

  @visibleForTesting
  Dio get dio => _dio;

  // ---------------------------------------------------------------------------
  // Request building

  /// Gemini's `contents` for OpenAI-style [messages]: `assistant` → `model`.
  static List<Map<String, dynamic>> buildContents(List<Map<String, String>> messages) => [
        for (final m in messages)
          {
            'role': m['role'] == 'assistant' ? 'model' : 'user',
            'parts': [
              {'text': m['content'] ?? ''}
            ],
          },
      ];

  /// Body of a text request. [systemPrompt] becomes `systemInstruction`.
  static Map<String, dynamic> buildChatBody(
    List<Map<String, String>> messages, {
    String? systemPrompt,
  }) =>
      {
        if (systemPrompt != null && systemPrompt.isNotEmpty)
          'systemInstruction': {
            'parts': [
              {'text': systemPrompt}
            ],
          },
        'contents': buildContents(messages),
      };

  /// Body of a transcription request (Interactions API): the uploaded audio
  /// by Files API [fileUri], verbatim mode with speaker labels and word
  /// timestamps, nothing stored on Google's side.
  static Map<String, dynamic> buildTranscribeBody({
    required String fileUri,
    required String mimeType,
    String model = AppConstants.transcriptionModelGemini,
  }) =>
      {
        'model': model,
        'store': false,
        'input': [
          {'type': 'audio', 'uri': fileUri, 'mime_type': mimeType},
        ],
        'generation_config': {
          'transcription_config': {
            'mode': {
              'type': 'verbatim',
              'diarization_mode': 'speaker',
              'timestamp_granularities': ['word'],
            },
          },
        },
      };

  /// MIME type Gemini expects for an audio file, from its extension.
  static String mimeTypeFor(String path) => switch (p.extension(path).toLowerCase()) {
        '.m4a' || '.mp4' => 'audio/m4a',
        '.aac' => 'audio/aac',
        '.mp3' => 'audio/mp3',
        '.wav' => 'audio/wav',
        '.ogg' || '.oga' || '.opus' => 'audio/ogg',
        '.flac' => 'audio/flac',
        '.aiff' || '.aif' => 'audio/aiff',
        '.webm' => 'audio/webm',
        _ => 'audio/m4a',
      };

  // ---------------------------------------------------------------------------
  // Response parsing

  /// Concatenated text of the first candidate.
  static String textOf(Map<String, dynamic> json) {
    final candidates = json['candidates'] as List?;
    if (candidates == null || candidates.isEmpty) return '';
    final content = (candidates.first as Map)['content'] as Map?;
    final parts = content?['parts'] as List?;
    if (parts == null) return '';
    return [
      for (final part in parts)
        if (part is Map && part['text'] is String && part['thought'] != true) part['text'] as String,
    ].join();
  }

  /// (prompt tokens, output tokens incl. thinking) from `usageMetadata`.
  static (int, int) usageOf(Map<String, dynamic> json) {
    final usage = json['usageMetadata'] as Map<String, dynamic>?;
    final prompt = (usage?['promptTokenCount'] as num?)?.toInt() ?? 0;
    final output = ((usage?['candidatesTokenCount'] as num?)?.toInt() ?? 0) +
        ((usage?['thoughtsTokenCount'] as num?)?.toInt() ?? 0);
    return (prompt, output);
  }

  /// A blocked prompt or an empty candidate list is an error for callers.
  static GeminiException? blockedReason(Map<String, dynamic> json) {
    final feedback = json['promptFeedback'] as Map?;
    final reason = feedback?['blockReason'] as String?;
    if (reason != null) return GeminiException('Gemini blocked the request ($reason)');
    final candidates = json['candidates'] as List?;
    if (candidates == null || candidates.isEmpty) {
      return GeminiException('Gemini returned no answer');
    }
    final finish = (candidates.first as Map)['finishReason'] as String?;
    if (finish == 'SAFETY' || finish == 'RECITATION' || finish == 'PROHIBITED_CONTENT') {
      return GeminiException('Gemini declined to answer ($finish)');
    }
    return null;
  }

  /// A word offset as the API writes it ("12.345s", "12.345", "1:02.5") → seconds.
  static double parseOffset(Object? value) {
    if (value is num) return value.toDouble();
    var text = value?.toString().trim() ?? '';
    if (text.isEmpty) return 0;
    if (text.endsWith('s')) text = text.substring(0, text.length - 1);
    double total = 0;
    for (final part in text.split(':')) {
      total = total * 60 + (double.tryParse(part.trim()) ?? 0);
    }
    return total;
  }

  /// The transcript from an Interaction: every `word_info` annotation on the
  /// model's text, grouped into speaker turns (a new segment whenever the
  /// speaker changes). Without annotations the whole text is one segment.
  static TranscriptionResult parseTranscript(Map<String, dynamic> json) {
    final steps = json['steps'] as List? ?? const [];
    final texts = <String>[];
    final words = <Map>[];
    for (final step in steps) {
      if (step is! Map || step['type'] != 'model_output') continue;
      for (final content in step['content'] as List? ?? const []) {
        if (content is! Map || content['type'] != 'text') continue;
        final text = content['text'] as String?;
        if (text != null && text.trim().isNotEmpty) texts.add(text.trim());
        for (final a in content['annotations'] as List? ?? const []) {
          if (a is Map && a['type'] == 'word_info' && (a['text'] as String?)?.trim().isNotEmpty == true) {
            words.add(a);
          }
        }
      }
    }
    final fullText = texts.join(' ');
    if (words.isEmpty) {
      return TranscriptionResult(
        fullText: fullText,
        segments: fullText.isEmpty
            ? const []
            : [TranscriptionSegment(speaker: 'Unknown', start: 0, end: 0, text: fullText)],
      );
    }

    final segments = <TranscriptionSegment>[];
    String? speaker;
    var start = 0.0;
    var end = 0.0;
    final buffer = <String>[];
    void flush() {
      if (buffer.isEmpty) return;
      segments.add(TranscriptionSegment(
        speaker: speakerLabel(speaker),
        start: start,
        end: end < start ? start : end,
        text: buffer.join(' '),
      ));
      buffer.clear();
    }

    for (final w in words) {
      final s = (w['speaker'] as String?) ?? '';
      if (buffer.isNotEmpty && s != speaker) flush();
      if (buffer.isEmpty) {
        speaker = s;
        start = parseOffset(w['start_offset']);
      }
      end = parseOffset(w['end_offset']);
      buffer.add((w['text'] as String).trim());
    }
    flush();
    return TranscriptionResult(
      fullText: fullText.isNotEmpty ? fullText : segments.map((s) => s.text).join(' '),
      segments: segments,
    );
  }

  /// "spk_1" → "A", "spk_2" → "B" (the letters the other providers use);
  /// anything else is kept, '' becomes "Unknown".
  static String speakerLabel(String? raw) {
    final s = raw?.trim() ?? '';
    if (s.isEmpty) return 'Unknown';
    final m = RegExp(r'^spk_(\d+)$').firstMatch(s);
    if (m == null) return s;
    final n = int.parse(m.group(1)!);
    return n >= 1 && n <= 26 ? String.fromCharCode(64 + n) : s;
  }

  /// Payloads of an SSE body (`data: {…}` lines; blank lines separate events).
  static Iterable<Map<String, dynamic>> parseSse(String body) sync* {
    for (final line in body.split('\n')) {
      final trimmed = line.trim();
      if (!trimmed.startsWith('data:')) continue;
      final payload = trimmed.substring(5).trim();
      if (payload.isEmpty) continue;
      try {
        yield jsonDecode(payload) as Map<String, dynamic>;
      } catch (_) {
        // A malformed event is skipped rather than ending the stream.
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Text

  Future<({String text, int inputTokens, int outputTokens})> generateContent(
    List<Map<String, String>> messages, {
    required String model,
    String? systemPrompt,
  }) async {
    final body = buildChatBody(messages, systemPrompt: systemPrompt);
    var attempt = 0;
    while (true) {
      attempt++;
      try {
        final response = await _dio.post<Map<String, dynamic>>(
          ApiConfig.geminiGenerateUrl(model),
          data: body,
        );
        final json = response.data ?? const <String, dynamic>{};
        final blocked = blockedReason(json);
        if (blocked != null) throw blocked;
        final (input, output) = usageOf(json);
        unawaited(KeyHealth.reportSuccess(ApiProvider.gemini));
        return (text: textOf(json), inputTokens: input, outputTokens: output);
      } on DioException catch (e) {
        final error = _handleDioError(e);
        if (!error.isRetryable || attempt >= ApiConfig.chatMaxAttempts) throw error;
        await Future.delayed(ApiConfig.chatRetryDelay(attempt));
      }
    }
  }

  Stream<String> generateContentStream(
    List<Map<String, String>> messages, {
    required String model,
    String? systemPrompt,
    void Function(int inputTokens, int outputTokens)? onUsage,
  }) async* {
    final body = buildChatBody(messages, systemPrompt: systemPrompt);
    Response<ResponseBody> response;
    try {
      response = await _dio.post<ResponseBody>(
        ApiConfig.geminiStreamUrl(model),
        data: body,
        options: Options(responseType: ResponseType.stream),
      );
    } on DioException catch (e) {
      throw _handleDioError(e);
    }
    unawaited(KeyHealth.reportSuccess(ApiProvider.gemini));

    var buffer = '';
    var sawUsage = false;
    // A streaming decoder: a multi-byte character can be split across
    // network chunks, which per-chunk decoding would garble.
    final decoded = response.data!.stream.cast<List<int>>().transform(const Utf8Decoder(allowMalformed: true));
    await for (final chunk in decoded) {
      buffer += chunk;
      final lines = buffer.split('\n');
      buffer = lines.removeLast();
      for (final line in lines) {
        final trimmed = line.trim();
        if (!trimmed.startsWith('data:')) continue;
        final payload = trimmed.substring(5).trim();
        if (payload.isEmpty) continue;
        final Map<String, dynamic> json;
        try {
          json = jsonDecode(payload) as Map<String, dynamic>;
        } catch (_) {
          continue;
        }
        final error = json['error'];
        if (error is Map) {
          throw GeminiException(
            error['message'] as String? ?? 'Unknown error',
            statusCode: (error['code'] as num?)?.toInt(),
          );
        }
        final blocked = blockedReason(json);
        if (blocked != null && textOf(json).isEmpty) throw blocked;
        // Every event carries usageMetadata; the last one has the totals.
        final (input, output) = usageOf(json);
        if (onUsage != null && (input > 0 || output > 0)) {
          sawUsage = true;
          onUsage(input, output);
        }
        final text = textOf(json);
        if (text.isNotEmpty) yield text;
      }
    }
    if (!sawUsage && onUsage != null) onUsage(0, 0);
  }

  // ---------------------------------------------------------------------------
  // Speech to text

  /// Upload → wait until ACTIVE → transcribe by `uri` → delete the file.
  /// [onUploadProgress] covers the byte upload only; the caller treats 1.0
  /// as "server processing", which here includes the ACTIVE poll.
  @override
  Future<TranscriptionResult> transcribe(
    String filePath, {
    void Function(double progress)? onUploadProgress,
  }) async {
    final mimeType = mimeTypeFor(filePath);
    try {
      final file = await uploadFile(filePath, mimeType, onUploadProgress: onUploadProgress);
      try {
        final active = await waitUntilActive(file);
        final body = buildTranscribeBody(fileUri: active.uri, mimeType: mimeType, model: transcriptionModel);
        final response = await _dio.post<Map<String, dynamic>>(
          ApiConfig.geminiInteractionsPath,
          data: body,
          options: Options(
            headers: {'Api-Revision': ApiConfig.geminiApiRevision},
            receiveTimeout: ApiConfig.geminiTranscribeReceiveTimeout,
          ),
        );
        final json = response.data ?? const <String, dynamic>{};
        final status = json['status'] as String?;
        if (status == 'failed' || status == 'cancelled') {
          throw TranscriptionException('Gemini could not transcribe this audio ($status)', isRetryable: true);
        }
        unawaited(KeyHealth.reportSuccess(ApiProvider.gemini));
        return parseTranscript(json);
      } finally {
        // Google keeps uploads for 48 h; the recording should not outlive the
        // request. Best effort: a failed delete must not fail the chunk.
        try {
          await deleteFile(file.name);
        } catch (_) {}
      }
    } on DioException catch (e) {
      final error = _handleDioError(e);
      throw TranscriptionException(
        error.message,
        statusCode: error.statusCode,
        isRetryable: error.isRetryable,
        retryAfter: _retryAfter(e.response),
      );
    }
  }

  /// Files API resumable upload in one shot: `start` (which answers with the
  /// session URL in `x-goog-upload-url`), then `upload, finalize` with the
  /// bytes streamed from disk.
  @visibleForTesting
  Future<GeminiFile> uploadFile(
    String filePath,
    String mimeType, {
    void Function(double progress)? onUploadProgress,
  }) async {
    final file = File(filePath);
    final size = await file.length();
    final start = await _dio.post<Map<String, dynamic>>(
      ApiConfig.geminiUploadPath,
      data: {
        'file': {'display_name': p.basename(filePath)},
      },
      options: Options(headers: {
        'X-Goog-Upload-Protocol': 'resumable',
        'X-Goog-Upload-Command': 'start',
        'X-Goog-Upload-Header-Content-Length': '$size',
        'X-Goog-Upload-Header-Content-Type': mimeType,
      }),
    );
    final uploadUrl = start.headers.value('x-goog-upload-url');
    if (uploadUrl == null || uploadUrl.isEmpty) {
      throw TranscriptionException('Gemini did not open an upload session', isRetryable: true);
    }
    var lastPercent = -1;
    final done = await _dio.post<Map<String, dynamic>>(
      uploadUrl,
      data: file.openRead(),
      options: Options(
        headers: {
          Headers.contentLengthHeader: size,
          Headers.contentTypeHeader: mimeType,
          'X-Goog-Upload-Offset': '0',
          'X-Goog-Upload-Command': 'upload, finalize',
        },
        sendTimeout: ApiConfig.geminiTranscribeReceiveTimeout,
      ),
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
    final uploaded = GeminiFile.fromJson(done.data?['file'] as Map<String, dynamic>?);
    if (uploaded == null) {
      throw TranscriptionException('Gemini did not confirm the upload', isRetryable: true);
    }
    return uploaded;
  }

  /// Polls `files.get` until [file] is ACTIVE. FAILED, or no ACTIVE within
  /// `ApiConfig.geminiFileMaxWait`, throws a retryable error.
  @visibleForTesting
  Future<GeminiFile> waitUntilActive(GeminiFile file) async {
    var current = file;
    final deadline = DateTime.now().add(ApiConfig.geminiFileMaxWait);
    while (true) {
      if (current.state == 'ACTIVE') return current;
      if (current.state == 'FAILED') {
        throw TranscriptionException('Gemini could not read this audio file', isRetryable: true);
      }
      if (DateTime.now().isAfter(deadline)) {
        throw TranscriptionException('Gemini took too long to process the upload', isRetryable: true);
      }
      await Future<void>.delayed(filePollInterval);
      final response = await _dio.get<Map<String, dynamic>>('${ApiConfig.geminiFilesPath}/${current.shortName}');
      current = GeminiFile.fromJson(response.data) ?? current;
    }
  }

  /// `files.delete`; 404 (already gone) is not an error.
  @visibleForTesting
  Future<void> deleteFile(String name) async {
    try {
      await _dio.delete<void>('${ApiConfig.geminiFilesPath}/${GeminiFile.shortNameOf(name)}');
    } on DioException catch (e) {
      if (e.response?.statusCode != 404) rethrow;
    }
  }

  /// (input tokens, output tokens) of an Interaction's `usage`.
  static (int, int) interactionUsageOf(Map<String, dynamic> json) {
    final usage = json['usage'] as Map<String, dynamic>?;
    return (
      (usage?['total_input_tokens'] as num?)?.toInt() ?? 0,
      (usage?['total_output_tokens'] as num?)?.toInt() ?? 0,
    );
  }

  /// Gemini reads the recorded m4a chunks as `audio/m4a`; nothing to convert.
  @override
  Future<PreparedAudio> prepareUpload(String sourcePath) async => PreparedAudio(sourcePath);

  // Diarization is limited to 30 minutes of audio per request; 20-minute
  // chunks keep speaker labels consistent for longer than shorter ones.
  @override
  int get maxChunkSeconds => 1200;

  // Free-tier keys allow few requests per minute; paid tier far more. Four
  // in flight keeps a new key from tripping 429s on its first recording.
  @override
  int get maxConcurrentRequests => 4;

  // Chunks go through the Files API (2 GB per file), so size never shortens
  // a chunk below the 20-minute diarization window: a 20-minute chunk is
  // ~10 MB at the recorder's AAC bitrate and ~19 MB re-encoded at 128 kbps.
  @override
  int get maxUploadBytes => 100 * 1024 * 1024;

  // ---------------------------------------------------------------------------
  // Errors

  GeminiException _handleDioError(DioException e) {
    final statusCode = e.response?.statusCode;
    String message;
    String status = '';
    final data = e.response?.data;
    if (data is Map && data['error'] is Map) {
      final error = data['error'] as Map;
      message = error['message'] as String? ?? e.message ?? 'Unknown error';
      status = error['status'] as String? ?? '';
    } else if (data is String && data.trim().isNotEmpty) {
      final t = data.trim();
      message = t.length > 200 ? '${t.substring(0, 200)}...' : t;
    } else {
      message = e.message ?? 'Network error';
    }

    final retryable = statusCode == null
        ? e.type != DioExceptionType.cancel
        : statusCode == 408 || statusCode == 429 || statusCode >= 500;

    // Google answers a bad key with 400 INVALID_ARGUMENT "API key not valid",
    // a disabled/forbidden one with 403. Both mark the key rejected.
    final badKey = statusCode == 403 ||
        (statusCode == 400 &&
            (message.toLowerCase().contains('api key') || status == 'INVALID_ARGUMENT' && message.toLowerCase().contains('key')));
    if (badKey) {
      unawaited(KeyHealth.reportRejected(
        ApiProvider.gemini,
        statusCode: 401,
        serverMessage: message,
        apiKey: _apiKey,
      ));
      // Surface it the way the other providers do (401 → "Key rejected").
      return GeminiException(message, statusCode: 401, isRetryable: false);
    }
    return GeminiException(message, statusCode: statusCode, isRetryable: retryable);
  }

  Duration? _retryAfter(Response? response) {
    final header = response?.headers.value('retry-after');
    final seconds = header == null ? null : int.tryParse(header.trim());
    return seconds == null ? null : Duration(seconds: seconds);
  }
}
