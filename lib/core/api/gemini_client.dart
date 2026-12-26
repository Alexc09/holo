import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode, visibleForTesting;
import 'package:path/path.dart' as p;

import 'package:holo/core/api/ai_http.dart';
import 'package:holo/core/api/thinking_relay.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/api/speech_traits.dart';
import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/config/app_tuning.dart';
import 'package:holo/core/config/provider_facts.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/utils/constants.dart';

class GeminiException extends AiProviderException {
  /// [isRetryable]: timeouts, dropped connections, rate limits (429) and
  /// server errors (5xx, 503 "overloaded").
  GeminiException(super.message, {super.statusCode, super.isRetryable, super.isRefusal}) : super(provider: ApiProvider.gemini);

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
/// Speech to text: `gemini-3.5-transcribe` or `gemini-transcribe-1` (same
/// request schema) through the Interactions API with
/// speaker diarization and word timestamps. Each audio chunk is uploaded with
/// the Files API (inline requests are capped at 20 MB), polled until ACTIVE,
/// transcribed by `uri`, then deleted from Google's side. The word
/// annotations are grouped into speaker turns.
/// One `generateContent` answer. [inputTokens] are the uncached prompt
/// tokens; [cacheReadTokens] the implicit cache hit (see
/// [GeminiClient.usageOf]).
typedef GeminiTextReply = ({String text, int inputTokens, int outputTokens, int cacheReadTokens});

class GeminiClient implements TranscriptionClient {
  final Dio _dio;
  final String _apiKey;

  /// Model id used by [transcribe] (the app's `:audio` entry).
  final String transcriptionModel;

  /// Pause between `files.get` polls while an upload is PROCESSING.
  final Duration filePollInterval;

  /// Parts the recording is sent in (1 for a single file): scales how long a
  /// part may wait out 429s ([rateLimitWait]).
  final int parts;

  /// True when a transcription request starts waiting out a 429, false when
  /// that request is answered or gives up ("Waiting for Gemini (rate
  /// limit)…" while any part waits).
  final void Function(bool waiting)? onRateLimitWait;

  /// The job's stop (cancel, data use withdrawn, recording deleted): asked
  /// before every request and wakes a rate-limit wait early. Null: never.
  final TranscriptionStop? stop;

  /// Times (seconds) where a speaker turn always ends, even when the same
  /// voice goes on: the silences between the voice samples of a lead-in and
  /// before the recording. Gemini gives one label to a person's sample and
  /// their first words in the recording, which would otherwise be one turn
  /// across the cut (see [parseTranscript]).
  final List<double> turnBreaks;

  /// The Dio is shared per API key ([AiHttp]) so repeated calls reuse
  /// keep-alive connections.
  GeminiClient({
    required String apiKey,
    this.transcriptionModel = AppConstants.transcriptionModelGemini,
    Duration? filePollInterval,
    this.parts = 1,
    this.onRateLimitWait,
    this.stop,
    this.turnBreaks = const [],
  })  : filePollInterval = filePollInterval ?? ApiConfig.geminiFilePollInterval,
        _dio = AiHttp.dio(
          baseUrl: ApiConfig.geminiBaseUrl,
          apiKey: apiKey,
          headers: {
            'x-goog-api-key': apiKey,
            'Content-Type': 'application/json',
          },
          connectTimeout: ApiConfig.geminiConnectTimeout,
          receiveTimeout: ApiConfig.geminiReceiveTimeout,
        ),
        _apiKey = apiKey;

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

  /// Body of a text request. [systemPrompt] becomes `systemInstruction`;
  /// [extraFields] go in at the top level as they are (the cache opt-out).
  static Map<String, dynamic> buildChatBody(
    List<Map<String, String>> messages, {
    String? systemPrompt,
    Map<String, Object?> extraFields = const {},
  }) =>
      {
        if (systemPrompt != null && systemPrompt.isNotEmpty)
          'systemInstruction': {
            'parts': [
              {'text': systemPrompt}
            ],
          },
        'contents': buildContents(messages),
        ...extraFields,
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

  /// Concatenated text of the first candidate, its thoughts left out.
  static String textOf(Map<String, dynamic> json) => _partsText(json, thought: false);

  /// The first candidate's thought summaries (parts with `thought: true`).
  static String thoughtsOf(Map<String, dynamic> json) => _partsText(json, thought: true);

  static String _partsText(Map<String, dynamic> json, {required bool thought}) {
    final candidates = json['candidates'] as List?;
    if (candidates == null || candidates.isEmpty) return '';
    final content = (candidates.first as Map)['content'] as Map?;
    final parts = content?['parts'] as List?;
    if (parts == null) return '';
    return [
      for (final part in parts)
        if (part is Map && part['text'] is String && (part['thought'] == true) == thought) part['text'] as String,
    ].join();
  }

  /// (uncached prompt tokens, output tokens incl. thinking, cache-read
  /// tokens) from `usageMetadata`. `promptTokenCount` includes the
  /// `cachedContentTokenCount` an implicit cache hit reports, so the hit is
  /// taken out of the input and priced at the cache-read rate instead.
  static (int, int, int) usageOf(Map<String, dynamic> json) {
    final usage = json['usageMetadata'] as Map<String, dynamic>?;
    final prompt = (usage?['promptTokenCount'] as num?)?.toInt() ?? 0;
    final cached = ((usage?['cachedContentTokenCount'] as num?)?.toInt() ?? 0).clamp(0, prompt);
    final output = ((usage?['candidatesTokenCount'] as num?)?.toInt() ?? 0) +
        ((usage?['thoughtsTokenCount'] as num?)?.toInt() ?? 0);
    return (prompt - cached, output, cached);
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
      return GeminiException('Gemini declined to answer ($finish)', isRefusal: true);
    }
    return null;
  }

  /// A word offset as the API writes it ("12.345s", "12.345", "1:02.5") → seconds.
  static double parseOffset(Object? value) => offsetOrNull(value) ?? 0;

  /// [parseOffset], or null when [value] is missing or not a time.
  static double? offsetOrNull(Object? value) {
    if (value is num) return value.toDouble();
    var text = value?.toString().trim() ?? '';
    if (text.isEmpty) return null;
    if (text.endsWith('s')) text = text.substring(0, text.length - 1);
    double total = 0;
    for (final part in text.split(':')) {
      final n = double.tryParse(part.trim());
      if (n == null) return null;
      total = total * 60 + n;
    }
    return total;
  }

  /// The transcript from an Interaction: every `word_info` annotation on the
  /// model's text, grouped into speaker turns (a new segment whenever the
  /// speaker changes, or a word starts at or after one of [breaks] that the
  /// previous word started before). Without annotations the whole text is
  /// one segment.
  ///
  /// A word without a readable `start_offset` starts where the word before
  /// it ended (it used to read as 0:00, so a turn starting with it jumped
  /// back to the start of the recording). Turns are returned in time order:
  /// when the provider wrote a turn before an earlier one (seen once as
  /// 0:00, 0:05, 0:02), the turns are sorted by start (stable, the words in
  /// each turn untouched) and that is logged.
  static TranscriptionResult parseTranscript(Map<String, dynamic> json, {List<double> breaks = const []}) {
    final steps = json['steps'] as List? ?? const [];
    final texts = <String>[];
    // Each word with the index of its text block (its byte offsets only
    // compare with words of the same block).
    final words = <(Map, int)>[];
    var block = 0;
    for (final step in steps) {
      if (step is! Map || step['type'] != 'model_output') continue;
      for (final content in step['content'] as List? ?? const []) {
        if (content is! Map || content['type'] != 'text') continue;
        block++;
        final text = content['text'] as String?;
        if (text != null && text.trim().isNotEmpty) texts.add(text.trim());
        for (final a in content['annotations'] as List? ?? const []) {
          if (a is Map && a['type'] == 'word_info' && (a['text'] as String?)?.trim().isNotEmpty == true) {
            words.add((a, block));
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
    final buffer = StringBuffer();
    String? last; // the previous word in this turn
    (Map, int)? prev; // the previous word (any turn), for its byte offsets
    void flush() {
      if (buffer.isEmpty) return;
      segments.add(TranscriptionSegment(
        speaker: speakerLabel(speaker),
        start: start,
        end: end < start ? start : end,
        text: buffer.toString(),
      ));
      buffer.clear();
      last = null;
    }

    var lastStart = 0.0;
    for (final (w, b) in words) {
      final s = (w['speaker'] as String?) ?? '';
      final wordStart = offsetOrNull(w['start_offset']) ?? (prev == null ? 0.0 : end);
      if (buffer.isNotEmpty && (s != speaker || breaks.any((t) => lastStart < t && wordStart >= t))) flush();
      if (buffer.isEmpty) {
        speaker = s;
        start = wordStart;
      }
      lastStart = wordStart;
      final wordEnd = offsetOrNull(w['end_offset']);
      end = wordEnd == null || wordEnd < wordStart ? wordStart : wordEnd;
      final text = (w['text'] as String).trim();
      if (last != null) {
        // Google's own text says whether a space sits between two words:
        // the annotations' UTF-8 byte offsets touch when it doesn't
        // ("我"[144,147] "看"[147,150]). Without offsets, the CJK rule.
        final (pw, pb) = prev!;
        final prevEnd = pw['end_index'];
        final next = w['start_index'];
        final spaced = pb == b && prevEnd is int && next is int && next >= prevEnd
            ? next > prevEnd
            : spaceBetween(last!, text);
        if (spaced) buffer.write(' ');
      }
      buffer.write(text);
      last = text;
      prev = (w, b);
    }
    flush();
    return TranscriptionResult(
      fullText: fullText.isNotEmpty ? fullText : joinTokens(segments.map((s) => s.text)),
      segments: inTimeOrder(segments),
    );
  }

  /// [segments] sorted by start time, keeping the given order among equal
  /// starts; the same list when it already is in order. Logs once per call
  /// when it was not.
  static List<TranscriptionSegment> inTimeOrder(List<TranscriptionSegment> segments) {
    var ordered = true;
    for (var i = 1; i < segments.length && ordered; i++) {
      if (segments[i].start < segments[i - 1].start) ordered = false;
    }
    if (ordered) return segments;
    if (kDebugMode) debugPrint('[Gemini] turns came back out of time order; sorted by start time');
    final indexed = [...segments.indexed]
      ..sort((a, b) {
        final byStart = a.$2.start.compareTo(b.$2.start);
        return byStart != 0 ? byStart : a.$1.compareTo(b.$1);
      });
    return [for (final (_, s) in indexed) s];
  }

  /// [tokens] joined the way the language writes them: a space between
  /// words, none between Chinese characters or Japanese kana, nor before
  /// CJK punctuation ([spaceBetween]).
  static String joinTokens(Iterable<String> tokens) {
    final out = StringBuffer();
    String? last;
    for (final t in tokens) {
      if (t.isEmpty) continue;
      if (last != null && spaceBetween(last, t)) out.write(' ');
      out.write(t);
      last = t;
    }
    return out.toString();
  }

  /// Whether a space goes between [prev] and [next]: not before CJK
  /// punctuation ("，", "。"), and not between Han characters, kana or CJK
  /// punctuation and a following Han character or kana ("好的", "計，整").
  /// Korean (hangul) and everything else is spaced: Korean puts spaces
  /// between words.
  static bool spaceBetween(String prev, String next) {
    if (prev.isEmpty || next.isEmpty) return false;
    final a = prev.runes.last;
    final b = next.runes.first;
    if (_isCjkPunct(b)) return false;
    return !((_isCjk(a) || _isCjkPunct(a)) && _isCjk(b));
  }

  /// Han (incl. extensions) and Japanese kana.
  static bool _isCjk(int c) =>
      (c >= 0x3040 && c <= 0x30FF) || // hiragana, katakana
      (c >= 0x31F0 && c <= 0x31FF) || // katakana extensions
      (c >= 0x3400 && c <= 0x4DBF) || // Han extension A
      (c >= 0x4E00 && c <= 0x9FFF) || // Han
      (c >= 0xF900 && c <= 0xFAFF) || // Han compatibility
      (c >= 0x20000 && c <= 0x2FA1F); // Han extensions B+

  /// CJK symbols and punctuation ("、。「」") and full-width forms ("，！？").
  static bool _isCjkPunct(int c) => (c >= 0x3000 && c <= 0x303F) || (c >= 0xFF00 && c <= 0xFFEF);

  /// Speaker ids → the letters the other providers use. gemini-3.5-transcribe
  /// answers "spk:0", "spk:1"… (0-based; every raw response captured on
  /// 2026-11-12) → "A", "B"; "spk_1", "spk_2"… (1-based) → "A", "B" too.
  /// Anything else is kept, '' becomes "Unknown".
  static String speakerLabel(String? raw) {
    final s = raw?.trim() ?? '';
    if (s.isEmpty) return 'Unknown';
    final m = RegExp(r'^spk([:_])(\d+)$').firstMatch(s);
    if (m == null) return s;
    final n = int.parse(m.group(2)!) + (m.group(1) == ':' ? 1 : 0);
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

  Future<GeminiTextReply> generateContent(
    List<Map<String, String>> messages, {
    required String model,
    String? systemPrompt,
    Map<String, Object?> extraFields = const {},
    CancelToken? cancel,
  }) => _generate(buildChatBody(messages, systemPrompt: systemPrompt, extraFields: extraFields), model, cancel: cancel);

  /// A `generateContent` request with any user [parts] (`text`,
  /// `inline_data`, `file_data`), e.g. audio for a general model.
  /// [generationConfig] goes in as it is (a JSON response schema, say).
  /// [stop] is asked first. Same retries and errors as [generateContent];
  /// [receiveTimeout] overrides the chat one (long audio takes minutes).
  /// [extraFields] go in at the top level as they are (the cache opt-out).
  Future<GeminiTextReply> generateFromParts(
    List<Map<String, dynamic>> parts, {
    required String model,
    Map<String, dynamic>? generationConfig,
    Duration? receiveTimeout,
    Map<String, Object?> extraFields = const {},
  }) async {
    await stop?.throwIfStopped();
    return _generate({
      'contents': [
        {'role': 'user', 'parts': parts},
      ],
      'generationConfig': ?generationConfig,
      ...extraFields,
    }, model, receiveTimeout: receiveTimeout);
  }

  Future<GeminiTextReply> _generate(Map<String, dynamic> body, String model,
      {Duration? receiveTimeout, CancelToken? cancel}) =>
      withRetry(() async {
        final response = await _dio.post<Map<String, dynamic>>(
          ApiConfig.geminiGenerateUrl(model),
          data: body,
          cancelToken: cancel,
          options: receiveTimeout == null ? null : Options(receiveTimeout: receiveTimeout),
        );
        final json = response.data ?? const <String, dynamic>{};
        final blocked = blockedReason(json);
        if (blocked != null) throw blocked;
        final (input, output, cached) = usageOf(json);
        unawaited(KeyHealth.reportSuccess(ApiProvider.gemini));
        return (text: textOf(json), inputTokens: input, outputTokens: output, cacheReadTokens: cached);
      }, onError: _handleDioError, cancel: cancel);

  /// [onCacheRead] gets the cache-read tokens just before each [onUsage],
  /// whose input tokens are the uncached ones. [onThinking] gets the thought
  /// summaries ([ThinkingRelay]), which come only when [extraFields] ask.
  /// [cancel] aborts the request.
  Stream<String> generateContentStream(
    List<Map<String, String>> messages, {
    required String model,
    String? systemPrompt,
    Map<String, Object?> extraFields = const {},
    void Function(int inputTokens, int outputTokens)? onUsage,
    void Function(int cacheReadTokens)? onCacheRead,
    void Function(String delta)? onThinking,
    CancelToken? cancel,
  }) async* {
    final body = buildChatBody(messages, systemPrompt: systemPrompt, extraFields: extraFields);
    Response<ResponseBody> response;
    try {
      response = await _dio.post<ResponseBody>(
        ApiConfig.geminiStreamUrl(model),
        data: body,
        cancelToken: cancel,
        options: Options(responseType: ResponseType.stream),
      );
    } on DioException catch (e) {
      throw _handleDioError(e);
    }
    unawaited(KeyHealth.reportSuccess(ApiProvider.gemini));

    var buffer = '';
    var sawUsage = false;
    final thinking = ThinkingRelay(onThinking);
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
        // Every event carries usageMetadata, a declined answer's too; the
        // last one has the totals.
        final (input, output, cached) = usageOf(json);
        if (onUsage != null && (input > 0 || output > 0 || cached > 0)) {
          sawUsage = true;
          onCacheRead?.call(cached);
          onUsage(input, output);
        }
        final blocked = blockedReason(json);
        if (blocked != null && textOf(json).isEmpty) throw blocked;
        thinking.add(thoughtsOf(json));
        final text = textOf(json);
        if (text.isNotEmpty) {
          thinking.answered();
          yield text;
        }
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
    // Joined before the first await, so a [holdUpload] on this piece (the
    // voice-names request) shares this upload.
    final upload = _joinUpload(filePath);
    try {
      final active = await _activeUpload(filePath, mimeType, upload, onUploadProgress);
      final body = buildTranscribeBody(fileUri: active.uri, mimeType: mimeType, model: transcriptionModel);
      final json = await _interact(body);
      final status = json['status'] as String?;
      if (status == 'failed' || status == 'cancelled') {
        throw TranscriptionException('Gemini could not transcribe this audio ($status)', isRetryable: true);
      }
      unawaited(KeyHealth.reportSuccess(ApiProvider.gemini));
      return parseTranscript(json, breaks: turnBreaks);
    } on DioException catch (e) {
      final error = _handleDioError(e);
      final status = e.response?.statusCode;
      // A daily quota won't clear by retrying today; a 404 only means the
      // model is gone when the transcription request itself got it (a
      // files.get 404 is an expired or missing upload).
      final daily = status == 429 && isDailyQuota(e.response?.data);
      throw TranscriptionException(
        error.message,
        statusCode: error.statusCode,
        isRetryable: error.isRetryable && !daily,
        retryAfter: daily ? null : retryDelayOf(e.response),
        failure: daily
            ? TranscriptionFailure.dailyQuota
            // A 429 elsewhere (upload, files.get) after the service's own
            // retries reads like the waited-out one, never "out of credit".
            : status == 429
                ? TranscriptionFailure.rateLimitPersisted
                : status == 404 && e.requestOptions.path == ApiConfig.geminiInteractionsPath
                    ? TranscriptionFailure.modelGone
                    : null,
      );
    } finally {
      // Google keeps uploads for 48 h; the recording should not outlive the
      // requests on it (deleted when the last one is done).
      await _leaveUpload(filePath, upload);
    }
  }

  /// Longest a part waits out 429s in total: 15 min, or 4 min per part when
  /// that is more. A Tier 1 key takes ~6.7 min of audio a minute, so a 2 h
  /// recording (6 parts, ~180k tokens) needs ~18 min of budget and its last
  /// parts wait the longest (24 min cap here).
  /// Parts a recording of [audioSeconds] is sent in through [model] (the
  /// service sends one file up to [maxChunkSeconds] + 30 s, else parts of
  /// [maxChunkSeconds]: 20 minutes on Gemini 3.5 Transcribe, 860 s on
  /// Gemini Transcribe 1).
  static int partsFor(int audioSeconds, {String model = AppConstants.transcriptionModelGemini}) {
    final chunk = speechChunkSecondsOf(ApiProvider.gemini, model);
    return audioSeconds <= chunk + appTuning.singleRequestSlackSeconds ? 1 : (audioSeconds / chunk).ceil();
  }

  Duration get rateLimitWait {
    final perPart = ApiConfig.geminiRateLimitWaitPerPart * parts;
    return perPart > ApiConfig.geminiRateLimitWait ? perPart : ApiConfig.geminiRateLimitWait;
  }

  /// The transcription request. A 429 (rate limit) is sent again with the
  /// same uploaded file, so waiting never uploads the audio twice, after
  /// [retryDelayOf], until [rateLimitWait] in total. Then it fails as a
  /// non-retryable 429 ([TranscriptionFailure.rateLimitPersisted]): the wait
  /// already happened here. [stop] is asked before every send and cuts the
  /// wait short; then nothing more is sent.
  Future<Map<String, dynamic>> _interact(Map<String, dynamic> body) async {
    var waited = Duration.zero;
    try {
      while (true) {
        await stop?.throwIfStopped();
        try {
          final response = await _dio.post<Map<String, dynamic>>(
            ApiConfig.geminiInteractionsPath,
            data: body,
            options: Options(
              headers: {'Api-Revision': ApiConfig.geminiApiRevision},
              receiveTimeout: ApiConfig.geminiTranscribeReceiveTimeout,
            ),
          );
          return response.data ?? const <String, dynamic>{};
        } on DioException catch (e) {
          final delay = e.response?.statusCode == 429 ? retryDelayOf(e.response) : null;
          if (delay == null) rethrow;
          if (waited + delay > rateLimitWait) {
            throw TranscriptionException(_handleDioError(e).message,
                statusCode: 429, failure: TranscriptionFailure.rateLimitPersisted);
          }
          if (waited == Duration.zero) onRateLimitWait?.call(true);
          waited += delay;
          await sleepUnlessStopped(delay, stop);
        }
      }
    } finally {
      if (waited > Duration.zero) onRateLimitWait?.call(false);
    }
  }

  /// Uploads [filePath] with the Files API, waits until it is ACTIVE, runs
  /// [use] with its `uri` and mime type (for a `file_data` part), then
  /// deletes it (best effort, like [transcribe]). Shares the upload with a
  /// [transcribe] of the same file in flight ([holdUpload]).
  Future<T> withUploadedFile<T>(String filePath, Future<T> Function(String uri, String mimeType) use) async {
    await stop?.throwIfStopped();
    final mimeType = mimeTypeFor(filePath);
    final upload = _joinUpload(filePath);
    try {
      final active = await _activeUpload(filePath, mimeType, upload, null);
      return await use(active.uri, mimeType);
    } finally {
      await _leaveUpload(filePath, upload);
    }
  }

  /// Uploads in use, per file path: [transcribe] and [withUploadedFile] on
  /// the same file while another is still using it (or [holdUpload] holds
  /// it) reuse its upload instead of sending the audio again.
  final _uploads = <String, _SharedUpload>{};

  /// Keeps [filePath]'s upload shared until the returned function is called:
  /// every [transcribe] / [withUploadedFile] of that file meanwhile uses one
  /// upload (made by the first of them, polled until ACTIVE once), which is
  /// deleted when the last of them and the hold are done; the returned
  /// future completes after that delete. An upload or ACTIVE wait that
  /// failed is shared too, until all of them let go. Calling it again does
  /// nothing.
  Future<void> Function() holdUpload(String filePath) {
    final upload = _joinUpload(filePath);
    var released = false;
    return () async {
      if (released) return;
      released = true;
      await _leaveUpload(filePath, upload);
    };
  }

  _SharedUpload _joinUpload(String filePath) => _uploads.putIfAbsent(filePath, _SharedUpload.new)..users += 1;

  /// [upload]'s ACTIVE file, uploading it first if no one has yet.
  /// [onUploadProgress] follows the bytes when this call uploads; a caller
  /// joining an upload already under way hears 1.0 once it is sent.
  Future<GeminiFile> _activeUpload(
    String filePath,
    String mimeType,
    _SharedUpload upload,
    void Function(double progress)? onUploadProgress,
  ) {
    final uploaded = upload.uploaded;
    if (uploaded == null) {
      final file = upload.uploaded = uploadFile(filePath, mimeType, onUploadProgress: onUploadProgress);
      return upload.active = file.then(waitUntilActive);
    }
    if (onUploadProgress != null) {
      unawaited(uploaded.then((_) => onUploadProgress(1.0), onError: (_) {
        // A failed upload reaches this caller through upload.active; only the progress tick is skipped.
      }));
    }
    return upload.active!;
  }

  /// One user of [upload] is done; the last one deletes the file (best
  /// effort: a failed delete must not fail the chunk).
  Future<void> _leaveUpload(String filePath, _SharedUpload upload) async {
    if (--upload.users > 0) return;
    if (identical(_uploads[filePath], upload)) _uploads.remove(filePath);
    final uploaded = upload.uploaded;
    if (uploaded == null) return;
    try {
      await deleteFile((await uploaded).name);
    } catch (_) {
      // Best effort (see above); a failed upload was already reported to its chunk.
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
      await sleepUnlessStopped(filePollInterval, stop);
      await stop?.throwIfStopped();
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

  // Diarization is limited per request: 30 minutes on Gemini 3.5
  // Transcribe (20-minute chunks keep speaker labels consistent for longer
  // than shorter ones), 15 minutes on Gemini Transcribe 1 (its own
  // `maxChunkSeconds` in models.json).
  @override
  int get maxChunkSeconds => speechChunkSecondsOf(ApiProvider.gemini, transcriptionModel);

  // Free-tier keys allow few requests per minute; paid tier far more. A
  // Tier 1 key's limit is input tokens per minute (one 20-minute part is
  // ~3x of it), which fewer parts in flight would not raise: parts that get
  // a 429 wait their turn in [_interact] instead.
  @override
  int get maxConcurrentRequests => _speech.maxConcurrentRequests;

  // Chunks go through the Files API (2 GB per file), so size never shortens
  // a chunk below the 20-minute diarization window: a 20-minute chunk is
  // ~10 MB at the recorder's AAC bitrate and ~19 MB re-encoded at 128 kbps.
  @override
  int get maxUploadBytes => _speech.maxUploadBytes;

  static SpeechTraits get _speech => speechFactsOf(ApiProvider.gemini);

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

    final retryable = isRetryableStatus(statusCode, e.type);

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

  /// When to try again: the `Retry-After` header, else (for a 429) Google's
  /// `RetryInfo.retryDelay` ("37s") from `error.details`, else
  /// `ApiConfig.geminiRateLimitDelay` (Gemini's limits are per minute). Null
  /// for a daily quota ([isDailyQuota], checked first: Google's per-day 429s
  /// carry a RetryInfo too) and other errors without the header.
  @visibleForTesting
  static Duration? retryDelayOf(Response? response) {
    if (response?.statusCode == 429 && isDailyQuota(response?.data)) return null;
    final header = retryAfterOf(response);
    if (header != null) return header < const Duration(seconds: 1) ? const Duration(seconds: 1) : header;
    if (response?.statusCode != 429) return null;
    final data = response?.data;
    final error = data is Map ? data['error'] : null;
    if (error is Map) {
      for (final d in error['details'] as List? ?? const []) {
        if (d is! Map || d['retryDelay'] == null) continue;
        final s = parseOffset(d['retryDelay']);
        if (s > 0) return Duration(milliseconds: (s * 1000).ceil().clamp(1000, 1 << 31));
      }
    }
    return ApiConfig.geminiRateLimitDelay;
  }

  static final _perDay = RegExp(r'per ?day', caseSensitive: false);

  /// A 429 body for a daily quota: a QuotaFailure violation whose `quotaId`
  /// says PerDay ("GenerateRequestsPerDayPerProjectPerModel-FreeTier"), or a
  /// message that does ("…per day…").
  static bool isDailyQuota(Object? data) {
    final error = data is Map ? data['error'] : null;
    if (error is Map) {
      for (final d in error['details'] as List? ?? const []) {
        if (d is! Map) continue;
        for (final v in d['violations'] as List? ?? const []) {
          if (v is Map && _perDay.hasMatch('${v['quotaId'] ?? ''}')) return true;
        }
      }
      return _perDay.hasMatch('${error['message'] ?? ''}');
    }
    return data is String && _perDay.hasMatch(data);
  }
}

/// One file's upload shared by the requests on it ([GeminiClient.holdUpload]).
class _SharedUpload {
  /// Requests (and holds) using it; the last one out deletes the file.
  int users = 0;

  /// The upload, started by the first request; then ACTIVE.
  Future<GeminiFile>? uploaded, active;
}
