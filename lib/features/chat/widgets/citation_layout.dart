import '../../../core/utils/transcript_context.dart';

/// One cited transcript line, in the order the answer listed its sources.
class CitedLine {
  const CitedLine({
    required this.number,
    required this.segmentId,
    required this.orderIndex,
    required this.startMs,
    required this.speakerId,
    required this.speaker,
    required this.text,
    this.recordingId,
    this.recordingTitle,
    this.deleted = false,
  });

  /// A line of a recording deleted since the answer (Ask across
  /// recordings): its card says "Recording deleted" and opens nothing.
  const CitedLine.deleted({required this.number, required String this.recordingId})
      : segmentId = -1,
        orderIndex = 0,
        startMs = 0,
        speakerId = '',
        speaker = '',
        text = '',
        recordingTitle = null,
        deleted = true;

  /// 1-based source number as shown in the marker and the Sources card.
  final int number;
  final int segmentId;
  final int orderIndex;
  final int startMs;
  final String speakerId;
  final String speaker;
  final String text;

  /// Set for answers across recordings: the card leads with the title.
  final String? recordingId;
  final String? recordingTitle;
  final bool deleted;

  String get time => TranscriptContext.timestamp(startMs);

  /// The speaker-colour key: speaker ids repeat between recordings.
  String get colorKey => recordingId == null ? speakerId : '$recordingId/$speakerId';
}

/// Where each numbered marker goes in a finished answer:
/// the answer is split into lines; each source is
/// matched to the line that quotes its time, else to the line sharing the
/// most words (≥ 5 letters) with it, else to the last non-empty line. Pure.
class CitationLayout {
  const CitationLayout({required this.lines, required this.markersByLine});

  /// The answer text split on '\n'.
  final List<String> lines;

  /// line index → source numbers to show after that line, in order.
  final Map<int, List<int>> markersByLine;

  static CitationLayout build(String text, List<CitedLine> sources) {
    final lines = text.split('\n');
    final markers = <int, List<int>>{};
    if (sources.isEmpty) return CitationLayout(lines: lines, markersByLine: markers);
    for (final s in sources) {
      final j = lineFor(lines, s);
      final list = markers.putIfAbsent(j, () => <int>[]);
      if (!list.contains(s.number)) list.add(s.number);
    }
    return CitationLayout(lines: lines, markersByLine: markers);
  }

  static final _word = RegExp(r'\W+');

  static List<String> words(String s) =>
      s.toLowerCase().split(_word).where((w) => w.length > 4).toSet().toList();

  /// The best line for [source]; see [build].
  static int lineFor(List<String> lines, CitedLine source) {
    final time = RegExp('(^|[^\\d:])${RegExp.escape(source.time)}([^\\d:]|\$)');
    final ws = words(source.text);
    var best = -1;
    var bestScore = 0.0;
    for (var j = 0; j < lines.length; j++) {
      final ln = lines[j];
      if (ln.trim().isEmpty) continue;
      final l = ln.toLowerCase();
      var score = time.hasMatch(ln) ? 100.0 : 0.0;
      for (final w in ws) {
        if (l.contains(w)) score += 1;
      }
      if (RegExp(r'^\s*[•\-*]').hasMatch(ln)) score += 0.1;
      if (score > bestScore) {
        bestScore = score;
        best = j;
      }
    }
    if (best >= 0 && bestScore >= 1) return best;
    for (var j = lines.length - 1; j >= 0; j--) {
      if (lines[j].trim().isNotEmpty) return j;
    }
    return 0;
  }
}
