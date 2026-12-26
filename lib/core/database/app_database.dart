import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;

import 'app_database_migrations.dart';
import 'pausable_database.dart';
import 'segments_queries.dart';
import 'transcripts_queries.dart';

export 'chat_queries.dart';
export 'held_transcript_queries.dart';
export 'library_queries.dart';
export 'recordings_queries.dart';
export 'segments_queries.dart';
export 'tags_queries.dart';
export 'transcripts_queries.dart';
export 'usage_queries.dart';
export 'voices_queries.dart';

part 'app_database.g.dart';

/// State of the audio → transcript pipeline for a recording. Whether the
/// transcript exists is still `Recording.isTranscribed`; this only tracks the
/// job. Stored by enum *name* — add values freely, never rename them.
enum JobStatus { idle, importing, transcribing, failed }

/// State of the summary job for a transcript. Stored by enum name.
enum SummaryStatus { idle, running, failed }

/// Where a voice-profile clip came from. Stored by enum name.
enum VoiceClipSource { recording, live, file }

/// Smart lists shown on the Library page.
enum SmartList { needsSummary, inProgress, failed, notTranscribed, thisWeek }

class Recordings extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get folder => text().withDefault(const Constant('Default'))();
  TextColumn get audioFilePath => text()();
  IntColumn get durationMs => integer().withDefault(const Constant(0))();
  IntColumn get fileSize => integer().withDefault(const Constant(0))();
  BoolColumn get isTranscribed => boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  // v5
  TextColumn get jobStatus => textEnum<JobStatus>().withDefault(const Constant('idle'))();
  RealColumn get jobProgress => real().nullable()();
  TextColumn get jobError => text().nullable()();
  DateTimeColumn get jobErrorAt => dateTime().nullable()();
  // v9
  /// JSON list of the voice-profile ids picked for this recording's last
  /// transcription (`VoicePick`); null = never picked.
  TextColumn get voicePick => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

@TableIndex(name: 'idx_transcripts_recording_id', columns: {#recordingId})
class Transcripts extends Table {
  TextColumn get id => text()();
  TextColumn get recordingId => text()();
  TextColumn get fullText => text()();
  TextColumn get summary => text().nullable()();
  TextColumn get summaryModel => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  // v5
  TextColumn get summaryJson => text().nullable()();
  DateTimeColumn get summaryAt => dateTime().nullable()();
  TextColumn get summaryPreset => text().nullable()();
  TextColumn get summaryPrompt => text().nullable()();
  TextColumn get summaryStatus => textEnum<SummaryStatus>().withDefault(const Constant('idle'))();
  TextColumn get summaryError => text().nullable()();
  DateTimeColumn get summaryErrorAt => dateTime().nullable()();
  TextColumn get summaryErrorModel => text().nullable()();
  // v6
  /// `SpeakerLinks` JSON (shape owned by D3's speaker_linker.dart); stored and
  /// returned as an opaque string.
  TextColumn get speakerLinks => text().nullable()();
  // v7
  /// One line on what the recording is about, written by the auto-tag call
  /// (or "Prepare older recordings"). Ask across recordings reads it when the
  /// recording has no summary.
  TextColumn get gist => text().nullable()();
  // v9
  /// `VoiceMatches` JSON: which speakers were named from voice profiles.
  TextColumn get voiceMatches => text().nullable()();
  // v12
  /// The transcript the summary was made from when it isn't this one:
  /// Transcribe again › Transcribe only kept it,
  /// and the Summary tab says so. Null: made from this transcript, like a
  /// chat row's null transcript id. A new summary sets it back to null.
  TextColumn get summaryTranscriptId => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

@TableIndex(name: 'idx_segments_transcript_id', columns: {#transcriptId})
class TranscriptSegments extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get transcriptId => text()();
  TextColumn get speakerId => text()();
  TextColumn get speakerLabel => text()();
  IntColumn get startMs => integer()();
  IntColumn get endMs => integer()();
  TextColumn get segmentText => text().named('segment_text')();
  IntColumn get orderIndex => integer()();
}

@TableIndex(name: 'idx_chat_messages_recording_id', columns: {#recordingId})
class ChatMessages extends Table {
  TextColumn get id => text()();
  TextColumn get recordingId => text()();
  TextColumn get role => text()();
  TextColumn get content => text()();
  TextColumn get model => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  // v5
  RealColumn get costUsd => real().nullable()();
  /// JSON array of `transcript_segments.id` the answer cites, e.g. `[12, 40]`.
  TextColumn get sources => text().nullable()();
  BoolColumn get stopped => boolean().withDefault(const Constant(false))();
  // v10
  /// The transcript this question or answer used. Transcribe again keeps the
  /// chat, so a row whose id isn't the recording's current transcript is
  /// from an older one. Null counts as the current transcript.
  TextColumn get transcriptId => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// v11: Transcribe again's old transcript, out of sight while the new run
/// works (held_transcript_queries.dart). Every reader of transcripts,
/// segments, tags and chat reads the other tables, so none sees it. The new
/// transcript's save deletes it for good; a run that fails, is stopped or
/// dies with the app puts it back.
class HeldTranscripts extends Table {
  TextColumn get recordingId => text()();

  /// JSON: the transcript row, its segments, the auto tags and the chat rows
  /// the reset pinned to it ([HeldTranscript]).
  TextColumn get held => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {recordingId};
}

@TableIndex(name: 'idx_usage_logs_recording_id', columns: {#recordingId})
@TableIndex(name: 'idx_usage_logs_created_at', columns: {#createdAt})
class UsageLogs extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get operationType => text()(); // transcription, chat, summary, tagging
  TextColumn get model => text()();
  TextColumn get provider => text()(); // openai, bedrock, meta
  IntColumn get inputTokens => integer().withDefault(const Constant(0))();
  IntColumn get outputTokens => integer().withDefault(const Constant(0))();
  IntColumn get audioDurationSeconds => integer().withDefault(const Constant(0))();
  RealColumn get costUsd => real()();
  TextColumn get recordingId => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

@TableIndex(name: 'idx_recording_tags_recording_id', columns: {#recordingId})
class RecordingTags extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get recordingId => text()();
  TextColumn get tag => text()();
  BoolColumn get isAutoGenerated => boolean().withDefault(const Constant(true))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

/// v7: one "Ask across recordings" question and its follow-ups. The
/// recordings holo picked are kept so follow-ups read the same ones.
class LibraryThreads extends Table {
  TextColumn get id => text()();

  /// `LibraryScope` JSON: where the user asked holo to look.
  TextColumn get scope => text()();

  /// JSON array of the recording ids read for this thread; null until the
  /// first question was answered (a failed first try picks again on Retry).
  TextColumn get recordingIds => text().nullable()();

  /// How many transcribed recordings the scope held when holo picked.
  IntColumn get scopeCount => integer().withDefault(const Constant(0))();

  /// True when holo chose a few recordings from the scope (it was too big to
  /// read whole), false when it read all of them.
  BoolColumn get picked => boolean().withDefault(const Constant(false))();

  /// Picks left out because, with the others, they didn't fit the model's
  /// input limit (LibraryAsk.fitPicks); 0 when every pick was read.
  IntColumn get droppedPicks => integer().withDefault(const Constant(0))();

  /// Which limit they went over, for the line that says so: the model id
  /// whose input limit was the smaller one, or else Ask's own limit in
  /// tokens (app.json maxPickTokens when asked). Both null when none was
  /// left out.
  TextColumn get droppedForModel => text().nullable()();
  IntColumn get droppedForCapTokens => integer().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}

/// v7: the messages of [LibraryThreads], shaped like `chat_messages`.
@TableIndex(name: 'idx_library_messages_thread_id', columns: {#threadId})
class LibraryMessages extends Table {
  TextColumn get id => text()();
  TextColumn get threadId => text()();
  TextColumn get role => text()();
  TextColumn get content => text()();
  TextColumn get model => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  RealColumn get costUsd => real().nullable()();

  /// JSON array of `{"r": recordingId, "s": segmentId}` the answer cites.
  TextColumn get sources => text().nullable()();
  BoolColumn get stopped => boolean().withDefault(const Constant(false))();

  /// v8: how many recordings this answer read ("Looked in 3 of 48"), kept so
  /// the note doesn't change when a recording is deleted later. Null on
  /// questions, and on answers saved by v7 test builds.
  IntColumn get lookedIn => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// v9: a person whose voice holo knows (Settings › Voice profiles).
class VoiceProfiles extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();

  /// The speaker colour, `--spk-0` … `--spk-7`.
  IntColumn get colorIndex => integer().withDefault(const Constant(0))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}

/// v9: one clip of a [VoiceProfiles] person's voice. `ProfileClip`, because
/// `VoiceClip` is already taken (voice_preview.dart).
@DataClassName('ProfileClip')
@TableIndex(name: 'idx_voice_profile_clips_profile_id', columns: {#profileId})
class VoiceProfileClips extends Table {
  TextColumn get id => text()();
  TextColumn get profileId => text()();

  /// `<profileId>/<clipId>.m4a`, relative to `<app documents>/voices`.
  TextColumn get fileName => text()();
  IntColumn get durationMs => integer()();
  TextColumn get source => textEnum<VoiceClipSource>()();
  TextColumn get recordingId => text().nullable()();

  /// The recording's title (or the imported file's name) when it was saved.
  TextColumn get sourceTitle => text().nullable()();
  IntColumn get sourceStartMs => integer().nullable()();
  IntColumn get orderIndex => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}

// ---------------------------------------------------------------------------
// Plain result types
// ---------------------------------------------------------------------------

class RecordingWithTranscript {
  final Recording recording;
  final Transcript? transcript;
  const RecordingWithTranscript(this.recording, this.transcript);
}

/// The few transcript fields a Home row reads (summary state, the overview
/// line, Share's summary); no full text, prompt or speaker data.
class TranscriptBrief {
  final String? summary;
  final String? summaryJson;
  final SummaryStatus summaryStatus;
  final String? gist;

  /// False when the transcript is blank: no speech was found.
  final bool hasWords;
  const TranscriptBrief(
      {this.summary, this.summaryJson, this.summaryStatus = SummaryStatus.idle, this.gist, this.hasWords = true});

  /// The brief of a full row (Help demos, tests).
  TranscriptBrief.of(Transcript t)
      : summary = t.summary,
        summaryJson = t.summaryJson,
        summaryStatus = t.summaryStatus,
        gist = t.gist,
        hasWords = t.fullText.trim().isNotEmpty;
}

/// A recording with its transcript's [TranscriptBrief] (null when not
/// transcribed): Home's rows, the smart lists and their counts.
class RecordingRow {
  final Recording recording;
  final TranscriptBrief? transcript;
  const RecordingRow(this.recording, this.transcript);

  bool get hasSummary =>
      transcript != null &&
      ((transcript!.summary?.isNotEmpty ?? false) || (transcript!.summaryJson?.isNotEmpty ?? false));
  bool get summaryRunning => transcript?.summaryStatus == SummaryStatus.running;
  bool get summaryFailed => transcript?.summaryStatus == SummaryStatus.failed;
  bool get jobLive =>
      recording.jobStatus == JobStatus.importing || recording.jobStatus == JobStatus.transcribing;

  bool matches(SmartList list, {required DateTime weekStart}) {
    switch (list) {
      case SmartList.needsSummary:
        return recording.isTranscribed &&
            !hasSummary &&
            !summaryRunning &&
            recording.jobStatus == JobStatus.idle;
      case SmartList.inProgress:
        return jobLive || summaryRunning;
      case SmartList.failed:
        return recording.jobStatus == JobStatus.failed;
      case SmartList.notTranscribed:
        return !recording.isTranscribed && recording.jobStatus == JobStatus.idle;
      case SmartList.thisWeek:
        return !recording.createdAt.isBefore(weekStart);
    }
  }
}

class LibraryCounts {
  final int needsSummary;
  final int inProgress;
  final int failed;
  final int notTranscribed;
  final int thisWeek;
  final int summaryFailed;
  const LibraryCounts({
    this.needsSummary = 0,
    this.inProgress = 0,
    this.failed = 0,
    this.notTranscribed = 0,
    this.thisWeek = 0,
    this.summaryFailed = 0,
  });

  int countOf(SmartList list) {
    switch (list) {
      case SmartList.needsSummary:
        return needsSummary;
      case SmartList.inProgress:
        return inProgress;
      case SmartList.failed:
        return failed;
      case SmartList.notTranscribed:
        return notTranscribed;
      case SmartList.thisWeek:
        return thisWeek;
    }
  }

  static LibraryCounts from(List<RecordingRow> rows, {DateTime? now}) {
    final weekStart = (now ?? DateTime.now()).subtract(const Duration(days: 7));
    var needsSummary = 0, inProgress = 0, failed = 0, notTranscribed = 0, thisWeek = 0, summaryFailed = 0;
    for (final r in rows) {
      if (r.matches(SmartList.needsSummary, weekStart: weekStart)) needsSummary++;
      if (r.matches(SmartList.inProgress, weekStart: weekStart)) inProgress++;
      if (r.matches(SmartList.failed, weekStart: weekStart)) failed++;
      if (r.matches(SmartList.notTranscribed, weekStart: weekStart)) notTranscribed++;
      if (r.matches(SmartList.thisWeek, weekStart: weekStart)) thisWeek++;
      if (r.summaryFailed) summaryFailed++;
    }
    return LibraryCounts(
      needsSummary: needsSummary,
      inProgress: inProgress,
      failed: failed,
      notTranscribed: notTranscribed,
      thisWeek: thisWeek,
      summaryFailed: summaryFailed,
    );
  }
}

class ChatStats {
  /// Number of user messages (questions asked).
  final int questions;
  /// Sum of `costUsd` over messages that carry a cost (legacy rows count as 0).
  final double costUsd;
  const ChatStats({this.questions = 0, this.costUsd = 0});
}

class UsageActivity {
  final UsageLog log;
  /// Null when the recording was deleted (usage logs survive deletes, D-S6).
  final String? recordingTitle;
  const UsageActivity(this.log, this.recordingTitle);
  bool get recordingDeleted => log.recordingId != null && recordingTitle == null;
}

/// Before-state of one segment's speaker, for undoing merge / swap.
class SegmentSpeakerSnapshot {
  final int segmentId;
  final String speakerId;
  final String speakerLabel;
  const SegmentSpeakerSnapshot({required this.segmentId, required this.speakerId, required this.speakerLabel});

  SegmentSpeakerSnapshot.of(TranscriptSegment s)
      : segmentId = s.id,
        speakerId = s.speakerId,
        speakerLabel = s.speakerLabel;
}

class AudioStorageTotals {
  final int recordingCount;
  final int audioBytes;
  const AudioStorageTotals({required this.recordingCount, required this.audioBytes});
}

// ---------------------------------------------------------------------------

@DriftDatabase(tables: [
  Recordings,
  Transcripts,
  TranscriptSegments,
  ChatMessages,
  UsageLogs,
  RecordingTags,
  LibraryThreads,
  LibraryMessages,
  VoiceProfiles,
  VoiceProfileClips,
  HeldTranscripts,
])
class AppDatabase extends _$AppDatabase {
  AppDatabase() : this._on(PausableDatabase(() async => _openFile(await databasePath())));

  /// The database file at [path] (a restore prepares the backup's before it
  /// takes the place of the one in use).
  AppDatabase.at(String path) : this._on(PausableDatabase(() => _openFile(path)));

  AppDatabase._on(PausableDatabase super.file) : _file = file;

  /// For tests: `AppDatabase.forTesting(NativeDatabase.memory())`.
  AppDatabase.forTesting(super.executor) : _file = null;

  /// Null for a test's own executor, which can't open again.
  final PausableDatabase? _file;

  /// Lets go of the database file (a restore replaces it); queries wait
  /// until [resume]. A database that can't open again is closed.
  Future<void> pause() => _file?.pause() ?? close();

  /// Opens the file again after [pause].
  void resume() => (_file ?? (throw StateError('This database can’t open again'))).resume();

  static const fileName = 'holo.sqlite';

  final _deleted = StreamController<String>.broadcast(sync: true);

  /// Ids removed by [deleteRecording], from every delete path (Home, the
  /// recording page, a folder deleted with its recordings). The transcription
  /// queue drops their waiting jobs, banner and notification with them.
  Stream<String> get deletedRecordings => _deleted.stream;

  /// Recordings whose old transcript this process put on hold (Transcribe
  /// again): their run is still to end, so [restoreEarlierHeldTranscripts]
  /// at startup leaves them alone. Any other held row is from a run the app
  /// died in.
  final heldThisRun = <String>{};

  /// Absolute path of the on-disk database (`<docs>/holo.sqlite`). Shared
  /// with the backup service so the two never disagree.
  static Future<String> databasePath() async {
    final dbFolder = await getApplicationDocumentsDirectory();
    return p.join(dbFolder.path, fileName);
  }

  @override
  int get schemaVersion => 13;

  @override
  MigrationStrategy get migration => migrationStrategy;

  // Query methods live in the *_queries.dart extensions exported above.
  // Kept here: updateRecording (test/recording_rename_test.dart overrides
  // it), deleteRecording and _dropFromLibraryThreads (they use the private
  // _deleted stream), the statics callers use as AppDatabase.x, and
  // rebuildFullText (calls the static fullTextOf).
  /// Updates the row whose `id` is in [entry], writing only the columns that
  /// are present. (Drift's `replace` would reset absent defaulted columns such
  /// as `job_status`, so a rename could silently wipe a failure state.)
  Future<bool> updateRecording(RecordingsCompanion entry) async {
    final n = await (update(recordings)..where((t) => t.id.equals(entry.id.value))).write(entry);
    return n > 0;
  }

  /// Removes the recording and everything that belongs to it, except its
  /// `usage_logs` rows: past costs stay in API usage as "Deleted recording"
  /// (D-S6). The audio file is the caller's job, as before. All rows go in
  /// one transaction (a failure leaves none half-deleted), in this order:
  /// TaggingAction's save relies on the transcript going before the tags
  /// and the recording last.
  Future<void> deleteRecording(String id) async {
    await transaction(() async {
      final transcript = await getTranscriptForRecording(id);
      if (transcript != null) {
        await (delete(transcriptSegments)..where((t) => t.transcriptId.equals(transcript.id))).go();
        await (delete(transcripts)..where((t) => t.id.equals(transcript.id))).go();
      }
      await (delete(chatMessages)..where((t) => t.recordingId.equals(id))).go();
      await (delete(recordingTags)..where((t) => t.recordingId.equals(id))).go();
      await (delete(heldTranscripts)..where((t) => t.recordingId.equals(id))).go();
      await _dropFromLibraryThreads(id);
      await (delete(recordings)..where((t) => t.id.equals(id))).go();
    });
    // After the commit, so listeners never see an id whose rows came back.
    heldThisRun.remove(id);
    _deleted.add(id);
  }

  /// A deleted recording leaves every Ask-across-recordings thread's picks,
  /// so follow-ups no longer read it. Answers keep their citations of it;
  /// their source cards say "Recording deleted".
  Future<void> _dropFromLibraryThreads(String recordingId) async {
    final rows = await (select(libraryThreads)..where((t) => t.recordingIds.like('%"$recordingId"%'))).get();
    for (final t in rows) {
      final ids = decodeIdList(t.recordingIds).where((r) => r != recordingId).toList();
      await (update(libraryThreads)..where((x) => x.id.equals(t.id)))
          .write(LibraryThreadsCompanion(recordingIds: Value(jsonEncode(ids))));
    }
  }

  static String encodeIdList(List<String> ids) => jsonEncode(ids);

  /// A JSON array of strings, or [] when [raw] is null or isn't one.
  static List<String> decodeIdList(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) return decoded.whereType<String>().toList();
    } on FormatException {
      // Not JSON (a damaged row): no ids, as documented above.
    }
    return const [];
  }

  /// The plain `transcripts.fullText`: every line's text joined by spaces.
  static String fullTextOf(Iterable<TranscriptSegment> segs) => segs.map((s) => s.segmentText).join(' ');

  Future<void> rebuildFullText(String transcriptId) async {
    final segs = await getSegments(transcriptId);
    final fullText = fullTextOf(segs);
    await (update(transcripts)..where((t) => t.id.equals(transcriptId)))
        .write(TranscriptsCompanion(fullText: Value(fullText)));
  }
}

QueryExecutor _openFile(String path) => NativeDatabase.createInBackground(File(path));
