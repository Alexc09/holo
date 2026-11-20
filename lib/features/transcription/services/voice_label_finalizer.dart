import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/features/voices/models/voice_matches.dart';
import 'package:holo/features/voices/services/voice_labels.dart';

import 'speaker_linker.dart';

/// Turns a finished transcript's voice labels into the speakers it is saved
/// with (only when people were picked for it):
/// - unnamed speakers, look-alikes (`vpx:`) included, are lettered A, B, C…
///   in order of first appearance;
/// - people matched from a voice profile (`vp:<id>`) get the next letters as
///   their speaker id, with the person's name as the label;
/// - `Unknown` (and anything that isn't a speaker label) is kept as it is.
/// The [VoiceMatches] say which letters were named and which sound like
/// several people.
class VoiceLabelFinalizer {
  /// [names]: profile id → name for the people picked for this run.
  static (TranscriptionResult, VoiceMatches) finalize(TranscriptionResult result, Map<String, String> names) {
    String? personName(String label) {
      final id = VoiceLabels.profileOf(label);
      return id == null ? null : names[id];
    }

    final unnamed = <String>[];
    final matched = <String>[];
    for (final s in result.segments) {
      final l = s.speaker;
      if (!SpeakerLinker.isSpeakerLabel(l)) continue;
      final list = personName(l) != null ? matched : unnamed;
      if (!list.contains(l)) list.add(l);
    }

    final mapping = <String, String>{};
    var next = 0;
    for (final l in [...unnamed, ...matched]) {
      mapping[l] = letter(next++);
    }

    final matches = <String, VoiceMatch>{};
    final lookAlike = <String, List<String>>{};
    for (final l in matched) {
      matches[mapping[l]!] = VoiceMatch(profileId: VoiceLabels.profileOf(l)!, name: personName(l)!);
    }
    for (final l in unnamed) {
      final ids = VoiceLabels.lookAlikeOf(l);
      if (ids == null) continue;
      final alike = [for (final id in ids) ?names[id]]..sort();
      if (alike.length >= 2) lookAlike[mapping[l]!] = alike;
    }

    final segments = [
      for (final s in result.segments)
        TranscriptionSegment(
          speaker: mapping[s.speaker] ?? s.speaker,
          start: s.start,
          end: s.end,
          text: s.text,
          label: personName(s.speaker),
        ),
    ];
    return (
      TranscriptionResult(
        fullText: result.fullText,
        segments: segments,
        speakerLinks: result.speakerLinks?.relabel(mapping),
        linkInputTokens: result.linkInputTokens,
        linkOutputTokens: result.linkOutputTokens,
      ),
      VoiceMatches(matched: matches, lookAlike: lookAlike),
    );
  }

  /// [segments] with pinned labels shown as names ("Sarah", "Sarah or
  /// Mike"), for the live "COMING IN" text before the final letters exist.
  static List<TranscriptionSegment> showNames(List<TranscriptionSegment> segments, Map<String, String> names) => [
        for (final s in segments)
          VoiceLabels.isPinned(s.speaker)
              ? TranscriptionSegment(
                  speaker: SpeakerLinker.displayLabel(s.speaker, names),
                  start: s.start,
                  end: s.end,
                  text: s.text,
                )
              : s,
      ];

  /// 0 → A … 25 → Z, 26 → AA …
  static String letter(int i) {
    var n = i;
    var out = '';
    do {
      out = String.fromCharCode(65 + n % 26) + out;
      n = n ~/ 26 - 1;
    } while (n >= 0);
    return out;
  }
}
