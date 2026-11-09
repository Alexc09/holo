import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/config/provider_keys.dart';
import '../../../core/database/app_database.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/utils/transcript_context.dart';
import '../../home/providers/recordings_provider.dart';
import '../../settings/providers/custom_models_provider.dart';
import '../../settings/providers/settings_provider.dart';
import '../../transcription/providers/transcription_provider.dart';
import '../../transcription/services/summary_service.dart';
import '../services/chat_service.dart';

class ChatState {
  /// Every message for this recording, oldest first. Kept forever (D-R5);
  /// [ChatViewModel.clearHistory] is the only way they go.
  final List<ChatMessage> messages;
  final bool isSending;

  /// The answer as it streams in, with citation markers already hidden.
  final String? streamingText;

  /// Σ cost of every persisted answer for this recording ("$x so far").
  final double totalCost;

  /// Plain-English reason the last send failed, e.g. "Key rejected".
  final String? error;

  /// Raw exception text behind [error], for a details line or logs.
  final String? errorDetail;
  final AIModel selectedModel;

  const ChatState({
    this.messages = const [],
    this.isSending = false,
    this.streamingText,
    this.totalCost = 0,
    this.error,
    this.errorDetail,
    required this.selectedModel,
  });

  /// Number of questions asked so far.
  int get questionCount => messages.where((m) => m.role == 'user').length;

  bool get isEmpty => messages.isEmpty && streamingText == null;

  /// Old name for [totalCost]; the v1 chat screen reads it.
  double get sessionCost => totalCost;

  ChatState copyWith({
    List<ChatMessage>? messages,
    bool? isSending,
    String? Function()? streamingText,
    double? totalCost,
    String? Function()? error,
    String? Function()? errorDetail,
    AIModel? selectedModel,
  }) {
    return ChatState(
      messages: messages ?? this.messages,
      isSending: isSending ?? this.isSending,
      streamingText: streamingText != null ? streamingText() : this.streamingText,
      totalCost: totalCost ?? this.totalCost,
      error: error != null ? error() : this.error,
      errorDetail: errorDetail != null ? errorDetail() : this.errorDetail,
      selectedModel: selectedModel ?? this.selectedModel,
    );
  }
}

class ChatViewModel extends FamilyAsyncNotifier<ChatState, String> {
  late final AppDatabase _db;
  StreamSubscription<String>? _subscription;
  Completer<void>? _done;
  bool _stopRequested = false;

  /// The latest [sendMessage], so [clearHistory] can let a stopped answer
  /// finish saving before it deletes (no answer row lands after the clear).
  Future<void>? _inFlight;

  /// Segment ids cited by an assistant message (`chat_messages.sources`),
  /// in the order the model mentioned them. Empty for user rows, legacy rows
  /// and answers without citations.
  static List<int> sourcesOf(ChatMessage message) {
    final raw = message.sources;
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) return decoded.whereType<num>().map((n) => n.toInt()).toList();
    } catch (_) {}
    return const [];
  }

  @override
  Future<ChatState> build(String recordingId) async {
    _db = ref.read(databaseProvider);
    ref.onDispose(() => _subscription?.cancel());
    // A transcript edit can move citations (merges, and their Undo), and this
    // state outlives the page. Everyone who edits invalidates the transcript.
    ref.listen(transcriptProvider(recordingId), (prev, next) {
      if (prev != null && prev.hasValue && next is AsyncData) _reloadMessages();
    });

    final messages = await _db.getChatMessages(recordingId);
    final settings = await ref.read(settingsProvider.future);
    return ChatState(
      messages: messages,
      totalCost: _sumCost(messages),
      selectedModel: resolveModel(
        ref.read(allModelsProvider),
        settings.defaultChatModel,
        AppConstants.defaultChatModel,
      ),
    );
  }

  /// Re-reads the messages only: a streaming answer carries on.
  Future<void> _reloadMessages() async {
    final messages = await _db.getChatMessages(arg);
    final current = state.valueOrNull;
    if (current == null) return;
    state = AsyncData(current.copyWith(messages: messages, totalCost: _sumCost(messages)));
  }

  static double _sumCost(List<ChatMessage> messages) =>
      messages.fold<double>(0, (sum, m) => sum + (m.costUsd ?? 0));

  void selectModel(AIModel model) {
    final current = state.valueOrNull;
    if (current == null) return;
    state = AsyncData(current.copyWith(selectedModel: model));
  }

  /// Deletes every message of this chat (D-R5 "Clear chat", D22 "New chat")
  /// and returns them for [restoreHistory] (the toast's Undo). A streaming
  /// answer is stopped first and saved, so its cost is logged like any stop;
  /// usage logs are never touched, so past costs stay in API usage.
  Future<List<ChatMessage>> clearHistory() async {
    if (state.valueOrNull?.isSending == true) stop();
    try {
      await _inFlight;
    } catch (_) {}
    final current = state.valueOrNull;
    if (current == null) return const [];
    final removed = await _db.getChatMessages(arg);
    await _db.deleteChatMessages(arg);
    state = AsyncData(current.copyWith(
      messages: const [],
      totalCost: 0,
      error: () => null,
      errorDetail: () => null,
    ));
    return removed;
  }

  /// Puts back the messages [clearHistory] removed (Undo on "Chat cleared").
  Future<void> restoreHistory(List<ChatMessage> removed) async {
    if (removed.isEmpty) return;
    await _db.transaction(() async {
      for (final m in removed) {
        await _db.insertChatMessage(m.toCompanion(true));
      }
    });
    final messages = await _db.getChatMessages(arg);
    final current = state.valueOrNull;
    if (current == null) return;
    state = AsyncData(current.copyWith(messages: messages, totalCost: _sumCost(messages)));
  }

  /// Cuts the answer that is streaming. What has arrived is saved, marked
  /// "stopped", with a cost estimated from the partial text. A stop before
  /// the first word still leaves a "Stopped" reply under the question.
  void stop() {
    if (state.valueOrNull?.isSending != true) return;
    _stopRequested = true;
    _subscription?.cancel();
    _subscription = null;
    // Cancelling fires neither onDone nor onError, so release the waiter.
    if (_done != null && !_done!.isCompleted) _done!.complete();
  }

  /// Sends [text] and streams the answer. [clearHistory] waits for this.
  Future<void> sendMessage(String text) {
    if (state.valueOrNull?.isSending == true) return Future.value();
    return _inFlight = _send(text);
  }

  Future<void> _send(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final current = state.valueOrNull;
    if (current == null || current.isSending) return;

    final recordingId = arg;
    final model = current.selectedModel;
    const uuid = Uuid();

    // Context is rebuilt per question so speaker renames and transcript
    // edits made since the last question are honoured.
    final transcript = await _db.getTranscriptForRecording(recordingId);
    if (transcript == null || transcript.fullText.isEmpty) {
      state = AsyncData(current.copyWith(
        error: () => 'No transcript yet',
        errorDetail: () => 'This recording has no transcript to ask about.',
      ));
      return;
    }
    final segments = await _db.getSegments(transcript.id);
    final citable = TranscriptContext.citable(segments);
    final context = citable.isEmpty ? transcript.fullText : citable.text;
    final summary = SummaryParser.fromStored(
      summaryJson: transcript.summaryJson,
      summaryText: transcript.summary,
    );

    await _db.insertChatMessage(ChatMessagesCompanion(
      id: Value(uuid.v4()),
      recordingId: Value(recordingId),
      role: const Value('user'),
      content: Value(trimmed),
      model: Value(model.id),
      createdAt: Value(DateTime.now()),
    ));

    final messages = await _db.getChatMessages(recordingId);
    state = AsyncData(current.copyWith(
      messages: messages,
      isSending: true,
      streamingText: () => '',
      error: () => null,
      errorDetail: () => null,
    ));

    final buffer = StringBuffer();
    int? usageInput;
    int? usageOutput;
    // The requested model unless the stream reports a fallback answered.
    var billedModel = model.id;
    _stopRequested = false;

    try {
      final settings = await ref.read(settingsProvider.future);

      final provider = ChatService.providerOf(model.id);
      if (settings.apiKeyFor(provider).isEmpty) throw MissingKeyException(provider);

      final history = (messages.length > 1
              ? messages.sublist(0, messages.length - 1)
              : <ChatMessage>[])
          // An answer stopped before its first word is saved empty; providers
          // reject empty turns.
          .map((m) => {'role': m.role, 'content': m.content.isEmpty && m.stopped ? stoppedPlaceholder : m.content})
          .toList();

      final stream = ChatService().sendMessageStream(
        trimmed,
        context,
        history,
        model: model.id,
        keys: settings.providerKeys,
        summary: summary?.toPlainText(),
        citations: !citable.isEmpty,
        onUsage: (input, output) {
          usageInput = input;
          usageOutput = output;
        },
        onBilledModel: (id) => billedModel = id,
      );

      // A subscription (not `await for`) so [stop] can cancel it; the
      // completer resolves on done, on error, or when the stop cancels it.
      final done = Completer<void>();
      _done = done;
      // Stopped while the settings loaded: the question is never sent.
      final sent = !_stopRequested;
      if (!sent) {
        done.complete();
      } else {
        _subscription = stream.listen(
          (chunk) {
            buffer.write(chunk);
            final live = state.valueOrNull;
            if (live != null) {
              state = AsyncData(live.copyWith(streamingText: () => _liveText(buffer.toString())));
            }
          },
          onError: (Object e) {
            if (!done.isCompleted) done.completeError(e);
          },
          onDone: () {
            if (!done.isCompleted) done.complete();
          },
          cancelOnError: true,
        );
      }
      try {
        await done.future;
      } finally {
        await _subscription?.cancel();
        _subscription = null;
        _done = null;
      }

      final stopped = _stopRequested;
      final raw = buffer.toString();
      final parsed = CitationParser.parse(raw);
      final sourceIds = <int>[];
      for (final handle in parsed.handles) {
        final id = citable.segmentIdFor(handle);
        if (id != null && !sourceIds.contains(id)) sourceIds.add(id);
      }

      final historyChars = history.fold<int>(0, (sum, m) => sum + (m['content']?.length ?? 0));
      final inputTokens = (usageInput != null && usageInput! > 0)
          ? usageInput!
          : ApiPricing.estimateTokens('$context${summary?.toPlainText() ?? ''}') +
              (historyChars / 4).round() +
              ApiPricing.estimateTokens(trimmed) +
              40;
      final outputTokens = (usageOutput != null && usageOutput! > 0)
          ? usageOutput!
          : ApiPricing.estimateTokens(raw);
      final cost = sent ? ApiPricing.calculateChatCost(billedModel, inputTokens, outputTokens) : 0.0;

      // Always an answer row, so a question never hangs without a reply: a
      // stop before any text arrived saves an empty "stopped" answer (the
      // chat shows "Stopped"). Once sent, its prompt tokens were billed.
      await _db.insertChatMessage(ChatMessagesCompanion(
        id: Value(uuid.v4()),
        recordingId: Value(recordingId),
        role: const Value('assistant'),
        content: Value(parsed.text),
        model: Value(model.id),
        costUsd: Value(cost),
        sources: Value(sourceIds.isEmpty ? null : jsonEncode(sourceIds)),
        stopped: Value(stopped),
        createdAt: Value(DateTime.now()),
      ));

      if (sent) {
        await _db.insertUsageLog(UsageLogsCompanion(
          operationType: const Value('chat'),
          model: Value(billedModel),
          provider: Value(ApiPricing.getProvider(billedModel)),
          inputTokens: Value(inputTokens),
          outputTokens: Value(outputTokens),
          costUsd: Value(cost),
          recordingId: Value(recordingId),
        ));
      }

      final updatedMessages = await _db.getChatMessages(recordingId);
      final updatedState = state.valueOrNull;
      if (updatedState != null) {
        state = AsyncData(updatedState.copyWith(
          messages: updatedMessages,
          isSending: false,
          streamingText: () => null,
          totalCost: _sumCost(updatedMessages),
        ));
      }
    } catch (e) {
      _subscription = null;
      _done = null;
      final currentState = state.valueOrNull;
      if (currentState != null) {
        state = AsyncData(currentState.copyWith(
          isSending: false,
          streamingText: () => null,
          error: () => describeAiError(e),
          errorDetail: () => e.toString(),
        ));
      }
    }
  }

  /// What the model is told an empty stopped answer said.
  static const stoppedPlaceholder = '(The user stopped this answer before it began.)';

  static final _danglingCitation = RegExp(r'[\[(]\s*#?[\d\s,:#]{0,14}$');

  /// The streamed answer for display: finished citations removed, and a
  /// citation that is still arriving (an unclosed `[#1`) hidden.
  static String _liveText(String buffer) {
    final stripped = CitationParser.strip(buffer.replaceFirst(_danglingCitation, ''));
    return stripped;
  }
}

final chatViewModelProvider =
    AsyncNotifierProvider.family<ChatViewModel, ChatState, String>(
  ChatViewModel.new,
);
