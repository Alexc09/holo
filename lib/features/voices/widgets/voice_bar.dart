// The 30 s bar (design v2-voice.js `vpBar`, v2-voice.css `.vp-bar`): one
// segment per clip in the person's colour, a gap for each 1 s pause between
// clips, the rest of the 30 s empty. The pauses don't count toward the 30 s,
// so with a full profile the bar spans 30 s + the pauses.
//
// Small (6 dp, list rows) or big (14 dp, a person's page). On the big bar the
// segment being played is drawn lighter with a fill growing over it
// ("Play as the AI hears it", or one clip's Play). Nothing else moves.

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../../core/theme/holo_theme_ext.dart';
import '../../settings/widgets/settings_kit.dart' show plural;
import '../models/voice_models.dart';
import '../voice_limits.dart';

/// "8.4 s", "24 s": seconds to a tenth, without a trailing ".0" (`vpSec`).
String voiceSec(int ms) {
  final tenths = (ms / kVoiceShownStepMs).round();
  return tenths % 10 == 0 ? '${tenths ~/ 10} s' : '${(tenths / 10).toStringAsFixed(1)} s';
}

/// "3 clips · 24 s of 30 s", or "3 clips · Full" (`vpUse`).
String voiceUse(int clipCount, int totalMs) => totalMs >= kVoiceMaxMs
    ? '${plural(clipCount, 'clip')} · Full'
    : '${plural(clipCount, 'clip')} · ${voiceSec(totalMs)} of ${kVoiceMaxMs ~/ 1000} s';

/// [voiceUse] for a saved person.
String voicePersonUse(VoicePerson p) => voiceUse(p.clips.length, p.totalMs);

/// Where a clip came from, short (`vpName`): the recording's title,
/// "Recorded live", or the file's name.
String voiceClipName(ProfileClip c) => switch (c.source) {
      VoiceClipSource.recording => (c.sourceTitle ?? '').trim().isEmpty ? 'A recording' : c.sourceTitle!.trim(),
      VoiceClipSource.live => 'Recorded live',
      VoiceClipSource.file => (c.sourceTitle ?? '').trim().isEmpty ? 'A file' : c.sourceTitle!.trim(),
    };

/// The bar's span and each segment's place on it, as fractions of the width.
class VoiceBarLayout {
  VoiceBarLayout(List<int> clipMs) : segments = _segments(clipMs);

  /// (start, end) of each clip's segment, 0–1, in clip order.
  final List<({double start, double end})> segments;

  static List<({double start, double end})> _segments(List<int> clipMs) {
    if (clipMs.isEmpty) return const [];
    final total = clipMs.fold(0, (n, ms) => n + ms);
    final gaps = (clipMs.length - 1) * kVoiceGapSameMs;
    final span = (total + gaps) > kVoiceMaxMs ? total + gaps : kVoiceMaxMs;
    final out = <({double start, double end})>[];
    var at = 0;
    for (var i = 0; i < clipMs.length; i++) {
      if (i > 0) at += kVoiceGapSameMs;
      out.add((start: at / span, end: (at + clipMs[i]) / span));
      at += clipMs[i];
    }
    return out;
  }
}

/// Where playback is on the bar: the segment and how much of it has played.
@immutable
class VoiceBarPlayhead {
  const VoiceBarPlayhead(this.index, this.progress);
  final int index;

  /// 0–1 of that segment.
  final double progress;

  @override
  bool operator ==(Object other) => other is VoiceBarPlayhead && other.index == index && other.progress == progress;

  @override
  int get hashCode => Object.hash(index, progress);
}

class VoiceBar extends StatelessWidget {
  const VoiceBar({
    super.key,
    required this.clipMs,
    required this.colorIndex,
    this.big = false,
    this.inGroup = false,
    this.playhead,
  });

  final List<int> clipMs;

  /// The person's speaker colour (`--spk-N`).
  final int colorIndex;

  /// 14 dp on a person's page; 6 dp in a list row.
  final bool big;

  /// In a Settings group row (`.group .vp-row`): surface-3 track, gaps in the
  /// row's surface. Otherwise surface-2 track, gaps in the page background.
  final bool inGroup;

  /// Only on the big bar while something plays.
  final ValueListenable<VoiceBarPlayhead?>? playhead;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final color = h.speakerColorAt(colorIndex);
    final layout = VoiceBarLayout(clipMs);
    Widget paint(VoiceBarPlayhead? at) => CustomPaint(
          size: Size.infinite,
          painter: _VoiceBarPainter(
            layout: layout,
            color: color,
            track: inGroup ? h.raisedHigh : h.raised,
            gap: inGroup ? h.surface : h.background,
            big: big,
            playhead: big ? at : null,
          ),
        );
    return ExcludeSemantics(
      child: Padding(
        // `.vp-bar` margin 6 / 0 / 4; `.is-big` s3 above and below.
        padding: big
            ? const EdgeInsets.symmetric(vertical: HoloSpace.s3)
            : const EdgeInsets.only(top: 6, bottom: HoloSpace.s1),
        child: SizedBox(
          height: big ? 14 : 6,
          width: double.infinity,
          child: playhead == null
              ? paint(null)
              : ValueListenableBuilder<VoiceBarPlayhead?>(valueListenable: playhead!, builder: (_, at, _) => paint(at)),
        ),
      ),
    );
  }
}

class _VoiceBarPainter extends CustomPainter {
  _VoiceBarPainter({
    required this.layout,
    required this.color,
    required this.track,
    required this.gap,
    required this.big,
    required this.playhead,
  });

  final VoiceBarLayout layout;
  final Color color;
  final Color track;
  final Color gap;
  final bool big;
  final VoiceBarPlayhead? playhead;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = big ? HoloRadius.sm : size.height / 2;
    final whole = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius));
    canvas.save();
    canvas.clipRRect(whole);
    canvas.drawRect(Offset.zero & size, Paint()..color = track);
    final segs = layout.segments;
    // color-mix(--c 70 % / 45 % / 30 %, --surface-2).
    final segColor = Color.lerp(track, color, big ? .45 : .70)!;
    final playingColor = Color.lerp(track, color, .30)!;
    final gapPaint = Paint()..color = gap;
    for (var i = 0; i < segs.length; i++) {
      final s = segs[i];
      final x0 = s.start * size.width, x1 = s.end * size.width;
      if (i > 0) {
        final prev = segs[i - 1].end * size.width;
        canvas.drawRect(Rect.fromLTRB(prev, 0, x0, size.height), gapPaint);
      }
      final playing = playhead != null && playhead!.index == i;
      canvas.drawRect(Rect.fromLTRB(x0, 0, x1, size.height), Paint()..color = playing ? playingColor : segColor);
      if (playing) {
        final p = playhead!.progress.clamp(0.0, 1.0);
        canvas.drawRect(Rect.fromLTRB(x0, 0, x0 + (x1 - x0) * p, size.height), Paint()..color = color);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_VoiceBarPainter old) =>
      old.color != color ||
      old.track != track ||
      old.gap != gap ||
      old.big != big ||
      old.playhead != playhead ||
      !_same(old.layout.segments, layout.segments);

  static bool _same(List<({double start, double end})> a, List<({double start, double end})> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
