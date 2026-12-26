import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/database/app_database.dart';
import '../../../core/motion/motion.dart';
import '../../../core/router/holo_routes.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/model_names.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/utils/transcript_context.dart';
import '../../../core/widgets/confirm_dialog.dart';
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/skeleton.dart';
import '../../settings/providers/custom_models_provider.dart';
import '../../settings/widgets/data_use_disclosure.dart' show ensureDataUseConsent;
import '../../transcription/providers/phone_ai_view.dart' show cloudLockProvider;
import '../../transcription/widgets/cloud_lock.dart' show cloudLockCard;
import '../../transcription/widgets/jump_to_end.dart';
import '../../transcription/widgets/transcript_states.dart';
import '../services/chat_service.dart';
import '../view_models/chat_view_model.dart';
import '../widgets/chat_bubbles.dart';
import '../widgets/chat_empty_state.dart';
import '../widgets/report_ai_tray.dart';
import '../widgets/citation_layout.dart';

/// `.tabpanel`: 16 dp top, 20 dp sides, as on the Summary and Transcript tabs.
const _panelSides = EdgeInsets.fromLTRB(HoloSpace.s5, HoloSpace.s4, HoloSpace.s5, 0);

/// The Chat tab of the recording page. History is kept (D-R5);
/// answers stream; finished answers carry numbered citations and a Sources
/// list. The composer is pinned by the page, not here.
class ChatTab extends ConsumerStatefulWidget {
  const ChatTab({
    super.key,
    required this.recordingId,
    required this.recordingTitle,
    required this.controller,
    required this.padding,
    required this.pinnedTop,
    required this.segments,
    required this.hasTranscript,
    required this.isTranscribing,
    required this.hasSummary,
    required this.onCite,
  });

  final String recordingId;
  final String recordingTitle;
  final ScrollController controller;
  final EdgeInsets padding;

  /// Where the page's pinned chrome (top bar, mini-player, tabs) ends, from
  /// the top of the tab: the "This chat" row sticks here.
  final double pinnedTop;
  final List<TranscriptSegment> segments;
  final bool hasTranscript;
  final bool isTranscribing;
  final bool hasSummary;
  final ValueChanged<CitedLine> onCite;

  @override
  ConsumerState<ChatTab> createState() => _ChatTabState();
}

class _ChatTabState extends ConsumerState<ChatTab> {
  int _shownCount = 0;
  bool _stickToEnd = true;
  bool _everBuilt = false;
  bool _wasStreaming = false;
  /// [ChatState.errorSeq] already toasted; null until the first build, which
  /// takes the current one (an old failure isn't toasted again on reopening).
  int? _lastErrorSeq;

  // Q1 #10: the suggestions of an empty chat sat under the composer.
  final GlobalKey _emptyKey = GlobalKey();
  bool _emptyRevealed = false;
  bool _userScrolled = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(ChatTab old) {
    super.didUpdateWidget(old);
    // The composer is measured after the first frame; keep the newest message
    // above it once the list's bottom padding grows.
    if (old.padding != widget.padding && _stickToEnd && _shownCount > 0) _jumpToEnd();
    // The composer is measured late too: redo the reveal while untouched.
    if (old.padding.bottom != widget.padding.bottom && _emptyRevealed && !_userScrolled && _shownCount == 0) {
      _revealEmpty();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onScroll);
    super.dispose();
  }

  void _onScroll() {
    if (!widget.controller.hasClients) return;
    final p = widget.controller.position;
    if (p.userScrollDirection != ScrollDirection.idle) {
      _stickToEnd = p.pixels >= p.maxScrollExtent - 80;
      _userScrolled = true;
    }
  }

  /// The list is lazy, so `maxScrollExtent` is an estimate until the last
  /// items have laid out: keep jumping (a few frames at most) until the end
  /// really is the end.
  void _jumpToEnd([int tries = 6]) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.controller.hasClients || !_stickToEnd) return;
      final p = widget.controller.position;
      if (p.pixels < p.maxScrollExtent) {
        widget.controller.jumpTo(p.maxScrollExtent);
        if (tries > 1) _jumpToEnd(tries - 1);
      }
    });
  }

  /// Scrolls just far enough that the whole empty state, suggestions
  /// included, sits above the composer. Never scrolls up.
  void _revealEmpty() {
    _emptyRevealed = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final box = _emptyKey.currentContext?.findRenderObject();
      final viewport = RenderAbstractViewport.maybeOf(box);
      if (!mounted || box == null || viewport == null || !widget.controller.hasClients) return;
      final p = widget.controller.position;
      final target = (viewport.getOffsetToReveal(box, 1).offset + widget.padding.bottom).clamp(p.minScrollExtent, p.maxScrollExtent);
      if (target <= p.pixels + .5) return;
      if (context.reduceMotion) {
        p.jumpTo(target);
      } else {
        p.animateTo(target, duration: HoloMotion.m, curve: HoloMotion.out);
      }
    });
  }

  /// Any scroll that comes to rest at the end pins the list again. A user
  /// drag already does (see [_onScroll]); this covers the jump button's glide,
  /// which moves the list without a user direction (D21).
  bool _onScrollEnd(ScrollEndNotification n) {
    final m = n.metrics;
    if (n.depth == 0 && m.axis == Axis.vertical && m.pixels >= m.maxScrollExtent - 80) _stickToEnd = true;
    return false;
  }

  Map<int, TranscriptSegment> get _byId => {for (final s in widget.segments) s.id: s};

  List<CitedLine> _sourcesFor(ChatMessage m, Map<int, TranscriptSegment> byId) {
    final ids = ChatViewModel.sourcesOf(m);
    final out = <CitedLine>[];
    for (var k = 0; k < ids.length; k++) {
      final seg = byId[ids[k]];
      if (seg == null) continue; // gone before merges moved citations: hide
      out.add(CitedLine(
        number: out.length + 1, // consecutive from 1, whatever is hidden
        segmentId: seg.id,
        orderIndex: seg.orderIndex,
        startMs: seg.startMs,
        speakerId: seg.speakerId,
        speaker: TranscriptContext.displayName(seg),
        text: seg.segmentText,
      ));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) => JumpToEnd(
        controller: widget.controller,
        // The list's bottom padding already clears the composer, the safe
        // area and the keyboard, so the button sits just above the composer.
        bottom: widget.padding.bottom,
        child: NotificationListener<ScrollEndNotification>(onNotification: _onScrollEnd, child: _list(context)),
      );

  Widget _list(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    if (!widget.hasTranscript) {
      return ListView(
        controller: widget.controller,
        padding: widget.padding.add(_panelSides),
        physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
        children: [TabWaitsForTranscript(transcribing: widget.isTranscribing)],
      );
    }

    // Transcribed, but not a word in it: nothing to ask about (Q3 #9), so
    // no suggestions; the composer is disabled with a hint by the page.
    if (widget.segments.isEmpty) {
      return ListView(
        controller: widget.controller,
        padding: widget.padding.add(_panelSides),
        physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
        children: const [
          NoSpeechCard(body: 'Nothing here to ask about. You can transcribe it again on the Transcript tab.'),
        ],
      );
    }

    final vmAsync = ref.watch(chatViewModelProvider(widget.recordingId));
    // 1.1.8: no cloud AI for chat: the lock card in place of
    // the suggestions, no Retry; past messages still show. Null in the
    // cloud (1.1.7).
    final lock = ref.watch(cloudLockProvider);
    return vmAsync.when(
      loading: () => ListView(
        controller: widget.controller,
        padding: widget.padding.add(_panelSides),
        children: const [
          SkeletonGroup(children: [SkeletonLine(widthFactor: .9), SkeletonLine(widthFactor: .6)]),
        ],
      ),
      error: (e, _) => ListView(
        controller: widget.controller,
        padding: widget.padding.add(_panelSides),
        children: [Text('Couldn’t open the chat: $e', style: t.secondary.copyWith(color: holo.danger))],
      ),
      data: (chat) {
        // Every failed send toasts, even with the same reason as the last one.
        _lastErrorSeq ??= chat.errorSeq;
        if (chat.error != null && chat.errorSeq != _lastErrorSeq) {
          _lastErrorSeq = chat.errorSeq;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            void open(SettingsPage page) => context.push(HoloRoutes.settingsPage(page));
            // The question that just failed: the latest one with no answer.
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
            showHoloToast(
              context,
              chat.errorTitle ?? chat.error!,
              kind: ToastKind.error,
              sub: chat.errorDetail,
              action: action,
            );
          });
        }

        final total = chat.messages.length + (chat.streamingText != null ? 1 : 0);
        final grew = total > _shownCount;
        // An empty chat opens unscrolled (player card in view).
        if (total > 0 && (!_everBuilt || (grew && _stickToEnd) || (chat.streamingText != null && _stickToEnd))) {
          _jumpToEnd();
        }
        // The answer just finished: its sources and footer appear at once
        // below the streamed text. If the reader was following the stream,
        // keep the answer's end above the composer (Q2 #3).
        final streaming = chat.streamingText != null;
        if (_wasStreaming && !streaming && _stickToEnd && total > 0) _jumpToEnd();
        _wasStreaming = streaming;
        final newFrom = _everBuilt ? _shownCount : total; // only messages added while open rise
        _shownCount = total;
        _everBuilt = true;

        if (chat.isEmpty) {
          if (!_emptyRevealed) _revealEmpty();
          final first = widget.segments.isEmpty ? null : TranscriptContext.displayName(widget.segments.first);
          return ListView(
            controller: widget.controller,
            padding: widget.padding.add(_panelSides),
            physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
            children: [
              if (lock != null)
                KeyedSubtree(key: _emptyKey, child: cloudLockCard(context, ref, lock, ask: true))
              else
              ChatEmptyState(
                key: _emptyKey,
                title: widget.recordingTitle,
                hasSummary: widget.hasSummary,
                suggestions: chatSuggestions(firstSpeaker: first),
                onPick: (q) async {
                  if (!await ensureDataUseConsent(context) || !mounted) return;
                  await ref.read(chatViewModelProvider(widget.recordingId).notifier).sendMessage(q);
                },
              ),
            ],
          );
        }

        _emptyRevealed = false; // after "Clear chat" the suggestions come back into view
        final byId = _byId;
        final unanswered = chat.unansweredIds;
        // "Transcribed again" lines: above a message, or below the last one
        // (and below an answer still streaming) when it is old.
        final breaks = chat.transcriptBreaks;
        final endBreak = breaks.containsKey(chat.messages.length);
        final speakerColors = orderedSpeakerColors(context, widget.segments);
        final header = '${chat.questionCount} question${chat.questionCount == 1 ? '' : 's'}'
            '${ApiPricing.costSoFarSuffix(chat.totalCost, unknown: chat.messages.any((m) => m.role == 'assistant' && ApiPricing.answerCostUnknown(m.model, m.costUsd)))}'
            ' · ${chat.selectedModel.displayName}';

        final pad = widget.padding + _panelSides;
        // The row's band over the pinned chrome: transparent, so the list
        // still shows under the glass tabs; it scrolls in with the row and,
        // once the row pins, holds it just under the tabs.
        final band = math.min(widget.pinnedTop, pad.top);
        return CustomScrollView(
          controller: widget.controller,
          physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
          slivers: [
            SliverToBoxAdapter(child: SizedBox(height: pad.top - band)),
            PinnedHeaderSliver(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [SizedBox(height: band), ChatBar(count: total, onNewChat: _askNewChat)],
              ),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(pad.left, HoloSpace.s3, pad.right, pad.bottom),
              sliver: SliverList.builder(
                itemCount: total + 1 + (endBreak ? 1 : 0),
                itemBuilder: (context, index) {
                  if (index == total + 1) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: HoloSpace.s4),
                      child: TranscribedAgainLine(date: breaks[chat.messages.length]),
                    );
                  }
                  if (index == 0) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: HoloSpace.s4),
                      child: Text.rich(HoloType.tabularDigits(header, t.caption), textAlign: TextAlign.center),
                    );
                  }
                  final i = index - 1;
                  Widget item;
                  if (i < chat.messages.length) {
                    final m = chat.messages[i];
                    item = m.role == 'user'
                        ? (unanswered.contains(m.id)
                            ? NotAnswered(
                                bubble: UserBubble(text: m.content),
                                onRetry: chat.isSending ? null : () => _retry(m),
                                showRetry: lock == null,
                              )
                            : UserBubble(text: m.content))
                        : AiAnswer(
                          speakerColors: speakerColors,
                            text: CitationParser.strip(m.content),
                            // An older transcript's lines are gone (and a restore
                            // renumbers them): no sources.
                            sources: chat.isOld(m) ? const [] : _sourcesFor(m, byId),
                            onCite: widget.onCite,
                            model: _modelLabel(m.model),
                            costUsd: m.costUsd,
                            costUnknown: ApiPricing.answerCostUnknown(m.model, m.costUsd),
                            stopped: m.stopped,
                            onReport: (origin) => showReportAiTray(
                              context,
                              text: CitationParser.strip(m.content),
                              modelId: m.model,
                              modelName: _modelLabel(m.model),
                              origin: origin,
                            ),
                          );
                  } else {
                    item = NotificationListener<SizeChangedLayoutNotification>(
                      // The thinking grows without a new chat state.
                      onNotification: (_) {
                        _jumpToEnd();
                        return true;
                      },
                      child: AiAnswer(
                        speakerColors: speakerColors,
                        text: chat.streamingText ?? '',
                        sources: const [],
                        onCite: widget.onCite,
                        streaming: true,
                        wait: chat.wait,
                      ),
                    );
                  }
                  if (i < chat.messages.length && breaks.containsKey(i)) {
                    item = Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TranscribedAgainLine(date: breaks[i]),
                        const SizedBox(height: HoloSpace.s4),
                        item,
                      ],
                    );
                  }
                  return Padding(
                    padding: const EdgeInsets.only(bottom: HoloSpace.s4),
                    child: RiseIn(key: ValueKey('rise-$i'), enabled: i >= newFrom, child: item),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  /// "New chat" (D22).
  Future<void> _askNewChat() => confirmClearChat(context, ref, widget.recordingId);

  /// Retry under a question that got no answer: asks it again in place.
  Future<void> _retry(ChatMessage question) async {
    if (!await ensureDataUseConsent(context) || !mounted) return;
    await ref.read(chatViewModelProvider(widget.recordingId).notifier).retry(question);
  }

  /// The answer's own model, by name, even when another model is selected
  /// now (Q3 #4).
  String _modelLabel(String id) {
    final vm = ref.read(chatViewModelProvider(widget.recordingId)).valueOrNull;
    if (vm != null && vm.selectedModel.id == id) return vm.selectedModel.displayName;
    return modelDisplayName(ref.read(allModelsProvider), id);
  }
}

/// Clears a recording's chat after asking (D22 "New chat", D30 wording; the
/// recording page ⋮ › Clear chat uses it too): confirm, clear, then a "Chat
/// cleared" toast whose Undo puts the same messages back. A reply still
/// streaming is stopped and saved first (its cost stays logged).
Future<void> confirmClearChat(BuildContext context, WidgetRef ref, String recordingId) async {
  final ok = await showConfirmDialog(
    context,
    title: 'Clear this chat?',
    message: 'This removes every question and answer here. The transcript and summary stay. Past costs stay in API usage.',
    confirmLabel: 'Clear chat',
    destructive: true,
    icon: HoloIcons.chat,
  );
  if (!ok || !context.mounted) return;
  final vm = ref.read(chatViewModelProvider(recordingId).notifier);
  final removed = await vm.clearHistory();
  if (!context.mounted || removed.isEmpty) return;
  showHoloToast(context, 'Chat cleared', kind: ToastKind.delete, undo: () => vm.restoreHistory(removed));
}

/// A question whose send failed: the bubble, then "Not answered · Retry"
/// under its end. The toast said why; this stays so it can be asked again.
/// No Retry while chat and Ask are locked (1.1.8, [showRetry] false).
class NotAnswered extends StatelessWidget {
  const NotAnswered({super.key, required this.bubble, required this.onRetry, this.showRetry = true});

  final Widget bubble;
  final VoidCallback? onRetry;
  final bool showRetry;

  @override
  Widget build(BuildContext context) {
    final t = context.holo.textStyles;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        bubble,
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Text('Not answered', style: t.caption),
            if (showRetry) HoloTextButton(label: 'Retry', onTap: onRetry),
          ],
        ),
      ],
    );
  }
}

/// "This chat · N messages" with "+ New chat" at the end.
/// Only built when the chat has messages. Sticky under
/// the tabs ([ChatTab.pinnedTop]); full width on the page colour so the
/// thread never shows through it. Public for the Help demo (D26).
class ChatBar extends StatelessWidget {
  const ChatBar({super.key, required this.count, required this.onNewChat});

  final int count;
  final VoidCallback onNewChat;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    return Container(
      color: holo.background,
      constraints: const BoxConstraints(minHeight: HoloSpace.touchTargetMin),
      // Text on the panel's 20 dp edge; the button's own 12 dp padding puts
      // its label there too (`padding: 0 s2 0 s5`).
      padding: const EdgeInsetsDirectional.only(start: HoloSpace.s5, end: HoloSpace.s2),
      child: Row(
        children: [
          Expanded(
            child: Text.rich(
              HoloType.tabularDigits('This chat · $count message${count == 1 ? '' : 's'}', t.secondary),
            ),
          ),
          const SizedBox(width: HoloSpace.s2),
          HoloTextButton(label: 'New chat', icon: HoloIcons.plus, onTap: onNewChat),
        ],
      ),
    );
  }
}
