import '../../../core/database/app_database.dart';
import '../../voices/models/voice_matches.dart';
import 'speaker_linker.dart';
import 'transcript_turns.dart';

/// What a "Match speakers" action produced: the new [links] (already saved)
/// and, for actions that rewrote segments (swap, merge), an [undo] that puts
/// the rows and the links back.
class SpeakerMatchResult {
  const SpeakerMatchResult(this.links, {this.undo});
  final SpeakerLinks links;
  final Future<void> Function()? undo;
}

/// The recording page's side of the cross-chunk speaker fix:
/// applies the user's answers from the "Match speakers" tray to the database
/// (D1 helpers) and to the [SpeakerLinks] record, which it saves after each
/// action. Callers invalidate `transcriptProvider` afterwards.
class SpeakerMatchService {
  SpeakerMatchService(this._db, this.transcriptId);
  final AppDatabase _db;
  final String transcriptId;

  /// The links stored with [transcript], or null (old transcripts, single
  /// request).
  static SpeakerLinks? of(Transcript transcript) => SpeakerLinks.decode(transcript.speakerLinks);

  /// "Looks right": the join at [chunkIndex] is confirmed as it is.
  Future<SpeakerLinks> confirm(SpeakerLinks links, int chunkIndex) async {
    final next = links.afterConfirm(chunkIndex);
    await _db.saveSpeakerLinks(transcriptId, next.encode());
    return next;
  }

  /// "Swap A ↔ B" from the boundary's start: segments from [boundary.startSec]
  /// on exchange the two speakers, then the join counts as confirmed.
  Future<SpeakerMatchResult> swap(SpeakerLinks links, BoundaryLink boundary, {required String a, required String b}) async {
    final snapshot = await _db.swapSpeakersFrom(transcriptId, fromMs: (boundary.startSec * 1000).round(), a: a, b: b);
    final next = links.afterConfirm(boundary.chunkIndex, swapped: true, a: a, b: b);
    await _db.saveSpeakerLinks(transcriptId, next.encode());
    return SpeakerMatchResult(next, undo: () async {
      await _db.restoreSpeakerSnapshot(snapshot);
      await _db.saveSpeakerLinks(transcriptId, links.encode());
    });
  }

  /// "Same person as …": every segment of [from] becomes [to] ([mergeInto]).
  Future<SpeakerMatchResult> merge(SpeakerLinks links, {required String from, required String to}) async {
    final undo = await mergeInto(links, from: from, to: to);
    return SpeakerMatchResult(links.afterMerge(from: from, to: to), undo: undo);
  }

  /// Folds speaker [from] into [to] (the tray's "Same person as …", and a
  /// rename to a name another speaker already has, D23): every segment of
  /// [from] takes [to]'s id and name, then lines that now run on in one
  /// voice join into one turn ([TranscriptTurns.storedRuns]; never across a
  /// chunk cut, which Swap relies on), and chat citations of a joined line
  /// move to the line it joined. [links] is null for a recording transcribed
  /// in one request. Returns the Undo, which puts every line, the citations
  /// and the links back as they were.
  Future<Future<void> Function()> mergeInto(SpeakerLinks? links, {required String from, required String to}) async {
    final before = await _db.getSegments(transcriptId);
    var sources = const <String, String>{};
    Future<void> Function()? restoreMatch;
    await _db.transaction(() async {
      await _db.mergeSpeakers(transcriptId, from: from, to: to);
      // [from] is gone: so is its voice-profile match or look-alike note.
      restoreMatch = await dropVoiceMatch(from);
      final runs = TranscriptTurns.storedRuns(
        await _db.getSegments(transcriptId),
        mergedIds: {for (final s in before) if (s.speakerId == from) s.id},
        cutsMs: [for (final b in links?.boundaries ?? const <BoundaryLink>[]) (b.startSec * 1000).round()],
      );
      final absorbed = <int, int>{};
      for (final run in runs) {
        // The first line keeps its id; chat sources citing the others move to it.
        await _db.updateSegmentTiming(
          run.first.id,
          startMs: run.first.startMs,
          endMs: run.map((s) => s.endMs).reduce((a, b) => a > b ? a : b),
          segmentText: run.map((s) => s.segmentText.trim()).join(' '),
        );
        for (final s in run.skip(1)) {
          await _db.deleteSegment(s.id);
          absorbed[s.id] = run.first.id;
        }
      }
      sources = await _db.repointChatSources(transcriptId, absorbed);
      if (runs.isNotEmpty) await _db.reorderSegments(await _db.getSegments(transcriptId));
      if (links != null) await _db.saveSpeakerLinks(transcriptId, links.afterMerge(from: from, to: to).encode());
    });
    return () => _db.transaction(() async {
          await _db.restoreSegments(transcriptId, before);
          await _db.restoreChatSources(sources);
          if (links != null) await _db.saveSpeakerLinks(transcriptId, links.encode());
          await restoreMatch?.call();
        });
  }

  /// A rename or merge of [speakerId] means its voice-profile match (or its
  /// "sounded alike" note) no longer holds: drops it from
  /// `transcripts.voiceMatches`. Returns the Undo, which puts the column back
  /// as it was, or null when the speaker had neither.
  Future<Future<void> Function()?> dropVoiceMatch(String speakerId) async {
    final row = await (_db.select(_db.transcripts)..where((t) => t.id.equals(transcriptId))).getSingleOrNull();
    final before = row?.voiceMatches;
    final matches = VoiceMatches.decode(before);
    if (!matches.isMatched(speakerId) && !matches.lookAlike.containsKey(speakerId)) return null;
    await _db.saveVoiceMatches(transcriptId, matches.withoutSpeaker(speakerId).encode());
    return () => _db.saveVoiceMatches(transcriptId, before);
  }

  /// "Keep separate": [label] really is another person.
  Future<SpeakerLinks> keep(SpeakerLinks links, String label) async {
    final next = links.afterKeep(label);
    await _db.saveSpeakerLinks(transcriptId, next.encode());
    return next;
  }
}
