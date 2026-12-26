// The Ask across recordings screen's bars, rows and cards (library_chat_screen.dart).

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_text.dart';
import '../../../core/database/app_database.dart';
import '../../../core/motion/motion.dart';
import '../../../core/router/holo_routes.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/sentence_end.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/holo_icon.dart';
import '../../home/widgets/home_formatting.dart' show plural;
import '../../settings/widgets/settings_kit.dart' show HoloIconButton, settingsBack;
import '../../transcription/widgets/transcript_states.dart' show HoloTextButton;
import '../providers/gist_backfill_provider.dart';
import '../services/library_ask.dart';
import 'library_scope_chips.dart';

/// Back, the page title, and on Past questions ⋮ (Select questions, Clear
/// all).
class AskTopBar extends StatelessWidget {
  const AskTopBar({super.key, required this.title, required this.onBack, required this.onMenu});
  final String title;

  /// Back inside the screen; null leaves it.
  final VoidCallback? onBack;
  final VoidCallback? onMenu;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: HoloSpace.topBar),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(HoloSpace.s1, HoloSpace.s2, HoloSpace.s1, HoloSpace.s2),
        child: Row(
          children: [
            HoloIconButton(
                icon: HoloIcons.back, semanticLabel: 'Back', onTap: onBack ?? () => settingsBack(context, fallback: HoloRoutes.home)),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s2),
                child: Semantics(
                  header: true,
                  child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: h.textStyles.barTitle),
                ),
              ),
            ),
            if (onMenu != null) HoloIconButton(icon: HoloIcons.more, semanticLabel: 'Past questions options', onTap: onMenu),
          ],
        ),
      ),
    );
  }
}

/// Past questions while selecting: ✕, "3 selected", Delete.
class AskSelectBar extends StatelessWidget {
  const AskSelectBar({super.key, required this.count, required this.onClose, required this.onDelete});
  final int count;
  final VoidCallback onClose;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final ink = count == 0 ? h.textSubtle : h.dangerInk;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: HoloSpace.topBar),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(HoloSpace.s1, HoloSpace.s2, HoloSpace.s1, HoloSpace.s2),
        child: Row(
          children: [
            HoloIconButton(icon: HoloIcons.close, semanticLabel: 'Stop selecting', onTap: onClose),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s2),
                child: Semantics(
                  header: true,
                  child: Text.rich(HoloType.tabularDigits('$count selected', h.textStyles.barTitle),
                      maxLines: 2, overflow: TextOverflow.ellipsis),
                ),
              ),
            ),
            HoloPressable(
              semanticLabel: count == 0 ? 'Delete' : 'Delete ${plural(count, 'question')}',
              onTap: count == 0 ? null : onDelete,
              scale: .96,
              focusRadius: HoloRadius.pill,
              child: Container(
                constraints: const BoxConstraints(minHeight: HoloSpace.touchTargetMin),
                padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3),
                alignment: Alignment.center,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    HoloIcon(HoloIcons.trash, size: 20, color: ink),
                    const SizedBox(width: HoloSpace.s2),
                    Text('Delete', style: h.textStyles.secondary.copyWith(fontWeight: FontWeight.w600, height: 1.2, color: ink)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Under the top bar of the New question page: the Look in chips and the
/// line saying what the question will search.
class AskScopeBar extends StatelessWidget {
  const AskScopeBar({super.key, 
    required this.folders,
    required this.tagCounts,
    required this.speaker,
    required this.selected,
    required this.count,
    required this.chipPicks,
    required this.onSelect,
  });

  final List<String> folders;
  final Map<String, int> tagCounts;

  /// Search's "Said by" filter, if the question came with one.
  final String? speaker;
  final LibraryScope selected;

  /// Recordings [selected] covers now; null while counting.
  final int? count;
  final int chipPicks;
  final ValueChanged<LibraryScope> onSelect;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LibraryLookInChips(
            folders: folders,
            tagCounts: tagCounts,
            speaker: speaker,
            selected: selected,
            onSelect: onSelect,
            padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s5),
          ),
          _CoverageLine(scope: selected, count: count, chipPicks: chipPicks),
        ],
      );
}

/// Pinned over a conversation, on two lines: what it read ("Read 4 of 12
/// recordings tagged #budget ›"; tapping it lists them) and, quieter, that
/// follow-ups use the same ones ("Follow-ups use these 4"). Before the first
/// answer it says what it searches. "New question" (to the clean page) sits
/// right of the last line when it fits, else on its own row.
class AskReadBar extends StatelessWidget {
  const AskReadBar({
    super.key,
    required this.thread,
    required this.scope,
    required this.count,
    required this.onShow,
    required this.onNewQuestion,
    this.tooLong,
  });
  final LibraryThread thread;
  final LibraryScope scope;
  final int? count;

  /// Picks left out because they didn't fit the model, said after what it
  /// read (the thread's droppedPicks, with the model's name).
  final PicksTooLong? tooLong;
  final VoidCallback? onShow;
  final VoidCallback onNewQuestion;

  /// Joins the last two words ("these\u00A04", "this\u00A0one") so a
  /// wrap never leaves the count alone on a line.
  static String _keepLastPair(String s) {
    final i = s.lastIndexOf(' ');
    return i < 0 ? s : '${s.substring(0, i)}\u00A0${s.substring(i + 1)}';
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final t = h.textStyles;
    final picks = thread.recordingIds == null ? null : AppDatabase.decodeIdList(thread.recordingIds);
    final parts =
        picks == null ? null : scope.readParts(read: picks.length, of: thread.scopeCount, picked: thread.picked, tooLong: tooLong);
    final what = parts?.what ?? (count == null ? '' : scope.coverage(count!));
    final tappable = onShow != null && picks!.isNotEmpty;
    final followStyle = t.secondary.copyWith(color: h.textSubtle);

    final whatText = Text.rich(
      TextSpan(children: [
        HoloType.tabularDigits(what, t.secondary),
        // The no-break space keeps the chevron on the last word's line.
        if (tappable) ...[
          const TextSpan(text: '\u00A0'),
          WidgetSpan(alignment: PlaceholderAlignment.middle, child: HoloIcon(HoloIcons.chevRight, size: 16, color: h.textMuted)),
        ],
      ]),
      key: const ValueKey('ask-read-line'),
    );
    final first = tappable
        ? HoloPressable(
            semanticLabel:
                '${asSentence(scope.readLine(read: picks.length, of: thread.scopeCount, picked: thread.picked, tooLong: tooLong))} Show the recordings it read',
            onTap: onShow,
            scale: .98,
            focusRadius: HoloRadius.control,
            child: Container(
              constraints: const BoxConstraints(minHeight: HoloSpace.touchTargetMin),
              alignment: const AlignmentDirectional(-1, .4),
              padding: const EdgeInsetsDirectional.only(end: HoloSpace.s3),
              child: whatText,
            ),
          )
        : Padding(padding: const EdgeInsetsDirectional.only(top: HoloSpace.s3, end: HoloSpace.s3), child: whatText);
    final follow = parts == null
        ? null
        : Text.rich(HoloType.tabularDigits(_keepLastPair(parts.followUps), followStyle), key: const ValueKey('ask-read-follow'));
    final button = HoloTextButton(label: 'New question', icon: HoloIcons.plus, onTap: onNewQuestion);

    return Padding(
      padding: const EdgeInsetsDirectional.only(start: HoloSpace.s5, end: HoloSpace.s2),
      child: LayoutBuilder(builder: (context, box) {
        // Does the last line fit beside New question on one row?
        final scaler = MediaQuery.textScalerOf(context);
        final dir = Directionality.of(context);
        double width(String text, TextStyle style) {
          final p = TextPainter(text: TextSpan(text: text, style: style), textScaler: scaler, textDirection: dir, maxLines: 1)
            ..layout();
          final w = p.width;
          p.dispose();
          return w;
        }

        // HoloTextButton: 12 dp sides, a 20 dp icon, an 8 dp gap, a 14/600 label.
        final buttonWidth =
            2 * HoloSpace.s3 + 20 + HoloSpace.s2 + width('New question', t.secondary.copyWith(fontWeight: FontWeight.w600, height: 1.2));
        final lastWidth = follow != null ? width(parts!.followUps, followStyle) : width(what, t.secondary) + HoloSpace.s3;
        final beside = lastWidth + HoloSpace.s2 + buttonWidth <= box.maxWidth;
        final buttonRow = Row(mainAxisAlignment: MainAxisAlignment.end, children: [button]);
        Widget besideButton(Widget text) => Row(children: [Expanded(child: text), const SizedBox(width: HoloSpace.s2), button]);

        if (follow == null) {
          return beside ? besideButton(first) : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [first, buttonRow]);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            first,
            if (beside)
              besideButton(follow)
            else ...[
              Padding(padding: const EdgeInsetsDirectional.only(top: HoloSpace.s1, end: HoloSpace.s3), child: follow),
              buttonRow,
            ],
          ],
        );
      }),
    );
  }
}

/// "Past questions (3) ›" on the New question page.
class AskPastEntry extends StatelessWidget {
  const AskPastEntry({super.key, required this.count, required this.onTap});
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return Padding(
      padding: const EdgeInsets.only(top: HoloSpace.s1),
      child: HoloPressable(
        semanticLabel: 'Past questions, $count',
        onTap: onTap,
        scale: .98,
        focusRadius: HoloRadius.panel,
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4, vertical: HoloSpace.s2),
          decoration: BoxDecoration(color: h.surface, borderRadius: BorderRadius.circular(HoloRadius.panel)),
          child: Row(
            children: [
              HoloIcon(HoloIcons.history, size: 20, color: h.textMuted),
              const SizedBox(width: HoloSpace.s3),
              Expanded(
                child: Text.rich(HoloType.tabularDigits('Past questions ($count)', h.textStyles.body.copyWith(fontWeight: FontWeight.w600))),
              ),
              HoloIcon(HoloIcons.chevRight, size: 18, color: h.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

/// One earlier conversation: its first question, then scope · day (·
/// N questions). While selecting, a checkbox leads and the row tints when
/// selected (as on Home).
class AskPastRow extends StatelessWidget {
  const AskPastRow({super.key, 
    required this.question,
    required this.sub,
    required this.onTap,
    required this.onLongPress,
    required this.selecting,
    required this.selected,
  });
  final String question;
  final String sub;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selecting;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final t = h.textStyles;
    return HoloPressable(
      semanticLabel: '${asSentence(question)} $sub',
      selected: selecting ? selected : null,
      semanticHint: selecting
          ? (selected ? 'Double tap to deselect' : 'Double tap to select')
          : 'Double tap to open. Press and hold to select',
      onTap: onTap,
      onLongPress: onLongPress,
      scale: .98,
      focusRadius: HoloRadius.panel,
      child: AnimatedContainer(
        duration: context.motionDuration(HoloMotion.xs),
        curve: HoloMotion.out,
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.fromLTRB(HoloSpace.s4, HoloSpace.s3, HoloSpace.s3, HoloSpace.s3),
        decoration: BoxDecoration(
          color: selecting && selected ? Color.alphaBlend(h.accentSoft, h.surface) : h.surface,
          borderRadius: BorderRadius.circular(HoloRadius.panel),
        ),
        child: Row(
          children: [
            // The checkbox slides in from the start while selecting.
            AnimatedSize(
              duration: context.motionDuration(HoloMotion.m),
              curve: HoloMotion.out,
              alignment: AlignmentDirectional.centerStart,
              child: selecting
                  ? Padding(
                      padding: const EdgeInsetsDirectional.only(end: HoloSpace.s3),
                      child: HoloIcon(
                        selected ? HoloIcons.checkboxOn : HoloIcons.checkbox,
                        size: 24,
                        color: selected ? h.accentText : h.textSubtle,
                        checkColor: h.background,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(question, maxLines: 3, overflow: TextOverflow.ellipsis, style: t.body.copyWith(fontWeight: FontWeight.w500)),
                  const SizedBox(height: 2),
                  Text.rich(HoloType.tabularDigits(sub, t.caption)),
                ],
              ),
            ),
            if (!selecting) ...[
              const SizedBox(width: HoloSpace.s2),
              HoloIcon(HoloIcons.chevRight, size: 18, color: h.textMuted),
            ],
          ],
        ),
      ),
    );
  }
}

/// Under the chips: what a new question searches, live ("Searches 9
/// recordings in Work"),
/// or with none what to do ("No recordings in Work are tagged #travel.
/// Remove a filter."). Read out once after a chip pick, not on every count
/// change, so it is announced rather than a live region.
class _CoverageLine extends StatefulWidget {
  const _CoverageLine({required this.scope, required this.count, required this.chipPicks});
  final LibraryScope scope;
  final int? count;
  final int chipPicks;

  @override
  State<_CoverageLine> createState() => _CoverageLineState();
}

class _CoverageLineState extends State<_CoverageLine> {
  String? _shown;
  bool _announce = false;

  @override
  void didUpdateWidget(_CoverageLine old) {
    super.didUpdateWidget(old);
    if (widget.chipPicks != old.chipPicks) _announce = true;
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final n = widget.count;
    // While counting a new scope, the last line stays (no jump).
    if (n != null) _shown = widget.scope.coverage(n);
    final text = _shown;
    if (text == null) return const SizedBox(height: HoloSpace.s1);
    if (_announce && n != null) {
      _announce = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final view = View.maybeOf(context);
        if (view == null) return;
        SemanticsService.sendAnnouncement(view, text, Directionality.maybeOf(context) ?? TextDirection.ltr);
      });
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(HoloSpace.s5, 0, HoloSpace.s5, HoloSpace.s1),
      child: Text.rich(
        HoloType.tabularDigits(text, h.textStyles.caption.copyWith(color: h.textMuted)),
        key: const ValueKey('ask-scope-coverage'),
      ),
    );
  }
}

/// "Prepare older recordings": shown while some transcribed recordings have
/// neither a summary nor a gist and the library is big enough that holo
/// picks which recordings to read. Tapping asks first, with the cost.
class AskPrepareCard extends ConsumerWidget {
  const AskPrepareCard({super.key, required this.onPrepare});
  final ValueChanged<GistBackfillInfo> onPrepare;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = context.holo;
    final t = h.textStyles;
    final run = ref.watch(gistBackfillProvider);
    final info = ref.watch(gistBackfillInfoProvider).valueOrNull;
    if (!run.isRunning && (info == null || !info.worthIt)) return const SizedBox.shrink();
    final n = info?.count ?? 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: HoloSpace.s4),
      child: Semantics(
        container: true,
        liveRegion: run.isRunning,
        child: Container(
          padding: const EdgeInsets.fromLTRB(HoloSpace.s4, HoloSpace.s4, HoloSpace.s2, HoloSpace.s2),
          decoration: BoxDecoration(color: h.surface, borderRadius: BorderRadius.circular(HoloRadius.panel)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(run.isRunning ? 'Preparing older recordings' : 'Prepare older recordings',
                  style: t.body.copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(height: HoloSpace.s1),
              Padding(
                padding: const EdgeInsets.only(right: HoloSpace.s2),
                child: Text.rich(
                  HoloType.tabularDigits(
                    run.isRunning
                        ? run.stoppingLine ?? '${run.completed} of ${run.total} done. You can keep asking meanwhile.'
                        : '$n recording${n == 1 ? ' has' : 's have'} no summary or gist yet, so holo can only pick '
                            '${n == 1 ? 'it' : 'them'} by title, tags and words. Prepare ${n == 1 ? 'it' : 'them'} once so it picks better.',
                    t.secondary,
                  ),
                ),
              ),
              if (!run.isRunning && info != null)
                // A Row, not Align: HoloTextButton's centred Container fills
                // whatever width Align gives it, which centred the label.
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [HoloTextButton(label: 'Prepare…', onTap: () => onPrepare(info))],
                )
              else if (run.isRunning)
                // Every long job can be stopped where it shows; what is
                // already prepared stays.
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    HoloTextButton(
                      label: run.stopping ? AppText.stoppingPreparing : AppText.stopPreparing,
                      icon: HoloIcons.stop,
                      onTap: run.stopping ? null : () => ref.read(gistBackfillProvider.notifier).stop(),
                    ),
                  ],
                )
              else
                const SizedBox(height: HoloSpace.s2),
            ],
          ),
        ),
      ),
    );
  }
}
