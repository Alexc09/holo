// "Ask across recordings": one library chat made of threads. A thread is a
// question in a scope plus its follow-ups; its first answer decides which
// recordings it reads (step 1 of library_ask.dart, or all of them when the
// scope is small), and follow-ups read the same ones without picking again.
import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/config/provider_keys.dart';
import '../../../core/database/app_database.dart';
import '../../../core/services/usage_logger.dart';
import '../../../core/theme/holo_theme_ext.dart' show HoloTheme;
import '../../../core/utils/constants.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/utils/transcript_context.dart';
import '../../home/providers/recordings_provider.dart';
import '../../settings/providers/custom_models_provider.dart';
import '../../settings/providers/settings_provider.dart';
import '../../settings/widgets/data_use_disclosure.dart' show hasDataUseConsent;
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
  int get questionCount => messages.where((m) => m.role == 'user').length;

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
  StreamSubscription<String>? _subscription;
  Completer<void>? _done;
  bool _stopRequested = false;
  Future<void>? _inFlight;
  bool _picked = false;

  static int _errorCount = 0;

  @override
  Future<LibraryChatState> build() async {
    _db = ref.read(databaseProvider);
    ref.onDispose(() => _subscription?.cancel());
    // A deleted recording leaves the picks and its cards say so.
    final deletions = _db.deletedRecordings.listen((_) => _reload());
    ref.onDispose(deletions.cancel);
    _picked = false;
    ref.listen(settingsProvider, (_, next) {
      final s = next.valueOrNull;
      if (s != null && !_picked) _useDefault(s.defaultChatModel);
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

  /// Sends [text]: a follow-up in the active thread, else a new thread.
  Future<void> sendMessage(String text) {
    if (state.valueOrNull?.isSending == true) return Future.value();
    return _inFlight = _send(text);
  }

  /// Asks a question that got no answer again, in its own thread.
  Future<void> retry(LibraryMessage question) async {
    final current = state.valueOrNull;
    if (current == null || current.isSending) return;
    await _db.deleteLibraryMessage(question.id);
    state = AsyncData(current.copyWith(activeThreadId: () => question.threadId));
    await sendMessage(question.content);
  }

  void stop() {
    if (state.valueOrNull?.isSending != true) return;
    _stopRequested = true;
    _subscription?.cancel();
    _subscription = null;
    if (_done != null && !_done!.isCompleted) _done!.complete();
  }

  /// "Clear all" (with Undo): every thread and message goes; usage logs stay.
  Future<({List<LibraryThread> threads, List<LibraryMessage> messages})> clearAll() async {
    if (state.valueOrNull?.isSending == true) stop();
    try {
      await _inFlight;
    } catch (_) {}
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
      } catch (_) {}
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
    _subscription = null;
    _done = null;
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
      error: () => f.reason,
      errorTitle: () => f.title,
      errorDetail: () => f.detail,
      errorSeq: ++_errorCount,
      errorFix: () => f.fix,
    ));
  }

  Future<void> _logUsage(String model, int input, int output, {int cacheWrite = 0, int cacheRead = 0}) =>
      UsageLogger.text(_db, UsageOp.chat,
          billedModel: model,
          inputTokens: input,
          outputTokens: output,
          cacheWriteTokens: cacheWrite,
          cacheReadTokens: cacheRead,
          // Across recordings: no one recording (Usage shows "Across recordings").
          recordingId: null);

  Future<void> _send(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final current = state.valueOrNull;
    if (current == null || current.isSending) return;
    // Nothing leaves the phone without data-use consent (the screen asks
    // first; this is the backstop).
    if (!await hasDataUseConsent()) return;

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
    state = AsyncData((state.valueOrNull ?? current).copyWith(
      threads: await _db.getLibraryThreads(),
      messages: messages,
      isSending: true,
      picking: thread.recordingIds == null,
      streamingText: () => '',
      activeThreadId: () => thread!.id,
      error: () => null,
      errorTitle: () => null,
      errorDetail: () => null,
    ));

    _stopRequested = false;
    var cost = 0.0;
    final buffer = StringBuffer();
    int? usageInput;
    int? usageOutput;
    // Prompt-cache tokens ("Save on follow-up questions", Claude): written, read.
    var cacheWrite = 0, cacheRead = 0;
    var billedModel = model.id;

    try {
      final settings = await ref.read(settingsProvider.future);
      // Never send an id holo doesn't know, nor to a provider with no key.
      final provider = ChatService.providerOf(model.id);
      if (provider == null) throw ModelNotAvailableException(model.id);
      if (settings.apiKeyForModel(model.id, provider).isEmpty) throw MissingKeyException.forModel(model.id, provider);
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
        final tokens = scoped.fold<int>(
            0, (s, r) => s + LibraryAsk.transcriptTokens(r.transcript.fullText, lines[r.transcript.id] ?? 0));
        if (tokens < LibraryAsk.readAllUnderTokens) {
          picks = [for (final r in scoped) r.recording.id];
          picked = false;
        } else {
          final index = await LibraryAsk.buildIndex(_db, scoped, trimmed);
          final reply = await chat.sendMessage(
            LibraryAsk.pickPrompt(trimmed, index, today: today),
            '',
            const [],
            model: model.id,
            keys: settings.providerKeys,
          );
          final pickCost = UsageLogger.textCost(reply.billedModel, reply.inputTokens, reply.outputTokens);
          cost += pickCost;
          await _logUsage(reply.billedModel, reply.inputTokens, reply.outputTokens);
          var numbers = LibraryAsk.parsePicks(reply.text, index.length);
          if (numbers == null || numbers.isEmpty) numbers = LibraryAsk.fallbackPicks(index);
          final byNumber = {for (final e in index) e.number: e.recording.id};
          picks = [for (final n in numbers) byNumber[n]!];
          picked = true;
        }
        await _db.updateLibraryThread(LibraryThreadsCompanion(
          id: Value(thread.id),
          recordingIds: Value(AppDatabase.encodeIdList(picks)),
          scopeCount: Value(scopeCount),
          picked: Value(picked),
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

      final done = Completer<void>();
      _done = done;
      final sent = !_stopRequested;
      if (!sent) {
        done.complete();
      } else {
        final stream = chat.sendMessageStream(
          trimmed,
          '',
          history,
          model: model.id,
          keys: settings.providerKeys,
          system: system,
          onUsage: (i, o) {
            usageInput = i;
            usageOutput = o;
          },
          onBilledModel: (id) => billedModel = id,
          cache: cache,
          systemStable: prompt.stable,
          onCacheUsage: (written, read) {
            cacheWrite = written;
            cacheRead = read;
          },
        );
        _subscription = stream.listen(
          (chunk) {
            buffer.write(chunk);
            final live = state.valueOrNull;
            if (live != null) state = AsyncData(live.copyWith(streamingText: () => _liveText(buffer.toString())));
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
      final parsed = CitationParser.parse(raw, max: LibraryAsk.maxCitations);
      final sources = context.sourcesFor(parsed.handles);
      final historyChars = history.fold<int>(0, (s, m) => s + (m['content']?.length ?? 0));
      final inputTokens = (usageInput ?? 0) > 0
          ? usageInput!
          : ApiPricing.estimateTokens(system) + (historyChars / 4).round() + ApiPricing.estimateTokens(trimmed);
      final outputTokens = (usageOutput ?? 0) > 0 ? usageOutput! : ApiPricing.estimateTokens(raw);
      final answerCost = sent
          ? UsageLogger.textCost(billedModel, inputTokens, outputTokens,
              cacheWriteTokens: cacheWrite, cacheReadTokens: cacheRead)
          : 0.0;
      cost += answerCost;

      if (sent && !stopped && parsed.text.trim().isEmpty) {
        if ((usageInput ?? 0) > 0) {
          await _logUsage(billedModel, inputTokens, outputTokens, cacheWrite: cacheWrite, cacheRead: cacheRead);
        }
        // Step 1 is logged; its cost stays on the books, not on an answer.
        throw const _LibraryProblem(
            'Empty answer', 'The model returned no answer', 'Try again or pick another model.', ChatErrorFix.retry);
      }

      await _db.insertLibraryMessage(LibraryMessagesCompanion(
        id: Value(uuid.v4()),
        threadId: Value(thread.id),
        role: const Value('assistant'),
        content: Value(parsed.text),
        model: Value(model.id),
        costUsd: Value(cost),
        sources: Value(LibrarySource.encodeList(sources)),
        stopped: Value(stopped),
        lookedIn: Value(parts.length),
        createdAt: Value(DateTime.now()),
      ));
      if (sent) await _logUsage(billedModel, inputTokens, outputTokens, cacheWrite: cacheWrite, cacheRead: cacheRead);

      final updated = await _db.getLibraryMessages();
      final resolved = await _resolveSources(updated);
      final live = state.valueOrNull;
      if (live != null) {
        state = AsyncData(live.copyWith(
          threads: await _db.getLibraryThreads(),
          messages: updated,
          sources: resolved.sources,
          speakerIndex: resolved.speakerIndex,
          isSending: false,
          picking: false,
          streamingText: () => null,
          totalCost: _sumCost(updated),
        ));
      }
    } catch (e) {
      await _fail(e, model);
    }
  }

  static final _danglingCitation = RegExp(r'[\[(]\s*#?[\d\s,:#]{0,14}$');

  static String _liveText(String buffer) => CitationParser.strip(buffer.replaceFirst(_danglingCitation, ''));
}

final libraryChatViewModelProvider =
    AsyncNotifierProvider<LibraryChatViewModel, LibraryChatState>(LibraryChatViewModel.new);
