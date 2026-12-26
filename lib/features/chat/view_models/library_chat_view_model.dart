// "Ask across recordings": one library chat made of threads. A thread is a
// question in a scope plus its follow-ups; its first answer decides which
// recordings it reads (step 1 of library_ask.dart, or all of them when the
// scope is small), and follow-ups read the same ones without picking again.
import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/api/ai_http.dart' show RequestCancel;
import '../../../core/config/app_text.dart';
import '../../../core/config/provider_keys.dart';
import '../../../core/database/app_database.dart';
import '../../../core/router/holo_routes.dart' show HoloRoutes;
import '../../../core/services/cloud_work.dart';
import '../../../core/services/folder_moves.dart';
import '../../../core/services/usage_logger.dart';
import '../../../core/theme/holo_theme_ext.dart' show HoloTheme;
import '../../../core/utils/constants.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/utils/transcript_context.dart';
import '../../home/providers/recordings_provider.dart';
import '../../home/widgets/home_formatting.dart' show defaultFolder;
import '../../local_ai/providers/ai_place.dart' show cloudAiOff;
import '../../settings/providers/custom_models_provider.dart';
import '../../settings/providers/settings_provider.dart';
import '../../settings/widgets/data_use_disclosure.dart' show hasDataUseConsent;
import '../services/answer_streamer.dart';
import '../services/answer_wait.dart';
import '../services/chat_service.dart';
import '../services/library_ask.dart';
import '../widgets/citation_layout.dart';
import 'chat_view_model.dart';

/// The chat service library questions go through; overridden in tests.
final libraryChatServiceProvider = Provider<ChatService>((ref) => ChatService());

class LibraryChatState {
  const LibraryChatState({
    this.threads = const [],
    this.messages = const [],
    this.sources = const {},
    this.speakerIndex = const {},
    this.isSending = false,
    this.picking = false,
    this.streamingText,
    this.wait,
    this.totalCost = 0,
    this.error,
    this.errorTitle,
    this.errorDetail,
    this.errorSeq = 0,
    this.errorFix,
    required this.selectedModel,
    this.scope = const LibraryScope.all(),
    this.activeThreadId,
  });

  final List<LibraryThread> threads;

  /// Every library message, oldest first.
  final List<LibraryMessage> messages;

  /// Message id → its source cards, numbered from 1.
  final Map<String, List<CitedLine>> sources;

  /// [CitedLine.colorKey] → the speaker's colour index on its recording's
  /// page (first to speak there is 0), so a card matches that page.
  final Map<String, int> speakerIndex;
  final bool isSending;

  /// Step 1 is running: holo is choosing which recordings to read.
  final bool picking;
  final String? streamingText;

  /// The answer's time and thinking while it is on its way; null otherwise.
  /// The time runs from the question, step 1 included.
  final AnswerWait? wait;
  final double totalCost;
  final String? error;
  final String? errorTitle;
  final String? errorDetail;
  final int errorSeq;
  final ChatErrorFix? errorFix;
  final AIModel selectedModel;

  /// Where the next new question looks.
  final LibraryScope scope;

  /// The thread follow-ups go to; null when the next question starts a new
  /// thread ("New question", a question from search, a scope change).
  final String? activeThreadId;

  bool get isEmpty => messages.isEmpty && streamingText == null;

  /// Questions with no answer after them (the send failed): "Not answered".
  Set<String> get unansweredIds => LibraryChatViewModel.unanswered(messages, sending: isSending);

  LibraryThread? threadById(String? id) => id == null ? null : threads.where((t) => t.id == id).firstOrNull;

  /// Whether the composer asks a follow-up (else a new question).
  bool get followingUp => activeThreadId != null && messages.any((m) => m.threadId == activeThreadId);

  LibraryChatState copyWith({
    List<LibraryThread>? threads,
    List<LibraryMessage>? messages,
    Map<String, List<CitedLine>>? sources,
    Map<String, int>? speakerIndex,
    bool? isSending,
    bool? picking,
    String? Function()? streamingText,
    AnswerWait? Function()? wait,
    double? totalCost,
    String? Function()? error,
    String? Function()? errorTitle,
    String? Function()? errorDetail,
    int? errorSeq,
    ChatErrorFix? Function()? errorFix,
    AIModel? selectedModel,
    LibraryScope? scope,
    String? Function()? activeThreadId,
  }) =>
      LibraryChatState(
        threads: threads ?? this.threads,
        messages: messages ?? this.messages,
        sources: sources ?? this.sources,
        speakerIndex: speakerIndex ?? this.speakerIndex,
        isSending: isSending ?? this.isSending,
        picking: picking ?? this.picking,
        streamingText: streamingText != null ? streamingText() : this.streamingText,
        wait: wait != null ? wait() : this.wait,
        totalCost: totalCost ?? this.totalCost,
        error: error != null ? error() : this.error,
        errorTitle: errorTitle != null ? errorTitle() : this.errorTitle,
        errorDetail: errorDetail != null ? errorDetail() : this.errorDetail,
        errorSeq: errorSeq ?? this.errorSeq,
        errorFix: errorFix != null ? errorFix() : this.errorFix,
        selectedModel: selectedModel ?? this.selectedModel,
        scope: scope ?? this.scope,
        activeThreadId: activeThreadId != null ? activeThreadId() : this.activeThreadId,
      );
}

/// A failure the library chat words itself (nothing was sent).
class _LibraryProblem implements Exception {
  const _LibraryProblem(this.reason, this.title, this.detail, [this.fix]);
  final String reason;
  final String title;
  final String detail;
  final ChatErrorFix? fix;
}

class LibraryChatViewModel extends AsyncNotifier<LibraryChatState> {
  late AppDatabase _db;
  late final _answer = AnswerStreamer(onText: _showStreaming);
  Future<void>? _inFlight;
  bool _picked = false;

  static int _errorCount = 0;

  @override
  Future<LibraryChatState> build() async {
    _db = ref.read(databaseProvider);
    ref.onDispose(_answer.dispose);
    // A deleted recording leaves the picks and its cards say so.
    final deletions = _db.deletedRecordings.listen((_) => _reload());
    ref.onDispose(deletions.cancel);
    _picked = false;
    ref.listen(settingsProvider, (_, next) {
      final s = next.valueOrNull;
      if (s != null && !_picked) _useDefault(s.defaultChatModel);
    });
    ref.listen(folderMoveProvider, (_, move) {
      // Deleted ([FolderMove.to] is Default): the scope stays and matches
      // nothing, which the screen says; it never widens by itself.
      if (move != null && move.to != defaultFolder) _folderRenamed(move.from, move.to);
    });
    ref.listen(allModelsProvider, (_, models) {
      final current = state.valueOrNull;
      if (current == null || models.any((m) => m.id == current.selectedModel.id)) return;
      _picked = false;
      _useDefault(ref.read(settingsProvider).valueOrNull?.defaultChatModel ?? AppConstants.defaultChatModel);
    });

    final settings = await ref.read(settingsProvider.future);
    final threads = await _db.getLibraryThreads();
    final messages = await _db.getLibraryMessages();
    final resolved = await _resolveSources(messages);
    return LibraryChatState(
      threads: threads,
      messages: messages,
      sources: resolved.sources,
      speakerIndex: resolved.speakerIndex,
      totalCost: _sumCost(messages),
      selectedModel: resolveModel(ref.read(allModelsProvider), settings.defaultChatModel, AppConstants.defaultChatModel),
      // The screen opens on a clean New question page.
      activeThreadId: null,
    );
  }

  static double _sumCost(List<LibraryMessage> messages) => messages.fold<double>(0, (s, m) => s + (m.costUsd ?? 0));

  /// See [LibraryChatState.unansweredIds].
  static Set<String> unanswered(List<LibraryMessage> messages, {required bool sending}) {
    final out = <String>{};
    for (var i = 0; i < messages.length; i++) {
      final m = messages[i];
      if (m.role != 'user') continue;
      final answer = messages.skip(i + 1).where((x) => x.threadId == m.threadId).firstOrNull;
      final last = i == messages.length - 1;
      if (answer == null ? !(last && sending) : answer.role != 'assistant') out.add(m.id);
    }
    return out;
  }

  /// Source cards for every answer: "Weekly sync · 3:59 · Ben"; a recording
  /// deleted since says "Recording deleted"; a line gone from a recording
  /// that still exists (merged away) is hidden, as in a recording's chat.
  Future<({Map<String, List<CitedLine>> sources, Map<String, int> speakerIndex})> _resolveSources(
      List<LibraryMessage> messages) async {
    final parsed = {
      for (final m in messages)
        if (m.role == 'assistant' && m.sources != null) m.id: LibrarySource.decodeList(m.sources),
    };
    if (parsed.isEmpty) return (sources: const <String, List<CitedLine>>{}, speakerIndex: const <String, int>{});
    final segments = {
      for (final s in await _db.getSegmentsByIds(parsed.values.expand((l) => l.map((x) => x.segmentId)))) s.id: s,
    };
    final recordings = {for (final r in await _db.getAllRecordings()) r.id: r};
    final out = <String, List<CitedLine>>{};
    final speakerIndex = <String, int>{};
    final orderDone = <String>{};
    for (final e in parsed.entries) {
      final lines = <CitedLine>[];
      for (final src in e.value) {
        final rec = recordings[src.recordingId];
        if (rec == null) {
          lines.add(CitedLine.deleted(number: lines.length + 1, recordingId: src.recordingId));
          continue;
        }
        final seg = segments[src.segmentId];
        if (seg == null) continue;
        if (orderDone.add(seg.transcriptId)) {
          final all = await _db.getSegments(seg.transcriptId);
          for (final o in HoloTheme.speakerOrder(all.map((s) => s.speakerId)).entries) {
            speakerIndex['${rec.id}/${o.key}'] = o.value;
          }
        }
        lines.add(CitedLine(
          number: lines.length + 1,
          segmentId: seg.id,
          orderIndex: seg.orderIndex,
          startMs: seg.startMs,
          speakerId: seg.speakerId,
          speaker: TranscriptContext.displayName(seg),
          text: seg.segmentText,
          recordingId: rec.id,
          recordingTitle: rec.title,
        ));
      }
      out[e.key] = lines;
    }
    return (sources: out, speakerIndex: speakerIndex);
  }

  Future<void> _reload() async {
    final current = state.valueOrNull;
    if (current == null) return;
    final threads = await _db.getLibraryThreads();
    final messages = await _db.getLibraryMessages();
    final resolved = await _resolveSources(messages);
    final now = state.valueOrNull ?? current;
    state = AsyncData(now.copyWith(
      threads: threads,
      messages: messages,
      sources: resolved.sources,
      speakerIndex: resolved.speakerIndex,
      totalCost: _sumCost(messages),
    ));
  }

  /// What is open follows a renamed folder; the saved conversations follow
  /// in the database (`renameFolderInLibraryThreads`).
  void _folderRenamed(String from, String to) {
    final current = state.valueOrNull;
    if (current == null) return;
    LibraryScope moved(LibraryScope s) => s.folder == from ? s.withFilters(folder: to) : s;
    state = AsyncData(current.copyWith(
      scope: moved(current.scope),
      threads: [for (final t in current.threads) t.copyWith(scope: moved(LibraryScope.decode(t.scope)).encode())],
    ));
  }

  void selectModel(AIModel model) {
    final current = state.valueOrNull;
    if (current == null) return;
    _picked = true;
    state = AsyncData(current.copyWith(selectedModel: model));
  }

  void _useDefault(String id) {
    final current = state.valueOrNull;
    if (current == null) return;
    final model = resolveModel(ref.read(allModelsProvider), id, AppConstants.defaultChatModel);
    if (model.id != current.selectedModel.id) state = AsyncData(current.copyWith(selectedModel: model));
  }

  /// The next question starts a new thread in [scope] (search's Ask row,
  /// "New question", a scope picked here). Earlier threads stay.
  void startNewQuestion([LibraryScope? scope]) {
    final current = state.valueOrNull;
    if (current == null) return;
    state = AsyncData(current.copyWith(activeThreadId: () => null, scope: scope ?? current.scope));
  }

  /// "Follow up" on an earlier thread: the next question goes to it and
  /// reads the same recordings.
  void followUp(String threadId) {
    final current = state.valueOrNull;
    if (current == null || current.isSending || current.threadById(threadId) == null) return;
    state = AsyncData(current.copyWith(activeThreadId: () => threadId));
  }

  /// A question is on its way, from the tap on: [LibraryChatState.isSending]
  /// comes only once it is saved.
  bool _sending = false;

  /// Runs [send] unless a question is on its way already.
  Future<void> _sendOnce(Future<void> Function() send) {
    if (_sending || state.valueOrNull?.isSending == true) return Future.value();
    _sending = true;
    return _inFlight = send().whenComplete(() => _sending = false);
  }

  /// Sends [text]: a follow-up in the active thread, else a new thread.
  Future<void> sendMessage(String text) => _sendOnce(() => _send(text));

  /// Asks a question that got no answer again, in its own thread.
  Future<void> retry(LibraryMessage question) => _sendOnce(() async {
        final current = state.valueOrNull;
        if (current == null) return;
        // 1.1.8, AI on this phone only: the question stays, unasked.
        if (await cloudAiOff()) return;
        await _db.deleteLibraryMessage(question.id);
        state = AsyncData(current.copyWith(activeThreadId: () => question.threadId));
        await _send(question.content);
      });

  void stop() {
    if (state.valueOrNull?.isSending != true) return;
    _answer.stop();
  }

  /// "Clear all" (with Undo): every thread and message goes; usage logs stay.
  Future<({List<LibraryThread> threads, List<LibraryMessage> messages})> clearAll() async {
    if (state.valueOrNull?.isSending == true) stop();
    try {
      await _inFlight;
    } catch (_) {
      // A failed send shows its error in the chat itself; here we only wait for it to settle.
    }
    final threads = await _db.getLibraryThreads();
    final messages = await _db.getLibraryMessages();
    await _db.clearLibraryChat();
    final current = state.valueOrNull;
    if (current != null) {
      state = AsyncData(current.copyWith(
        threads: const [],
        messages: const [],
        sources: const {},
        speakerIndex: const {},
        totalCost: 0,
        activeThreadId: () => null,
        error: () => null,
        errorTitle: () => null,
        errorDetail: () => null,
      ));
    }
    return (threads: threads, messages: messages);
  }

  /// Past questions' Delete (with Undo via [restoreAll]): the threads [ids]
  /// and their messages go; usage logs stay. A reply still streaming into
  /// one of them is stopped first; a deleted active thread is let go.
  Future<({List<LibraryThread> threads, List<LibraryMessage> messages})> deleteThreads(Set<String> ids) async {
    final before = state.valueOrNull;
    final sendingIn = before == null || !before.isSending
        ? null
        : before.messages.where((m) => m.role == 'user').lastOrNull?.threadId;
    if (sendingIn != null && ids.contains(sendingIn)) {
      stop();
      try {
        await _inFlight;
      } catch (_) {
        // A failed send shows its error in the chat itself; here we only wait for it to settle.
      }
    }
    final threads = (await _db.getLibraryThreads()).where((t) => ids.contains(t.id)).toList();
    final messages = (await _db.getLibraryMessages()).where((m) => ids.contains(m.threadId)).toList();
    await _db.deleteLibraryThreads(ids);
    final current = state.valueOrNull;
    if (current != null && ids.contains(current.activeThreadId)) {
      state = AsyncData(current.copyWith(activeThreadId: () => null));
    }
    await _reload();
    return (threads: threads, messages: messages);
  }

  Future<void> restoreAll(({List<LibraryThread> threads, List<LibraryMessage> messages}) removed) async {
    await _db.transaction(() async {
      for (final t in removed.threads) {
        await _db.insertLibraryThread(t.toCompanion(true));
      }
      for (final m in removed.messages) {
        await _db.insertLibraryMessage(m.toCompanion(true));
      }
    });
    await _reload();
  }

  Future<void> _fail(Object e, AIModel model) async {
    final current = state.valueOrNull;
    if (current == null) return;
    final ({String reason, String title, String detail, ChatErrorFix? fix}) f = switch (e) {
      _LibraryProblem p => (reason: p.reason, title: p.title, detail: p.detail, fix: p.fix),
      _ => ChatViewModel.describeFailure(e, ChatService.providerOf(model.id), modelId: model.id),
    };
    final messages = await _db.getLibraryMessages();
    final now = state.valueOrNull ?? current;
    state = AsyncData(now.copyWith(
      messages: messages,
      isSending: false,
      picking: false,
      streamingText: () => null,
      wait: () => null,
      error: () => f.reason,
      errorTitle: () => f.title,
      errorDetail: () => f.detail,
      errorSeq: ++_errorCount,
      errorFix: () => f.fix,
    ));
  }

  /// The picks step's row. Across recordings: no one recording (Usage
  /// shows "Across recordings").
  Future<void> _logUsage(ChatReply reply) => UsageLogger.text(_db, UsageOp.chat,
      billedModel: reply.billedModel,
      inputTokens: reply.inputTokens,
      outputTokens: reply.outputTokens,
      cacheWriteTokens: reply.cacheWriteTokens,
      cacheReadTokens: reply.cacheReadTokens,
      recordingId: null);

  Future<void> _send(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final current = state.valueOrNull;
    if (current == null || current.isSending) return;
    // Nothing leaves the phone without data-use consent, nor while AI runs
    // on this phone only (1.1.8). The screen asks or locks first; this is
    // the backstop.
    if (!await hasDataUseConsent() || await cloudAiOff()) return;

    final model = current.selectedModel;
    const uuid = Uuid();

    // The thread: the active one, or a new one in the chosen scope.
    var thread = current.threadById(current.activeThreadId);
    if (thread == null) {
      final id = uuid.v4();
      await _db.insertLibraryThread(LibraryThreadsCompanion(
        id: Value(id),
        scope: Value(current.scope.encode()),
        createdAt: Value(DateTime.now()),
      ));
      thread = (await _db.getLibraryThread(id))!;
    }
    final scope = LibraryScope.decode(thread.scope);

    await _db.insertLibraryMessage(LibraryMessagesCompanion(
      id: Value(uuid.v4()),
      threadId: Value(thread.id),
      role: const Value('user'),
      content: Value(trimmed),
      model: Value(model.id),
      createdAt: Value(DateTime.now()),
    ));
    final messages = await _db.getLibraryMessages();
    final wait = AnswerWait(ref.read(clockProvider));
    state = AsyncData((state.valueOrNull ?? current).copyWith(
      threads: await _db.getLibraryThreads(),
      messages: messages,
      isSending: true,
      picking: thread.recordingIds == null,
      streamingText: () => '',
      wait: () => wait,
      activeThreadId: () => thread!.id,
      error: () => null,
      errorTitle: () => null,
      errorDetail: () => null,
    ));

    _answer.begin(model.id);
    var cost = 0.0;
    CloudWork? work;

    try {
      final settings = await ref.read(settingsProvider.future);
      // Never send an id holo doesn't know, nor to a provider with no key.
      final provider = ChatService.providerOf(model.id);
      if (provider == null) throw ModelNotAvailableException(model.id);
      if (settings.apiKeyForModel(model.id, provider).isEmpty) throw MissingKeyException.forModel(model.id, provider);
      // One job over both requests, so they go on when the user leaves holo.
      work = CloudWork.begin('ask', AppText.answeringNotice,
          route: HoloRoutes.askAcrossPath, onStop: stop, stopLabel: AppText.stopAnswering);
      final chat = ref.read(libraryChatServiceProvider);
      final today = ref.read(clockProvider)();

      // Step 1, once per thread: which recordings to read.
      var picks = thread.recordingIds == null ? null : AppDatabase.decodeIdList(thread.recordingIds);
      var scopeCount = thread.scopeCount;
      var picked = thread.picked;
      if (picks == null) {
        final scoped = await resolveLibraryScope(_db, scope, now: today);
        if (scoped.isEmpty) {
          throw _LibraryProblem(
            'Nothing to ask about',
            scope.isAll ? 'Nothing to ask about yet' : 'Nothing to ask about here',
            scope.isAll
                ? 'Transcribe a recording first, then ask holo about it.'
                : 'No recording in “${scope.label}” has a transcript yet. Try another scope.',
          );
        }
        scopeCount = scoped.length;
        final lines = await _db.countSegmentsByTranscript();
        final tokensById = {
          for (final r in scoped)
            r.recording.id: LibraryAsk.transcriptTokens(r.transcript.fullText, lines[r.transcript.id] ?? 0),
        };
        final tokens = tokensById.values.fold<int>(0, (s, t) => s + t);
        // Read whole only when the scope is small and fits the budget (Ask's
        // cap, or the model's limit) too; else pick (user rule, 2026-11-22).
        final budget = LibraryAsk.transcriptBudget(model.maxInputTokens);
        var dropped = 0;
        if (tokens < LibraryAsk.readAllUnderTokens && tokens <= budget.tokens) {
          picks = [for (final r in scoped) r.recording.id];
          picked = false;
        } else {
          final index = await LibraryAsk.buildIndex(_db, scoped, trimmed);
          final prompt = LibraryAsk.pickPrompt(trimmed, index, today: today);
          RequestCancel? request;
          final reply = await _answer.request((cancel) {
            request = cancel;
            return chat.sendPickRequest(prompt, model: model.id, keys: settings.providerKeys, cancel: cancel);
          });
          if (reply == null) {
            // Billed only when the provider had it: not one it refused, that
            // waited for its next try.
            final isBilled = request?.isOut ?? false;
            await _saveStoppedPick(thread.id, model.id, promptTokens: isBilled ? ApiPricing.estimateTokens(prompt) : 0);
            return;
          }
          cost += UsageLogger.textCost(reply.billedModel, reply.inputTokens, reply.outputTokens,
              cacheWriteTokens: reply.cacheWriteTokens, cacheReadTokens: reply.cacheReadTokens);
          await _logUsage(reply);
          var numbers = LibraryAsk.parsePicks(reply.text, index.length);
          if (numbers == null || numbers.isEmpty) numbers = LibraryAsk.fallbackPicks(index);
          final byNumber = {for (final e in index) e.number: e.recording.id};
          // Every pick is read whole; only those that don't fit the model
          // together are left out, and the line over the thread says so.
          final fit = LibraryAsk.fitPicks([for (final n in numbers) byNumber[n]!], tokensById, budget.tokens);
          picks = fit.kept;
          dropped = fit.dropped;
          picked = true;
        }
        await _db.updateLibraryThread(LibraryThreadsCompanion(
          id: Value(thread.id),
          recordingIds: Value(AppDatabase.encodeIdList(picks)),
          scopeCount: Value(scopeCount),
          picked: Value(picked),
          droppedPicks: Value(dropped),
          droppedForModel: Value(dropped > 0 && !budget.isAsksCap ? model.id : null),
          droppedForCapTokens: Value(dropped > 0 && budget.isAsksCap ? budget.tokens : null),
        ));
        final live = state.valueOrNull;
        if (live != null) state = AsyncData(live.copyWith(threads: await _db.getLibraryThreads(), picking: false));
      }

      // Step 2: the picked transcripts as one citable text.
      final parts = <(Recording, List<TranscriptSegment>)>[];
      for (final id in picks) {
        final rec = await _db.getRecording(id);
        final tr = rec == null ? null : await _db.getTranscriptForRecording(id);
        if (rec == null || tr == null) continue;
        parts.add((rec, await _db.getSegments(tr.id)));
      }
      final context = LibraryContext.build(parts);
      if (context.isEmpty) {
        throw const _LibraryProblem(
          'Recordings gone',
          'The recordings for this question are gone',
          'They were deleted or transcribed again. Tap New question to ask again.',
        );
      }

      final earlier = messages.where((m) => m.threadId == thread!.id).toList()..removeLast();
      final failed = unanswered(earlier, sending: false);
      final history = [
        for (final m in earlier)
          if (!failed.contains(m.id))
            {'role': m.role, 'content': m.content.isEmpty && m.stopped ? ChatViewModel.stoppedPlaceholder : m.content},
      ];
      final cache = settings.saveOnFollowUps && ApiPricing.supportsPromptCache(model.id);
      final prompt = LibraryAsk.systemPromptParts(
        context.text,
        today: today,
        scopeLabel: scope.label,
        lookedIn: picked ? parts.length : null,
        scopeCount: picked ? scopeCount : null,
        followUp: history.isNotEmpty,
        question: trimmed,
        cacheable: cache,
      );
      final system = prompt.text;

      final answer = await _answer.collect(
        () => _answer.open(
          chat,
          trimmed,
          '',
          history,
          model: model.id,
          keys: settings.providerKeys,
          system: system,
          cache: cache,
          systemStable: prompt.stable,
          onThinking: wait.add,
        ),
        estimateInputTokens: () {
          final historyChars = history.fold<int>(0, (s, m) => s + (m['content']?.length ?? 0));
          return ApiPricing.estimateTokens(system) + (historyChars / 4).round() + ApiPricing.estimateTokens(trimmed);
        },
        maxCitations: LibraryAsk.maxCitations,
        onFailedBilled: (failed) => failed.logUsage(_db, recordingId: null),
      );
      final sources = context.sourcesFor(answer.handles);
      cost += answer.cost;

      if (answer.isEmpty) {
        if (answer.inputReported) await answer.logUsage(_db, recordingId: null);
        // Step 1 is logged; its cost stays on the books, not on an answer.
        throw const _LibraryProblem(
            'Empty answer', 'The model returned no answer', 'Try again or pick another model.', ChatErrorFix.retry);
      }

      await _db.insertLibraryMessage(LibraryMessagesCompanion(
        id: Value(uuid.v4()),
        threadId: Value(thread.id),
        role: const Value('assistant'),
        content: Value(answer.text),
        model: Value(model.id),
        costUsd: Value(cost),
        sources: Value(LibrarySource.encodeList(sources)),
        stopped: Value(answer.stopped),
        lookedIn: Value(parts.length),
        createdAt: Value(DateTime.now()),
      ));
      if (answer.sent) await answer.logUsage(_db, recordingId: null);

      await _showSaved();
    } catch (e) {
      await _fail(e, model);
    } finally {
      work?.end();
    }
  }

  /// The answer is in the database: shows it, and the sending is over.
  Future<void> _showSaved() async {
    final updated = await _db.getLibraryMessages();
    final resolved = await _resolveSources(updated);
    final live = state.valueOrNull;
    if (live == null) return;
    state = AsyncData(live.copyWith(
      threads: await _db.getLibraryThreads(),
      messages: updated,
      sources: resolved.sources,
      speakerIndex: resolved.speakerIndex,
      isSending: false,
      picking: false,
      streamingText: () => null,
      wait: () => null,
      totalCost: _sumCost(updated),
    ));
  }

  /// A Stop while holo was choosing recordings: an empty "stopped" answer,
  /// as a stop before the first word. Nothing was picked, so the thread's
  /// next question picks. The service billed the prompt it was sent
  /// ([promptTokens], estimated; 0: it never went out).
  Future<void> _saveStoppedPick(String threadId, String model, {required int promptTokens}) async {
    final cost = promptTokens == 0
        ? 0.0
        : await UsageLogger.text(_db, UsageOp.chat,
            billedModel: model, inputTokens: promptTokens, outputTokens: 0, recordingId: null);
    await _db.insertLibraryMessage(LibraryMessagesCompanion(
      id: Value(const Uuid().v4()),
      threadId: Value(threadId),
      role: const Value('assistant'),
      content: const Value(''),
      model: Value(model),
      costUsd: Value(cost),
      stopped: const Value(true),
      createdAt: Value(DateTime.now()),
    ));
    await _showSaved();
  }

  /// The answer so far, while it streams ([AnswerStreamer.onText]).
  void _showStreaming(String text) {
    final live = state.valueOrNull;
    if (live != null) state = AsyncData(live.copyWith(streamingText: () => text));
  }
}

final libraryChatViewModelProvider =
    AsyncNotifierProvider<LibraryChatViewModel, LibraryChatState>(LibraryChatViewModel.new);
