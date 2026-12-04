// The Ask across recordings screen's New question and Past questions pages
// and its Recordings it read sheet (library_chat_screen.dart keeps the
// conversation page and the state they share).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/database/app_database.dart';
import '../../../core/motion/motion.dart';
import '../../../core/router/holo_routes.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/model_names.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/skeleton.dart';
import '../../home/providers/recordings_provider.dart';
import '../../home/widgets/holo_context_sheet.dart';
import '../../home/widgets/home_empty_state.dart' show SmallEmptyState;
import '../../home/widgets/home_formatting.dart' show formatDay, formatDuration, plural;
import '../../settings/providers/custom_models_provider.dart';
import '../../transcription/providers/phone_ai_view.dart' show cloudLockProvider;
import '../../transcription/widgets/cloud_lock.dart' show cloudLockCard;
import '../providers/gist_backfill_provider.dart';
import '../services/library_ask.dart';
import '../view_models/library_chat_view_model.dart';
import 'ask_bars.dart';

/// The Ask pages' sides.
const askPageSides = EdgeInsets.symmetric(horizontal: HoloSpace.s5);

/// Threads with a question, newest first: the thread, its first question
/// and how many questions it has.
List<({LibraryThread thread, String question, int questions})> askPastThreads(LibraryChatState chat) => [
      for (final th in chat.threads.reversed)
        if (chat.messages.where((m) => m.threadId == th.id && m.role == 'user').toList() case final qs when qs.isNotEmpty)
          (thread: th, question: qs.first.content, questions: qs.length),
    ];

/// The clean New question page: Past questions (N), what it does, and
/// Prepare older recordings when it helps. No earlier messages. While
/// loading (any page, [chat] null), a skeleton.
class AskNewQuestionPage extends ConsumerWidget {
  const AskNewQuestionPage({super.key, required this.chat, this.onOpenPast, this.onPrepare});

  final LibraryChatState? chat;
  final VoidCallback? onOpenPast;
  final Future<void> Function(GistBackfillInfo info)? onPrepare;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chat = this.chat;
    if (chat == null) {
      return ListView(
        padding: askPageSides.copyWith(top: HoloSpace.s4),
        children: const [SkeletonGroup(children: [SkeletonLine(widthFactor: .9), SkeletonLine(widthFactor: .6)])],
      );
    }
    final past = askPastThreads(chat).length;
    // 1.1.8: AI runs on this phone only (HANDOFF 6.13): the lock card in
    // place of the intro and Prepare older recordings; past questions still
    // open. A pick with no key is no lock: the composer says so.
    final lock = ref.watch(cloudLockProvider);
    if (lock != null) {
      return ListView(
        padding: askPageSides.copyWith(top: HoloSpace.s2),
        children: [
          if (past > 0) AskPastEntry(count: past, onTap: onOpenPast!),
          Padding(
            padding: const EdgeInsets.only(top: HoloSpace.s4),
            child: cloudLockCard(context, ref, lock, ask: true),
          ),
        ],
      );
    }
    return ListView(
      padding: askPageSides.copyWith(top: HoloSpace.s2),
      children: [
        if (past > 0) AskPastEntry(count: past, onTap: onOpenPast!),
        const SmallEmptyState(
          title: 'Ask across your recordings',
          body: 'A new question searches again, so new recordings are included. '
              // A no-break hyphen: font 2.0 at 320 dp split "Follow-" / "ups".
              'Follow\u2011ups stick to the recordings the first answer read.',
        ),
        AskPrepareCard(onPrepare: onPrepare!),
      ],
    );
  }
}

/// Past questions: each earlier conversation, newest first; tapping one
/// opens it ([onOpen]), holding one starts selecting ([onStartSelecting]),
/// then a tap toggles ([onToggle]).
class AskPastPage extends ConsumerWidget {
  const AskPastPage({
    super.key,
    required this.chat,
    required this.selecting,
    required this.selected,
    required this.onOpen,
    required this.onToggle,
    required this.onStartSelecting,
  });

  final LibraryChatState chat;
  final bool selecting;

  /// The selected thread ids.
  final Set<String> selected;
  final ValueChanged<String> onOpen;
  final ValueChanged<String> onToggle;
  final ValueChanged<String> onStartSelecting;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.holo.textStyles;
    final items = askPastThreads(chat);
    if (items.isEmpty) {
      return ListView(
        padding: askPageSides,
        children: const [
          SmallEmptyState(title: 'No past questions yet', body: 'Questions you ask across recordings show here.'),
        ],
      );
    }
    final now = ref.read(clockProvider)();
    // r11: counts conversations, as Past questions (N) and search's "Your
    // questions across recordings" do; a row adds its follow-ups.
    final header = '${plural(items.length, 'question')}'
        '${ApiPricing.costSoFarSuffix(chat.totalCost, unknown: chat.messages.any((m) => m.role == 'assistant' && ApiPricing.answerCostUnknown(m.model, m.costUsd)))}';
    return ListView(
      padding: askPageSides.copyWith(top: HoloSpace.s2, bottom: HoloSpace.s4),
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
                if (p.questions > 1) plural(p.questions - 1, 'follow\u2011up'),
              ].join(' · '),
              selecting: selecting,
              selected: selected.contains(p.thread.id),
              onTap: selecting ? () => onToggle(p.thread.id) : () => onOpen(p.thread.id),
              onLongPress: selecting
                  ? null
                  : () {
                      HoloHaptics.light();
                      onStartSelecting(p.thread.id);
                    },
            ),
          ),
      ],
    );
  }
}

/// [thread]'s picks left out and the limit they went over: the model it was
/// asked with (by name) or Ask's own; null when every pick was read.
PicksTooLong? askPicksTooLong(WidgetRef ref, LibraryThread thread) {
  final model = thread.droppedForModel;
  final cap = thread.droppedForCapTokens;
  if (thread.droppedPicks <= 0 || (model == null && cap == null)) return null;
  return (
    count: thread.droppedPicks,
    model: model == null ? null : modelDisplayName(ref.read(allModelsProvider), model),
    capTokens: cap,
  );
}

/// The pinned line's sheet: the titles of the recordings the conversation
/// read; each opens its recording. Picks left out because they were too
/// long are said on top, as on the line.
Future<void> showAskRecordingsRead(BuildContext context, WidgetRef ref, LibraryThread thread) async {
  final tooLong = askPicksTooLong(ref, thread);
  final db = ref.read(databaseProvider);
  final recs = <Recording>[];
  for (final id in AppDatabase.decodeIdList(thread.recordingIds)) {
    final r = await db.getRecording(id);
    if (r != null) recs.add(r);
  }
  if (!context.mounted) return;
  await showHoloContextSheet(
    context,
    title: 'Recordings it read',
    body: tooLong == null
        ? null
        : Padding(
            key: const ValueKey('ask-read-too-long'),
            padding: const EdgeInsets.fromLTRB(HoloSpace.s3, HoloSpace.s2, HoloSpace.s3, HoloSpace.s2),
            child: Text(tooLong.note, style: context.holo.textStyles.secondary),
          ),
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
