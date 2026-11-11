import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../../../core/database/app_database.dart' show TranscriptSegment;
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/transcript_context.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/morphing_tray.dart';
import '../services/speaker_linker.dart';
import '../services/speaker_match_service.dart';
import 'recording_trays.dart' show SpeakerAvatar, VoicePlayingDot;
import 'transcript_states.dart' show HoloTonalButton;

/// Shows a toast after an action; [undo] puts the segments and links back.
typedef MatchToast = void Function(String message, {String? sub, Future<void> Function()? undo});

/// Plays the recording from [startMs] to [endMs] and returns how long (wall
/// time) it will play.
typedef PlaySnippet = Future<Duration> Function(int startMs, int endMs);

/// The longest a ▶ next to a line plays: enough to hear the voice.
const _snippetMaxMs = 10000;

/// "Match speakers": the joins between parts the linker was not
/// sure about, and the speakers it could not link. Each answer is applied at
/// once through [service]; [onChanged] gets the new links (the page
/// invalidates the transcript). Returns when the tray closes.
Future<void> showMatchSpeakersTray(
  BuildContext context, {
  required SpeakerLinks links,
  required Map<String, String> names,
  required Color Function(String speakerId) colorFor,
  required SpeakerMatchService service,
  required ValueChanged<SpeakerLinks> onChanged,
  required MatchToast toast,
  List<TranscriptSegment> segments = const [],
  PlaySnippet? playSnippet,
  VoidCallback? stopSnippet,
  ValueListenable<String?>? previewing,
  ValueChanged<String>? onPreview,
  BuildContext? origin,
}) {
  return MorphingTray.show<void>(
    context,
    origin: origin,
    step: matchSpeakersStep(
      links: links,
      names: names,
      colorFor: colorFor,
      service: service,
      onChanged: onChanged,
      toast: toast,
      segments: segments,
      playSnippet: playSnippet,
      stopSnippet: stopSnippet,
      previewing: previewing,
      onPreview: onPreview,
    ),
  );
}

/// The same content as a step, to `go()` to from another tray (⋮ › Rename
/// speakers › Match speakers).
TrayStep matchSpeakersStep({
  required SpeakerLinks links,
  required Map<String, String> names,
  required Color Function(String speakerId) colorFor,
  required SpeakerMatchService service,
  required ValueChanged<SpeakerLinks> onChanged,
  required MatchToast toast,
  List<TranscriptSegment> segments = const [],
  PlaySnippet? playSnippet,
  VoidCallback? stopSnippet,
  ValueListenable<String?>? previewing,
  ValueChanged<String>? onPreview,
}) {
  return TrayStep(
    title: 'Match speakers',
    builder: (ctx) => _MatchSpeakersStep(
      initial: links,
      names: names,
      colorFor: colorFor,
      service: service,
      onChanged: onChanged,
      toast: toast,
      segments: segments,
      playSnippet: playSnippet,
      stopSnippet: stopSnippet,
      previewing: previewing,
      onPreview: onPreview,
    ),
  );
}

/// Owns the live [SpeakerLinks] while the tray is open: every answer replaces
/// it, so answered rows disappear and the "all matched" line appears last.
class _MatchSpeakersStep extends StatefulWidget {
  const _MatchSpeakersStep({
    required this.initial,
    required this.names,
    required this.colorFor,
    required this.service,
    required this.onChanged,
    required this.toast,
    required this.segments,
    required this.playSnippet,
    required this.stopSnippet,
    this.previewing,
    this.onPreview,
  });
  final SpeakerLinks initial;
  final Map<String, String> names;
  final Color Function(String speakerId) colorFor;
  final SpeakerMatchService service;
  final ValueChanged<SpeakerLinks> onChanged;
  final MatchToast toast;
  final List<TranscriptSegment> segments;
  final PlaySnippet? playSnippet;
  final VoidCallback? stopSnippet;

  /// D24: hold a speaker pick to hear that voice ([VoicePreview]).
  final ValueListenable<String?>? previewing;
  final ValueChanged<String>? onPreview;

  @override
  State<_MatchSpeakersStep> createState() => _MatchSpeakersStepState();
}

class _MatchSpeakersStepState extends State<_MatchSpeakersStep> {
  late SpeakerLinks _links = widget.initial;
  bool _busy = false;

  /// The segment whose snippet is playing, and the timer that ends it.
  int? _playing;
  Timer? _playTimer;

  String _name(String id) => TranscriptContext.nameFor(id, widget.names[id] ?? id);
  /// The stored label, for avatar initials ("B", not "SB").
  String _label(String id) => widget.names[id] ?? id;

  @override
  void dispose() {
    _playTimer?.cancel();
    if (_playing != null) widget.stopSnippet?.call();
    super.dispose();
  }

  Future<void> _togglePlay(TranscriptSegment seg) async {
    final play = widget.playSnippet;
    if (play == null) return;
    _playTimer?.cancel();
    if (_playing == seg.id) {
      setState(() => _playing = null);
      widget.stopSnippet?.call();
      return;
    }
    setState(() => _playing = seg.id);
    final end = seg.endMs.clamp(seg.startMs, seg.startMs + _snippetMaxMs);
    final lasts = await play(seg.startMs, end);
    if (!mounted || _playing != seg.id) return;
    _playTimer = Timer(lasts, () {
      if (mounted && _playing == seg.id) setState(() => _playing = null);
    });
  }

  /// The lines either side of the join at [joinMs]: [who]'s last line before
  /// it and first line after it (anyone's, when the join isn't about one
  /// person).
  (TranscriptSegment?, TranscriptSegment?) _around(int joinMs, String? who) {
    TranscriptSegment? before;
    TranscriptSegment? after;
    for (final seg in widget.segments) {
      if (who != null && seg.speakerId != who) continue;
      if (seg.startMs < joinMs) {
        before = seg;
      } else {
        after ??= seg;
      }
    }
    return (before, after);
  }

  Widget _line(TranscriptSegment? seg, String side) {
    if (seg == null) return const SizedBox.shrink();
    return _SnippetLine(
      label: '$side · ${_name(seg.speakerId)} · ${TranscriptContext.timestamp(seg.startMs)}',
      text: seg.segmentText,
      playing: _playing == seg.id,
      onPlay: widget.playSnippet == null ? null : () => _togglePlay(seg),
    );
  }

  Future<void> _run(Future<SpeakerLinks> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final next = await action();
      if (!mounted) return;
      setState(() => _links = next);
      widget.onChanged(next);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Runs an action that rewrote segments, then offers Undo in a toast.
  Future<void> _runUndoable(Future<SpeakerMatchResult> Function() action, String message, {String? sub}) async {
    final before = _links;
    SpeakerMatchResult? result;
    await _run(() async {
      result = await action();
      return result!.links;
    });
    final r = result;
    if (r == null || r.undo == null) return;
    widget.toast(message, sub: sub, undo: () async {
      await r.undo!();
      widget.onChanged(before);
      if (mounted) setState(() => _links = before);
    });
  }

  void _confirm(BoundaryLink b) => _run(() => widget.service.confirm(_links, b.chunkIndex));

  void _swap(BoundaryLink boundary, String a, String b) => _runUndoable(
        () => widget.service.swap(_links, boundary, a: a, b: b),
        '${_name(a)} and ${_name(b)} swapped',
        sub: 'From ${TranscriptContext.timestamp((boundary.startSec * 1000).round())} on',
      );

  void _merge(String from, String to) => _runUndoable(
        () => widget.service.merge(_links, from: from, to: to),
        '${_name(from)} merged into ${_name(to)}',
      );

  void _keep(String label) => _run(() => widget.service.keep(_links, label));

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    final boundaries = _links.uncertainBoundaries;
    final unlinked = _links.unlinked;
    final children = <Widget>[];

    for (final b in boundaries) {
      // The two people this join is about, when it is about exactly two.
      final globals = b.mapping.values.toSet().toList();
      final pair = globals.length == 2 ? globals : null;
      final at = TranscriptContext.timestamp((b.startSec * 1000).round());
      final question = pair == null ? 'After $at, are the speakers right?' : 'After $at, is this still ${_name(pair[0])}?';
      final (before, after) = _around((b.startSec * 1000).round(), pair?[0]);
      children.add(_Card(
        title: question,
        sub: b.evidence,
        evidence: [_line(before, 'Before'), _line(after, 'After')],
        // Two equal answers side by side; neither looks chosen.
        actions: [
          Expanded(
            child: _Answer(
              label: pair == null ? 'Looks right' : 'Same person',
              semanticLabel: pair == null ? null : 'Same person: keep ${_name(pair[0])} after $at',
              onTap: _busy ? null : () => _confirm(b),
            ),
          ),
          if (pair != null) ...[
            const SizedBox(width: HoloSpace.s2),
            Expanded(
              child: _Answer(
                label: 'Swap names',
                semanticLabel: 'Swap ${_name(pair[0])} and ${_name(pair[1])} after $at',
                onTap: _busy ? null : () => _swap(b, pair[0], pair[1]),
              ),
            ),
          ],
        ],
        actionsInRow: true,
      ));
    }

    for (final c in unlinked) {
      final others = _links.speakers.where((s) => s != c).toList();
      children.add(_Card(
        title: 'Is ${_name(c)} the same person as …?',
        sub: 'This voice shows up in a later part. Pick who it is, or keep them separate.',
        actions: [
          for (final o in others)
            _SpeakerChoice(
              name: _name(o),
              avatarName: _label(o),
              color: widget.colorFor(o),
              onTap: _busy ? null : () => _merge(c, o),
              speakerId: o,
              previewing: widget.previewing,
              onPreview: widget.onPreview,
            ),
          HoloTonalButton(label: 'Keep separate', onTap: _busy ? null : () => _keep(c)),
        ],
      ));
    }

    if (children.isEmpty) {
      children.add(Padding(
        padding: const EdgeInsets.fromLTRB(HoloSpace.s4, HoloSpace.s2, HoloSpace.s4, HoloSpace.s4),
        child: Row(
          children: [
            HoloIcon(HoloIcons.check, size: 20, color: holo.success),
            const SizedBox(width: HoloSpace.s2),
            Expanded(
              child: Text('All speakers matched', style: t.rowTitle),
            ),
          ],
        ),
      ));
    } else {
      children.insert(
        0,
        Padding(
          padding: const EdgeInsets.fromLTRB(HoloSpace.s4, 0, HoloSpace.s4, HoloSpace.s3),
          child: Text(
            'Long recordings are transcribed in parts. holo wasn’t sure about these joins.',
            style: t.secondary,
          ),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const SizedBox(height: HoloSpace.s2),
          children[i],
        ],
        const SizedBox(height: HoloSpace.s2),
      ],
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({
    required this.title,
    required this.actions,
    this.sub,
    this.evidence = const [],
    this.actionsInRow = false,
  });
  final String title;
  final String? sub;
  final List<Widget> evidence;
  final List<Widget> actions;
  final bool actionsInRow;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3),
      child: Container(
        padding: const EdgeInsets.all(HoloSpace.s4),
        decoration: BoxDecoration(color: holo.surface, borderRadius: BorderRadius.circular(HoloRadius.control)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: t.rowTitle),
            if (sub != null && sub!.isNotEmpty) ...[
              const SizedBox(height: HoloSpace.s1),
              Text(sub!, style: t.caption.copyWith(color: holo.textMuted)),
            ],
            for (final e in evidence) ...[const SizedBox(height: HoloSpace.s2), e],
            const SizedBox(height: HoloSpace.s3),
            if (actionsInRow)
              Row(children: actions)
            else
              Wrap(spacing: HoloSpace.s2, runSpacing: HoloSpace.s2, children: actions),
          ],
        ),
      ),
    );
  }
}

/// A speaker as a pick: avatar + name in a 44 dp pill.
class _SpeakerChoice extends StatelessWidget {
  const _SpeakerChoice({
    required this.name,
    required this.avatarName,
    required this.color,
    required this.onTap,
    required this.speakerId,
    this.previewing,
    this.onPreview,
  });
  final String name;
  final String avatarName;
  final Color color;
  final VoidCallback? onTap;
  final String speakerId;
  final ValueListenable<String?>? previewing;
  final ValueChanged<String>? onPreview;

  @override
  Widget build(BuildContext context) {
    final p = previewing;
    if (p == null) return _chip(context, false);
    return ValueListenableBuilder<String?>(valueListenable: p, builder: (context, id, _) => _chip(context, id == speakerId));
  }

  Widget _chip(BuildContext context, bool playing) {
    final holo = context.holo;
    final preview = onPreview;
    return HoloPressable(
      // A tap while this voice plays stops it; otherwise it picks.
      onTap: playing && preview != null ? () => preview(speakerId) : onTap,
      onLongPress: preview == null ? null : () => preview(speakerId),
      semanticLabel: 'Same person as $name',
      semanticHint: preview == null ? null : 'Long-press to hear this voice',
      focusRadius: HoloRadius.pill,
      child: Container(
        constraints: const BoxConstraints(minHeight: HoloSpace.touchTargetMin, maxWidth: 240),
        padding: const EdgeInsets.fromLTRB(4, 4, HoloSpace.s4, 4),
        decoration: BoxDecoration(color: playing ? holo.accentSoft : holo.background, borderRadius: BorderRadius.circular(HoloRadius.pill)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SpeakerAvatar(name: avatarName, color: color, size: 32),
            const SizedBox(width: HoloSpace.s2),
            Flexible(
              child: Text(
                name,
                style: holo.textStyles.chip.copyWith(fontWeight: FontWeight.w600, color: holo.text),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (playing) ...[const SizedBox(width: HoloSpace.s2), const VoicePlayingDot()],
          ],
        ),
      ),
    );
  }
}

/// A transcript line next to the join, with a ▶ that plays it.
class _SnippetLine extends StatelessWidget {
  const _SnippetLine({required this.label, required this.text, required this.playing, required this.onPlay});
  final String label;
  final String text;
  final bool playing;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (onPlay != null) ...[
          HoloPressable(
            onTap: onPlay,
            semanticLabel: playing ? 'Stop' : 'Play this line',
            focusRadius: HoloRadius.pill,
            child: SizedBox(
              width: HoloSpace.touchTargetMin,
              height: HoloSpace.touchTargetMin,
              child: Center(
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(color: holo.accentSoft, shape: BoxShape.circle),
                  child: Center(
                    child: HoloIcon(playing ? HoloIcons.pause : HoloIcons.play, size: 16, color: holo.accentText),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: HoloSpace.s1),
        ],
        Expanded(
          child: Padding(
            padding: EdgeInsets.only(top: onPlay == null ? 0 : 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: t.caption.copyWith(color: holo.textSubtle)),
                const SizedBox(height: 2),
                Text('“$text”', style: t.secondary.copyWith(color: holo.text), maxLines: 2, overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// One of the two answers to a join: a full-width outlined pill that reads as
/// a button on the card (the card's own fill would hide a tonal one).
class _Answer extends StatelessWidget {
  const _Answer({required this.label, required this.onTap, this.semanticLabel});
  final String label;
  final String? semanticLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    return HoloPressable(
      onTap: onTap,
      semanticLabel: semanticLabel ?? label,
      focusRadius: HoloRadius.pill,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3),
        decoration: BoxDecoration(
          color: holo.background,
          borderRadius: BorderRadius.circular(HoloRadius.pill),
          border: Border.all(color: holo.lineStrong),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: holo.textStyles.chip.copyWith(fontWeight: FontWeight.w600, color: holo.text),
        ),
      ),
    );
  }
}
