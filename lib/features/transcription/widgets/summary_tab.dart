import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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

class _GistCard extends StatelessWidget {
  const _GistCard({super.key, required this.onGenerate});
  final VoidCallback onGenerate;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _AiCard(
          icon: const HoloLogo(gradient: true, size: 24),
          title: 'The gist of this recording',
          body: 'An overview, key points, decisions and action items, using each speaker’s name. '
              'You choose the model and see the estimated cost first.',
          action: HoloPrimaryButton(
            label: 'Generate summary',
            leading: HoloLogoLeading(color: holo.onGradient),
            onTap: onGenerate,
          ),
        ),
        // Under the card: a short heading, then
        // dot-marked lines (widths are % of the whole row), 24 below the card.
        const SizedBox(height: HoloSpace.s6),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4),
          child: LayoutBuilder(
            builder: (context, c) => SkeletonGroup(
              fadeOut: true,
              semanticLabel: null,
              gap: HoloSpace.s3,
              children: [
                const Padding(
                  padding: EdgeInsets.only(bottom: HoloSpace.s1),
                  child: SkeletonLine.heading(widthFactor: .38),
                ),
                for (final w in const [.66, .90, .74, .58, .86, .82, .66])
                  Row(
                    children: [
                      const SkeletonCircle(size: 6, tone: SkeletonTone.base),
                      const SizedBox(width: HoloSpace.s3),
                      Flexible(child: SkeletonLine(width: c.maxWidth * w)),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// "Writing your summary · 0:12": the Generate button has become the progress.
class _WorkingCard extends StatefulWidget {
  const _WorkingCard({
    super.key,
    required this.rewriting,
    required this.modelLabel,
    required this.presetLabel,
    required this.stopwatch,
  });
  final bool rewriting;
  final String modelLabel;
  final String presetLabel;
  final Stopwatch? stopwatch;

  @override
  State<_WorkingCard> createState() => _WorkingCardState();
}

class _WorkingCardState extends State<_WorkingCard> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final elapsed = widget.stopwatch?.elapsed;
    final label = elapsed == null
        ? 'Writing your summary…'
        : 'Writing your summary · ${DurationFormat.timer(elapsed)}';
    return Semantics(
      liveRegion: true,
      child: _AiCard(
        icon: const HoloLogo(gradient: true, size: 24),
        title: widget.rewriting ? 'Rewriting your summary' : 'The gist of this recording',
        body: '${widget.modelLabel} · ${widget.presetLabel}. It keeps going if you leave this page.',
        action: HoloPrimaryButton(
          label: label,
          leading: HoloLogoLeading(color: holo.onGradient, thinking: true),
          onTap: null,
          enabled: true,
        ),
      ),
    );
  }
}

class _FailedCard extends StatelessWidget {
  const _FailedCard({super.key, required this.reason, required this.model, required this.at, required this.onRetry});
  final String reason;
  final String model;
  final DateTime? at;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    // Design: the reason in bold, then the date; the model is not repeated.
    return _AiCard(
      danger: true,
      icon: HoloIcon(HoloIcons.alert, size: 22, color: holo.danger),
      title: 'The summary didn’t finish',
      bodySpan: TextSpan(
        style: t.secondary,
        children: [
          TextSpan(
              text: summaryFailureText(reason),
              style: t.secondary.copyWith(color: holo.text, fontWeight: FontWeight.w600)),
          if (at case final a?) TextSpan(text: ' · ${formatDay(a, withTime: false)}'),
          const TextSpan(text: '. Your transcript is safe. Try again, or pick another model.'),
        ],
      ),
      action: HoloPrimaryButton(label: 'Retry', icon: HoloIcons.refresh, onTap: onRetry),
    );
  }
}

/// Left-aligned card (pad 20, r16, surface + soft
/// shadow), bare 28 px gradient mark, 18/27 title, 14/21 body, button left.
class _AiCard extends StatelessWidget {
  const _AiCard({
    required this.icon,
    required this.title,
    this.body,
    this.bodySpan,
    required this.action,
    this.danger = false,
  });
  final Widget icon;
  final String title;
  final String? body;
  final TextSpan? bodySpan;
  final Widget action;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(HoloSpace.s5),
      decoration: BoxDecoration(
        color: danger ? Color.alphaBlend(holo.danger.withValues(alpha: .07), holo.surface) : holo.surface,
        borderRadius: BorderRadius.circular(HoloRadius.panel),
        boxShadow: danger
            ? null
            : [
                BoxShadow(color: holo.line, offset: const Offset(0, 1)),
                BoxShadow(
                  color: holo.text.withValues(alpha: .28),
                  offset: const Offset(0, 18),
                  blurRadius: 36,
                  spreadRadius: -24,
                ),
              ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (danger)
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: holo.danger.withValues(alpha: .12), shape: BoxShape.circle),
              alignment: Alignment.center,
              child: icon,
            )
          else
            icon,
          const SizedBox(height: HoloSpace.s3),
          Text(title, style: t.barTitle.copyWith(fontSize: 18, height: 27 / 18)),
          const SizedBox(height: HoloSpace.s2),
          if (bodySpan != null) Text.rich(bodySpan!) else Text(body ?? '', style: t.secondary),
          const SizedBox(height: HoloSpace.s4),
          Align(alignment: Alignment.centerLeft, child: action),
        ],
      ),
    );
  }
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
