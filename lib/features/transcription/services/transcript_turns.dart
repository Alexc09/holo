import 'package:vesper/core/api/transcription_client.dart';
import 'package:vesper/core/database/app_database.dart' show TranscriptSegment;

import 'speaker_linker.dart';

/// Turns a provider's segments into readable speaker turns before they are
/// stored. OpenAI's diarized reply splits at every comma ("Elena," as its own
/// row), starts each text with a space, and sometimes labels one word of a
/// handoff `Unknown`; a 15-min meeting came back as 587 rows for ~120 turns.
///
/// - Text is trimmed; empty segments are dropped.
/// - Consecutive segments of one speaker join into one turn when the gap is
///   at most [maxGapSeconds] and the turn stays within [maxTurnSeconds] and
///   [maxTurnChars]. A turn keeps the start of its first piece and the end of
///   its last, so seek and chat citations still land on it.
/// - A tiny `Unknown` piece ([isStray]) next to a known speaker folds into the
///   nearer neighbour (the next one on a tie: a diarizer usually wobbles on
///   the first word of a turn), so it never counts as a speaker.
///
/// Runs per chunk, after speaker linking (the linker and voice references
/// read the raw pieces) and before the chunk offset: a turn never spans a
/// chunk boundary, which "Swap from 05:00" relies on.
class TranscriptTurns {
  static const maxGapSeconds = 1.5;
  static const maxTurnSeconds = 60.0;
  static const maxTurnChars = 1000;
  static const strayMaxWords = 2;
  static const strayMaxSeconds = 1.0;

  static int _words(String text) => text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;

  /// A short `Unknown` piece: at most [strayMaxWords] words or under
  /// [strayMaxSeconds].
  static bool isStray(TranscriptionSegment s) =>
      s.speaker == SpeakerLinker.unknownLabel &&
      (_words(s.text) <= strayMaxWords || s.end - s.start < strayMaxSeconds);

  static List<TranscriptionSegment> merge(List<TranscriptionSegment> segments) {
    final segs = [
      for (final s in segments)
        if (s.text.trim().isNotEmpty)
          TranscriptionSegment(speaker: s.speaker, start: s.start, end: s.end, text: s.text.trim()),
    ];
    if (segs.isEmpty) return segs;

    // Fold strays: relabel each onto its nearer known neighbour and mark it,
    // so the join below ignores the gap/size limits for it.
    final folded = List<bool>.filled(segs.length, false);
    final speakers = [for (final s in segs) s.speaker];
    bool known(int i) => segs[i].speaker != SpeakerLinker.unknownLabel;
    for (var i = 0; i < segs.length; i++) {
      if (!isStray(segs[i])) continue;
      var prev = i - 1;
      while (prev >= 0 && isStray(segs[prev])) {
        prev--;
      }
      var next = i + 1;
      while (next < segs.length && isStray(segs[next])) {
        next++;
      }
      final hasPrev = prev >= 0 && known(prev);
      final hasNext = next < segs.length && known(next);
      if (!hasPrev && !hasNext) continue;
      final int target;
      if (hasPrev && hasNext) {
        final gapPrev = segs[i].start - segs[prev].end;
        final gapNext = segs[next].start - segs[i].end;
        target = gapPrev < gapNext ? prev : next;
      } else {
        target = hasPrev ? prev : next;
      }
      speakers[i] = segs[target].speaker;
      folded[i] = true;
    }

    final out = <TranscriptionSegment>[];
    // The last turn is a stray that started it (folded onto the next speaker).
    var lastFolded = false;
    for (var i = 0; i < segs.length; i++) {
      final s = segs[i];
      final speaker = speakers[i];
      if (out.isNotEmpty && out.last.speaker == speaker) {
        final turn = out.last;
        final fits = s.start - turn.end <= maxGapSeconds &&
            s.end - turn.start <= maxTurnSeconds &&
            turn.text.length + 1 + s.text.length <= maxTurnChars;
        if (fits || folded[i] || lastFolded) {
          out[out.length - 1] = TranscriptionSegment(
            speaker: speaker,
            start: turn.start < s.start ? turn.start : s.start,
            end: turn.end > s.end ? turn.end : s.end,
            text: '${turn.text} ${s.text}',
          );
          lastFolded = false;
          continue;
        }
      }
      out.add(TranscriptionSegment(speaker: speaker, start: s.start, end: s.end, text: s.text));
      lastFolded = folded[i];
    }
    return out;
  }

  /// After two speakers were merged into one (D23): which stored lines now
  /// read as one turn. Walks [segments] in order and puts a line in the turn
  /// before it when both have the same speaker, at least one of the two was
  /// the merged-away speaker's ([mergedIds]), no chunk cut ([cutsMs], a
  /// line at or after a cut belongs to the later part) lies between them,
  /// and the turn stays within [maxGapSeconds], [maxTurnSeconds] and
  /// [maxTurnChars], as [merge] does for new transcripts. Each returned run
  /// is one turn, in order; runs of one line are left out.
  static List<List<TranscriptSegment>> storedRuns(
    List<TranscriptSegment> segments, {
    required Set<int> mergedIds,
    List<int> cutsMs = const [],
  }) {
    final runs = <List<TranscriptSegment>>[];
    List<TranscriptSegment>? turn;
    var chars = 0;
    var end = 0;
    for (final s in segments) {
      final text = s.segmentText.trim();
      final last = turn?.last;
      if (turn != null &&
          last != null &&
          last.speakerId == s.speakerId &&
          (mergedIds.contains(last.id) || mergedIds.contains(s.id)) &&
          !cutsMs.any((c) => last.startMs < c && c <= s.startMs) &&
          s.startMs - end <= maxGapSeconds * 1000 &&
          s.endMs - turn.first.startMs <= maxTurnSeconds * 1000 &&
          chars + 1 + text.length <= maxTurnChars) {
        turn.add(s);
        chars += 1 + text.length;
        if (s.endMs > end) end = s.endMs;
        continue;
      }
      if (turn != null && turn.length > 1) runs.add(turn);
      turn = [s];
      chars = text.length;
      end = s.endMs;
    }
    if (turn != null && turn.length > 1) runs.add(turn);
    return runs;
  }

  /// [result] with its segments merged into turns; the full text is kept.
  static TranscriptionResult apply(TranscriptionResult result) => TranscriptionResult(
        fullText: result.fullText,
        segments: merge(result.segments),
        speakerLinks: result.speakerLinks,
        linkInputTokens: result.linkInputTokens,
        linkOutputTokens: result.linkOutputTokens,
      );
}
