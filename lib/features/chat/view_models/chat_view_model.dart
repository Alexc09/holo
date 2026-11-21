import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/config/api_provider.dart';
import '../../../core/config/custom_models.dart';
import '../../../core/config/provider_keys.dart';
import '../../../core/database/app_database.dart';
import '../../../core/services/usage_logger.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/utils/transcript_context.dart';
import '../../home/providers/recordings_provider.dart';
import '../../settings/providers/custom_models_provider.dart';
import '../../settings/providers/settings_provider.dart';
import '../../transcription/providers/transcription_provider.dart';
import '../../transcription/services/summary_service.dart';
import '../services/chat_service.dart';

/// What the failure toast's action opens.
enum ChatErrorFix {
  /// "Add key": Settings › API keys.
  addKey,

  /// "Fix key": Settings › API keys.
  fixKey,

  /// "Custom models": Settings › Custom models (a custom model's id).
  customModels,

  /// "Retry": asks the unanswered question again (a dropped connection, a
  /// busy or failing service, an empty answer). Also keeps the toast up
  /// through a stray tap, which closes toasts without an action.
  retry,
}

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

  /// The toast's title for [error], naming the provider ("OpenRouter
  /// rejected your key"). Never raw exception text.
  final String? errorTitle;

  /// The toast's plain next step ("Update it in Settings › API keys, then
  /// tap Retry."). Never raw exception text.
  final String? errorDetail;

  /// Goes up by one on every failed send, so the same reason twice is still
  /// two toasts (QA: the 2nd and 3rd "No API key" were silent).
  final int errorSeq;

  /// The toast's action for [error], or null for none.
  final ChatErrorFix? errorFix;
  final AIModel selectedModel;

  const ChatState({
    this.messages = const [],
    this.isSending = false,
    this.streamingText,
    this.totalCost = 0,
    this.error,
    this.errorTitle,
    this.errorDetail,
    this.errorSeq = 0,
    this.errorFix,
    required this.selectedModel,
  });

  /// Number of questions asked so far.
  int get questionCount => messages.where((m) => m.role == 'user').length;

  /// Questions that got no answer: the send failed (no key, rejected key, no
  /// connection...). Shown as "Not answered" with Retry. The question being
  /// sent right now is not one of them.
  Set<String> get unansweredIds => ChatViewModel._unanswered(messages, sending: isSending);

  bool get isEmpty => messages.isEmpty && streamingText == null;

  /// Old name for [totalCost]; the v1 chat screen reads it.
  double get sessionCost => totalCost;

  ChatState copyWith({
    List<ChatMessage>? messages,
    bool? isSending,
    String? Function()? streamingText,
    double? totalCost,
    String? Function()? error,
    String? Function()? errorTitle,
    String? Function()? errorDetail,
    int? errorSeq,
    ChatErrorFix? Function()? errorFix,
    AIModel? selectedModel,
  }) {
    return ChatState(
      messages: messages ?? this.messages,
      isSending: isSending ?? this.isSending,
      streamingText: streamingText != null ? streamingText() : this.streamingText,
      totalCost: totalCost ?? this.totalCost,
      error: error != null ? error() : this.error,
      errorTitle: errorTitle != null ? errorTitle() : this.errorTitle,
      errorDetail: errorDetail != null ? errorDetail() : this.errorDetail,
      errorSeq: errorSeq ?? this.errorSeq,
      errorFix: errorFix != null ? errorFix() : this.errorFix,
      selectedModel: selectedModel ?? this.selectedModel,
    );
  }
}

/// One recording's chat. Freed when nothing watches it (its page closed), but
/// kept while it is busy ([_whileBusy]): an answer streaming when the user
/// leaves is still saved, and still streaming if they come back in time.
class ChatViewModel extends AutoDisposeFamilyAsyncNotifier<ChatState, String> {
  // Not final: `ref.invalidate` (Transcribe again) runs [build] again on
  // this same notifier.
  late AppDatabase _db;
  late Map<String, String> _picks;

  /// True once this notifier is gone (or between an invalidate and its
  /// rebuild). A gone notifier must never take a keepAlive: closing it would
  /// dispose whichever chat for this recording is live by then.
  bool _disposed = false;
  bool _builtOnce = false;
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
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _subscription?.cancel();
    });
    // A pick made in this chat outlives it, so it is there on return; a
    // rebuild (Transcribe again) starts from the Chat default, as it always did.
    _picks = ref.read(_chatModelPicksProvider);
    if (_builtOnce) _picks.remove(recordingId);
    _builtOnce = true;
    // A transcript edit can move citations (merges, and their Undo), and this
    // state outlives the page. Everyone who edits invalidates the transcript.
    ref.listen(transcriptProvider(recordingId), (prev, next) {
      if (prev != null && prev.hasValue && next is AsyncData) _reloadMessages();
    });

    // This state can outlive the page (a streaming answer, a picked model),
    // so the model chip follows Settings: a new Chat default applies until
    // the user picks a model here, and a picked model that is deleted (a
    // custom model) falls back to the default instead of lingering (it could
    // never be sent anyway).
    _picked = false;
    ref.listen(settingsProvider, (_, next) {
      final s = next.valueOrNull;
      if (s != null && !_picked) _useDefault(s.defaultChatModel);
    });
    ref.listen(allModelsProvider, (_, models) {
      final current = state.valueOrNull;
      if (current == null || models.any((m) => m.id == current.selectedModel.id)) return;
      _picked = false;
      _picks.remove(arg);
      final s = ref.read(settingsProvider).valueOrNull;
      _useDefault(s?.defaultChatModel ?? AppConstants.defaultChatModel);
    });

    final messages = await _db.getChatMessages(recordingId);
    final settings = await ref.read(settingsProvider.future);
    final models = ref.read(allModelsProvider);
    final pickedId = _picks[recordingId];
    _picked = pickedId != null && models.any((m) => m.id == pickedId);
    if (!_picked) _picks.remove(recordingId);
    return ChatState(
      messages: messages,
      totalCost: _sumCost(messages),
      selectedModel: resolveModel(
        models,
        _picked ? pickedId! : settings.defaultChatModel,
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

  /// Whether the user picked this chat's model (then a new Chat default in
  /// Settings leaves it alone).
  bool _picked = false;

  void selectModel(AIModel model) {
    final current = state.valueOrNull;
    if (current == null) return;
    _picked = true;
    _picks[arg] = model.id;
    state = AsyncData(current.copyWith(selectedModel: model));
  }

  /// Runs [work] with this chat kept in memory even if its page closes, then
  /// lets it go (freed if nothing watches it by then).
  Future<T> _whileBusy<T>(Future<T> Function() work) async {
    final link = _disposed ? null : ref.keepAlive();
    try {
      return await work();
    } finally {
      link?.close();
    }
  }

  /// Selects the Chat default [id] (resolved like [build] does).
  void _useDefault(String id) {
    final current = state.valueOrNull;
    if (current == null) return;
    final model = resolveModel(ref.read(allModelsProvider), id, AppConstants.defaultChatModel);
    if (model.id != current.selectedModel.id) state = AsyncData(current.copyWith(selectedModel: model));
  }

  /// Deletes every message of this chat (D-R5 "Clear chat", D22 "New chat")
  /// and returns them for [restoreHistory] (the toast's Undo). A streaming
  /// answer is stopped first and saved, so its cost is logged like any stop;
  /// usage logs are never touched, so past costs stay in API usage.
  Future<List<ChatMessage>> clearHistory() => _whileBusy(_clearHistory);

  Future<List<ChatMessage>> _clearHistory() async {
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
      errorTitle: () => null,
      errorDetail: () => null,
    ));
    return removed;
  }

  /// Puts back the messages [clearHistory] removed (Undo on "Chat cleared").
  /// The toast outlives the page, so this chat may be gone by then: the
  /// messages still go back, and a chat opened since shows them.
  Future<void> restoreHistory(List<ChatMessage> removed) async {
    if (removed.isEmpty) return;
    await _db.transaction(() async {
      for (final m in removed) {
        await _db.insertChatMessage(m.toCompanion(true));
      }
    });
    if (_disposed) {
      final live = chatViewModelProvider(arg);
      if (ref.container.exists(live)) await ref.container.read(live.notifier)._reloadMessages();
      return;
    }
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
    return _inFlight = _whileBusy(() => _send(text));
  }

  /// Sends a question that got no answer ([ChatState.unansweredIds]) again,
  /// in place: the old row goes and the question is asked anew at the end,
  /// with the model selected now.
  Future<void> retry(ChatMessage question) async {
    if (state.valueOrNull?.isSending == true) return;
    await _whileBusy(() async {
      await (_db.delete(_db.chatMessages)..where((t) => t.id.equals(question.id))).go();
      await sendMessage(question.content);
    });
  }

  /// Source of [ChatState.errorSeq]: app-wide, so a number never repeats
  /// after [build] runs again (the screen toasts when it changes).
  static int _errorCount = 0;

  /// See [ChatState.unansweredIds]: a question not followed by an answer.
  static Set<String> _unanswered(List<ChatMessage> messages, {required bool sending}) => {
        for (var i = 0; i < messages.length; i++)
          if (messages[i].role == 'user' &&
              (i + 1 < messages.length ? messages[i + 1].role != 'assistant' : !sending))
            messages[i].id,
      };

  /// The toast for a failed send: [describeAiError]'s reason, worded like
  /// transcription failures (`describeTranscriptionError`) and named after
  /// the model's [provider] (an OpenRouter key failing says OpenRouter), with
  /// the action that fixes it. [modelId] names a custom model that isn't
  /// found. Never raw exception text. [provider] is null for a model holo
  /// doesn't know (never guessed).
  static ({String reason, String title, String detail, ChatErrorFix? fix}) describeFailure(
    Object error,
    ApiProvider? provider, {
    String? modelId,
  }) {
    // A deleted custom model (or an id from an older build): nothing was
    // sent (ChatService.providerOf).
    if (error is ModelNotAvailableException) {
      return (
        reason: 'Model not found',
        title: 'This model isn’t available any more',
        detail: 'Pick another model and try again.',
        fix: null,
      );
    }
    // An empty reply or a refusal with no text (TODOS 1.1.2, d): never an
    // empty bubble, always this, with Retry.
    if (error is _EmptyAnswer) {
      return (
        reason: 'Empty answer',
        title: 'The model returned no answer',
        detail: 'Try again or pick another model.',
        fix: ChatErrorFix.retry,
      );
    }
    final reason = describeAiError(error);
    // An OpenAI-compatible model is named by its address ("api.groq.com"),
    // and its key is fixed in Settings › Custom models.
    final compatible = provider == ApiProvider.openaiCompatible;
    final model = modelId == null ? null : CustomModelStore.byId(modelId);
    final name = compatible ? (model?.host ?? 'The service') : provider?.label ?? 'The provider';
    final custom = modelId != null && CustomModelStore.providerOf(modelId) != null;
    final (title, detail, fix) = switch (reason) {
      'No API key' when compatible => (
          'No key for ${model?.displayName ?? modelId ?? 'this model'} yet',
          'Add it in Settings › Custom models, then tap Retry.',
          ChatErrorFix.customModels,
        ),
      'Key rejected' when compatible => (
          '$name refused the key',
          'Update the key for ${model?.displayName ?? 'this model'} in Settings › Custom models, then tap Retry.',
          ChatErrorFix.customModels,
        ),
      'Not OpenAI-compatible' => (
          '$name didn’t answer like an OpenAI-compatible API',
          'Check the base URL in Settings › Custom models.',
          ChatErrorFix.customModels,
        ),
      'Certificate not valid' => (
          '$name’s security certificate isn’t valid',
          'holo didn’t send your question. Check the base URL in Settings › Custom models.',
          ChatErrorFix.customModels,
        ),
      'No API key' => ('No $name key yet', 'Add one in Settings › API keys, then tap Retry.', ChatErrorFix.addKey),
      'Key rejected' => (
          '$name rejected your key',
          'Update it in Settings › API keys, then tap Retry.',
          ChatErrorFix.fixKey,
        ),
      'Model not available in this region' => (
          'Model not available in this region',
          'Your $name key works, but this model isn’t turned on in the selected region. Change the region in Settings › API keys.',
          ChatErrorFix.fixKey,
        ),
      'Rate limited' => ('$name is busy right now', 'Try again in a minute.', ChatErrorFix.retry),
      'No connection' => ('No connection', 'Check your connection and try again.', ChatErrorFix.retry),
      'Model timed out' => ('$name took too long to answer', 'Try again.', ChatErrorFix.retry),
      'Provider error' => ('$name had a problem on its side', 'Try again in a few minutes.', ChatErrorFix.retry),
      'Model not found' => custom
          ? (
              '$name doesn’t recognise this model',
              compatible
                  ? 'Check the base URL and the ID “$modelId” in Settings › Custom models.'
                  : 'Check the ID “$modelId” in Settings › Custom models.',
              ChatErrorFix.customModels,
            )
          : ('$name doesn’t recognise this model', 'Pick another model and try again.', null),
      'Model declined to answer' => ('The model declined to answer', 'Try asking another way.', null),
      _ => ('Couldn’t get an answer', 'Something went wrong. Try again.', ChatErrorFix.retry),
    };
    return (reason: reason, title: title, detail: detail, fix: fix);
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
        errorTitle: () => 'No transcript yet',
        errorDetail: () => 'This recording has no transcript to ask about.',
        errorSeq: ++_errorCount,
        errorFix: () => null,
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
      errorTitle: () => null,
      errorDetail: () => null,
    ));

    final buffer = StringBuffer();
    int? usageInput;
    int? usageOutput;
    // Prompt-cache tokens ("Save on follow-up questions", Claude): written, read.
    var cacheWrite = 0, cacheRead = 0;
    // The requested model unless the stream reports a fallback answered.
    var billedModel = model.id;
    _stopRequested = false;

    try {
      final settings = await ref.read(settingsProvider.future);

      // Never send an id holo doesn't know (a custom model deleted while
      // this chat had it picked) — not to OpenAI, not anywhere.
      final provider = ChatService.providerOf(model.id);
      if (provider == null) throw ModelNotAvailableException(model.id);
      if (settings.apiKeyForModel(model.id, provider).isEmpty) throw MissingKeyException.forModel(model.id, provider);

      final earlier = messages.length > 1 ? messages.sublist(0, messages.length - 1) : <ChatMessage>[];
      final unanswered = _unanswered(earlier, sending: false);
      final history = earlier
          // A question that failed has no answer; leave it out so the turns
          // still alternate.
          .where((m) => !unanswered.contains(m.id))
          // An answer stopped before its first word is saved empty; providers
          // reject empty turns.
          .map((m) => {'role': m.role, 'content': m.content.isEmpty && m.stopped ? stoppedPlaceholder : m.content})
          .toList();

      final stream = ref.read(chatServiceProvider).sendMessageStream(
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
        cache: settings.saveOnFollowUps,
        onCacheUsage: (written, read) {
          cacheWrite = written;
          cacheRead = read;
        },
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
      final cost = sent
          ? UsageLogger.textCost(billedModel, inputTokens, outputTokens,
              cacheWriteTokens: cacheWrite, cacheReadTokens: cacheRead)
          : 0.0;

      // The stream ended (a dropped connection can close it cleanly) with no
      // text and no stop: not an answer. The question stays "Not answered"
      // and the toast says so; a prompt the service reports billing is
      // still logged.
      if (sent && !stopped && parsed.text.trim().isEmpty) {
        if ((usageInput ?? 0) > 0) {
          await UsageLogger.text(_db, UsageOp.chat,
              billedModel: billedModel,
              inputTokens: inputTokens,
              outputTokens: outputTokens,
              cacheWriteTokens: cacheWrite,
              cacheReadTokens: cacheRead,
              recordingId: recordingId);
        }
        throw const _EmptyAnswer();
      }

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
        await UsageLogger.text(_db, UsageOp.chat,
            billedModel: billedModel,
            inputTokens: inputTokens,
            outputTokens: outputTokens,
            cacheWriteTokens: cacheWrite,
            cacheReadTokens: cacheRead,
            recordingId: recordingId);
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
        // The question stays, marked "Not answered" with Retry.
        final failure = describeFailure(e, ChatService.providerOf(model.id), modelId: model.id);
        state = AsyncData(currentState.copyWith(
          isSending: false,
          streamingText: () => null,
          error: () => failure.reason,
          errorTitle: () => failure.title,
          errorDetail: () => failure.detail,
          errorSeq: ++_errorCount,
          errorFix: () => failure.fix,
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

/// The service a recording's chat sends through (routed by the
/// ProviderRegistry); tests can give it a fake instead of faking HTTP.
final chatServiceProvider = Provider<ChatService>((ref) => ChatService());

final chatViewModelProvider =
    AsyncNotifierProvider.autoDispose.family<ChatViewModel, ChatState, String>(
  ChatViewModel.new,
);

/// recordingId → the model id picked in that chat ([ChatViewModel.selectModel]),
/// kept after the chat itself is freed so the pick is still there on return.
final _chatModelPicksProvider = Provider<Map<String, String>>((ref) => {});

/// A stream that ended with no text and no Stop, e.g. a refusal ([describeFailure]:
/// "The model returned no answer").
class _EmptyAnswer implements Exception {
  const _EmptyAnswer();

  @override
  String toString() => '';
}
