import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/database/app_database.dart';
import '../../../core/motion/motion.dart';
import '../../../core/router/holo_routes.dart';
import '../../../core/services/network_status.dart' show connectivitySourceProvider;
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/model_names.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/widgets/confirm_dialog.dart';
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/holo_screen_background.dart';
import '../../../core/widgets/rich_select.dart' show aboutCostSentence;
import '../../../core/widgets/skeleton.dart';
import '../../../core/widgets/toast_host.dart' show ToastAnchor;
import '../../home/providers/recordings_provider.dart';
import '../../home/widgets/holo_context_sheet.dart';
import '../../home/widgets/home_empty_state.dart' show SmallEmptyState;
import '../../home/widgets/home_formatting.dart' show formatDay, formatDuration, plural;
import '../../library/services/folder_service.dart' show folderProvider;
import '../../settings/providers/custom_models_provider.dart';
import '../../settings/providers/settings_provider.dart' show settingsProvider;
import '../../settings/widgets/data_use_disclosure.dart' show ensureDataUseConsent;
import '../../transcription/providers/phone_ai_view.dart' show cloudLockProvider;
import '../../transcription/widgets/cloud_lock.dart' show cloudLockCard;
import '../../transcription/widgets/jump_to_end.dart';
import '../providers/chat_drafts_provider.dart';
import '../providers/gist_backfill_provider.dart';
import '../services/chat_service.dart';
import '../services/library_ask.dart';
import '../view_models/chat_view_model.dart' show ChatErrorFix;
import '../view_models/library_chat_view_model.dart';
import '../widgets/chat_bubbles.dart';
import '../widgets/chat_composer.dart';
import '../widgets/citation_layout.dart';
import '../widgets/ask_bars.dart';
import '../widgets/report_ai_tray.dart';
import 'chat_screen.dart' show NotAnswered;

/// Characters a question in [scope] sends at most, for the model menu's
/// estimate: the whole scope, capped where holo starts picking recordings.
final _scopeCharsProvider = FutureProvider.autoDispose.family<int, String>((ref, encoded) async {
  final db = ref.watch(databaseProvider);
  final scoped = await resolveLibraryScopeIds(db, LibraryScope.decode(encoded), now: ref.read(clockProvider)());
  final chars = scoped.fold<int>(0, (s, r) => s + r.chars);
  return math.min(chars, LibraryAsk.readAllUnderTokens * 4);
});

/// How many recordings a question in [scope] would consider: the same rule
/// Ask uses ([resolveLibraryScope]: transcribed, with transcript text).
/// Live: counts again when recordings, transcripts or tags change.
final _scopeCountProvider = FutureProvider.autoDispose.family<int, String>((ref, encoded) async {
  ref.watch(recordingsWithTranscriptProvider);
  ref.watch(tagCountsProvider);
  final db = ref.watch(databaseProvider);
  final scoped = await resolveLibraryScopeIds(db, LibraryScope.decode(encoded), now: ref.read(clockProvider)());
  return scoped.length;
});

/// The Ask screen's Tag ▾ counts: per tag, the recordings [encoded] (the
/// scope without its tag) would add, so they match the line under the
/// chips. Live like [_scopeCountProvider].
final _scopeTagCountsProvider = FutureProvider.autoDispose.family<Map<String, int>, String>((ref, encoded) async {
  ref.watch(recordingsWithTranscriptProvider);
  ref.watch(tagCountsProvider);
  final db = ref.watch(databaseProvider);
  return libraryTagCounts(db, LibraryScope.decode(encoded), now: ref.read(clockProvider)());
});

/// "Ask across recordings" (`/ask`), made of threads, on three pages: the
/// clean New question page (Look in chips, what it searches, Past
/// questions), one conversation (pinned: what it read; follow-ups read the
/// same recordings), and Past questions (`?view=past`, search's "Your
/// questions across recordings"). A question from search's Ask row is sent
/// at once as a new question in the scope picked there.
class LibraryChatScreen extends ConsumerStatefulWidget {
  const LibraryChatScreen({super.key, this.ask, this.scope, this.send = false, this.past = false});

  /// Opens on Past questions.
  final bool past;

  /// A question to put into the composer as a new question.
  final String? ask;

  /// Send [ask] at once with the page's model (search's "Ask holo: …"),
  /// once per opening. When it can't go, it waits in the composer instead.
  final bool send;

  /// Where it looks: a [LibraryScope.encode]; null keeps the last one.
  final String? scope;

  @override
  ConsumerState<LibraryChatScreen> createState() => _LibraryChatScreenState();
}

class _LibraryChatScreenState extends ConsumerState<LibraryChatScreen> {
  final _scroll = ScrollController();
  final _composerFocus = FocusNode();
  String? _ask;

  /// Search's Folder / Tag / Speaker filters; its speaker stays offered as
  /// a chip.
  LibraryScope? _filters;

  /// Counts chip picks, so the coverage line is read out after one.
  int _chipPicks = 0;

  /// Past questions is showing; [_pastFromRoute]: the screen opened on it.
  bool _past = false;
  bool _pastFromRoute = false;

  /// The conversation was opened from Past questions (Back returns there).
  bool _threadFromPast = false;

  /// Past questions' selection mode (hold a row, or ⋮ › Select questions):
  /// the selected thread ids.
  bool _selecting = false;
  final Set<String> _selected = {};
  String? _shownThread;

  /// The last Tag ▾ counts, kept while a new scope is counted.
  Map<String, int> _tagCounts = const {};
  int? _lastErrorSeq;
  int _shownCount = 0;
  bool _stickToEnd = true;
  bool _everBuilt = false;

  @override
  void initState() {
    super.initState();
    // Sent at once: the composer stays empty unless it can't go.
    _ask = widget.send ? null : widget.ask;
    final scope = widget.scope == null ? null : LibraryScope.decode(widget.scope!);
    if (scope != null && scope.kind == LibraryScopeKind.filters && !scope.isAll) _filters = scope;
    _scroll.addListener(_onScroll);
    _past = _pastFromRoute = widget.past;
    // Opening always lands on a clean page (or Past questions), never on the
    // last conversation; a reply still streaming keeps its thread.
    ref.read(libraryChatViewModelProvider.future).then((s) {
      if (!mounted || (s.isSending && widget.ask == null && scope == null)) return;
      ref.read(libraryChatViewModelProvider.notifier).startNewQuestion(scope);
      final q = widget.ask?.trim() ?? '';
      if (widget.send && q.isNotEmpty) _autoSend(q);
    });
  }

  /// Search's "Ask holo: “…”": sends [text] once, as Send would. What would
  /// stop it (an answer still coming, no key for the model, nothing to read
  /// in the scope, no network) leaves it in the composer with the reason,
  /// for Send. Nothing is saved until it goes.
  Future<void> _autoSend(String text) async {
    void keep([String? title, String? sub, ToastAction? action]) {
      if (!mounted) return;
      setState(() => _ask = text);
      if (title != null) showHoloToast(context, title, kind: ToastKind.error, sub: sub, action: action);
    }

    final chat = ref.read(libraryChatViewModelProvider).valueOrNull;
    if (chat == null) return keep();
    if (chat.isSending) return keep('holo is still answering', 'Tap Send when that answer is done.');
    final provider = ChatService.providerOf(chat.selectedModel.id);
    if (provider == null) return keep('This model isn’t available any more', 'Pick another model, then tap Send.');
    final settings = await ref.read(settingsProvider.future);
    if (!mounted) return;
    if (settings.apiKeyForModel(chat.selectedModel.id, provider).isEmpty) {
      if (provider.perModelKey) {
        return keep('No key for ${chat.selectedModel.displayName} yet', 'Add it in Settings › Custom models, then tap Send.',
            ToastAction('Add key', () => context.push(HoloRoutes.settingsPage(SettingsPage.custom))));
      }
      return keep('No ${provider.label} key yet', 'Add one in Settings › API keys, then tap Send.',
          ToastAction('Add key', () => context.push(HoloRoutes.settingsPage(SettingsPage.keys))));
    }
    final scoped = await resolveLibraryScopeIds(ref.read(databaseProvider), chat.scope, now: ref.read(clockProvider)());
    // The line under the chips says why, and Send stays off.
    if (scoped.isEmpty) return keep();
    if (!await ref.read(connectivitySourceProvider).isOnline()) {
      return keep('No connection', 'Check your connection, then tap Send.');
    }
    if (mounted) await _send(text);
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _composerFocus.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    if (p.userScrollDirection != ScrollDirection.idle) _stickToEnd = p.pixels >= p.maxScrollExtent - 80;
  }

  void _jumpToEnd([int tries = 6]) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || !_stickToEnd) return;
      final p = _scroll.position;
      if (p.pixels < p.maxScrollExtent) {
        _scroll.jumpTo(p.maxScrollExtent);
        if (tries > 1) _jumpToEnd(tries - 1);
      }
    });
  }

  LibraryChatViewModel get _vm => ref.read(libraryChatViewModelProvider.notifier);

  Future<void> _send(String text) async {
    setState(() => _ask = null);
    if (!await ensureDataUseConsent(context)) {
      // Declined: nothing sent; the question goes back in the field.
      if (mounted) setState(() => _ask = text);
      return;
    }
    if (!mounted) return;
    _stickToEnd = true;
    await _vm.sendMessage(text);
  }

  Future<void> _retry(LibraryMessage question) async {
    if (!await ensureDataUseConsent(context) || !mounted) return;
    await _vm.retry(question);
  }

  Future<void> _clearAll() async {
    final ok = await showConfirmDialog(
      context,
      title: 'Clear all questions?',
      message: 'This removes every question and answer asked across recordings. Your recordings stay. '
          'Past costs stay in API usage.',
      confirmLabel: 'Clear all',
      destructive: true,
      icon: HoloIcons.chat,
    );
    if (!ok || !mounted) return;
    _exitSelection();
    final removed = await _vm.clearAll();
    if (!mounted || removed.messages.isEmpty) return;
    showHoloToast(context, 'Questions cleared', kind: ToastKind.delete, undo: () => _vm.restoreAll(removed));
  }

  /// Past questions' ⋮: Select questions, Clear all.
  Future<void> _showPastMenu() => showHoloContextSheet(context, title: 'Past questions', items: [
        ContextSheetItem(
          icon: HoloIcons.select,
          label: 'Select questions',
          sub: 'Or press and hold any question',
          onTap: _enterSelection,
        ),
        ContextSheetItem(icon: HoloIcons.trash, label: 'Clear all', danger: true, onTap: _clearAll),
      ]);

  void _enterSelection([String? id]) => setState(() {
        _selecting = true;
        if (id != null) _selected.add(id);
      });

  void _exitSelection() {
    if (!_selecting && _selected.isEmpty) return;
    setState(() {
      _selecting = false;
      _selected.clear();
    });
  }

  void _toggleSelected(String id) => setState(() {
        if (!_selected.remove(id)) _selected.add(id);
      });

  /// Deletes the selected conversations; the toast's Undo puts them back
  /// as they were.
  Future<void> _deleteSelected() async {
    final ids = {..._selected};
    if (ids.isEmpty) return;
    _exitSelection();
    final removed = await _vm.deleteThreads(ids);
    if (!mounted || removed.threads.isEmpty) return;
    showHoloToast(context, 'Deleted ${plural(removed.threads.length, 'question')}',
        kind: ToastKind.delete, undo: () => _vm.restoreAll(removed));
  }

  void _openSource(CitedLine c) {
    final id = c.recordingId;
    if (id == null || c.deleted) return;
    context.push(HoloRoutes.transcript(id, segment: c.orderIndex));
  }

  String _modelLabel(LibraryChatState chat, String id) =>
      chat.selectedModel.id == id ? chat.selectedModel.displayName : modelDisplayName(ref.read(allModelsProvider), id);

  void _toastError(LibraryChatState chat) {
    _lastErrorSeq ??= chat.errorSeq;
    if (chat.error == null || chat.errorSeq == _lastErrorSeq) return;
    _lastErrorSeq = chat.errorSeq;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      void open(SettingsPage page) => context.push(HoloRoutes.settingsPage(page));
      final unanswered = chat.unansweredIds;
      final failed = chat.messages.reversed.where((m) => unanswered.contains(m.id)).firstOrNull;
      final action = switch (chat.errorFix) {
        ChatErrorFix.addKey => ToastAction('Add key', () => open(SettingsPage.keys)),
        ChatErrorFix.fixKey => ToastAction('Fix key', () => open(SettingsPage.keys)),
        ChatErrorFix.customModels => ToastAction('Custom models', () => open(SettingsPage.custom)),
        ChatErrorFix.retry =>
          failed == null || ref.read(cloudLockProvider) != null ? null : ToastAction('Retry', () => _retry(failed)),
        null => null,
      };
      showHoloToast(context, chat.errorTitle ?? chat.error!, kind: ToastKind.error, sub: chat.errorDetail, action: action);
    });
  }

  /// "Prepare older recordings": the cost first, then the run.
  Future<void> _prepare(GistBackfillInfo info) async {
    final name = modelDisplayName(ref.read(allModelsProvider), info.model);
    final n = info.count;
    final ok = await showConfirmDialog(
      context,
      title: 'Prepare $n older recording${n == 1 ? '' : 's'}?',
      message: 'holo sends ${n == 1 ? 'its transcript' : 'each transcript'} to $name once and saves a one-line gist, '
          'so it can pick the right recordings when you ask. '
          '${ApiPricing.costUnknown(info.model) ? 'Its cost is unknown: no prices were entered for $name' : aboutCostSentence(info.cost, 'in total')}. '
          'It runs in the background, and the cost shows in API usage.',
      confirmLabel: 'Prepare',
      icon: HoloIcons.chat,
    );
    if (!ok || !mounted || !await ensureDataUseConsent(context)) return;
    await ref.read(gistBackfillProvider.notifier).start();
  }

  void _onBackfill(GistBackfillState? before, GistBackfillState now) {
    if (!mounted || before == now) return;
    if (now.error != null && before?.error != now.error) {
      final keys = now.error!.startsWith('Add your');
      showHoloToast(
        context,
        now.error!,
        kind: ToastKind.error,
        action: ToastAction(keys ? 'Add key' : 'Models',
            () => context.push(HoloRoutes.settingsPage(keys ? SettingsPage.keys : SettingsPage.models))),
      );
    } else if (now.isDone && before?.isRunning == true) {
      final all = now.failed == 0;
      showHoloToast(
        context,
        all
            ? 'Prepared ${now.completed} recording${now.completed == 1 ? '' : 's'}'
            : 'Prepared ${now.completed} of ${now.total} recordings',
        kind: all ? ToastKind.success : ToastKind.error,
        sub: all ? null : now.failureDetail,
      );
    }
  }

  /// Which page shows: Past questions, a conversation (the active thread),
  /// or the clean New question page.
  _AskView _view(LibraryChatState? chat) {
    if (_past) return _AskView.past;
    return chat?.threadById(chat.activeThreadId) != null ? _AskView.thread : _AskView.ask;
  }

  /// Back leaves the screen, except from a conversation opened from Past
  /// questions (back to the list) and from the list opened here (back to the
  /// New question page).
  bool _canPop(_AskView v) => switch (v) {
        _AskView.ask => true,
        _AskView.past => _pastFromRoute,
        _AskView.thread => !_threadFromPast,
      };

  void _back(_AskView v) {
    if (v == _AskView.thread) {
      _vm.startNewQuestion();
      setState(() {
        _threadFromPast = false;
        _past = true;
      });
    } else if (v == _AskView.past) {
      setState(() => _past = false);
    }
  }

  /// "New question": always the clean page; it searches again.
  void _newQuestion() {
    _vm.startNewQuestion();
    setState(() {
      _past = false;
      _threadFromPast = false;
    });
  }

  void _openThread(String id) {
    _vm.followUp(id);
    setState(() {
      _past = false;
      _threadFromPast = true;
    });
  }

  /// Threads with a question, newest first: the thread, its first question
  /// and how many questions it has.
  static List<({LibraryThread thread, String question, int questions})> _pastThreads(LibraryChatState chat) => [
        for (final th in chat.threads.reversed)
          if (chat.messages.where((m) => m.threadId == th.id && m.role == 'user').toList() case final qs when qs.isNotEmpty)
            (thread: th, question: qs.first.content, questions: qs.length),
      ];

  /// The pinned line's sheet: the titles of the recordings the conversation
  /// read; each opens its recording.
  Future<void> _showRead(LibraryThread thread) async {
    final db = ref.read(databaseProvider);
    final recs = <Recording>[];
    for (final id in AppDatabase.decodeIdList(thread.recordingIds)) {
      final r = await db.getRecording(id);
      if (r != null) recs.add(r);
    }
    if (!mounted) return;
    await showHoloContextSheet(
      context,
      title: 'Recordings it read',
      items: [
        for (final r in recs)
          ContextSheetItem(
            icon: HoloIcons.mic,
            label: r.title.trim().isEmpty ? 'Untitled' : r.title,
            sub: '${formatDay(r.createdAt)} · ${formatDuration(r.durationMs)}',
            onTap: () => context.push(HoloRoutes.transcript(r.id)),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(gistBackfillProvider, _onBackfill);
    final media = MediaQuery.of(context);
    final chat = ref.watch(libraryChatViewModelProvider).valueOrNull;
    final view = _view(chat);
    final thread = view == _AskView.thread ? chat!.threadById(chat.activeThreadId) : null;
    final scope = thread != null ? LibraryScope.decode(thread.scope) : (chat?.scope ?? const LibraryScope.all());
    final chars = ref.watch(_scopeCharsProvider(scope.encode())).valueOrNull ?? 0;
    // Live: what a new question (or a conversation before its first answer)
    // would search.
    final count = view == _AskView.past ? null : ref.watch(_scopeCountProvider(scope.encode())).valueOrNull;
    if (chat != null && view == _AskView.ask) {
      final tags = ref.watch(_scopeTagCountsProvider(chat.scope.withFilters(tag: null).encode())).valueOrNull;
      if (tags != null) _tagCounts = tags;
    }
    if (chat != null) _toastError(chat);
    // Selecting lives on Past questions only; Back leaves it first.
    final selecting = _selecting && view == _AskView.past;
    final canPop = !selecting && _canPop(view);

    return PopScope(
      canPop: canPop,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        selecting ? _exitSelection() : _back(view);
      },
      child: HoloScreenBackground(
        child: Material(
          type: MaterialType.transparency,
          child: Padding(
            padding: EdgeInsets.only(top: media.padding.top),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (selecting)
                  AskSelectBar(count: _selected.length, onClose: _exitSelection, onDelete: _deleteSelected)
                else
                  AskTopBar(
                    title: view == _AskView.past ? 'Past questions' : 'Ask across recordings',
                    onBack: canPop ? null : () => _back(view),
                    onMenu: view == _AskView.past && chat != null && chat.messages.isNotEmpty ? _showPastMenu : null,
                  ),
                if (chat != null && view == _AskView.ask)
                  AskScopeBar(
                    folders: ref.watch(folderProvider.select((s) => s.folders)),
                    tagCounts: _tagCounts,
                    speaker: _filters?.speaker,
                    selected: chat.scope,
                    count: count,
                    chipPicks: _chipPicks,
                    onSelect: (s) {
                      setState(() => _chipPicks++);
                      _vm.startNewQuestion(s);
                    },
                  ),
                if (thread != null)
                  AskReadBar(
                    thread: thread,
                    scope: scope,
                    count: count,
                    onShow: thread.recordingIds == null ? null : () => _showRead(thread),
                    onNewQuestion: _newQuestion,
                  ),
                Expanded(
                  child: chat == null
                      ? _askBody(context, null)
                      : switch (view) {
                          _AskView.past => _pastBody(context, chat, selecting),
                          _AskView.thread => _threadBody(context, chat, thread!),
                          _AskView.ask => _askBody(context, chat),
                        },
                ),
                if (view != _AskView.past)
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                        HoloSpace.s3, HoloSpace.s2, HoloSpace.s3, media.viewInsets.bottom + media.padding.bottom + HoloSpace.s3),
                    child: ToastAnchor(
                      child: ChatComposer(
                        isSending: chat?.isSending ?? false,
                        enabled: chat != null,
                        disabledHint: 'Opening…',
                        cloudLock: ref.watch(cloudLockProvider),
                        hint: thread != null ? 'Ask a follow-up' : scope.askHint,
                        estimateWhat: 'per question across these recordings',
                        focusNode: _composerFocus,
                        initialText: _ask,
                        draftKey: ChatDrafts.libraryKey,
                        transcriptChars: chars,
                        model: chat?.selectedModel,
                        onModelChanged: _vm.selectModel,
                        canSend: view != _AskView.ask || count != 0,
                        onSend: _send,
                        onStop: _vm.stop,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static const _sides = EdgeInsets.symmetric(horizontal: HoloSpace.s5);

  /// The clean New question page: Past questions (N), what it does, and
  /// Prepare older recordings when it helps. No earlier messages. While
  /// loading (any page), a skeleton.
  Widget _askBody(BuildContext context, LibraryChatState? chat) {
    if (chat == null) {
      return ListView(
        padding: _sides.copyWith(top: HoloSpace.s4),
        children: const [SkeletonGroup(children: [SkeletonLine(widthFactor: .9), SkeletonLine(widthFactor: .6)])],
      );
    }
    final past = _pastThreads(chat).length;
    // 1.1.8: no cloud AI for Ask (HANDOFF 6.13): the lock card in place of
    // the intro and Prepare older recordings; past questions still open.
    final lock = ref.watch(cloudLockProvider);
    if (lock != null) {
      return ListView(
        padding: _sides.copyWith(top: HoloSpace.s2),
        children: [
          if (past > 0) AskPastEntry(count: past, onTap: () => setState(() => _past = true)),
          Padding(
            padding: const EdgeInsets.only(top: HoloSpace.s4),
            child: cloudLockCard(context, ref, lock, ask: true),
          ),
        ],
      );
    }
    return ListView(
      padding: _sides.copyWith(top: HoloSpace.s2),
      children: [
        if (past > 0) AskPastEntry(count: past, onTap: () => setState(() => _past = true)),
        const SmallEmptyState(
          title: 'Ask across your recordings',
          body: 'A new question searches again, so new recordings are included. '
              'Follow-ups stick to the recordings the first answer read.',
        ),
        AskPrepareCard(onPrepare: _prepare),
      ],
    );
  }

  /// Past questions: each earlier conversation, newest first; tapping one
  /// opens it, holding one starts selecting (then a tap toggles).
  Widget _pastBody(BuildContext context, LibraryChatState chat, bool selecting) {
    final t = context.holo.textStyles;
    final items = _pastThreads(chat);
    if (items.isEmpty) {
      return ListView(
        padding: _sides,
        children: const [
          SmallEmptyState(title: 'No past questions yet', body: 'Questions you ask across recordings show here.'),
        ],
      );
    }
    final now = ref.read(clockProvider)();
    final header = '${chat.questionCount} question${chat.questionCount == 1 ? '' : 's'}'
        '${ApiPricing.costSoFarSuffix(chat.totalCost, unknown: chat.messages.any((m) => m.role == 'assistant' && ApiPricing.answerCostUnknown(m.model, m.costUsd)))}';
    return ListView(
      padding: _sides.copyWith(top: HoloSpace.s2, bottom: HoloSpace.s4),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: HoloSpace.s3),
          child: Text.rich(HoloType.tabularDigits(header, t.caption), textAlign: TextAlign.center),
        ),
        for (final p in items)
          Padding(
            padding: const EdgeInsets.only(bottom: HoloSpace.s2),
            child: AskPastRow(
              question: p.question,
              sub: [
                LibraryScope.decode(p.thread.scope).label,
                formatDay(p.thread.createdAt, now: now),
                if (p.questions > 1) '${p.questions} questions',
              ].join(' · '),
              selecting: selecting,
              selected: _selected.contains(p.thread.id),
              onTap: selecting ? () => _toggleSelected(p.thread.id) : () => _openThread(p.thread.id),
              onLongPress: selecting
                  ? null
                  : () {
                      HoloHaptics.light();
                      _enterSelection(p.thread.id);
                    },
            ),
          ),
      ],
    );
  }

  /// One conversation: its questions and answers only.
  Widget _threadBody(BuildContext context, LibraryChatState chat, LibraryThread thread) {
    // 1.1.8: no Retry while Ask is locked.
    final locked = ref.watch(cloudLockProvider) != null;
    final h = context.holo;
    final t = h.textStyles;
    if (_shownThread != thread.id) {
      _shownThread = thread.id;
      _everBuilt = false;
      _shownCount = 0;
      _stickToEnd = true;
    }
    final messages = chat.messages.where((m) => m.threadId == thread.id).toList();
    final streaming = chat.streamingText != null;
    final total = messages.length + (streaming ? 1 : 0);
    if (!_everBuilt || (total > _shownCount && _stickToEnd) || (streaming && _stickToEnd)) _jumpToEnd();
    final newFrom = _everBuilt ? _shownCount : total;
    _shownCount = total;
    _everBuilt = true;

    final unanswered = chat.unansweredIds;
    final colors = {for (final e in chat.speakerIndex.entries) e.key: h.speakerColorAt(e.value)};
    final items = <Widget>[];
    for (var i = 0; i < total; i++) {
      final m = i < messages.length ? messages[i] : null;
      final Widget item;
      if (m == null) {
        item = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (chat.picking)
              Padding(
                padding: const EdgeInsets.only(bottom: HoloSpace.s2),
                child: Semantics(liveRegion: true, child: Text('Choosing which recordings to read…', style: t.caption)),
              ),
            AiAnswer(speakerColors: colors, text: chat.streamingText ?? '', sources: const [], onCite: _openSource, streaming: true),
          ],
        );
      } else if (m.role == 'user') {
        item = unanswered.contains(m.id)
            ? NotAnswered(
                bubble: UserBubble(text: m.content),
                onRetry: chat.isSending ? null : () => _retry(m),
                showRetry: !locked,
              )
            : UserBubble(text: m.content);
      } else {
        final text = CitationParser.strip(m.content);
        // No "Looked in" note: the pinned line over the conversation says
        // what it read, for every answer.
        item = AiAnswer(
          speakerColors: colors,
          text: text,
          sources: chat.sources[m.id] ?? const [],
          onCite: _openSource,
          model: _modelLabel(chat, m.model),
          costUsd: m.costUsd,
          costUnknown: ApiPricing.answerCostUnknown(m.model, m.costUsd),
          stopped: m.stopped,
          onReport: (origin) => showReportAiTray(
            context,
            text: text,
            modelId: m.model,
            modelName: _modelLabel(chat, m.model),
            origin: origin,
          ),
        );
      }
      items.add(Padding(
        padding: const EdgeInsets.only(bottom: HoloSpace.s4),
        child: RiseIn(key: ValueKey('rise-$i'), enabled: i >= newFrom, child: item),
      ));
    }

    return JumpToEnd(
      controller: _scroll,
      bottom: HoloSpace.s3,
      child: ListView(
        controller: _scroll,
        padding: _sides.copyWith(top: HoloSpace.s3, bottom: HoloSpace.s4),
        physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
        children: items,
      ),
    );
  }
}

enum _AskView { ask, thread, past }
