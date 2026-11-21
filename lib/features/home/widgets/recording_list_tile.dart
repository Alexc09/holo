import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/local_ai/phone_ai_support.dart';
import '../../../core/motion/motion.dart';
import '../../../core/services/key_health.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/content_direction.dart';
import '../../../core/widgets/hairline_progress.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/holo_logo.dart';
import '../../../core/widgets/rolling_ticker.dart';
import '../../local_ai/services/local_ai.dart' show isLocalTranscriptionModel;
import '../../transcription/providers/phone_ai_view.dart' show AiPlace, JobPlace, aiPlaceProvider, speechPlaceProvider;
import '../../transcription/services/background_transcription_manager.dart';
import '../../transcription/services/summary_service.dart';
import '../providers/recordings_provider.dart' show databaseProvider;
import 'home_formatting.dart';
import 'row_swipe.dart' show RowSwipeActive;

/// Ids of recordings whose latest transcript was made on the phone (Home's
/// " · On this phone", 1.1.8): one live query for the whole list, from the
/// usage rows, like the recording page's RecordingPhoneWork. Nothing is
/// queried on a phone that can't run phone AI (every 1.1.7 phone in the
/// cloud stays as it was).
final phoneTranscribedIdsProvider = StreamProvider<Set<String>>((ref) {
  if (!(ref.watch(phoneAiSupportProvider).valueOrNull ?? false)) return Stream.value(const <String>{});
  return ref.watch(databaseProvider).watchLatestTranscriptionModels().map(
        (models) => {
          for (final e in models.entries)
            if (isLocalTranscriptionModel(e.value)) e.key,
        },
      );
});

/// Hold gestures the Home list wires to the drag / overlay logic.
class RowHoldCallbacks {
  const RowHoldCallbacks({
    required this.onStart,
    required this.onMove,
    required this.onEnd,
    required this.onCancel,
  });
  final ValueChanged<Offset> onStart;
  final ValueChanged<Offset> onMove;
  final void Function(Offset position, Velocity velocity) onEnd;
  final VoidCallback onCancel;
}

/// One recording row: title · "Today, 9:05 AM · 18:05" · one
/// status line (+ a hairline progress while a job runs, a Retry pill when it
/// failed). No icon tile, no trailing spinner. Plain `Text` only, so a normal
/// gesture detector is enough (the `Listener` trap is for `SelectableText`).
class RecordingListTile extends ConsumerWidget {
  const RecordingListTile({
    super.key,
    required this.recording,
    this.transcript,
    this.brief,
    this.selectionMode = false,
    this.isSelected = false,
    this.highlight,
    this.onTap,
    this.hold,
    this.onRetry,
    this.showDivider = true,
    this.frozen = false,
    this.semanticActions,
  });

  final Recording recording;
  /// Transcript row, for the summary state and the overview line (Help
  /// demos pass the full row).
  final Transcript? transcript;

  /// The same from Home's light rows; wins over [transcript].
  final TranscriptBrief? brief;
  final bool selectionMode;
  final bool isSelected;
  /// Search words to mark in the title.
  final String? highlight;
  final VoidCallback? onTap;
  final RowHoldCallbacks? hold;
  final VoidCallback? onRetry;
  final bool showDivider;
  /// Drag ghost / dust snapshot: paints the row without live providers' rebuilds.
  final bool frozen;
  /// TalkBack twins of the row swipes ("Rename", "Delete").
  final Map<CustomSemanticsAction, VoidCallback>? semanticActions;

  /// Hold still this long for the row's hold.
  static const holdDelay = Duration(milliseconds: 400);
  static const double _retrySlot = 87;
  static const _onPhoneMarker = ' · On this phone';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = context.holo;
    final type = h.textStyles;
    final status = ref.watch(transcriptionStatusProvider(recording.id));
    final hasKey = ref.watch(hasAnyKeyProvider);
    final failed = status.state == TranscriptionState.failed;
    final showRetry = failed && !selectionMode && onRetry != null;
    final t = brief ?? (transcript == null ? null : TranscriptBrief.of(transcript!));

    final line = _StatusLine(
      recording: recording,
      transcript: t,
      status: status,
      hasKey: hasKey,
      speech: ref.watch(speechPlaceProvider),
    );
    final progress = _progressFor(status, t);
    // 1.1.8: " · On this phone" on a transcript made on the phone, but not
    // when AI runs only on the phone (every row would say it).
    final onPhone = recording.isTranscribed &&
        ref.watch(phoneTranscribedIdsProvider.select((ids) => ids.valueOrNull?.contains(recording.id) ?? false)) &&
        ref.watch(aiPlaceProvider) != AiPlace.phone;

    Widget content = Padding(
      padding: EdgeInsets.fromLTRB(
        HoloSpace.homeSide,
        HoloSpace.s4,
        HoloSpace.homeSide + (showRetry ? _retrySlot : 0),
        HoloSpace.s4,
      ),
      child: AnimatedPadding(
        duration: context.motionDuration(HoloMotion.m),
        curve: HoloMotion.out,
        padding: EdgeInsets.only(left: selectionMode ? 40 : 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            _Title(title: recording.title, highlight: highlight, style: type.rowTitle),
            const SizedBox(height: 2),
            if (onPhone)
              _MetaWithMarker(meta: rowMeta(recording), marker: _onPhoneMarker, style: HoloType.tabular(type.meta))
            else
              Text(
                rowMeta(recording),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: HoloType.tabular(type.meta),
              ),
            const SizedBox(height: 2),
            // The status line sizes itself (design .r-line inherits 1.5 → ~21;
            // the running rows' logo mark inflates it to ~26).
            Align(alignment: Alignment.centerLeft, child: line),
          ],
        ),
      ),
    );

    final row = Stack(
      children: [
        content,
        // Selection checkbox: fades/slides in from the left.
        Positioned(
          left: HoloSpace.homeSide,
          top: 0,
          bottom: 0,
          child: IgnorePointer(
            child: AnimatedOpacity(
              duration: context.motionDuration(HoloMotion.s),
              curve: HoloMotion.out,
              opacity: selectionMode ? 1 : 0,
              child: AnimatedSlide(
                duration: context.motionDuration(HoloMotion.m),
                curve: HoloMotion.out,
                offset: selectionMode ? Offset.zero : const Offset(-.5, 0),
                child: Center(
                  child: HoloIcon(
                    isSelected ? HoloIcons.checkboxOn : HoloIcons.checkbox,
                    size: 24,
                    color: isSelected ? h.accentText : h.textSubtle,
                    checkColor: h.background,
                  ),
                ),
              ),
            ),
          ),
        ),
        if (showRetry)
          Positioned(
            right: HoloSpace.s4,
            top: 0,
            bottom: 0,
            child: Center(child: _RetryPill(title: recording.title, onTap: onRetry!)),
          ),
        if (progress != null)
          Positioned(
            left: HoloSpace.homeSide,
            right: HoloSpace.homeSide,
            bottom: 0,
            child: progress,
          ),
        if (showDivider)
          Positioned(
            left: HoloSpace.homeSide,
            right: HoloSpace.homeSide,
            top: 0,
            child: ColoredBox(color: h.line, child: const SizedBox(height: 1)),
          ),
      ],
    );

    final decorated = AnimatedContainer(
      duration: context.motionDuration(HoloMotion.xs),
      curve: HoloMotion.out,
      color: isSelected ? h.accentSoft : Colors.transparent,
      child: row,
    );

    if (frozen) return ExcludeSemantics(child: decorated);

    final semanticsLabel = StringBuffer(recording.title)
      ..write(', ${rowMeta(recording)}')
      ..write(onPhone ? ', On this phone' : '')
      ..write(', ${line.semanticsText}');

    return Semantics(
      button: true,
      selected: selectionMode ? isSelected : null,
      label: semanticsLabel.toString(),
      hint: selectionMode
          ? (isSelected ? 'Double tap to deselect' : 'Double tap to select')
          : 'Double tap to open. Press and hold for options',
      customSemanticsActions: semanticActions,
      excludeSemantics: true,
      child: PressScale(
        scale: HoloMotionFixes.rowPressScale,
        // A swipe owns the finger: the row lets go of its press (flat, full size).
        enabled: !RowSwipeActive.of(context),
        child: RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          gestures: <Type, GestureRecognizerFactory>{
            TapGestureRecognizer: GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
              () => TapGestureRecognizer(debugOwner: this),
              (r) => r.onTap = onTap,
            ),
            if (hold != null)
              LongPressGestureRecognizer: GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
                () => LongPressGestureRecognizer(duration: holdDelay, debugOwner: this),
                (r) {
                  r.onLongPressStart = (d) => hold!.onStart(d.globalPosition);
                  r.onLongPressMoveUpdate = (d) => hold!.onMove(d.globalPosition);
                  r.onLongPressEnd = (d) => hold!.onEnd(d.globalPosition, d.velocity);
                  r.onLongPressCancel = hold!.onCancel;
                },
              ),
          },
          child: decorated,
        ),
      ),
    );
  }

  static Widget? _progressFor(TranscriptionStatus status, TranscriptBrief? transcript) {
    // Waiting jobs (in line / no connection) have nothing to measure: no hairline.
    if (status.isQueued || status.isWaitingForNetwork) return null;
    switch (status.state) {
      case TranscriptionState.transcribing:
      case TranscriptionState.importing:
        return HairlineProgress(value: status.progress, semanticsLabel: status.rowLabel);
      default:
        if (transcript?.summaryStatus == SummaryStatus.running) {
          return const HairlineProgress(semanticsLabel: 'Writing the summary');
        }
        return null;
    }
  }
}

/// The meta line with " · On this phone" after it (HANDOFF 6.13). One line
/// high: when both don't fit, the marker drops out of sight whole (it wraps
/// onto a clipped second line) instead of squeezing the date. Screen
/// readers still hear it (the row's label).
class _MetaWithMarker extends StatelessWidget {
  const _MetaWithMarker({required this.meta, required this.marker, required this.style});
  final String meta;
  final String marker;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final lineHeight = MediaQuery.textScalerOf(context).scale(style.fontSize ?? 14) * (style.height ?? 1.2);
    return ClipRect(
      child: SizedBox(
        height: lineHeight,
        width: double.infinity,
        child: OverflowBox(
          alignment: AlignmentDirectional.topStart,
          maxHeight: double.infinity,
          child: Wrap(
            children: [
              Text(meta, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
              Text(marker, key: const ValueKey('row-on-phone'), maxLines: 1, style: style),
            ],
          ),
        ),
      ),
    );
  }
}

class _Title extends StatelessWidget {
  const _Title({required this.title, required this.highlight, required this.style});
  final String title;
  final String? highlight;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    // User content: an Arabic / Hebrew title reads right-to-left, on the
    // full row width so a short one sits on the right (Q3 #11).
    final dir = contentDirection(title);
    final q = highlight?.trim().toLowerCase();
    if (q == null || q.isEmpty || !title.toLowerCase().contains(q)) {
      return SizedBox(
        width: double.infinity,
        child: Text(title, textDirection: dir, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
      );
    }
    final h = context.holo;
    final spans = <TextSpan>[];
    final lower = title.toLowerCase();
    var start = 0;
    while (true) {
      final i = lower.indexOf(q, start);
      if (i < 0) {
        spans.add(TextSpan(text: title.substring(start)));
        break;
      }
      if (i > start) spans.add(TextSpan(text: title.substring(start, i)));
      spans.add(TextSpan(
        text: title.substring(i, i + q.length),
        style: TextStyle(backgroundColor: h.highlight),
      ));
      start = i + q.length;
    }
    return SizedBox(
      width: double.infinity,
      child: Text.rich(TextSpan(children: spans), textDirection: dir, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
    );
  }
}

/// The third line of a row.
class _StatusLine extends StatelessWidget {
  const _StatusLine({
    required this.recording,
    required this.transcript,
    required this.status,
    required this.hasKey,
    required this.speech,
  });

  final Recording recording;
  final TranscriptBrief? transcript;
  final TranscriptionStatus status;
  final bool hasKey;

  /// Where a new transcript runs (1.1.8): on the phone no key is needed; On
  /// this phone without the speech models it waits for them. The cloud for
  /// a 1.1.7 user.
  final JobPlace speech;

  static const waitingForModels = 'Waiting for the phone models';

  /// A transcript with no words in it, as the notification says.
  static const noSpeech = 'No speech found';

  String get semanticsText {
    if (status.isQueued || status.isWaitingForNetwork) return status.rowLabel ?? 'Waiting';
    switch (status.state) {
      case TranscriptionState.failed:
        return status.rowLabel ?? 'Couldn’t transcribe';
      case TranscriptionState.importing:
        return 'Importing, ${status.percent ?? 0} percent';
      case TranscriptionState.transcribing:
        return 'Transcribing, ${status.percent ?? 0} percent';
      default:
        break;
    }
    final t = transcript;
    if (t?.summaryStatus == SummaryStatus.running) return 'Writing the summary';
    final overview = _overview(t);
    if (overview != null) return overview;
    if (t?.summaryStatus == SummaryStatus.failed) return 'Transcribed, summary didn’t finish';
    if (recording.isTranscribed) return t?.hasWords == false ? noSpeech : 'Transcribed, no summary yet';
    if (speech == JobPlace.none) return waitingForModels;
    return hasKey || speech == JobPlace.phone ? 'Not transcribed' : 'Add a key to transcribe';
  }

  /// The row's text: the gist when there is one (1.1.3, the line "Ask
  /// across recordings" reads first), else the summary's first line.
  static String? _overview(TranscriptBrief? t) {
    if (t == null) return null;
    final gist = t.gist?.trim() ?? '';
    if (gist.isNotEmpty) return gist;
    final s = SummaryParser.fromStored(summaryJson: t.summaryJson, summaryText: t.summary);
    if (s == null || s.isEmpty) return null;
    final line = s.firstLine.trim();
    return line.isEmpty ? null : line;
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    // Design .r-line: 14 px with the inherited 1.5 line height.
    final base = type.secondary.copyWith(height: 1.5);

    // [tall]: the design's running rows (logo mark) have a 26 px line box.
    // Other icon rows measure 23 in the design (inline-flex icon slack on the 21 line).
    Widget iconText(Widget icon, String text, {Color? color, Widget? trailing, bool tall = false}) => Row(
          children: [
            SizedBox(height: tall ? 26 : 23, child: Center(child: icon)),
            const SizedBox(width: 6),
            Flexible(
              child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: base.copyWith(color: color)),
            ),
            // `.r-pct`: margin-left 6 on top of the `.status` gap 6.
            if (trailing != null) ...[const SizedBox(width: 12), trailing],
          ],
        );

    // Active jobs: the status word in accent, the percent in `--text-2` at
    // the `.status` weight (500), tabular.
    Widget pct() => RollingTicker(
          '${status.percent ?? 0}%',
          style: HoloType.tabular(base.copyWith(color: h.textMuted, fontWeight: FontWeight.w500)),
          semanticsLabel: '${status.percent ?? 0} percent',
        );

    // Design: "Next in line" / "Waiting for a connection" with a clock, muted.
    if (status.isQueued || status.isWaitingForNetwork) {
      return iconText(HoloIcon(HoloIcons.clock, size: 16, color: h.textMuted), status.rowLabel ?? 'Waiting');
    }
    switch (status.state) {
      case TranscriptionState.failed:
        return iconText(
          HoloIcon(HoloIcons.alert, size: 16, color: h.danger),
          status.rowLabel ?? 'Couldn’t transcribe',
          color: h.danger,
        );
      case TranscriptionState.importing:
        return iconText(
          HoloIcon(HoloIcons.fileUp, size: 16, color: h.accentText),
          'Importing',
          color: h.accentText,
          trailing: status.percent == null ? null : pct(),
        );
      case TranscriptionState.transcribing:
        return iconText(
          // `.icon-ai` sets its own 20 px size (over `.status`'s 14).
          const HoloLogo(size: 20, gradient: true, thinking: true),
          'Transcribing',
          tall: true,
          color: h.accentText,
          trailing: status.percent == null ? null : pct(),
        );
      default:
        break;
    }

    final t = transcript;
    if (t?.summaryStatus == SummaryStatus.running) {
      return iconText(const HoloLogo(size: 20, gradient: true, thinking: true), 'Writing the summary…',
          tall: true, color: h.accentText);
    }
    final overview = _overview(t);
    if (overview != null) {
      // The summary's first line is user content too (see _Title).
      return SizedBox(
        width: double.infinity,
        child: Text(overview, textDirection: contentDirection(overview), maxLines: 1, overflow: TextOverflow.ellipsis, style: base),
      );
    }
    if (t?.summaryStatus == SummaryStatus.failed) {
      return Text('Transcribed · summary didn’t finish', maxLines: 1, overflow: TextOverflow.ellipsis, style: base);
    }
    if (recording.isTranscribed) {
      // A blank transcript has nothing to summarize (QA 1.1.8 Bug 7).
      return Text(t?.hasWords == false ? _StatusLine.noSpeech : 'Transcribed · no summary yet',
          maxLines: 1, overflow: TextOverflow.ellipsis, style: base);
    }
    if (speech == JobPlace.none) {
      return iconText(HoloIcon(HoloIcons.download, size: 16, color: h.textSubtle), waitingForModels,
          color: h.textSubtle);
    }
    if (!hasKey && speech != JobPlace.phone) {
      return iconText(HoloIcon(HoloIcons.key, size: 16, color: h.textSubtle), 'Add a key to transcribe',
          color: h.textSubtle);
    }
    return iconText(HoloIcon(HoloIcons.waveform, size: 16, color: h.textSubtle), 'Not transcribed',
        color: h.textSubtle);
  }
}

class _RetryPill extends StatelessWidget {
  const _RetryPill({required this.title, required this.onTap});
  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return Semantics(
      button: true,
      label: 'Retry transcribing “$title”',
      excludeSemantics: true,
      child: PressScale(
        scale: .94,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            HoloHaptics.light();
            onTap();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4), // 36 + 8 → 44 dp target
            child: Container(
              height: 36,
              padding: const EdgeInsets.fromLTRB(10, 0, HoloSpace.s3, 0),
              decoration: BoxDecoration(
                color: h.danger.withValues(alpha: .11),
                borderRadius: BorderRadius.circular(HoloRadius.pill),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  HoloIcon(HoloIcons.refresh, size: 16, color: h.dangerInk),
                  const SizedBox(width: 6),
                  Text('Retry', style: h.textStyles.caption.copyWith(color: h.dangerInk, fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
