import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/services/device_storage.dart';
import '../../home/providers/recordings_provider.dart';
import '../../home/services/recording_rename.dart';
import '../providers/transcription_provider.dart';
import '../services/speaker_match_service.dart';
import '../services/transcript_edit_service.dart';

/// The recording page's database work (R9): rename, move, delete, speaker
/// rename and merge, line edits, split and merge, each followed by the
/// provider refreshes the page relies on. No widgets, no toasts: the page
/// asks, shows the toast and wires the Undo this returns, so these run in
/// unit tests on an in-memory database.
///
/// [invalidate] is `ref.invalidate` (a `WidgetRef`, `Ref` or
/// `ProviderContainer`).
class RecordingActions {
  RecordingActions(this.db, this.recordingId, {required this.invalidate});

  final AppDatabase db;
  final String recordingId;
  final void Function(ProviderOrFamily provider) invalidate;

  /// Transcribe again: takes the transcript and summary out of sight (the
  /// chat and your own tags stay) until the new run saves its transcript; a
  /// run that ends without one brings them back (HeldTranscriptQueries). The
  /// chat is not invalidated: it follows the transcript (ChatViewModel), so
  /// an answer still coming in finishes and is kept. [summary]: what the
  /// new transcript does with the summary (the dialog's answer).
  Future<void> resetTranscription({TranscribeAgainSummary summary = TranscribeAgainSummary.asSettings}) async {
    await db.resetTranscription(recordingId, summary: summary);
    invalidate(transcriptProvider(recordingId));
  }

  /// The audio file follows the title when it can (recording_rename.dart).
  Future<void> rename(String name) async {
    await renameRecording(db, recordingId, name);
    invalidate(recordingsProvider);
  }

  Future<void> moveToFolder(String folder) async {
    await db.updateRecording(RecordingsCompanion(id: Value(recordingId), folder: Value(folder)));
    invalidate(recordingsProvider);
    invalidate(foldersProvider);
  }

  Future<List<TranscriptSegment>> segments(String transcriptId) => db.getSegments(transcriptId);

  /// The Match speakers service for this transcript.
  SpeakerMatchService matchService(String transcriptId) => SpeakerMatchService(db, transcriptId);

  /// Renames [speakerId] to [to] everywhere in the transcript; a rename
  /// means a voice-profile match (or "sounded alike") was wrong, so that
  /// goes too. Returns the Undo: the old name [from], the match, then a
  /// refresh. After a voice save the Undo leaves the clip (D3.4).
  Future<Future<void> Function()> renameSpeaker(
    String transcriptId,
    String speakerId, {
    required String from,
    required String to,
  }) async {
    final service = TranscriptEditService(db);
    await service.renameSpeaker(transcriptId, speakerId, to);
    final restoreMatch = await SpeakerMatchService(db, transcriptId).dropVoiceMatch(speakerId);
    invalidate(transcriptProvider(recordingId));
    return () async {
      await service.renameSpeaker(transcriptId, speakerId, from);
      await restoreMatch?.call();
      invalidate(transcriptProvider(recordingId));
    };
  }

  /// D23: [from] is the same person as [to]. Same code path as Match
  /// speakers' "Same person as …" ([SpeakerMatchService.mergeInto]); also
  /// drops [from]'s voice-profile match. Returns the Undo: the merge, then a
  /// refresh while [stillOpen].
  Future<Future<void> Function()> mergeSpeakerInto(
    Transcript transcript, {
    required String from,
    required String to,
    bool Function()? stillOpen,
  }) async {
    final service = SpeakerMatchService(db, transcript.id);
    final undo = await service.mergeInto(SpeakerMatchService.of(transcript), from: from, to: to);
    invalidate(transcriptProvider(recordingId));
    return () async {
      await undo();
      if (stillOpen?.call() ?? true) invalidate(transcriptProvider(recordingId));
    };
  }

  Future<void> editText(TranscriptSegment seg, String text) async {
    await TranscriptEditService(db).editSegmentText(seg.id, text, seg.transcriptId);
    invalidate(transcriptProvider(recordingId));
  }

  /// Splits [seg] at character [at]. Returns the Undo (merges the two
  /// halves back; nothing when either is gone).
  Future<Future<void> Function()> split(TranscriptSegment seg, int at) async {
    final service = TranscriptEditService(db);
    await service.splitSegment(seg, at, seg.transcriptId);
    invalidate(transcriptProvider(recordingId));
    return () async {
      final first = await service.segmentById(seg.transcriptId, seg.id);
      final second = await service.segmentAfter(seg.transcriptId, seg.id);
      if (first == null || second == null) return;
      await service.mergeSegments(first, second, seg.transcriptId);
      invalidate(transcriptProvider(recordingId));
    };
  }

  /// Merges [seg] with [next]. Returns the Undo.
  Future<Future<void> Function()> merge(TranscriptSegment seg, TranscriptSegment next) async {
    final service = TranscriptEditService(db);
    final sources = await service.mergeSegments(seg, next, seg.transcriptId);
    invalidate(transcriptProvider(recordingId));
    return () async {
      await service.undoMerge(seg, next, sources);
      invalidate(transcriptProvider(recordingId));
    };
  }

  /// For good (D8, no Undo): the recording, then the audio file when it
  /// can (as Home does), so a failed delete never leaves a recording
  /// without its audio; Home's list and the storage figures refresh.
  Future<void> delete(String audioFilePath) async {
    await db.deleteRecording(recordingId);
    try {
      final f = File(audioFilePath);
      if (await f.exists()) await f.delete();
    } on FileSystemException catch (e) {
      // The recording goes either way (D8); a file that won't delete only stays on disk.
      if (kDebugMode) debugPrint('[Delete] audio file left behind: ${e.osError?.message ?? e.message}');
    }
    invalidate(recordingsProvider);
    invalidate(storageStatsProvider);
    invalidate(deviceStorageProvider);
  }
}
