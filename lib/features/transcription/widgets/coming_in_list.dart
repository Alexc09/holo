import 'package:flutter/material.dart';

import '../../../core/api/transcription_client.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/transcript_context.dart';
import '../services/background_transcription_manager.dart';
import 'transcript_states.dart' show orderedSpeakerColorsFor;

/// "COMING IN": the transcript building up while a chunked job runs.
/// Shows only text that really exists: the finished, in-order
/// chunks from [partialTranscriptProvider]. No typing caret (partials land a
/// whole chunk at a time, so a caret would fake live typing) and no made-up
/// lines; a chunk's rows fade and rise in once when it lands (260 ms, 6 px,
/// the design's values), rows already on screen never re-animate, and under
/// reduced motion they simply appear.
///
/// Speaker labels are the provider's raw per-chunk labels ("A", "B"…), the
/// same ones the saved transcript gets; colours come from the shared
/// [orderedSpeakerColorsFor] rule, so they match the final transcript.
class ComingInList extends StatelessWidget {
  const ComingInList({super.key, required this.partial, this.provisionalSpeakers = false});
  final PartialTranscript partial;

  /// The labels are per part and get matched when all parts are in (D2
  /// `provisionalSpeakers`): say so under the label.
  final bool provisionalSpeakers;

  /// Row [i]'s key: stable across chunks (rows only ever append), so a row's
  /// state, and its one-shot entrance, survive the rebuild.
  static Key rowKey(int i) => ValueKey('coming-in-$i');

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    final segments = partial.segments;
    if (segments.isEmpty) return const SizedBox.shrink();
    final colors = orderedSpeakerColorsFor(context, segments.map((s) => s.speaker));
    return Semantics(
      container: true,
      label: 'Transcript so far, ${partial.chunksDone} of ${partial.totalChunks} parts',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            // Tight under the card.
            padding: EdgeInsets.only(bottom: provisionalSpeakers ? HoloSpace.s1 : 0),
            child: ExcludeSemantics(
              child: Text(
                'COMING IN',
                style: t.caption.copyWith(color: holo.textSubtle, fontWeight: FontWeight.w600, letterSpacing: 0.08 * 12),
              ),
            ),
          ),
          if (provisionalSpeakers)
            Padding(
              padding: const EdgeInsets.only(bottom: HoloSpace.s3),
              child: Text('Speaker names may change when all parts are in.', style: t.caption.copyWith(color: holo.textMuted)),
            ),
          for (var i = 0; i < segments.length; i++) ...[
            if (i > 0) const SizedBox(height: HoloSpace.s4),
            _RisingRow(
              key: rowKey(i),
              child: _Row(segment: segments[i], color: colors[segments[i].speaker] ?? holo.speakerColorAt(colors.length)),
            ),
          ],
        ],
      ),
    );
  }
}

/// One-shot entrance (opacity 0→1, 6 px rise,
/// 260 ms, ease-out). Plays once when the row is first built; a rebuild with
/// the same key keeps this State, so the row never animates again.
class _RisingRow extends StatefulWidget {
  const _RisingRow({super.key, required this.child});
  final Widget child;

  static const duration = Duration(milliseconds: 260);
  static const rise = 6.0;

  @override
  State<_RisingRow> createState() => _RisingRowState();
}

class _RisingRowState extends State<_RisingRow> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: _RisingRow.duration);
  late final Animation<double> _t = CurvedAnimation(parent: _c, curve: HoloMotion.out);
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // MediaQuery (reduced motion) is an inherited widget: read it here, not
    // in initState (harness bug H7). Reduced motion: appear instantly.
    if (_started) return;
    _started = true;
    if (context.reduceMotion) {
      _c.value = 1;
    } else {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _t,
      child: AnimatedBuilder(
        animation: _t,
        child: widget.child,
        builder: (context, child) => Transform.translate(
          offset: Offset(0, _RisingRow.rise * (1 - _t.value)),
          child: child,
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.segment, required this.color});
  final TranscriptionSegment segment;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    final time = TranscriptContext.timestamp((segment.start * 1000).round());
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s1),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // `.b-dot`: 10 px, 4 px halo at 16 %.
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                boxShadow: [BoxShadow(color: color.withValues(alpha: .16), spreadRadius: 4)],
              ),
            ),
          ),
          const SizedBox(width: HoloSpace.s3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Flexible(
                      child: Text(
                        segment.speaker,
                        style: t.caption.copyWith(color: holo.textMuted, fontWeight: FontWeight.w600),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: HoloSpace.s2),
                    Text(time, style: HoloType.tabular(t.caption.copyWith(color: holo.textSubtle))),
                  ],
                ),
                const SizedBox(height: 2),
                Text(segment.text, style: t.body),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
