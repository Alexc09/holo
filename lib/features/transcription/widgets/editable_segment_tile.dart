import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../../../core/database/app_database.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/content_direction.dart';
import '../../../core/utils/transcript_context.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/holo_icon.dart';
import 'recording_trays.dart' show SpeakerAvatar, VoicePlayingDot;
import 'transcript_states.dart' show HoloTonalButton;

/// One transcript line: 36 dp avatar · name in the
/// speaker colour · "0:00 – 0:21" · text 16/1.55. The whole row is the tap
/// target.
///
/// Gesture pattern: in normal mode the text
/// is a `SelectableText` wrapped in a `Listener`, so a quick tap (< 300 ms,
/// < 20 px) seeks and a 500 ms hold enters select mode without fighting the
/// gesture arena; double-tap still selects words ("Copy All" in the menu).
/// Never wrap this row in `PressScale` (the now-playing tint is the feedback).
class EditableSegmentTile extends StatefulWidget {
  const EditableSegmentTile({
    super.key,
    required this.segment,
    required this.speakerColor,
    required this.editMode,
    required this.selectMode,
    required this.isSelected,
    required this.searchQuery,
    required this.onTapTimestamp,
    required this.onToggleSelect,
    required this.onTextEdited,
    required this.onSpeakerTap,
    this.onSpeakerLongPress,
    this.previewing,
    this.onLongPressSelect,
    this.onSplitAtCursor,
    this.onMergeWithNext,
    this.onCopyTranscript,
    this.nowPlaying = false,
    this.playing = false,
    this.deepLinked = false,
    this.deepArrived = false,
    this.deepQuery,
    this.focusEdit = false,
  });

  final TranscriptSegment segment;
  final Color speakerColor;
  final bool editMode;
  final bool selectMode;
  final bool isSelected;
  final String searchQuery;
  final VoidCallback onTapTimestamp;
  final VoidCallback onToggleSelect;
  final ValueChanged<String> onTextEdited;
  final VoidCallback onSpeakerTap;

  /// D24: holding the name (not the rest of the row, which still selects)
  /// plays this speaker's voice; [previewing] says whose voice is playing.
  final VoidCallback? onSpeakerLongPress;
  final ValueListenable<String?>? previewing;
  final VoidCallback? onLongPressSelect;

  /// Edit mode: split this line at the caret of its text field.
  final ValueChanged<int>? onSplitAtCursor;

  /// Edit mode: merge with the following line (null on the last line).
  final VoidCallback? onMergeWithNext;
  final VoidCallback? onCopyTranscript;

  /// Playback is inside this line (tint + 3 px bar + "Playing"/"Paused").
  final bool nowPlaying;
  final bool playing;

  /// Opened from a search hit or a chat citation: marks [deepQuery] and
  /// keeps a faint accent wash on the line.
  final bool deepLinked;

  /// Turns true once the deep-linked line has glided into place: it then
  /// pulses once for 300 ms (not under reduced motion).
  final bool deepArrived;
  final String? deepQuery;

  /// Edit mode: open this line's text field right away.
  final bool focusEdit;

  @override
  State<EditableSegmentTile> createState() => _EditableSegmentTileState();
}

class _EditableSegmentTileState extends State<EditableSegmentTile> with SingleTickerProviderStateMixin {
  bool _isEditing = false;
  TextEditingController? _textController;
  final FocusNode _focusNode = FocusNode();
  DateTime? _pointerDownTime;
  Offset? _pointerDownPosition;
  bool _longPressTriggered = false;
  late final AnimationController _pulse = AnimationController(vsync: this, duration: HoloMotion.m);

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChange);
    if (widget.editMode && widget.focusEdit) _startEditing();
  }

  @override
  void didUpdateWidget(EditableSegmentTile old) {
    super.didUpdateWidget(old);
    if (old.segment.segmentText != widget.segment.segmentText && !_isEditing) {
      _textController?.text = widget.segment.segmentText;
    }
    if (!widget.editMode && _isEditing) _isEditing = false;
    if (widget.editMode && widget.focusEdit && !old.focusEdit && !_isEditing) _startEditing();
    if (widget.deepArrived && !old.deepArrived) _runPulse();
  }

  void _runPulse() {
    // Read MediaQuery (reduceMotion) after the first frame: initState must not
    // depend on inherited widgets (harness bug H7).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || context.reduceMotion) return;
      _pulse.forward(from: 0);
    });
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChange);
    _focusNode.dispose();
    _textController?.dispose();
    _pulse.dispose();
    super.dispose();
  }

  void _onFocusChange() {
    if (!_focusNode.hasFocus && _isEditing) _submitEdit();
    if (mounted) setState(() {});
  }

  void _startEditing() {
    _textController ??= TextEditingController(text: widget.segment.segmentText);
    _textController!.text = widget.segment.segmentText;
    setState(() => _isEditing = true);
    WidgetsBinding.instance.addPostFrameCallback((_) => _focusNode.requestFocus());
  }

  void _submitEdit() {
    final newText = _textController?.text.trim() ?? '';
    setState(() => _isEditing = false);
    if (newText.isNotEmpty && newText != widget.segment.segmentText) {
      widget.onTextEdited(newText);
    } else {
      _textController?.text = widget.segment.segmentText;
    }
  }

  void _splitAtCursor() {
    final c = _textController;
    if (c == null) return;
    final pos = c.selection.baseOffset;
    if (pos <= 0 || pos >= c.text.length) return;
    _focusNode.unfocus();
    widget.onSplitAtCursor?.call(pos);
  }

  Widget _contextMenu(BuildContext context, EditableTextState state) {
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: state.contextMenuAnchors,
      buttonItems: [
        ...state.contextMenuButtonItems,
        if (widget.onCopyTranscript != null)
          ContextMenuButtonItem(
            label: 'Copy All',
            onPressed: () {
              ContextMenuController.removeAny();
              widget.onCopyTranscript?.call();
            },
          ),
      ],
    );
  }

  /// Body text with the search query (highlight) and/or the deep-link words
  /// (accent 16 % + 2 px accentText underline) marked.
  Widget _text(BuildContext context, {required bool selectable}) {
    final holo = context.holo;
    final base = holo.textStyles.transcript;
    // Transcripts made before the turn merge stored " The roadmap…" with a
    // leading space (Q2 #16): show the words, not the gap.
    final text = widget.segment.segmentText.trim();
    final marks = <_Mark>[];
    final q = widget.searchQuery.trim().toLowerCase();
    if (q.isNotEmpty) marks.addAll(_find(text, q, _MarkKind.search));
    final dq = widget.deepLinked ? (widget.deepQuery ?? '').trim().toLowerCase() : '';
    if (dq.isNotEmpty) marks.addAll(_find(text, dq, _MarkKind.deep));
    marks.sort((a, b) => a.start.compareTo(b.start));

    final span = TextSpan(style: base, children: _spans(text, marks, holo));
    // Q3 #11: a right-to-left line reads from the right edge.
    final dir = contentDirection(text);
    final Widget out = selectable
        ? SelectableText.rich(span, textDirection: dir, contextMenuBuilder: _contextMenu)
        : Text.rich(span, textDirection: dir);
    return dir == TextDirection.rtl ? SizedBox(width: double.infinity, child: out) : out;
  }

  static List<_Mark> _find(String text, String needle, _MarkKind kind) {
    final out = <_Mark>[];
    final lower = text.toLowerCase();
    var i = lower.indexOf(needle);
    while (i >= 0) {
      out.add(_Mark(i, i + needle.length, kind));
      i = lower.indexOf(needle, i + needle.length);
    }
    return out;
  }

  List<TextSpan> _spans(String text, List<_Mark> marks, HoloTheme holo) {
    if (marks.isEmpty) return [TextSpan(text: text)];
    final out = <TextSpan>[];
    var cursor = 0;
    for (final m in marks) {
      if (m.start < cursor) continue; // overlapping mark: keep the first
      if (m.start > cursor) out.add(TextSpan(text: text.substring(cursor, m.start)));
      out.add(TextSpan(
        text: text.substring(m.start, m.end),
        style: m.kind == _MarkKind.search
            ? TextStyle(backgroundColor: holo.highlight, fontWeight: FontWeight.w600)
            : TextStyle(
                backgroundColor: holo.accent.withValues(alpha: .16),
                decoration: TextDecoration.underline,
                decorationColor: holo.accentInk,
                decorationThickness: 2,
              ),
      ));
      cursor = m.end;
    }
    if (cursor < text.length) out.add(TextSpan(text: text.substring(cursor)));
    return out;
  }

  /// The speaker's name in the header. Tap renames in edit mode; a hold
  /// plays the voice (D24) and, while it plays, the name is tinted with a
  /// pulsing dot after it and a tap stops it.
  Widget _name(BuildContext context, TranscriptSegment seg, HoloType t, Color ink) {
    Widget make(bool playing) {
      final holo = context.holo;
      final preview = widget.selectMode ? null : widget.onSpeakerLongPress;
      final name = Text(
        // "Speaker B" for an unnamed speaker, as on the chips above.
        TranscriptContext.displayName(seg),
        textDirection: contentDirection(TranscriptContext.displayName(seg)),
        style: t.secondary.copyWith(color: ink, fontWeight: FontWeight.w600),
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      );
      final Widget detector = GestureDetector(
        onTap: playing && preview != null ? preview : (widget.editMode ? widget.onSpeakerTap : null),
        onLongPress: preview,
        behavior: HitTestBehavior.opaque,
        child: playing
            ? DecoratedBox(
                decoration: BoxDecoration(color: holo.accentSoft, borderRadius: BorderRadius.circular(HoloRadius.pill)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Flexible(child: name),
                  const SizedBox(width: 6),
                  const VoicePlayingDot(),
                ]),
              )
            : name,
      );
      if (preview == null) return detector;
      return Semantics(container: true, hint: 'Long-press to hear this voice', onLongPress: preview, child: detector);
    }

    final p = widget.previewing;
    if (p == null) return make(false);
    return ValueListenableBuilder<String?>(valueListenable: p, builder: (context, id, _) => make(id == seg.speakerId));
  }

  String get _time =>
      '${TranscriptContext.timestamp(widget.segment.startMs)} – ${TranscriptContext.timestamp(widget.segment.endMs)}';

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    final ink = holo.speakerInk(widget.speakerColor);
    final seg = widget.segment;
    final isSelectable = widget.editMode || widget.selectMode;
    final tint = widget.isSelected
        ? holo.accentSoft
        : widget.deepLinked
            // `.seg-row.is-deep`: accent 6 %, over the now-playing surface.
            ? holo.accent.withValues(alpha: .06)
            : (widget.nowPlaying ? holo.surface : null);

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // A Wrap, not a Row (Q3 #3): when the line is tight the time and
        // "Playing"/"Paused" drop to the next line, so the speaker's name
        // is never squeezed away and nothing overflows.
        Wrap(
          spacing: HoloSpace.s2,
          crossAxisAlignment: WrapCrossAlignment.end,
          children: [
            _name(context, seg, t, ink),
            // Times read left to right in RTL too ("0:04 – 0:11", not reversed).
            Text(_time, style: HoloType.tabular(t.caption), textDirection: TextDirection.ltr),
            if (widget.nowPlaying)
              Text(
                widget.playing ? 'Playing' : 'Paused',
                style: t.caption.copyWith(color: holo.accentInk, fontWeight: FontWeight.w600),
              ),
          ],
        ),
        const SizedBox(height: HoloSpace.s1),
        if (_isEditing && widget.editMode)
          TextField(
            controller: _textController,
            focusNode: _focusNode,
            style: t.transcript,
            textDirection: contentDirection(seg.segmentText),
            maxLines: null,
            decoration: const InputDecoration(
              isDense: true,
              contentPadding: EdgeInsets.symmetric(horizontal: HoloSpace.s2, vertical: 6),
            ),
            onSubmitted: (_) => _submitEdit(),
          )
        else if (widget.editMode)
          GestureDetector(
            onTap: _startEditing,
            behavior: HitTestBehavior.opaque,
            child: _text(context, selectable: false),
          )
        else
          Listener(
            onPointerDown: (e) {
              _pointerDownTime = DateTime.now();
              _pointerDownPosition = e.position;
              _longPressTriggered = false;
              if (widget.onLongPressSelect != null && !widget.selectMode) {
                Future.delayed(const Duration(milliseconds: 500), () {
                  if (_pointerDownTime != null && !_longPressTriggered && _pointerDownPosition != null) {
                    if (DateTime.now().difference(_pointerDownTime!).inMilliseconds >= 480) {
                      _longPressTriggered = true;
                      widget.onLongPressSelect!();
                    }
                  }
                });
              }
            },
            onPointerMove: (e) {
              final p = _pointerDownPosition;
              if (p != null && (e.position - p).distance > 20) _pointerDownTime = null;
            },
            onPointerUp: (e) {
              if (!_longPressTriggered && _pointerDownTime != null && _pointerDownPosition != null) {
                final elapsed = DateTime.now().difference(_pointerDownTime!);
                final distance = (e.position - _pointerDownPosition!).distance;
                // Seek only: in select mode the text is plain (not selectable),
                // so the row's GestureDetector gets the tap and toggles. Toggling
                // here too made the two cancel out (QA1 B1).
                if (elapsed.inMilliseconds < 300 && distance < 20 && !widget.selectMode) {
                  widget.onTapTimestamp();
                }
              }
              _pointerDownTime = null;
              _pointerDownPosition = null;
            },
            onPointerCancel: (_) {
              _pointerDownTime = null;
              _pointerDownPosition = null;
            },
            child: _text(context, selectable: !widget.selectMode),
          ),
        if (widget.editMode && _isEditing && _focusNode.hasFocus)
          Padding(
            padding: const EdgeInsets.only(top: HoloSpace.s2),
            child: Wrap(
              spacing: HoloSpace.s2,
              runSpacing: HoloSpace.s2,
              children: [
                if (widget.onSplitAtCursor != null)
                  HoloTonalButton(label: 'Split at cursor', icon: HoloIcons.split, onTap: _splitAtCursor),
                if (widget.onMergeWithNext != null)
                  HoloTonalButton(label: 'Merge with next', icon: HoloIcons.merge, onTap: widget.onMergeWithNext),
              ],
            ),
          ),
      ],
    );

    final leading = widget.selectMode
        ? SizedBox(
            width: 36,
            height: 36,
            child: Center(
              child: HoloIcon(
                widget.isSelected ? HoloIcons.checkboxOn : HoloIcons.checkbox,
                size: 22,
                color: widget.isSelected ? holo.accentInk : holo.textSubtle,
                checkColor: holo.background,
              ),
            ),
          )
        : SpeakerAvatar(name: seg.speakerLabel, color: widget.speakerColor);

    Widget row = AnimatedContainer(
      duration: HoloMotion.m,
      curve: HoloMotion.out,
      margin: const EdgeInsets.only(bottom: HoloSpace.s1),
      padding: const EdgeInsets.all(HoloSpace.s3),
      decoration: BoxDecoration(
        color: tint,
        borderRadius: BorderRadius.circular(HoloRadius.control),
        // The now-playing bar sits on the start side (right in RTL).
        border: BorderDirectional(
          start: BorderSide(
            color: widget.nowPlaying && !widget.isSelected ? holo.accentInk : (tint ?? holo.background).withValues(alpha: 0),
            width: 3,
          ),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          leading,
          const SizedBox(width: HoloSpace.s3),
          Expanded(child: body),
        ],
      ),
    );

    // The once-only deep-link pulse: an accent wash fading over 300 ms.
    row = AnimatedBuilder(
      animation: _pulse,
      builder: (context, child) {
        final v = _pulse.isAnimating ? 1 - HoloMotion.out.transform(_pulse.value) : 0.0;
        if (v <= 0) return child!;
        return DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            color: holo.accent.withValues(alpha: .16 * v),
            borderRadius: BorderRadius.circular(HoloRadius.control),
          ),
          child: child,
        );
      },
      child: row,
    );

    final semanticsLabel = '${TranscriptContext.displayName(seg)}, $_time, ${seg.segmentText.trim()}';
    if (isSelectable) {
      return Semantics(
        button: true,
        toggled: widget.selectMode ? widget.isSelected : null,
        label: semanticsLabel,
        child: GestureDetector(
          onTap: widget.selectMode ? widget.onToggleSelect : null,
          behavior: HitTestBehavior.opaque,
          child: row,
        ),
      );
    }
    return Semantics(
      button: true,
      label: semanticsLabel,
      hint: 'Tap to play from here. Hold to select lines.',
      child: GestureDetector(
        // Taps on the padding / header seek; taps on the text go through the Listener above.
        onTap: widget.onTapTimestamp,
        onLongPress: widget.onLongPressSelect,
        behavior: HitTestBehavior.opaque,
        child: row,
      ),
    );
  }
}

enum _MarkKind { search, deep }

class _Mark {
  const _Mark(this.start, this.end, this.kind);
  final int start;
  final int end;
  final _MarkKind kind;
}

/// Mirrors a long press on the row body for TalkBack users (the `Listener`
/// above handles touch); kept separate so the hit area stays the full row.
class SegmentRowActions extends StatelessWidget {
  const SegmentRowActions({super.key, required this.child, required this.onTap});
  final Widget child;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => HoloPressable(onTap: onTap, child: child);
}
