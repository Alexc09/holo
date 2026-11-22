import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_text.dart';
import '../../../core/config/phone_model_facts.dart';
import '../../../core/database/app_database.dart';
import '../../../core/motion/motion.dart';
import '../../../core/services/local_llm_channel.dart' show LocalLlmException;
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/content_direction.dart';
import '../../../core/utils/duration_formatter.dart';
import '../../../core/utils/markdown_text.dart';
import '../../../core/utils/model_names.dart';
import '../../../core/utils/transcript_context.dart';
import '../../../core/widgets/clearable_selection_area.dart';
import '../../../core/widgets/creature.dart';
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/holo_logo.dart';
import '../../../core/widgets/phone_glyph.dart';
import '../../../core/widgets/skeleton.dart';
import '../../chat/widgets/answer_markdown.dart';
import '../../chat/widgets/report_ai_tray.dart';
import '../../local_ai/providers/local_models_provider.dart';
import '../../local_ai/providers/local_notes.dart';
import '../../local_ai/services/rough_notes.dart' show isRoughNotesModel, roughNotesMinutes, roughNotesPartCount;
import '../../settings/screens/phone/local_model_lines.dart'
    show downloadLocalModels, localPickMissing, openLocalInference;
import '../providers/phone_ai_view.dart';
import '../services/background_summary_manager.dart';
import '../services/rough_notes_manager.dart' show RoughNotesTask, roughNotesProvider;
import '../services/summary_service.dart';
import 'recording_trays.dart' show SpeakerAvatar;
import 'summary_wave_rule.dart';
import 'cloud_lock.dart';
import 'transcript_states.dart';

part 'summary_cards.dart';
part 'summary_rough_notes.dart';

/// Summary tab: overview, key points,
/// decisions, action items with owner avatars; by-line with the creature;
/// Copy / Regenerate / Ask a follow-up. States: no transcript, writing,
/// failed, none ("Get the gist in seconds"), ready.
class SummaryTab extends StatelessWidget {
  const SummaryTab({
    super.key,
    required this.transcript,
    required this.segments,
    required this.hasTranscript,
    required this.isTranscribing,
    required this.task,
    required this.models,
    required this.onGenerate,
    required this.onAskFollowUp,
    this.recordingId,
  });

  final Transcript? transcript;
  final List<TranscriptSegment> segments;
  final bool hasTranscript;
  final bool isTranscribing;

  /// The live summary job, if any.
  final SummaryTask? task;
  final List<AIModel> models;
  final VoidCallback onGenerate;
  final VoidCallback onAskFollowUp;

  /// The recording, for phone AI (1.1.8): the lock card when no cloud
  /// summary can run, and rough notes on the phone. Null (demos, older
  /// tests): the tab as in 1.1.7. In the cloud it shows as 1.1.7 either way.
  final String? recordingId;

  bool get _running => (task != null && !task!.isComplete) || transcript?.summaryStatus == SummaryStatus.running;

  @override
  Widget build(BuildContext context) {
    final tr = transcript;
    if (!hasTranscript || tr == null) {
      return TabWaitsForTranscript(transcribing: isTranscribing);
    }
    final summary = SummaryParser.fromStored(summaryJson: tr.summaryJson, summaryText: tr.summary);
    final id = recordingId;
    if (id == null) return _content(context, tr, summary);
    return Consumer(builder: (context, ref, _) {
      final lock = ref.watch(cloudLockProvider);
      return _content(
        context,
        tr,
        summary,
        locked: lock == null ? null : cloudLockCard(context, ref, lock, ask: false),
        rough: roughNotesViewOf(context, ref,
            recordingId: id, transcript: tr, segments: segments, hasSummary: summary != null && !summary.isEmpty),
      );
    });
  }

  /// [locked]: the lock card in place of Generate / a failed summary while
  /// no cloud summary can run (a saved summary still shows). [rough]: rough
  /// notes on the phone.
  Widget _content(BuildContext context, Transcript tr, StructuredSummary? summary,
      {Widget? locked, RoughNotesView? rough}) {
    final Widget child;
    if (segments.isEmpty && !_running && (summary == null || summary.isEmpty)) {
      // No lines, so nothing to summarize: no "Generate summary" (Q3 #9).
      child = const NoSpeechCard(
        key: ValueKey('no-speech'),
        body: 'Nothing here to summarize. You can transcribe it again on the Transcript tab.',
      );
    } else if (_running) {
      child = _WorkingCard(
        key: const ValueKey('working'),
        rewriting: summary != null && !summary.isEmpty,
        modelLabel: _modelName(task?.modelId ?? tr.summaryModel),
        presetLabel: SummaryPreset.fromId(task?.preset.id ?? tr.summaryPreset).label,
        stopwatch: task?.stopwatch,
      );
    } else if (rough?.task case final t? when t.isRunning) {
      child = _RoughWorkingCard(key: const ValueKey('rough-working'), task: t, onCancel: rough!.onCancel);
    } else if (rough != null && rough.replacing) {
      // ⋮ › Summarize / Regenerate on a cloud summary while no cloud AI can run.
      child = _RoughOfferCard(key: const ValueKey('rough-replace'), view: rough);
    } else if (locked != null && (summary == null || summary.isEmpty)) {
      child = rough != null && rough.offer ? _RoughOfferCard(key: const ValueKey('rough-offer'), view: rough) : locked;
    } else if (tr.summaryStatus == SummaryStatus.failed && (summary == null || summary.isEmpty)) {
      child = _FailedCard(
        key: const ValueKey('failed'),
        reason: tr.summaryError ?? 'Something went wrong',
        model: _modelName(tr.summaryErrorModel),
        at: tr.summaryErrorAt,
        onRetry: onGenerate,
      );
    } else if (summary == null || summary.isEmpty) {
      child = _GistCard(key: const ValueKey('gist'), onGenerate: onGenerate);
    } else if (isRoughNotesModel(tr.summaryModel)) {
      child = _RoughNotesBody(
        key: ValueKey('rough-${tr.summaryAt?.millisecondsSinceEpoch ?? 0}'),
        summary: summary,
        transcript: tr,
        view: rough,
        onCloudSummary: onGenerate,
      );
    } else {
      child = _SummaryBody(
        key: ValueKey('summary-${tr.summaryAt?.millisecondsSinceEpoch ?? 0}'),
        summary: summary,
        transcript: tr,
        segments: segments,
        model: _modelFor(tr.summaryModel),
        modelLabel: _modelName(tr.summaryModel),
        failedReason: tr.summaryStatus == SummaryStatus.failed ? tr.summaryError : null,
        onRegenerate: onGenerate,
        // No cloud summary can run (the lock): the line only says so.
        onSummarizeAgain: locked == null ? onGenerate : null,
        onAskFollowUp: onAskFollowUp,
      );
    }
    // The summary opens out of the busy button: a 300 ms ease-out fade + rise.
    final reduce = context.reduceMotion;
    return AnimatedSwitcher(
      duration: reduce ? HoloMotion.reducedMotionFade : HoloMotion.m,
      switchInCurve: HoloMotion.out,
      switchOutCurve: FlippedCurve(HoloMotion.out),
      transitionBuilder: (c, a) => FadeTransition(
        opacity: a,
        child: reduce
            ? c
            : SlideTransition(position: Tween(begin: const Offset(0, .02), end: Offset.zero).animate(a), child: c),
      ),
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.topCenter,
        children: [...previous, ?current],
      ),
      child: child,
    );
  }

  AIModel? _modelFor(String? id) {
    if (id == null) return null;
    for (final m in models) {
      if (m.id == id) return m;
    }
    return null;
  }

  String _modelName(String? id) => id == null ? 'AI' : modelDisplayName(models, id);
}

class _SummaryBody extends StatelessWidget {
  const _SummaryBody({
    super.key,
    required this.summary,
    required this.transcript,
    required this.segments,
    required this.model,
    required this.modelLabel,
    required this.failedReason,
    required this.onRegenerate,
    required this.onSummarizeAgain,
    required this.onAskFollowUp,
  });

  final StructuredSummary summary;
  final Transcript transcript;
  final List<TranscriptSegment> segments;
  final AIModel? model;
  final String modelLabel;

  /// A regenerate attempt failed after this summary existed.
  final String? failedReason;
  final VoidCallback onRegenerate;

  /// The earlier-transcript line's Summarize again; null hides it.
  final VoidCallback? onSummarizeAgain;
  final VoidCallback onAskFollowUp;

  /// Owner name → speaker id (case-insensitive, first-name match as fallback).
  String? _speakerIdFor(String? owner) {
    if (owner == null || owner.trim().isEmpty) return null;
    final o = owner.trim().toLowerCase();
    for (final s in segments) {
      if (TranscriptContext.displayName(s).toLowerCase() == o) return s.speakerId;
      if (s.speakerLabel.trim().toLowerCase() == o) return s.speakerId;
    }
    for (final s in segments) {
      final first = s.speakerLabel.trim().toLowerCase().split(RegExp(r'\s+')).first;
      if (first.isNotEmpty && (first == o || o.startsWith('$first '))) return s.speakerId;
    }
    return null;
  }

  void _copy(BuildContext context) {
    Clipboard.setData(ClipboardData(text: '${_title(context)}\n\n${summary.toPlainText()}'));
    showHoloToast(context, 'Summary copied', kind: ToastKind.success);
  }

  String _title(BuildContext context) => 'Summary';

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    final speakerColors = orderedSpeakerColors(context, segments);
    final preset = SummaryPreset.fromId(transcript.summaryPreset);
    final byline = [
      modelLabel,
      if (preset != SummaryPreset.standard) preset.label,
      if (transcript.summaryAt != null) formatDay(transcript.summaryAt!, withTime: false),
    ].join(' · ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const HoloLogo(gradient: true, size: 22),
            const SizedBox(width: HoloSpace.s2),
            Text('Summary', style: t.barTitle),
            const SizedBox(width: HoloSpace.s3),
            Expanded(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (model != null) ...[
                    Creature.model(model!, size: 16),
                    const SizedBox(width: 4),
                  ],
                  Flexible(
                    child: Text(byline, style: t.caption, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.end),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: HoloSpace.s3),
        // D15: a slow wave; flat and static under reduced motion.
        const SummaryWaveRule(),
        const SizedBox(height: HoloSpace.s3),
        if (transcript.isSummaryFromEarlier) ...[
          EarlierTranscriptLine(onSummarizeAgain: onSummarizeAgain),
          const SizedBox(height: HoloSpace.s3),
        ],
        if (failedReason != null) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3, vertical: HoloSpace.s2),
            decoration: BoxDecoration(
              color: Color.alphaBlend(holo.danger.withValues(alpha: .07), holo.surface),
              borderRadius: BorderRadius.circular(HoloRadius.control),
            ),
            child: Row(
              children: [
                HoloIcon(HoloIcons.alert, size: 18, color: holo.danger),
                const SizedBox(width: HoloSpace.s2),
                Expanded(child: Text('Rewrite didn’t finish · ${summaryFailureText(failedReason!)}. Showing the previous summary.', style: t.caption)),
              ],
            ),
          ),
          const SizedBox(height: HoloSpace.s3),
        ],
        // Models often answer in markdown: render it like a chat answer
        // rather than showing "#" and "**" (Q3 #5).
        ClearableSelectionArea(child: AnswerMarkdown(lines: summary.overview.trim().split('\n'), style: t.body.copyWith(height: 1.65))),
        if (summary.isStructured) ...[
          if (summary.points.isNotEmpty) _Section(title: 'Key points', children: [for (final p in summary.points) _Bullet(p)]),
          if (summary.decisions.isNotEmpty) _Section(title: 'Decisions', children: [for (final d in summary.decisions) _Bullet(d)]),
          if (summary.actions.isNotEmpty)
            _Section(title: 'Action items', children: [
              for (final a in summary.actions)
                _ActionItem(
                  owner: a.owner,
                  text: a.text,
                  color: () {
                    final id = _speakerIdFor(a.owner);
                    return id == null ? null : (speakerColors[id] ?? holo.speakerColorAt(speakerColors.length));
                  }(),
                ),
            ]),
        ],
        const SizedBox(height: HoloSpace.s5),
        Wrap(
          spacing: HoloSpace.s2,
          runSpacing: HoloSpace.s2,
          children: [
            HoloTonalButton(label: 'Copy', icon: HoloIcons.copy, onTap: () => _copy(context)),
            HoloTonalButton(label: 'Regenerate', icon: HoloIcons.refresh, onTap: onRegenerate),
            HoloTextButton(label: 'Ask a follow-up', icon: HoloIcons.chat, onTap: onAskFollowUp),
            Builder(
              builder: (origin) => HoloTextButton(
                label: 'Report',
                icon: HoloIcons.alert,
                color: holo.textMuted,
                onTap: () => showReportAiTray(
                  context,
                  text: summary.toPlainText(),
                  modelId: transcript.summaryModel ?? '',
                  modelName: modelLabel,
                  origin: origin,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final t = context.holo.textStyles;
    return Padding(
      padding: const EdgeInsets.only(top: HoloSpace.s5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(header: true, child: Text(title, style: t.rowTitle)),
          const SizedBox(height: HoloSpace.s2),
          ...children,
        ],
      ),
    );
  }
}

class _Bullet extends StatelessWidget {
  const _Bullet(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    // An Arabic/Hebrew item puts its dot on the right (Q3 #11).
    return Directionality(
      textDirection: contentDirection(text),
      child: Padding(
      padding: const EdgeInsets.only(bottom: HoloSpace.s2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(top: 9, end: HoloSpace.s3),
            child: Container(width: 6, height: 6, decoration: BoxDecoration(color: holo.textSubtle, shape: BoxShape.circle)),
          ),
          Expanded(child: _InlineMd(text, style: t.body.copyWith(color: holo.textMuted, height: 1.6))),
        ],
      ),
    ));
  }
}

class _ActionItem extends StatelessWidget {
  const _ActionItem({required this.owner, required this.text, required this.color});
  final String? owner;
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    final name = (owner ?? '').trim();
    return Container(
      margin: const EdgeInsets.only(bottom: HoloSpace.s2),
      padding: const EdgeInsets.all(HoloSpace.s3),
      decoration: BoxDecoration(color: holo.surface, borderRadius: BorderRadius.circular(HoloRadius.control)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (name.isNotEmpty) ...[
            SpeakerAvatar(name: name, color: color ?? holo.textSubtle, size: 28),
            const SizedBox(width: HoloSpace.s3),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (name.isNotEmpty)
                  Text(stripInlineMarkdown(name), textDirection: contentDirection(name), style: t.caption.copyWith(fontWeight: FontWeight.w500)),
                _InlineMd(text, style: t.secondary.copyWith(color: holo.text)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One summary item with its inline markdown (bold, italic, code) rendered
/// and its own reading direction (Q3 #5, #11).
class _InlineMd extends StatelessWidget {
  const _InlineMd(this.text, {required this.style});
  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final code = style.copyWith(fontFamily: 'monospace', fontSize: (style.fontSize ?? 16) * .9);
    final dir = contentDirection(text);
    final out = Text.rich(TextSpan(style: style, children: inlineMarkdown(text.trim(), style, code: code)), textDirection: dir);
    return dir == TextDirection.rtl ? SizedBox(width: double.infinity, child: out) : out;
  }
}

/// Over a summary Transcribe again › Transcribe only kept (user decision,
/// 2026-11-22): "Made from the earlier transcript." with [onSummarizeAgain]
/// (the tab's Summarize path) under it; without it, the line alone (no cloud
/// summary can run, or rough notes, whose own buttons write them again).
class EarlierTranscriptLine extends StatelessWidget {
  const EarlierTranscriptLine({super.key, this.onSummarizeAgain});

  final VoidCallback? onSummarizeAgain;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    final again = onSummarizeAgain;
    return Container(
      key: const ValueKey('summary-from-earlier'),
      padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3, vertical: HoloSpace.s2),
      decoration: BoxDecoration(color: holo.surface, borderRadius: BorderRadius.circular(HoloRadius.control)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              HoloIcon(HoloIcons.history, size: 18, color: holo.textMuted),
              const SizedBox(width: HoloSpace.s2),
              Expanded(child: Text(AppText.summaryFromEarlier, style: t.caption)),
            ],
          ),
          if (again != null)
            // Its own width (HoloTextButton fills the line otherwise).
            IntrinsicWidth(child: HoloTextButton(label: AppText.summarizeAgain, icon: HoloIcons.refresh, onTap: again)),
        ],
      ),
    );
  }
}
