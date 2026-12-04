import 'dart:async';

import '../../../core/config/provider_keys.dart';
import '../../../core/database/app_database.dart';
import '../../../core/services/usage_logger.dart';
import '../../../core/utils/pricing.dart';
import 'chat_service.dart';

/// What one streamed answer came to, once its stream ended, failed to
/// start, or was stopped.
class StreamedAnswer {
  const StreamedAnswer._({
    required this.sent,
    required this.stopped,
    required this.raw,
    required this.text,
    required this.handles,
    required this.billedModel,
    required this.inputTokens,
    required this.outputTokens,
    required this.cacheWriteTokens,
    required this.cacheReadTokens,
    required this.inputReported,
  });

  /// The question went out (false: stopped before it was sent).
  final bool sent;

  /// The user stopped it.
  final bool stopped;

  /// Everything the model sent, citation markers included.
  final String raw;

  /// [raw] without its citation markers, as saved.
  final String text;

  /// The citation handles in [raw], in order of first mention, capped.
  final List<int> handles;

  /// The model to price and log it under: the requested one unless the
  /// stream reported a fallback answered.
  final String billedModel;

  /// The service's counts, or estimates when it reported none.
  final int inputTokens;
  final int outputTokens;

  /// Prompt-cache tokens: Claude's with "Save on follow-up questions", and
  /// those OpenAI reports for its automatic cache. Not in [inputTokens].
  final int cacheWriteTokens;
  final int cacheReadTokens;

  /// The service reported input tokens (it billed the prompt).
  final bool inputReported;

  /// What the answer cost; 0 when it was never sent.
  double get cost => sent
      ? UsageLogger.textCost(billedModel, inputTokens, outputTokens,
          cacheWriteTokens: cacheWriteTokens, cacheReadTokens: cacheReadTokens)
      : 0.0;

  /// The stream ended (a dropped connection can close it cleanly) with no
  /// text and no stop: not an answer.
  bool get isEmpty => sent && !stopped && text.trim().isEmpty;

  /// Writes the answer's "chat" usage row; [recordingId] is null for a
  /// question across recordings.
  Future<double> logUsage(AppDatabase db, {required String? recordingId}) => UsageLogger.text(db, UsageOp.chat,
      billedModel: billedModel,
      inputTokens: inputTokens,
      outputTokens: outputTokens,
      cacheWriteTokens: cacheWriteTokens,
      cacheReadTokens: cacheReadTokens,
      recordingId: recordingId);
}

/// Streams one chat answer at a time, for a recording's chat and for Ask
/// across recordings: the subscription Stop can cut, the text shown while
/// it arrives (citations hidden), the billed model, and the token counts
/// (with the prompt-cache ones) that price it.
///
/// [onText] gets the answer so far at most once per [frame]: chunks that
/// arrive within one frame are shown together. The end of the stream, an
/// error and [stop] show what has arrived at once, so the last chunk is
/// never lost or late.
class AnswerStreamer {
  AnswerStreamer({required this.onText});

  /// The answer so far, for display ([liveText]).
  final void Function(String text) onText;

  /// At most one [onText] per frame (about 60 a second).
  static const frame = Duration(milliseconds: 16);

  StreamSubscription<String>? _subscription;
  Completer<void>? _done;
  Timer? _flushTimer;
  final _buffer = StringBuffer();
  bool _unshown = false;

  bool _stopRequested = false;
  int? _usageInput;
  int? _usageOutput;
  int _cacheWrite = 0;
  int _cacheRead = 0;
  String _billedModel = '';

  /// [stop] was called since [begin].
  bool get stopRequested => _stopRequested;

  /// Starts a new answer for [model]: forgets the last one's stop, text and
  /// counts. Call it when the question is saved, before anything that can
  /// be stopped.
  void begin(String model) {
    _stopRequested = false;
    _buffer.clear();
    _unshown = false;
    _usageInput = null;
    _usageOutput = null;
    _cacheWrite = 0;
    _cacheRead = 0;
    _billedModel = model;
  }

  /// The answer's stream through [chat], with this answer's usage, billed
  /// model and cache hooks. The arguments are [ChatService.sendMessageStream]'s.
  /// Throws from the call itself when there is no key or no such model.
  Stream<String> open(
    ChatService chat,
    String message,
    String transcriptContext,
    List<Map<String, String>> history, {
    required String model,
    ProviderKeys? keys,
    String? summary,
    bool citations = false,
    String? system,
    bool cache = false,
    int systemStable = 0,
  }) =>
      chat.sendMessageStream(
        message,
        transcriptContext,
        history,
        model: model,
        keys: keys,
        summary: summary,
        citations: citations,
        system: system,
        onUsage: (input, output) {
          _usageInput = input;
          _usageOutput = output;
        },
        onBilledModel: (id) => _billedModel = id,
        cache: cache,
        systemStable: systemStable,
        onCacheUsage: (written, read) {
          _cacheWrite = written;
          _cacheRead = read;
        },
      );

  /// Listens to the stream [open] gives (not called when [stop] came
  /// first: the question is never sent) until it ends, fails (rethrown) or
  /// [stop] cuts it. [estimateInputTokens] is used when the service reports
  /// no input count; [maxCitations] caps [StreamedAnswer.handles].
  Future<StreamedAnswer> collect(
    Stream<String> Function() open, {
    required int Function() estimateInputTokens,
    int maxCitations = 3,
  }) async {
    // A subscription (not `await for`) so [stop] can cancel it; the
    // completer resolves on done, on error, or when the stop cancels it.
    final done = Completer<void>();
    _done = done;
    final sent = !_stopRequested;
    try {
      if (!sent) {
        done.complete();
      } else {
        _subscription = open().listen(
          (chunk) {
            _buffer.write(chunk);
            _unshown = true;
            _flushTimer ??= Timer(frame, _flush);
          },
          onError: (Object e) {
            _flush();
            if (!done.isCompleted) done.completeError(e);
          },
          onDone: () {
            _flush();
            if (!done.isCompleted) done.complete();
          },
          cancelOnError: true,
        );
      }
      await done.future;
    } finally {
      _cancelFlush();
      await _subscription?.cancel();
      _subscription = null;
      _done = null;
    }

    final stopped = _stopRequested;
    final raw = _buffer.toString();
    final parsed = CitationParser.parse(raw, max: maxCitations);
    // A prompt read wholly from the cache has no uncached input left, but
    // it was still reported (and billed).
    final reported = (_usageInput ?? 0) > 0 || _cacheWrite > 0 || _cacheRead > 0;
    return StreamedAnswer._(
      sent: sent,
      stopped: stopped,
      raw: raw,
      text: parsed.text,
      handles: parsed.handles,
      billedModel: _billedModel,
      inputTokens: reported ? _usageInput ?? 0 : estimateInputTokens(),
      outputTokens: (_usageOutput ?? 0) > 0 ? _usageOutput! : ApiPricing.estimateTokens(raw),
      cacheWriteTokens: _cacheWrite,
      cacheReadTokens: _cacheRead,
      inputReported: reported,
    );
  }

  /// Cuts the answer that is streaming; what has arrived is shown at once
  /// and kept. A stop before the stream opens means it is never sent.
  void stop() {
    _stopRequested = true;
    _flush();
    _subscription?.cancel();
    _subscription = null;
    // Cancelling fires neither onDone nor onError, so release the waiter.
    if (_done != null && !_done!.isCompleted) _done!.complete();
  }

  /// The chat is gone (or rebuilt by an invalidate): no more text, and the
  /// stream is let go. The answer is cut like a [stop], so [collect] returns
  /// (the send ends, its keepAlive closes) and what arrived is kept.
  void dispose() {
    _stopRequested = true;
    _cancelFlush();
    _subscription?.cancel();
    _subscription = null;
    if (_done != null && !_done!.isCompleted) _done!.complete();
  }

  void _flush() {
    _cancelFlush();
    if (!_unshown) return;
    _unshown = false;
    onText(liveText(_buffer.toString()));
  }

  void _cancelFlush() {
    _flushTimer?.cancel();
    _flushTimer = null;
  }

  static final _danglingCitation = RegExp(r'[\[(]\s*[*_]{0,2}#?[\d\s,:#*_]{0,20}$');

  /// The streamed answer for display: finished citations removed, and a
  /// citation that is still arriving (an unclosed `[#1`) hidden.
  static String liveText(String buffer) => CitationParser.strip(buffer.replaceFirst(_danglingCitation, ''));
}
