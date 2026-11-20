import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../../core/database/app_database.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/content_direction.dart';
import '../../../core/utils/duration_formatter.dart';
import '../../../core/utils/transcript_context.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/holo_icon.dart';
import '../../voices/models/voice_matches.dart';
import '../providers/transcription_provider.dart';
import '../services/background_transcription_manager.dart';
import '../services/speaker_linker.dart';
import 'editable_segment_tile.dart';
import 'jump_to_end.dart';
import 'recording_player.dart';
import 'recording_trays.dart' show SpeakerAvatar, VoicePlayingDot;
import 'transcript_states.dart';
import 'transcription_progress_indicator.dart';
import 'coming_in_list.dart';

/// Search / Select / Edit state of the Transcript tab, owned by the page so
/// the top bar, the bottom bars and Back can read it. Back order:
/// select → edit → search (superset of v1).
class TranscriptModes extends ChangeNotifier {
  bool search = false;
  bool select = false;
  bool edit = false;
  String query = '';
  Set<int> selectedIds = {};

  bool get any => search || select || edit;

  void enterSearch() {
    search = true;
    notifyListeners();
  }

  void setQuery(String q) {
    query = q.trim().toLowerCase();
    notifyListeners();
  }

  void exitSearch() {
    search = false;
    query = '';
    notifyListeners();
  }

  void enterSelect([int? id]) {
    select = true;
    selectedIds = id == null ? {} : {id};
    notifyListeners();
  }

  void toggle(int id) {
    selectedIds.contains(id) ? selectedIds.remove(id) : selectedIds.add(id);
    notifyListeners();
  }

  /// Select all toggles.
  void selectAll(Iterable<int> ids) {
    final all = ids.toSet();
    selectedIds = selectedIds.length == all.length ? {} : all;
    notifyListeners();
  }

  void exitSelect() {
    select = false;
    selectedIds = {};
    notifyListeners();
  }

  void enterEdit() {
    edit = true;
    notifyListeners();
  }

  void exitEdit() {
    edit = false;
    notifyListeners();
  }

  /// Handles Back; true when it consumed the press.
  bool back() {
    if (select) {
      exitSelect();
      return true;
    }
    if (edit) {
      exitEdit();
      return true;
    }
    if (search) {
      exitSearch();
      return true;
    }
    return false;
  }
}

/// Glide to a line (search hit, chat citation, now-playing follow).
class DeepLinkRequest {
  const DeepLinkRequest({required this.orderIndex, this.query, this.pulse = true, required this.token});
  final int orderIndex;
  final String? query;
  final bool pulse;

  /// Changes on every request so the same line can be revealed twice.
  final int token;
}

/// Binary search: the index of the last segment that started at or before
/// [ms] (the line playback is in), or -1 before the first line.
int segmentIndexAt(List<TranscriptSegment> segs, int ms) {
  if (segs.isEmpty) return -1;
  var lo = 0, hi = segs.length - 1, best = -1;
  while (lo <= hi) {
    final mid = (lo + hi) >> 1;
    if (segs[mid].startMs <= ms) {
      best = mid;
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  return best;
}

/// "Save as voice clip" (D1) takes lines of one speaker only: that speaker's
/// id when every picked line ([selectedIds]) is theirs, else null (nothing
/// picked, or lines from two or more speakers).
String? voiceClipSpeaker(Iterable<TranscriptSegment> segments, Set<int> selectedIds) {
  String? speaker;
  var picked = 0;
  for (final s in segments) {
    if (!selectedIds.contains(s.id)) continue;
    picked++;
    if (speaker != null && speaker != s.speakerId) return null;
    speaker = s.speakerId;
  }
  return picked == 0 ? null : speaker;
}

/// "Sarah and Mike", "Sarah, Mike and Emily" for the look-alike note (D1).
String lookAlikeWho(List<String> names) {
  if (names.length < 2) return 'Two people you picked';
  return '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
}

/// The look-alike note (D1) for a speaker that sounded like [names], without
/// the people already named on another speaker of this transcript
/// ([namedElsewhere], QA2 B9): "Laura and Rachel sounded alike, so one
/// speaker isn’t named"; with one person left "One speaker sounded like
/// Rachel, but holo isn’t sure"; null when nobody is left. [speaker] is who
/// the note is about ("Speaker A" for screen readers).
String? lookAlikeNote(List<String> names, Iterable<String> namedElsewhere, {String speaker = 'one speaker'}) {
  final taken = {for (final n in namedElsewhere) n.trim().toLowerCase()};
  final left = [
    for (final n in names)
      if (!taken.contains(n.trim().toLowerCase())) n,
  ];
  if (left.isEmpty) return null;
  if (left.length == 1) return '${speaker[0].toUpperCase()}${speaker.substring(1)} sounded like ${left.single}, but holo isn’t sure';
  return '${lookAlikeWho(left)} sounded alike, so $speaker isn’t named';
}

/// Copied lines in the design's format (D-R11): `Emma (0:00): text`.
String formatTranscriptLines(Iterable<TranscriptSegment> segments) => segments
    .map((s) => '${TranscriptContext.displayName(s)} (${DurationFormat.timer(Duration(milliseconds: s.startMs))}): ${s.segmentText}')
    .join('\n\n');

class TranscriptTab extends StatefulWidget {
  const TranscriptTab({
    super.key,
    required this.data,
    required this.status,
    required this.task,
    this.partial,
    this.links,
    this.onMatchSpeakers,
    required this.controller,
    required this.padding,
    required this.pinnedTop,
    this.restAt,
    required this.modes,
    required this.player,
    required this.deepLink,
    required this.onTranscribe,
    this.onTranscribeAgain,
    required this.onRetry,
    required this.onDismissFailure,
    required this.onRenameSpeaker,
    this.previewing,
    this.onPreviewSpeaker,
    required this.onEditText,
    required this.onSplit,
    required this.onMerge,
    required this.onCopyAll,
    required this.ctaProviderLabel,
    required this.ctaModelLabel,
    required this.ctaEstimate,
    this.voiceMatches = VoiceMatches.empty,
  });

  final TranscriptData? data;

  /// D1: speakers named from voice profiles (a mark on the chip and a note
  /// under the chips) and speakers that sounded like several people.
  final VoiceMatches voiceMatches;
  final TranscriptionStatus status;
  final TranscriptionTask? task;

  /// Finished chunks of a running chunked job ("COMING IN"); null otherwise.
  final PartialTranscript? partial;

  /// How the parts of a long recording were joined. When a join was
  /// not certain, the legend shows a hint that opens "Match speakers"
  /// ([onMatchSpeakers]) and unlinked speakers get a dotted ring.
  final SpeakerLinks? links;
  final VoidCallback? onMatchSpeakers;
  final ScrollController controller;
  final EdgeInsets padding;

  /// How far down the screen stays covered once the header has scrolled
  /// away: top bar, mini-player, sticky tabs and their fade. A revealed line
  /// sits just below this.
  final double pinnedTop;

  /// The highest offset at or below a reveal offset where the page looks
  /// settled (see the page's `_restingOffset`).
  final double Function(double offset)? restAt;
  final TranscriptModes modes;
  final RecordingPlayer player;
  final ValueListenable<DeepLinkRequest?> deepLink;
  final VoidCallback onTranscribe;

  /// Replaces the transcript (after a confirm); offered when it has no lines.
  final VoidCallback? onTranscribeAgain;
  final VoidCallback onRetry;
  final VoidCallback onDismissFailure;
  final void Function(String speakerId, String current) onRenameSpeaker;

  /// D24: the speaker whose voice is previewing, and the hold on a name
  /// chip or line header that starts (or, again, stops) it.
  final ValueListenable<String?>? previewing;
  final ValueChanged<String>? onPreviewSpeaker;
  final void Function(TranscriptSegment seg, String text) onEditText;
  final void Function(TranscriptSegment seg, int at) onSplit;
  final void Function(TranscriptSegment seg, TranscriptSegment next) onMerge;
  final VoidCallback onCopyAll;
  final String ctaProviderLabel;
  final String ctaModelLabel;
  final String? ctaEstimate;

  @override
  State<TranscriptTab> createState() => _TranscriptTabState();
}

class _TranscriptTabState extends State<TranscriptTab> {
  int _nowIndex = -1;
  DateTime? _userScrolledAt;
  DeepLinkRequest? _deep;
  int _handledToken = -1;
  // The deep-linked line has glided into place: its row pulses once now,
  // not while the tab fades in and the list is still moving (issue D).
  bool _deepArrived = false;
  final int _editFocusSegmentId = -1;

  static const double _estimatedRow = 96;

  @override
  void initState() {
    super.initState();
    widget.player.position.addListener(_onPosition);
    widget.player.addListener(_onPlayer);
    widget.deepLink.addListener(_onDeepLink);
    widget.modes.addListener(_onModes);
    widget.controller.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onDeepLink());
  }

  @override
  void didUpdateWidget(TranscriptTab old) {
    super.didUpdateWidget(old);
    if (old.player != widget.player) {
      old.player.position.removeListener(_onPosition);
      old.player.removeListener(_onPlayer);
      widget.player.position.addListener(_onPosition);
      widget.player.addListener(_onPlayer);
    }
    if (old.deepLink != widget.deepLink) {
      old.deepLink.removeListener(_onDeepLink);
      widget.deepLink.addListener(_onDeepLink);
    }
    if (old.controller != widget.controller) {
      old.controller.removeListener(_onScroll);
      widget.controller.addListener(_onScroll);
    }
    if (old.data?.segments != widget.data?.segments) _onPosition();
  }

  @override
  void dispose() {
    widget.player.position.removeListener(_onPosition);
    widget.player.removeListener(_onPlayer);
    widget.deepLink.removeListener(_onDeepLink);
    widget.modes.removeListener(_onModes);
    widget.controller.removeListener(_onScroll);
    super.dispose();
  }

  void _onModes() {
    if (mounted) setState(() {});
  }

  void _onPlayer() {
    if (mounted) setState(() {});
  }

  void _onScroll() {
    if (!widget.controller.hasClients) return;
    if (widget.controller.position.userScrollDirection != ScrollDirection.idle) {
      _userScrolledAt = DateTime.now();
    }
  }

  List<TranscriptSegment> get _segments => widget.data?.segments ?? const [];

  void _onPosition() {
    final segs = _segments;
    final idx = segmentIndexAt(segs, widget.player.position.value.inMilliseconds);
    if (idx == _nowIndex) return;
    setState(() => _nowIndex = idx);
    // A voice preview (D24) plays elsewhere briefly: don't scroll after it.
    if (widget.player.playing && !widget.modes.any && widget.previewing?.value == null) _follow(idx);
  }

  /// Keeps the playing line in view unless the user scrolled in the last 3 s.
  void _follow(int idx) {
    if (idx < 0) return;
    final t = _userScrolledAt;
    if (t != null && DateTime.now().difference(t) < const Duration(seconds: 3)) return;
    final seg = _segments[idx];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _keyFor(seg).currentContext;
      if (ctx == null || _isRowVisible(ctx)) return;
      _scrollRowTo(ctx, duration: HoloMotion.m);
    });
  }

  // One key per line, kept: a GlobalObjectKey of a fresh 'seg-$id' string is
  // never identical to the last one, so lookups found nothing (Q1 #4/#5)
  // and every rebuild remade the rows.
  final Map<int, GlobalKey> _rowKeys = {};
  GlobalKey _keyFor(TranscriptSegment s) => _rowKeys.putIfAbsent(s.id, () => GlobalKey(debugLabel: 'seg-${s.id}'));

  /// Breathing room between the tabs' fade and a revealed line.
  static const double _gap = HoloSpace.s3;

  /// The list offset at which [ctx]'s row top meets the top of the viewport.
  double? _rowTop(BuildContext ctx) {
    final box = ctx.findRenderObject();
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (box == null || viewport == null) return null;
    return viewport.getOffsetToReveal(box, 0).offset;
  }

  /// The offset that puts the row of [ctx] (top at [rowTop]) just below the
  /// pinned chrome. While the header is still partly on screen the row sits
  /// below the tabs anyway (it scrolls with them), so one formula fits both.
  /// The page may ask to rest higher up ([TranscriptTab.restAt]); then it
  /// scrolls only as far as the row's bottom needs.
  double _revealOffset(BuildContext ctx, double rowTop) {
    final p = widget.controller.position;
    final t = (rowTop - widget.pinnedTop - _gap).clamp(p.minScrollExtent, p.maxScrollExtent);
    final rest = widget.restAt?.call(t) ?? t;
    if (rest >= t) return rest;
    // Scroll no further than the row's bottom needs (none at all when it
    // fits on the first screen); if even [rest] can't show it, keep [t].
    final box = ctx.findRenderObject();
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (box == null || viewport == null) return t;
    final need = viewport.getOffsetToReveal(box, 1).offset + widget.padding.bottom; // row bottom above the bottom bars
    final o = need < p.minScrollExtent ? p.minScrollExtent : need;
    return o <= rest ? o : t;
  }

  bool _isRowVisible(BuildContext ctx) {
    final box = ctx.findRenderObject();
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (box == null || viewport == null || !widget.controller.hasClients) return true;
    final p = widget.controller.position;
    final top = viewport.getOffsetToReveal(box, 0).offset;
    final bottom = viewport.getOffsetToReveal(box, 1).offset;
    // Covered at the top: the tabs where they are now (with the header) or
    // pinned, whichever is lower.
    final cover = widget.padding.top + 16 - p.pixels;
    final covered = cover > widget.pinnedTop ? cover : widget.pinnedTop;
    return top - p.pixels >= covered && bottom <= p.pixels - widget.padding.bottom;
  }

  /// Glides the row just below the pinned chrome. Interruptible: a touch
  /// stops it.
  Future<void> _scrollRowTo(BuildContext ctx, {required Duration duration}) async {
    final rowTop = _rowTop(ctx);
    if (rowTop == null || !widget.controller.hasClients) return;
    final p = widget.controller.position;
    final target = _revealOffset(ctx, rowTop);
    if (context.reduceMotion || duration == Duration.zero) {
      p.jumpTo(target);
    } else {
      await p.animateTo(target, duration: duration, curve: SpringCurve(const HoloSpring(.55), duration));
    }
  }

  void _onDeepLink() {
    final req = widget.deepLink.value;
    if (req == null || req.token == _handledToken || widget.data == null) return;
    _handledToken = req.token;
    if (widget.modes.search) widget.modes.exitSearch();
    final segs = _segments;
    if (segs.isEmpty) return;
    final idx = req.orderIndex.clamp(0, segs.length - 1);
    setState(() {
      _deep = req;
      _deepArrived = false;
    });
    _reveal(segs[idx], idx);
  }

  /// Brings line [idx] into view. Rows are built lazily and vary in height,
  /// so an unbuilt row is approached in jumps aimed from the rows that are
  /// built; once it is built and its place holds for a frame (the page
  /// measures its header after the first frame), it glides there.
  void _reveal(TranscriptSegment seg, int idx) {
    var tries = 0;
    double? last;
    void step() {
      if (!mounted || !widget.controller.hasClients) return;
      final p = widget.controller.position;
      final ctx = _keyFor(seg).currentContext;
      final rowTop = ctx == null ? null : _rowTop(ctx);
      if (rowTop == null) {
        last = null;
        p.jumpTo(_aimAt(idx).clamp(p.minScrollExtent, p.maxScrollExtent));
      } else {
        final target = _revealOffset(ctx!, rowTop);
        if (last != null && (target - last!).abs() < .5) {
          final token = _handledToken;
          _scrollRowTo(ctx, duration: const Duration(milliseconds: 420)).then((_) {
            if (mounted && token == _handledToken) setState(() => _deepArrived = true);
          });
          return;
        }
        last = target;
      }
      if (++tries < 24) WidgetsBinding.instance.addPostFrameCallback((_) => step());
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => step());
  }

  /// Where to jump for an unbuilt line [idx]: extrapolated from the built
  /// rows' average height, or a rough guess when none is built.
  double _aimAt(int idx) {
    final segs = _segments;
    int? lo, hi;
    double loTop = 0, hiTop = 0;
    for (var i = 0; i < segs.length; i++) {
      final ctx = _keyFor(segs[i]).currentContext;
      final top = ctx == null ? null : _rowTop(ctx);
      if (top == null) continue;
      if (lo == null) {
        lo = i;
        loTop = top;
      }
      hi = i;
      hiTop = top;
    }
    if (lo == null || hi == null) return _headerExtent + idx * _estimatedRow - widget.pinnedTop;
    final per = hi > lo ? (hiTop - loTop) / (hi - lo) : _estimatedRow;
    final (anchor, anchorTop) = idx < lo ? (lo, loTop) : (hi, hiTop);
    return anchorTop + (idx - anchor) * per - widget.pinnedTop - _gap;
  }

  double get _headerExtent => widget.padding.top + HoloSpace.s4 + 120;

  @override
  Widget build(BuildContext context) => JumpToEnd(
        controller: widget.controller,
        // Above the selection bar (when it shows), the safe area and the keyboard.
        bottom: widget.padding.bottom + MediaQuery.viewInsetsOf(context).bottom,
        // A jump is the user's own scroll: don't glide back to the playing line.
        onJump: () => _userScrolledAt = DateTime.now(),
        child: _list(context),
      );

  Widget _list(BuildContext context) {
    final data = widget.data;
    // `.tabpanel`: 16 dp top, 20 dp sides.
    const side = EdgeInsets.fromLTRB(HoloSpace.s5, HoloSpace.s4, HoloSpace.s5, 0);
    if (data == null) {
      return ListView(
        controller: widget.controller,
        padding: widget.padding.add(side),
        physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
        children: [_noTranscript()],
      );
    }

    final segs = data.segments;
    // Transcribed, but not a word in it (Q3 #9): say so instead of a blank
    // page under Search / Select / Edit. While a new run is going, its
    // progress shows as usual.
    if (segs.isEmpty) {
      final idle = widget.status.state == TranscriptionState.transcribed || widget.status.state == TranscriptionState.notTranscribed;
      return ListView(
        controller: widget.controller,
        padding: widget.padding.add(side),
        physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
        children: [idle ? NoSpeechCard(onTranscribeAgain: widget.onTranscribeAgain) : _noTranscript()],
      );
    }

    final modes = widget.modes;
    final q = modes.search ? modes.query : '';
    final shown = q.isEmpty
        ? segs
        : segs.where((s) => s.segmentText.toLowerCase().contains(q) || s.speakerLabel.toLowerCase().contains(q)).toList();
    final speakers = <String, String>{};
    // What the legend chips say: "Speaker A" for an unnamed speaker, not a
    // bare "A" next to the "A" avatar (Q2 #16).
    final shownAs = <String, String>{};
    for (final s in segs) {
      speakers.putIfAbsent(s.speakerId, () => s.speakerLabel);
      shownAs.putIfAbsent(s.speakerId, () => TranscriptContext.displayName(s));
    }

    final colors = orderedSpeakerColors(context, segs);
    return ListView.builder(
      controller: widget.controller,
      padding: widget.padding.add(side),
      physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
      itemCount: shown.length + 2,
      itemBuilder: (context, index) {
        if (index == 0) return _tools(context, speakers, shownAs, colors, matches: q.isEmpty ? null : shown.length);
        if (index == shown.length + 1) {
          return q.isNotEmpty && shown.isEmpty ? _noMatches(q) : const SizedBox(height: HoloSpace.s6);
        }
        final seg = shown[index - 1];
        final absolute = q.isEmpty ? index - 1 : segs.indexOf(seg);
        final next = absolute + 1 < segs.length ? segs[absolute + 1] : null;
        final color = colors[seg.speakerId] ?? context.holo.speakerColorAt(colors.length);
        final deep = _deep != null && q.isEmpty && seg.orderIndex == _deep!.orderIndex;
        return EditableSegmentTile(
          key: _keyFor(seg),
          segment: seg,
          speakerColor: color,
          editMode: modes.edit,
          selectMode: modes.select,
          isSelected: modes.selectedIds.contains(seg.id),
          searchQuery: q,
          nowPlaying: absolute == _nowIndex,
          playing: widget.player.playing,
          deepLinked: deep && (_deep!.pulse || _deep!.query != null),
          deepArrived: deep && _deepArrived,
          deepQuery: deep ? _deep!.query : null,
          focusEdit: modes.edit && seg.id == _editFocusSegmentId,
          onTapTimestamp: () => widget.player.seekTo(Duration(milliseconds: seg.startMs), play: true),
          onLongPressSelect: () {
            HoloHaptics.medium();
            modes.enterSelect(seg.id);
          },
          onToggleSelect: () => modes.toggle(seg.id),
          onTextEdited: (t) => widget.onEditText(seg, t),
          onSpeakerTap: () => widget.onRenameSpeaker(seg.speakerId, seg.speakerLabel),
          previewing: widget.previewing,
          onSpeakerLongPress: widget.onPreviewSpeaker == null ? null : () => widget.onPreviewSpeaker!(seg.speakerId),
          onSplitAtCursor: (at) => widget.onSplit(seg, at),
          onMergeWithNext: next == null ? null : () => widget.onMerge(seg, next),
          onCopyTranscript: widget.onCopyAll,
        );
      },
    );
  }

  Widget _noTranscript() {
    final s = widget.status;
    switch (s.state) {
      case TranscriptionState.transcribing:
      case TranscriptionState.importing:
        if (s.isWaitingForNetwork) return const TranscriptionOfflineCard();
        final ahead = (s.queuePosition ?? 1) - 1;
        final card = TranscriptionProgressIndicator(
          progress: widget.task?.progress,
          stopwatch: widget.task?.stopwatch,
          percent: s.percent,
          waitTitle: !s.isQueued ? null : (ahead <= 0 ? 'Waiting · next in line' : 'Waiting · $ahead ahead'),
        );
        final partial = widget.partial;
        if (partial == null || partial.segments.isEmpty) return card;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [card, ComingInList(partial: partial, provisionalSpeakers: partial.provisionalSpeakers)],
        );
      case TranscriptionState.failed:
        return TranscriptionFailedCard(
          reason: s.error ?? 'Something went wrong',
          at: s.errorAt,
          onRetry: widget.onRetry,
          onDismiss: widget.onDismissFailure,
        );
      case TranscriptionState.notTranscribed:
      case TranscriptionState.transcribed:
        return TranscribeCta(
          providerLabel: widget.ctaProviderLabel,
          modelLabel: widget.ctaModelLabel,
          estimate: widget.ctaEstimate,
          onTranscribe: widget.onTranscribe,
        );
    }
  }

  Widget _noMatches(String q) {
    final t = context.holo.textStyles;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: HoloSpace.s8),
      child: Column(
        children: [
          HoloIcon(HoloIcons.search, size: 28, color: context.holo.textSubtle),
          const SizedBox(height: HoloSpace.s3),
          Text('No matches', style: t.barTitle),
          const SizedBox(height: HoloSpace.s1),
          Text('Nothing in this transcript says “$q”.', style: t.secondary, textAlign: TextAlign.center),
        ],
      ),
    );
  }

  Widget _tools(BuildContext context, Map<String, String> speakers, Map<String, String> shownAs, Map<String, Color> colors, {int? matches}) {
    final holo = context.holo;
    final t = holo.textStyles;
    final modes = widget.modes;
    final Widget row;
    if (modes.search) {
      row = _SearchField(
        matches: matches,
        onChanged: modes.setQuery,
        onClose: modes.exitSearch,
      );
    } else if (modes.select) {
      row = Padding(
        padding: const EdgeInsets.symmetric(vertical: HoloSpace.s3),
        child: Text('Tap lines to select them. Copy from the bar below.', style: t.caption),
      );
    } else if (modes.edit) {
      row = Padding(
        padding: const EdgeInsets.symmetric(vertical: HoloSpace.s3),
        child: Text('Tap a line to edit it, or a name to rename the speaker. Tap Done up top to finish.', style: t.caption),
      );
    } else {
      row = TranscriptToolsRow(
        onSearch: modes.enterSearch,
        onSelect: _segments.isEmpty ? null : () => modes.enterSelect(),
        onEdit: modes.enterEdit,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row,
        if (!modes.edit && speakers.isNotEmpty)
          SpeakerChipRow(
            children: [
              for (final e in speakers.entries)
                SpeakerChip(
                  name: e.value,
                  label: shownAs[e.key] ?? e.value,
                  color: colors[e.key] ?? holo.speakerColorAt(colors.length),
                  unlinked: widget.links?.unlinked.contains(e.key) ?? false,
                  matchedFrom: widget.voiceMatches.matched[e.key]?.name,
                  onTap: () => widget.onRenameSpeaker(e.key, e.value),
                  speakerId: e.key,
                  previewing: widget.previewing,
                  onPreview: widget.onPreviewSpeaker,
                ),
            ],
          ),
        if (!modes.edit && widget.links?.hasUncertain == true && widget.onMatchSpeakers != null)
          _MatchHint(onTap: widget.onMatchSpeakers!),
        if (!modes.edit) ..._voiceNotes(speakers, shownAs),
        const SizedBox(height: HoloSpace.s3),
      ],
    );
  }

  /// D1, under the chips: "Matched from voice profiles · wrong? Rename or
  /// merge" while a speaker here is named from a profile, and for a speaker
  /// that sounded like several picked people "Sarah and Mike sounded alike,
  /// so one speaker isn’t named · Rename it" (a tap opens its rename tray),
  /// leaving out people another speaker here is already named after
  /// ([lookAlikeNote]). A rename or merge drops the speaker's entry, so the
  /// notes go with it.
  List<Widget> _voiceNotes(Map<String, String> speakers, Map<String, String> shownAs) {
    final m = widget.voiceMatches;
    if (m.isEmpty) return const [];
    final hints = <Widget>[];
    for (final e in m.lookAlike.entries) {
      if (!speakers.containsKey(e.key)) continue;
      final others = [
        for (final o in shownAs.entries)
          if (o.key != e.key) o.value,
      ];
      final note = lookAlikeNote(e.value, others);
      if (note == null) continue;
      final speaker = shownAs[e.key] ?? e.key;
      hints.add(_LookAlikeHint(
        note: note,
        semanticNote: lookAlikeNote(e.value, others, speaker: speaker)!,
        speaker: speaker,
        onTap: () => widget.onRenameSpeaker(e.key, speakers[e.key]!),
      ));
    }
    return [
      if (speakers.keys.any(m.isMatched)) const _VoiceMatchNote(),
      ...hints,
    ];
  }
}

/// D1: plain text with the voice mark, under the chips.
class _VoiceMatchNote extends StatelessWidget {
  const _VoiceMatchNote();

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    return Padding(
      padding: const EdgeInsets.fromLTRB(HoloSpace.s1, HoloSpace.s2, HoloSpace.s1, 0),
      child: Row(
        children: [
          HoloIcon(HoloIcons.voiceMark, size: 16, color: holo.accentInk),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              'Matched from voice profiles · wrong? Rename or merge',
              style: holo.textStyles.caption.copyWith(color: holo.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}

/// D1: two or more picked people sounded alike, so [speaker] stays unnamed.
class _LookAlikeHint extends StatelessWidget {
  const _LookAlikeHint({required this.note, required this.semanticNote, required this.speaker, required this.onTap});

  /// [lookAlikeNote]'s words, shown; [semanticNote] names the speaker.
  final String note;
  final String semanticNote;
  final String speaker;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    return HoloPressable(
      onTap: onTap,
      semanticLabel: '$semanticNote. Rename $speaker',
      focusRadius: HoloRadius.control,
      child: Container(
        constraints: const BoxConstraints(minHeight: HoloSpace.touchTargetMin),
        padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s1),
        alignment: Alignment.centerLeft,
        child: Text.rich(
          TextSpan(
            style: t.caption.copyWith(color: holo.textMuted),
            children: [
              TextSpan(text: '$note · '),
              TextSpan(text: 'Rename it', style: TextStyle(color: holo.accentInk, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Quiet row under the speaker chips when a join between parts was not
/// certain: "Speakers in later parts may not match · Check".
class _MatchHint extends StatelessWidget {
  const _MatchHint({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    return HoloPressable(
      onTap: onTap,
      semanticLabel: 'Speakers in later parts may not match. Check and match speakers',
      focusRadius: HoloRadius.control,
      child: Container(
        constraints: const BoxConstraints(minHeight: HoloSpace.touchTargetMin),
        padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s1),
        alignment: Alignment.centerLeft,
        child: Text.rich(
          TextSpan(
            style: t.caption.copyWith(color: holo.textMuted),
            children: [
              const TextSpan(text: 'Speakers in later parts may not match · '),
              TextSpan(text: 'Check', style: TextStyle(color: holo.accentInk, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Search · Select · Edit, the Transcript tab's tool row outside any mode.
/// [onSelect] null (nothing to select) mutes Select. Public for the Help
/// demos (D26).
class TranscriptToolsRow extends StatelessWidget {
  const TranscriptToolsRow({super.key, required this.onSearch, required this.onSelect, required this.onEdit});

  final VoidCallback onSearch;
  final VoidCallback? onSelect;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    return Row(
      children: [
        HoloPressable(
          onTap: onSearch,
          semanticLabel: 'Search transcript',
          focusRadius: 22,
          child: SizedBox(
            width: HoloSpace.touchTargetMin,
            height: HoloSpace.touchTargetMin,
            child: Center(child: HoloIcon(HoloIcons.search, size: 22, color: holo.text)),
          ),
        ),
        // At the largest text on a narrow phone the pair shrinks a little
        // instead of overflowing (320 dp, 2.0x: ~2 %).
        Expanded(
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Accent ink, as in the design; muted only while there's nothing to select.
                  HoloTextButton(
                    label: 'Select',
                    icon: HoloIcons.select,
                    color: onSelect == null ? holo.textMuted : null,
                    onTap: onSelect,
                  ),
                  HoloTextButton(label: 'Edit', icon: HoloIcons.edit, onTap: onEdit),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The legend chips' row: a sideways list that runs to the screen edges
/// (the panel's 20 dp sides become the list's own padding), like the
/// design's horizontal rows, instead of being cut at the side padding
/// (Q2 #16). Public for the Help demos (D26).
class SpeakerChipRow extends StatelessWidget {
  const SpeakerChipRow({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, c) => SizedBox(
          height: HoloSpace.touchTargetMin,
          child: OverflowBox(
            minWidth: c.maxWidth + 2 * HoloSpace.s5,
            maxWidth: c.maxWidth + 2 * HoloSpace.s5,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s5),
              physics: const BouncingScrollPhysics(),
              children: [
                for (final chip in children) ...[chip, const SizedBox(width: HoloSpace.s2)],
              ],
            ),
          ),
        ),
      );
}

/// A legend chip: avatar · name · ✎ (tap to rename), or the accent tint and
/// a pulsing dot while its voice plays (D24). Public for the Help demos.
class SpeakerChip extends StatelessWidget {
  const SpeakerChip({
    super.key,
    required this.name,
    required this.label,
    required this.color,
    required this.onTap,
    this.unlinked = false,
    required this.speakerId,
    this.previewing,
    this.onPreview,
    this.matchedFrom,
  });

  /// D1: named from this person's voice profile: a small voice mark after
  /// the name.
  final String? matchedFrom;

  /// The stored name (the avatar's initial comes from it).
  final String name;

  /// What the chip says: the name, or "Speaker A" while unnamed.
  final String label;
  final Color color;
  final VoidCallback onTap;
  final bool unlinked;
  final String speakerId;

  /// D24: hold to hear this voice; while it plays the chip takes the accent
  /// tint and a pulsing dot, and a tap stops it instead of renaming.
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
      onTap: playing && preview != null ? () => preview(speakerId) : onTap,
      onLongPress: preview == null ? null : () => preview(speakerId),
      semanticLabel: '${label == name ? 'Speaker $name' : label}'
          '${matchedFrom != null ? ', matched from $matchedFrom’s voice profile' : ''}'
          '${unlinked ? ', may be the same person as another speaker' : ''}. Tap to rename',
      semanticHint: preview == null ? null : 'Long-press to hear this voice',
      focusRadius: HoloRadius.pill,
      child: Container(
        constraints: const BoxConstraints(minHeight: HoloSpace.touchTargetMin, maxWidth: 240),
        padding: const EdgeInsets.fromLTRB(4, 4, HoloSpace.s4, 4),
        decoration: BoxDecoration(color: playing ? holo.accentSoft : holo.surface, borderRadius: BorderRadius.circular(HoloRadius.pill)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SpeakerAvatar(name: name, color: color, size: 36, unlinked: unlinked),
            const SizedBox(width: HoloSpace.s2),
            Flexible(
              child: Text(
                label,
                textDirection: contentDirection(label),
                style: holo.textStyles.chip.copyWith(fontWeight: FontWeight.w600, color: holo.speakerInk(color)),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (matchedFrom != null) ...[
              const SizedBox(width: 4),
              HoloIcon(HoloIcons.voiceMark, size: 14, color: holo.accentInk),
            ],
            const SizedBox(width: 6),
            if (playing) const SizedBox(width: 14, child: Center(child: VoicePlayingDot())) else HoloIcon(HoloIcons.edit, size: 14, color: holo.textSubtle),
          ],
        ),
      ),
    );
  }
}

/// "Search this transcript" with a live match count. Owns its controller.
class _SearchField extends StatefulWidget {
  const _SearchField({required this.matches, required this.onChanged, required this.onClose});
  final int? matches;
  final ValueChanged<String> onChanged;
  final VoidCallback onClose;

  @override
  State<_SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends State<_SearchField> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _changed(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 200), () => widget.onChanged(v));
  }

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    final m = widget.matches;
    // 44 dp pill on `surface`, 2 px focus ring, the ×
    // outside on the right.
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: HoloSpace.s1),
      child: Row(
        children: [
          Expanded(
            child: AnimatedContainer(
              duration: HoloMotion.xs,
              height: HoloSpace.touchTargetMin,
              padding: const EdgeInsets.only(left: HoloSpace.s4, right: HoloSpace.s3),
              decoration: BoxDecoration(
                color: holo.surface,
                borderRadius: BorderRadius.circular(HoloRadius.pill),
                border: Border.all(color: _focus.hasFocus ? holo.focus : Colors.transparent, width: 2),
              ),
              child: Row(
                children: [
                  HoloIcon(HoloIcons.search, size: 20, color: holo.textSubtle),
                  const SizedBox(width: HoloSpace.s3),
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      focusNode: _focus,
                      autofocus: true,
                      style: t.body,
                      decoration: InputDecoration(
                        hintText: 'Search this transcript',
                        hintStyle: t.body.copyWith(color: holo.textSubtle),
                        filled: false,
                        isCollapsed: true,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                      ),
                      onChanged: _changed,
                    ),
                  ),
                  if (m != null) ...[
                    const SizedBox(width: HoloSpace.s2),
                    Semantics(
                      liveRegion: true,
                      child: Text('$m match${m == 1 ? '' : 'es'}', style: HoloType.tabular(t.caption)),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: HoloSpace.s2),
          HoloPressable(
            onTap: widget.onClose,
            semanticLabel: 'Close transcript search',
            focusRadius: 22,
            child: SizedBox(
              width: HoloSpace.touchTargetMin,
              height: HoloSpace.touchTargetMin,
              child: Center(child: HoloIcon(HoloIcons.close, size: 20, color: holo.text)),
            ),
          ),
        ],
      ),
    );
  }
}
