import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/utils/duration_formatter.dart';

/// Builds the transcript text that is sent to a model, from the stored
/// segments. Speaker names come from each segment's `speakerLabel` (the
/// user-editable name, defaulting to the diarization id A/B/C…), so renaming
/// a speaker before summarizing or asking gives named attribution. An
/// unnamed speaker reaches the model as "Speaker B", never a bare "B" (which
/// the model copied into prose: "Samantha and B reviewed…").
class TranscriptContext {
  TranscriptContext._();

  /// The label as stored, falling back to the diarization id. The transcript
  /// screen's own chips use this.
  static String speakerName(TranscriptSegment segment) {
    final label = segment.speakerLabel.trim();
    return label.isEmpty ? segment.speakerId : label;
  }

  /// A diarization id rather than a name: "A", "BB", "2", "spk_30",
  /// "spk:30" (Gemini), "Unknown", "@".
  static final _idLike = RegExp(r'^([A-Za-z]{1,2}|\d{1,3}|spk[_:]\d+|unknown|[^A-Za-z0-9]*)$', caseSensitive: false);

  /// False while the speaker still carries the provider's id (nobody renamed
  /// them and no voice match named them).
  static bool isNamed(TranscriptSegment segment) => _isNamed(segment.speakerId, segment.speakerLabel);

  static bool _isNamed(String speakerId, String speakerLabel) {
    final label = speakerLabel.trim();
    if (label.isEmpty) return false;
    return !(label == speakerId.trim() && _idLike.hasMatch(label));
  }

  /// The name the AI sees and chat sources show: the speaker's name, else
  /// "Speaker B", or "Unknown speaker" for an unattributed line.
  static String displayName(TranscriptSegment segment) => nameFor(segment.speakerId, segment.speakerLabel);

  /// [displayName] from a speaker id and its stored label, for places with
  /// no segment at hand (speaker trays, the "Said by" filter, which only has
  /// labels: pass the label as both).
  static String nameFor(String speakerId, String speakerLabel) {
    if (_isNamed(speakerId, speakerLabel)) return speakerLabel.trim();
    final id = speakerId.trim();
    if (!RegExp(r'[A-Za-z0-9]').hasMatch(id) || id.toLowerCase() == 'unknown') return 'Unknown speaker';
    return 'Speaker $id';
  }

  /// Distinct speaker names (as [displayName]) in order of first appearance.
  static List<String> speakers(List<TranscriptSegment> segments) {
    final seen = <String>{};
    final result = <String>[];
    for (final seg in segments) {
      final name = displayName(seg);
      if (seen.add(name)) result.add(name);
    }
    return result;
  }

  /// [speakers] that have no name yet ("Speaker B", "Unknown speaker").
  static List<String> unnamedSpeakers(List<TranscriptSegment> segments) {
    final seen = <String>{};
    return [
      for (final seg in segments)
        if (!isNamed(seg) && seen.add(displayName(seg))) displayName(seg),
    ];
  }

  /// Tells the model not to name the [unnamed] speakers; '' when there are
  /// none.
  static String unnamedSpeakerNote(List<String> unnamed) {
    if (unnamed.isEmpty) return '';
    final who = unnamed.length == 1
        ? unnamed.first
        : '${unnamed.sublist(0, unnamed.length - 1).join(', ')} and ${unnamed.last}';
    final verb = unnamed.length == 1 ? 'has' : 'have';
    return '$who $verb not been named. Write ${unnamed.length == 1 ? 'that' : 'each'} exactly as shown, '
        'never as a bare letter, and do not give ${unnamed.length == 1 ? 'them a name' : 'them names'}, '
        'even one mentioned in the conversation.';
  }

  /// A speaker-attributed transcript like:
  ///   Alice: ...
  ///   Bob: ...
  /// Consecutive segments from the same speaker are merged onto one line.
  /// Returns null when there are no usable segments, so the caller can fall
  /// back to the flat `fullText`. Used for summaries.
  static String? speakerLabeledText(List<TranscriptSegment> segments) {
    if (segments.isEmpty) return null;

    final buffer = StringBuffer();
    String? currentSpeaker;
    for (final seg in segments) {
      final text = seg.segmentText.trim();
      if (text.isEmpty) continue;

      final speaker = displayName(seg);
      if (speaker != currentSpeaker) {
        if (buffer.isNotEmpty) buffer.writeln();
        buffer.write('$speaker: $text');
        currentSpeaker = speaker;
      } else {
        buffer.write(' $text');
      }
    }

    final result = buffer.toString().trim();
    return result.isEmpty ? null : result;
  }

  /// A transcript with one line per segment and a stable handle the model
  /// can cite:
  ///   [#1 0:00] Emma: Okay, let's start.
  ///   [#2 0:21] Daniel: ...
  /// Handles are 1-based positions in [segments]; [CitableTranscript.segmentIdFor]
  /// maps a handle back to the segment's database id so a citation survives
  /// later edits. Used for chat.
  static CitableTranscript citable(List<TranscriptSegment> segments) {
    final buffer = StringBuffer();
    final ids = <int, int>{};
    var handle = 0;
    for (final seg in segments) {
      final text = seg.segmentText.trim();
      if (text.isEmpty) continue;
      handle++;
      ids[handle] = seg.id;
      if (buffer.isNotEmpty) buffer.writeln();
      buffer.write('[#$handle ${timestamp(seg.startMs)}] ${displayName(seg)}: $text');
    }
    return CitableTranscript._(buffer.toString(), ids);
  }

  /// "3:59" / "1:02:07" for a position in milliseconds.
  static String timestamp(int ms) {
    final d = Duration(milliseconds: ms);
    if (d.inHours > 0) return DurationFormat.clock(d);
    final m = d.inMinutes;
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }
}

class CitableTranscript {
  /// The text sent to the model.
  final String text;
  final Map<int, int> _segmentIdByHandle;

  const CitableTranscript._(this.text, this._segmentIdByHandle);

  bool get isEmpty => text.isEmpty;
  int get lineCount => _segmentIdByHandle.length;

  /// Database id of the segment behind a cited handle, or null when the
  /// model made the handle up.
  int? segmentIdFor(int handle) => _segmentIdByHandle[handle];
}
