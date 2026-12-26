import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/config/api_provider.dart';
import '../../../core/config/app_text.dart';
import '../../../core/config/custom_models.dart';
import '../../../core/config/prompt_texts.dart';
import '../../../core/config/provider_keys.dart';
import '../../../core/database/app_database.dart';
import '../../../core/services/cloud_work.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/utils/transcript_context.dart';
import '../../home/providers/recordings_provider.dart';
import '../../local_ai/providers/ai_place.dart' show cloudAiOff;
import '../../settings/providers/custom_models_provider.dart';
import '../../settings/providers/settings_provider.dart';
import '../../transcription/providers/transcription_provider.dart';
import '../../transcription/services/summary_service.dart';
import '../services/answer_streamer.dart';
import '../services/answer_wait.dart';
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

  /// The answer's time and thinking while it is on its way; null otherwise.
  final AnswerWait? wait;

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

  /// The recording's transcript now, and when it was made; null while there
  /// is none (Transcribe again, before the new one is done).
  final String? transcriptId;
  final DateTime? transcriptAt;

  const ChatState({
    this.messages = const [],
    this.isSending = false,
    this.streamingText,
    this.wait,
    this.totalCost = 0,
    this.error,
    this.errorTitle,
    this.errorDetail,
    this.errorSeq = 0,
    this.errorFix,
    required this.selectedModel,
    this.transcriptId,
    this.transcriptAt,
  });

  /// Number of questions asked so far.
  int get questionCount => messages.where((m) => m.role == 'user').length;

  /// Questions that got no answer: the send failed (no key, rejected key, no
  /// connection...). Shown as "Not answered" with Retry. The question being
  /// sent right now is not one of them.
  Set<String> get unansweredIds => ChatViewModel._unanswered(messages, sending: isSending);

  bool get isEmpty => messages.isEmpty && streamingText == null;

  /// [message] used an older transcript: asked before a Transcribe again.
  /// It is not sent with new questions, and its sources are not shown (its
  /// lines are gone).
  bool isOld(ChatMessage message) => message.transcriptId != null && message.transcriptId != transcriptId;

  /// Where the "Transcribed again" lines go: the index of the message each
  /// sits above ([messages].length: below the last one, and below an answer
  /// still streaming), and the date it shows: the current transcript's for
  /// the line above its messages, else the first later message's.
  Map<int, DateTime?> get transcriptBreaks {
    final out = <int, DateTime?>{};
    String? group(ChatMessage m) => m.transcriptId ?? transcriptId;
    for (var i = 1; i < messages.length; i++) {
      final m = messages[i];
      if (group(m) == group(messages[i - 1])) continue;
      out[i] = isOld(m) ? m.createdAt : transcriptAt;
    }
    if (messages.isNotEmpty && isOld(messages.last)) out[messages.length] = transcriptAt;
    return out;
  }

  /// Old name for [totalCost]; the v1 chat screen reads it.
  double get sessionCost => totalCost;

  ChatState copyWith({
    List<ChatMessage>? messages,
    bool? isSending,
    String? Function()? streamingText,
    AnswerWait? Function()? wait,
    double? totalCost,
    String? Function()? error,
    String? Function()? errorTitle,
    String? Function()? errorDetail,
    int? errorSeq,
    ChatErrorFix? Function()? errorFix,
    AIModel? selectedModel,
    String? Function()? transcriptId,
    DateTime? Function()? transcriptAt,
  }) {
    return ChatState(
      messages: messages ?? this.messages,
      isSending: isSending ?? this.isSending,
      streamingText: streamingText != null ? streamingText() : this.streamingText,
      wait: wait != null ? wait() : this.wait,
      totalCost: totalCost ?? this.totalCost,
      error: error != null ? error() : this.error,
      errorTitle: errorTitle != null ? errorTitle() : this.errorTitle,
      errorDetail: errorDetail != null ? errorDetail() : this.errorDetail,
      errorSeq: errorSeq ?? this.errorSeq,
      errorFix: errorFix != null ? errorFix() : this.errorFix,
      selectedModel: selectedModel ?? this.selectedModel,
      transcriptId: transcriptId != null ? transcriptId() : this.transcriptId,
      transcriptAt: transcriptAt != null ? transcriptAt() : this.transcriptAt,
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
  late Map<String, _Pick> _picks;

  /// True once this notifier is gone (or between an invalidate and its
  /// rebuild). A gone notifier must never take a keepAlive: closing it would
  /// dispose whichever chat for this recording is live by then.
  bool _disposed = false;
  bool _builtOnce = false;
  late final _answer = AnswerStreamer(onText: _showStreaming);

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
    } on FormatException {
      // Not JSON (a damaged row): no citations, as documented above.
    }
    return const [];
  }

  @override
  Future<ChatState> build(String recordingId) async {
    _db = ref.read(databaseProvider);
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _answer.dispose();
    });
    // A pick made in this chat outlives it, so it is there on return; a
    // rebuild, or a new transcript (Transcribe again), starts from the Chat
    // default.
    _picks = ref.read(_chatModelPicksProvider);
    if (_builtOnce) _picks.remove(recordingId);
    _builtOnce = true;
    // A transcript edit can move citations (merges, and their Undo), and this
    // state outlives the page. Everyone who edits invalidates the transcript,
    // and so does Transcribe again (its reset, then the new transcript).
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
    final transcript = await _db.getTranscriptForRecording(recordingId);
    final settings = await ref.read(settingsProvider.future);
    final models = ref.read(allModelsProvider);
    final pick = _picks[recordingId];
    final pickedId = pick?.transcriptId == transcript?.id ? pick?.model : null;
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
      transcriptId: transcript?.id,
      transcriptAt: transcript?.createdAt,
    );
  }

  /// Re-reads the messages and the transcript: a streaming answer carries on.
  /// A new transcript (Transcribe again) also drops the picked model (back
  /// to the Chat default) and a stale failure.
  Future<void> _reloadMessages() async {
    final messages = await _db.getChatMessages(arg);
    final transcript = await _db.getTranscriptForRecording(arg);
    final current = state.valueOrNull;
    if (current == null || _disposed) return;
    var next = current.copyWith(
      messages: messages,
      totalCost: _sumCost(messages),
      transcriptId: () => transcript?.id,
      transcriptAt: () => transcript?.createdAt,
    );
    if (transcript?.id != current.transcriptId) {
      _picked = false;
      _picks.remove(arg);
      final s = ref.read(settingsProvider).valueOrNull;
      next = next.copyWith(
        selectedModel: resolveModel(
            ref.read(allModelsProvider), s?.defaultChatModel ?? AppConstants.defaultChatModel, AppConstants.defaultChatModel),
        error: () => null,
        errorTitle: () => null,
        errorDetail: () => null,
        errorFix: () => null,
      );
    }
    state = AsyncData(next);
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
    _picks[arg] = (model: model.id, transcriptId: current.transcriptId);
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
    } catch (_) {
      // A failed send shows its error in the chat itself; here we only wait for it to settle.
    }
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
    _answer.stop();
  }

  /// A question is on its way, from the tap on: [ChatState.isSending] comes
  /// only once it is saved.
  bool _sending = false;

  /// Runs [send] unless a question is on its way already.
  Future<void> _sendOnce(Future<void> Function() send) {
    if (_sending || state.valueOrNull?.isSending == true) return Future.value();
    _sending = true;
    return _inFlight = _whileBusy(send).whenComplete(() => _sending = false);
  }

  /// Sends [text] and streams the answer. [clearHistory] waits for this.
  Future<void> sendMessage(String text) => _sendOnce(() => _send(text));

  /// Sends a question that got no answer ([ChatState.unansweredIds]) again,
  /// in place: the old row goes and the question is asked anew at the end,
  /// with the model selected now.
  Future<void> retry(ChatMessage question) => _sendOnce(() async {
        // 1.1.8, AI on this phone only: the question stays, unasked.
        if (await cloudAiOff()) return;
        await (_db.delete(_db.chatMessages)..where((t) => t.id.equals(question.id))).go();
        await _send(question.content);
      });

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
    // An empty reply or a refusal with no text (1.1.2): never an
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
      // Claude Fable 5.2 on Bedrock without the AWS review opt-in.
      _ when reason == AppText.awsReviewNeeded => (
          AppText.awsReviewNeededTitle,
          AppText.awsReviewNeededDetail,
          ChatErrorFix.retry,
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
    // 1.1.8: nothing goes to a cloud AI while AI runs on this phone only
    // (the screen locks the composer; this is the backstop).
    if (await cloudAiOff()) return;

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
    // A summary kept from an earlier transcript (Transcribe only) isn't
    // sent: new questions use only the new transcript.
    final summary = transcript.isSummaryFromEarlier
        ? null
        : SummaryParser.fromStored(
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
      transcriptId: Value(transcript.id),
    ));

    final messages = await _db.getChatMessages(recordingId);
    final wait = AnswerWait(ref.read(clockProvider));
    state = AsyncData(current.copyWith(
      messages: messages,
      isSending: true,
      streamingText: () => '',
      wait: () => wait,
      error: () => null,
      errorTitle: () => null,
      errorDetail: () => null,
    ));

    _answer.begin(model.id);
    CloudWork? work;

    try {
      final settings = await ref.read(settingsProvider.future);

      // Never send an id holo doesn't know (a custom model deleted while
      // this chat had it picked) — not to OpenAI, not anywhere.
      final provider = ChatService.providerOf(model.id);
      if (provider == null) throw ModelNotAvailableException(model.id);
      if (settings.apiKeyForModel(model.id, provider).isEmpty) throw MissingKeyException.forModel(model.id, provider);
      // The answer comes and is saved also when the user leaves holo.
      work = CloudWork.begin('chat:$recordingId', AppText.answeringNotice,
          recordingId: recordingId, onStop: stop, stopLabel: AppText.stopAnswering);

      // Only this transcript's chat: questions and answers from before a
      // Transcribe again are left out.
      final earlier = (messages.length > 1 ? messages.sublist(0, messages.length - 1) : <ChatMessage>[])
          .where((m) => m.transcriptId == null || m.transcriptId == transcript.id)
          .toList();
      final unanswered = _unanswered(earlier, sending: false);
      final history = earlier
          // A question that failed has no answer; leave it out so the turns
          // still alternate.
          .where((m) => !unanswered.contains(m.id))
          // An answer stopped before its first word is saved empty; providers
          // reject empty turns.
          .map((m) => {'role': m.role, 'content': m.content.isEmpty && m.stopped ? stoppedPlaceholder : m.content})
          .toList();

      final stream = _answer.open(
        ref.read(chatServiceProvider),
        trimmed,
        context,
        history,
        model: model.id,
        keys: settings.providerKeys,
        summary: summary?.toPlainText(),
        citations: !citable.isEmpty,
        cache: settings.saveOnFollowUps,
        onThinking: wait.add,
      );

      // Stopped while the settings loaded: the question is never sent.
      final answer = await _answer.collect(
        () => stream,
        estimateInputTokens: () {
          final historyChars = history.fold<int>(0, (sum, m) => sum + (m['content']?.length ?? 0));
          return ApiPricing.estimateTokens('$context${summary?.toPlainText() ?? ''}') +
              (historyChars / 4).round() +
              ApiPricing.estimateTokens(trimmed) +
              40;
        },
        onFailedBilled: (failed) => failed.logUsage(_db, recordingId: recordingId),
      );
      final sourceIds = <int>[];
      for (final handle in answer.handles) {
        final id = citable.segmentIdFor(handle);
        if (id != null && !sourceIds.contains(id)) sourceIds.add(id);
      }

      // The stream ended (a dropped connection can close it cleanly) with no
      // text and no stop: not an answer. The question stays "Not answered"
      // and the toast says so; a prompt the service reports billing is
      // still logged.
      if (answer.isEmpty) {
        if (answer.inputReported) await answer.logUsage(_db, recordingId: recordingId);
        throw const _EmptyAnswer();
      }

      // Always an answer row, so a question never hangs without a reply: a
      // stop before any text arrived saves an empty "stopped" answer (the
      // chat shows "Stopped"). Once sent, its prompt tokens were billed.
      await _db.insertChatMessage(ChatMessagesCompanion(
        id: Value(uuid.v4()),
        recordingId: Value(recordingId),
        role: const Value('assistant'),
        content: Value(answer.text),
        model: Value(model.id),
        costUsd: Value(answer.cost),
        sources: Value(sourceIds.isEmpty ? null : jsonEncode(sourceIds)),
        stopped: Value(answer.stopped),
        createdAt: Value(DateTime.now()),
        // The transcript it was asked with, even if Transcribe again ran meanwhile.
        transcriptId: Value(transcript.id),
      ));

      if (answer.sent) await answer.logUsage(_db, recordingId: recordingId);

      final updatedMessages = await _db.getChatMessages(recordingId);
      // A chat freed meanwhile (not rebuilt) has no state to update.
      final updatedState = _disposed ? null : state.valueOrNull;
      if (updatedState != null) {
        state = AsyncData(updatedState.copyWith(
          messages: updatedMessages,
          isSending: false,
          streamingText: () => null,
          wait: () => null,
          totalCost: _sumCost(updatedMessages),
        ));
      }
    } catch (e) {
      final currentState = _disposed ? null : state.valueOrNull;
      if (currentState != null) {
        // The question stays, marked "Not answered" with Retry.
        final failure = describeFailure(e, ChatService.providerOf(model.id), modelId: model.id);
        state = AsyncData(currentState.copyWith(
          isSending: false,
          streamingText: () => null,
          wait: () => null,
          error: () => failure.reason,
          errorTitle: () => failure.title,
          errorDetail: () => failure.detail,
          errorSeq: ++_errorCount,
          errorFix: () => failure.fix,
        ));
      }
    } finally {
      work?.end();
    }
  }

  /// The answer so far, while it streams ([AnswerStreamer.onText]).
  void _showStreaming(String text) {
    final live = _disposed ? null : state.valueOrNull;
    if (live != null) state = AsyncData(live.copyWith(streamingText: () => text));
  }

  /// What the model is told an empty stopped answer said
  /// (assets/config/prompts/chat/stopped_answer.md).
  static String get stoppedPlaceholder => Prompts.chatStoppedAnswer.text;
}

/// The service a recording's chat sends through (routed by the
/// ProviderRegistry); tests can give it a fake instead of faking HTTP.
final chatServiceProvider = Provider<ChatService>((ref) => ChatService());

final chatViewModelProvider =
    AsyncNotifierProvider.autoDispose.family<ChatViewModel, ChatState, String>(
  ChatViewModel.new,
);

/// recordingId → the model picked in that chat ([ChatViewModel.selectModel])
/// and the transcript it was picked on, kept after the chat itself is freed
/// so the pick is still there on return (not after Transcribe again).
final _chatModelPicksProvider = Provider<Map<String, _Pick>>((ref) => {});

typedef _Pick = ({String model, String? transcriptId});

/// A stream that ended with no text and no Stop, e.g. a refusal ([describeFailure]:
/// "The model returned no answer").
class _EmptyAnswer implements Exception {
  const _EmptyAnswer();

  @override
  String toString() => '';
}
