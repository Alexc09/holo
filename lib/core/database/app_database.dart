import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;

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

  @override
  Set<Column> get primaryKey => {id};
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
  const TranscriptBrief({this.summary, this.summaryJson, this.summaryStatus = SummaryStatus.idle, this.gist});

  /// The brief of a full row (Help demos, tests).
  TranscriptBrief.of(Transcript t)
      : summary = t.summary,
        summaryJson = t.summaryJson,
        summaryStatus = t.summaryStatus,
        gist = t.gist;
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
])
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());

  /// For tests: `AppDatabase.forTesting(NativeDatabase.memory())`.
  AppDatabase.forTesting(super.executor);

  static const fileName = 'holo.sqlite';

  final _deleted = StreamController<String>.broadcast(sync: true);

  /// Ids removed by [deleteRecording], from every delete path (Home, the
  /// recording page, a folder deleted with its recordings). The transcription
  /// queue drops their waiting jobs, banner and notification with them.
  Stream<String> get deletedRecordings => _deleted.stream;

  /// Absolute path of the on-disk database (`<docs>/holo.sqlite`). Shared
  /// with the backup service so the two never disagree.
  static Future<String> databasePath() async {
    final dbFolder = await getApplicationDocumentsDirectory();
    return p.join(dbFolder.path, fileName);
  }

  @override
  int get schemaVersion => 9;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (Migrator m) async {
      await m.createAll();
    },
    onUpgrade: (Migrator m, int from, int to) async {
      if (from < 2) {
        await m.createTable(usageLogs);
      }
      if (from < 3) {
        await m.createTable(recordingTags);
      }
      if (from < 4) {
        await customStatement('CREATE INDEX IF NOT EXISTS idx_transcripts_recording_id ON transcripts (recording_id)');
        await customStatement('CREATE INDEX IF NOT EXISTS idx_segments_transcript_id ON transcript_segments (transcript_id)');
        await customStatement('CREATE INDEX IF NOT EXISTS idx_chat_messages_recording_id ON chat_messages (recording_id)');
        await customStatement('CREATE INDEX IF NOT EXISTS idx_usage_logs_recording_id ON usage_logs (recording_id)');
        await customStatement('CREATE INDEX IF NOT EXISTS idx_recording_tags_recording_id ON recording_tags (recording_id)');
      }
      if (from < 5) {
        // Persisted job state (N7 / D-H5 B)
        await m.addColumn(recordings, recordings.jobStatus);
        await m.addColumn(recordings, recordings.jobProgress);
        await m.addColumn(recordings, recordings.jobError);
        await m.addColumn(recordings, recordings.jobErrorAt);
        // Structured summary + metadata + failure state (N14, N15, D-R1)
        await m.addColumn(transcripts, transcripts.summaryJson);
        await m.addColumn(transcripts, transcripts.summaryAt);
        await m.addColumn(transcripts, transcripts.summaryPreset);
        await m.addColumn(transcripts, transcripts.summaryPrompt);
        await m.addColumn(transcripts, transcripts.summaryStatus);
        await m.addColumn(transcripts, transcripts.summaryError);
        await m.addColumn(transcripts, transcripts.summaryErrorAt);
        await m.addColumn(transcripts, transcripts.summaryErrorModel);
        // Chat per-answer cost, citations, stop (N20, N21, N22)
        await m.addColumn(chatMessages, chatMessages.costUsd);
        await m.addColumn(chatMessages, chatMessages.sources);
        await m.addColumn(chatMessages, chatMessages.stopped);
        // Date-range usage queries (N29)
        await customStatement('CREATE INDEX IF NOT EXISTS idx_usage_logs_created_at ON usage_logs (created_at)');
      }
      if (from < 6) {
        // Cross-chunk speaker links (D3 speaker fix)
        await m.addColumn(transcripts, transcripts.speakerLinks);
      }
      if (from < 7) {
        // Ask across recordings: a one-line gist, and the library chat
        await m.addColumn(transcripts, transcripts.gist);
        await m.createTable(libraryThreads);
        await m.createTable(libraryMessages);
        await customStatement('CREATE INDEX IF NOT EXISTS idx_library_messages_thread_id ON library_messages (thread_id)');
      }
      // v7 test builds only: from < 7 creates library_messages with it.
      if (from >= 7 && from < 8) {
        await m.addColumn(libraryMessages, libraryMessages.lookedIn);
      }
      if (from < 9) {
        // Voice profiles
        await m.createTable(voiceProfiles);
        await m.createTable(voiceProfileClips);
        await customStatement(
            'CREATE INDEX IF NOT EXISTS idx_voice_profile_clips_profile_id ON voice_profile_clips (profile_id)');
        await m.addColumn(recordings, recordings.voicePick);
        await m.addColumn(transcripts, transcripts.voiceMatches);
      }
    },
  );

  // Recording queries
  Future<List<Recording>> getAllRecordings() =>
      (select(recordings)..orderBy([(t) => OrderingTerm.desc(t.createdAt)])).get();

  /// The [limit] newest recordings, newest first (the recent-recordings
  /// widget).
  Future<List<Recording>> getRecentRecordings(int limit) =>
      (select(recordings)
            ..orderBy([(t) => OrderingTerm.desc(t.createdAt)])
            ..limit(limit))
          .get();

  Stream<List<Recording>> watchAllRecordings() =>
      (select(recordings)..orderBy([(t) => OrderingTerm.desc(t.createdAt)])).watch();

  Future<List<String>> getDistinctFolders() async {
    final query = selectOnly(recordings, distinct: true)..addColumns([recordings.folder]);
    final results = await query.get();
    return results.map((row) => row.read(recordings.folder)!).toList();
  }

  Stream<List<Recording>> watchRecordingsByFolder(String folder) =>
      (select(recordings)
            ..where((t) => t.folder.equals(folder))
            ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
          .watch();

  Future<Recording?> getRecording(String id) =>
      (select(recordings)..where((t) => t.id.equals(id))).getSingleOrNull();

  /// The recording whose audio is at [path] (first match), if any.
  Future<Recording?> getRecordingByAudioPath(String path) =>
      (select(recordings)
            ..where((t) => t.audioFilePath.equals(path))
            ..limit(1))
          .getSingleOrNull();

  Future<int> insertRecording(RecordingsCompanion entry) =>
      into(recordings).insert(entry);

  /// Updates the row whose `id` is in [entry], writing only the columns that
  /// are present. (Drift's `replace` would reset absent defaulted columns such
  /// as `job_status`, so a rename could silently wipe a failure state.)
  Future<bool> updateRecording(RecordingsCompanion entry) async {
    final n = await (update(recordings)..where((t) => t.id.equals(entry.id.value))).write(entry);
    return n > 0;
  }

  /// Removes the recording and everything that belongs to it, except its
  /// `usage_logs` rows: past costs stay in API usage as "Deleted recording"
  /// (D-S6). The audio file is the caller's job, as before.
  Future<void> deleteRecording(String id) async {
    final transcript = await getTranscriptForRecording(id);
    if (transcript != null) {
      await (delete(transcriptSegments)..where((t) => t.transcriptId.equals(transcript.id))).go();
      await (delete(transcripts)..where((t) => t.id.equals(transcript.id))).go();
    }
    await (delete(chatMessages)..where((t) => t.recordingId.equals(id))).go();
    await (delete(recordingTags)..where((t) => t.recordingId.equals(id))).go();
    await _dropFromLibraryThreads(id);
    await (delete(recordings)..where((t) => t.id.equals(id))).go();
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
    } catch (_) {}
    return const [];
  }

  /// "Transcribe again" (D-R10): drops the transcript, its segments, the
  /// chat and the AI-generated tags; keeps manual tags and usage logs. Leaves
  /// the recording not transcribed with an idle job so the caller can start
  /// a fresh transcription.
  Future<void> resetTranscription(String recordingId) async {
    await transaction(() async {
      final transcript = await getTranscriptForRecording(recordingId);
      if (transcript != null) {
        await (delete(transcriptSegments)..where((t) => t.transcriptId.equals(transcript.id))).go();
        await (delete(transcripts)..where((t) => t.id.equals(transcript.id))).go();
      }
      await (delete(chatMessages)..where((t) => t.recordingId.equals(recordingId))).go();
      await deleteAutoTagsForRecording(recordingId);
      await (update(recordings)..where((t) => t.id.equals(recordingId))).write(const RecordingsCompanion(
        isTranscribed: Value(false),
        jobStatus: Value(JobStatus.idle),
        jobProgress: Value(null),
        jobError: Value(null),
        jobErrorAt: Value(null),
      ));
    });
  }

  Future<int> renameFolder(String oldName, String newName) =>
      (update(recordings)..where((t) => t.folder.equals(oldName)))
          .write(RecordingsCompanion(folder: Value(newName)));

  Future<List<Recording>> getRecordingsInFolder(String folder) =>
      (select(recordings)..where((t) => t.folder.equals(folder))).get();

  Future<int> moveRecordingsToFolder(String fromFolder, String toFolder) =>
      (update(recordings)..where((t) => t.folder.equals(fromFolder)))
          .write(RecordingsCompanion(folder: Value(toFolder)));

  Future<List<Recording>> getRecordingsBetween(DateTime from, DateTime to) =>
      (select(recordings)
            ..where((t) => t.createdAt.isBiggerOrEqualValue(from) & t.createdAt.isSmallerThanValue(to))
            ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
          .get();

  // Job status (persisted so Retry survives a restart, N7)
  Future<void> markJobRunning(String recordingId, JobStatus status) =>
      (update(recordings)..where((t) => t.id.equals(recordingId))).write(RecordingsCompanion(
        jobStatus: Value(status),
        jobProgress: const Value(null),
        jobError: const Value(null),
        jobErrorAt: const Value(null),
      ));

  Future<void> updateJobProgress(String recordingId, double progress) =>
      (update(recordings)..where((t) => t.id.equals(recordingId)))
          .write(RecordingsCompanion(jobProgress: Value(progress.clamp(0.0, 1.0))));

  Future<void> markJobFailed(String recordingId, String error) =>
      (update(recordings)..where((t) => t.id.equals(recordingId))).write(RecordingsCompanion(
        jobStatus: const Value(JobStatus.failed),
        jobProgress: const Value(null),
        jobError: Value(error),
        jobErrorAt: Value(DateTime.now()),
      ));

  Future<void> markJobDone(String recordingId) =>
      (update(recordings)..where((t) => t.id.equals(recordingId))).write(const RecordingsCompanion(
        isTranscribed: Value(true),
        jobStatus: Value(JobStatus.idle),
        jobProgress: Value(null),
        jobError: Value(null),
        jobErrorAt: Value(null),
      ));

  Future<void> markJobIdle(String recordingId) =>
      (update(recordings)..where((t) => t.id.equals(recordingId))).write(const RecordingsCompanion(
        jobStatus: Value(JobStatus.idle),
        jobProgress: Value(null),
        jobError: Value(null),
        jobErrorAt: Value(null),
      ));

  /// Call once at app start: jobs that were still "running" when the process
  /// died become failed with [error], so rows never spin forever. Returns the
  /// number of rows changed (recordings + transcripts).
  Future<int> markInterruptedJobs({String error = 'Interrupted — the app was closed while working'}) async {
    final now = DateTime.now();
    final a = await (update(recordings)
          ..where((t) => t.jobStatus.isInValues([JobStatus.importing, JobStatus.transcribing])))
        .write(RecordingsCompanion(
      jobStatus: const Value(JobStatus.failed),
      jobProgress: const Value(null),
      jobError: Value(error),
      jobErrorAt: Value(now),
    ));
    final b = await (update(transcripts)..where((t) => t.summaryStatus.equalsValue(SummaryStatus.running)))
        .write(TranscriptsCompanion(
      summaryStatus: const Value(SummaryStatus.failed),
      summaryError: Value(error),
      summaryErrorAt: Value(now),
    ));
    return a + b;
  }

  // Transcript queries
  Future<Transcript?> getTranscriptForRecording(String recordingId) =>
      (select(transcripts)..where((t) => t.recordingId.equals(recordingId))).getSingleOrNull();

  Stream<Transcript?> watchTranscriptForRecording(String recordingId) =>
      (select(transcripts)..where((t) => t.recordingId.equals(recordingId))).watchSingleOrNull();

  /// Maps each transcript id to its owning recording's id, in a single
  /// joined query. Only includes transcripts whose recording still exists
  /// (inner join filters orphans).
  Future<Map<String, String>> getRecordingIdsForTranscripts(Set<String> transcriptIds) async {
    if (transcriptIds.isEmpty) return {};
    final query = selectOnly(transcripts).join([
      innerJoin(recordings, recordings.id.equalsExp(transcripts.recordingId)),
    ])
      ..addColumns([transcripts.id, recordings.id])
      ..where(transcripts.id.isIn(transcriptIds));
    final rows = await query.get();
    return {for (final row in rows) row.read(transcripts.id)!: row.read(recordings.id)!};
  }

  /// transcriptId → its speaker ids in order of first appearance (the
  /// speaker colour order), for [transcriptIds], in one grouped query.
  Future<Map<String, List<String>>> getSpeakerOrderForTranscripts(Set<String> transcriptIds) async {
    if (transcriptIds.isEmpty) return {};
    final first = transcriptSegments.orderIndex.min();
    final firstId = transcriptSegments.id.min();
    final query = selectOnly(transcriptSegments)
      ..addColumns([transcriptSegments.transcriptId, transcriptSegments.speakerId, first, firstId])
      ..where(transcriptSegments.transcriptId.isIn(transcriptIds))
      ..groupBy([transcriptSegments.transcriptId, transcriptSegments.speakerId])
      ..orderBy([OrderingTerm.asc(first), OrderingTerm.asc(firstId)]);
    final out = <String, List<String>>{};
    for (final r in await query.get()) {
      out.putIfAbsent(r.read(transcriptSegments.transcriptId)!, () => []).add(r.read(transcriptSegments.speakerId)!);
    }
    return out;
  }

  Future<Set<String>> searchTranscripts(String query) async {
    final results = await (select(transcripts)
          ..where((t) => t.fullText.like('%$query%')))
        .get();
    return results.map((t) => t.recordingId).toSet();
  }

  /// recordingId → stored summary (`summaryJson`, `summary`) of each
  /// recording whose summary (plain text or structured JSON) contains
  /// [query], in one query that reads only those columns. Case-insensitive
  /// for ASCII, like SQLite's LIKE.
  Future<Map<String, ({String? summaryJson, String? summary})>> searchSummaryTexts(String query) async {
    final pattern = '%$query%';
    final q = selectOnly(transcripts)
      ..addColumns([transcripts.recordingId, transcripts.summaryJson, transcripts.summary])
      ..where(transcripts.summary.like(pattern) | transcripts.summaryJson.like(pattern));
    return {
      for (final r in await q.get())
        r.read(transcripts.recordingId)!: (summaryJson: r.read(transcripts.summaryJson), summary: r.read(transcripts.summary)),
    };
  }

  /// Segments whose text contains [query]; with [speakerLabel] only lines said
  /// by that speaker ("Said by" filter). An empty [query] with a speaker
  /// returns every line of that speaker.
  Future<List<TranscriptSegment>> searchSegments(String query, {String? speakerLabel}) {
    return (select(transcriptSegments)
          ..where((t) {
            Expression<bool> e = const Constant(true);
            if (query.isNotEmpty) e = e & t.segmentText.like('%$query%');
            if (speakerLabel != null) e = e & t.speakerLabel.equals(speakerLabel);
            return e;
          }))
        .get();
  }

  Future<List<String>> getDistinctSpeakerLabels() async {
    final query = selectOnly(transcriptSegments, distinct: true)
      ..addColumns([transcriptSegments.speakerLabel])
      ..orderBy([OrderingTerm.asc(transcriptSegments.speakerLabel)]);
    final rows = await query.get();
    return rows.map((r) => r.read(transcriptSegments.speakerLabel)!).toList();
  }

  Future<List<String>> getSpeakerLabelsForRecording(String recordingId) async {
    final transcript = await getTranscriptForRecording(recordingId);
    if (transcript == null) return const [];
    final query = selectOnly(transcriptSegments, distinct: true)
      ..addColumns([transcriptSegments.speakerLabel])
      ..where(transcriptSegments.transcriptId.equals(transcript.id))
      ..orderBy([OrderingTerm.asc(transcriptSegments.orderIndex)]);
    final rows = await query.get();
    return rows.map((r) => r.read(transcriptSegments.speakerLabel)!).toSet().toList();
  }

  Future<int> insertTranscript(TranscriptsCompanion entry) =>
      into(transcripts).insert(entry);

  /// Updates the row whose `id` is in [entry], present columns only (see
  /// [updateRecording] for why this is not `replace`).
  Future<bool> updateTranscript(TranscriptsCompanion entry) async {
    final n = await (update(transcripts)..where((t) => t.id.equals(entry.id.value))).write(entry);
    return n > 0;
  }

  // Summary state (D3 writes, screens read)
  Future<void> markSummaryRunning(String transcriptId) =>
      (update(transcripts)..where((t) => t.id.equals(transcriptId))).write(const TranscriptsCompanion(
        summaryStatus: Value(SummaryStatus.running),
        summaryError: Value(null),
        summaryErrorAt: Value(null),
        summaryErrorModel: Value(null),
      ));

  Future<void> saveSummary(
    String transcriptId, {
    required String summary,
    String? summaryJson,
    required String model,
    String? preset,
    String? prompt,
  }) =>
      (update(transcripts)..where((t) => t.id.equals(transcriptId))).write(TranscriptsCompanion(
        summary: Value(summary),
        summaryJson: Value(summaryJson),
        summaryModel: Value(model),
        summaryAt: Value(DateTime.now()),
        summaryPreset: Value(preset),
        summaryPrompt: Value(prompt),
        summaryStatus: const Value(SummaryStatus.idle),
        summaryError: const Value(null),
        summaryErrorAt: const Value(null),
        summaryErrorModel: const Value(null),
      ));

  Future<void> markSummaryFailed(String transcriptId, {required String error, String? model}) =>
      (update(transcripts)..where((t) => t.id.equals(transcriptId))).write(TranscriptsCompanion(
        summaryStatus: const Value(SummaryStatus.failed),
        summaryError: Value(error),
        summaryErrorAt: Value(DateTime.now()),
        summaryErrorModel: Value(model),
      ));

  Future<void> clearSummary(String transcriptId) =>
      (update(transcripts)..where((t) => t.id.equals(transcriptId))).write(const TranscriptsCompanion(
        summary: Value(null),
        summaryJson: Value(null),
        summaryModel: Value(null),
        summaryAt: Value(null),
        summaryPreset: Value(null),
        summaryPrompt: Value(null),
        summaryStatus: Value(SummaryStatus.idle),
        summaryError: Value(null),
        summaryErrorAt: Value(null),
        summaryErrorModel: Value(null),
      ));

  /// Saves the one-line gist (auto-tag, "Prepare older recordings"). This
  /// column only, so a job finishing late never undoes another edit.
  Future<void> saveGist(String transcriptId, String? gist) =>
      (update(transcripts)..where((t) => t.id.equals(transcriptId))).write(TranscriptsCompanion(gist: Value(gist)));

  // Ask across recordings (index building)

  /// transcriptId → how many of its lines contain at least one of [words]
  /// (LIKE, case-insensitive for ASCII). Empty for no words.
  Future<Map<String, int>> countLinesMatchingAny(List<String> words) async {
    if (words.isEmpty) return const {};
    final count = transcriptSegments.id.count();
    Expression<bool> any = const Constant(false);
    for (final w in words) {
      any = any | transcriptSegments.segmentText.like('%$w%');
    }
    final query = selectOnly(transcriptSegments)
      ..addColumns([transcriptSegments.transcriptId, count])
      ..where(any)
      ..groupBy([transcriptSegments.transcriptId]);
    final rows = await query.get();
    return {for (final r in rows) r.read(transcriptSegments.transcriptId)!: r.read(count) ?? 0};
  }

  /// transcriptId → its lines' (speakerId, speakerLabel) pairs, in order of
  /// first appearance, in one query.
  Future<Map<String, List<(String, String)>>> getSpeakersByTranscript() async {
    final rows = await (select(transcriptSegments)
          ..orderBy([(t) => OrderingTerm.asc(t.transcriptId), (t) => OrderingTerm.asc(t.orderIndex)]))
        .map((s) => (s.transcriptId, s.speakerId, s.speakerLabel))
        .get();
    final out = <String, List<(String, String)>>{};
    final seen = <String, Set<String>>{};
    for (final (tid, id, label) in rows) {
      if (seen.putIfAbsent(tid, () => {}).add('$id\u0000$label')) out.putIfAbsent(tid, () => []).add((id, label));
    }
    return out;
  }

  /// transcriptId → number of lines, in one query.
  Future<Map<String, int>> countSegmentsByTranscript() async {
    final count = transcriptSegments.id.count();
    final query = selectOnly(transcriptSegments)
      ..addColumns([transcriptSegments.transcriptId, count])
      ..groupBy([transcriptSegments.transcriptId]);
    final rows = await query.get();
    return {for (final r in rows) r.read(transcriptSegments.transcriptId)!: r.read(count) ?? 0};
  }

  /// recordingId → its tags, in one query.
  Future<Map<String, List<String>>> getTagsByRecording() async {
    final rows = await select(recordingTags).get();
    final out = <String, List<String>>{};
    for (final t in rows) {
      out.putIfAbsent(t.recordingId, () => []).add(t.tag);
    }
    return out;
  }

  /// recordingId → its tags in the order they were added, live, in one
  /// query (search and the Home tag filter; a recording with no tags is
  /// missing).
  Stream<Map<String, List<String>>> watchTagsByRecording() =>
      (select(recordingTags)..orderBy([(t) => OrderingTerm.asc(t.id)])).watch().map((rows) {
        final out = <String, List<String>>{};
        for (final t in rows) {
          out.putIfAbsent(t.recordingId, () => []).add(t.tag);
        }
        return out;
      });

  /// Recording ids whose transcript has a line said by [speakerLabel].
  Future<Set<String>> getRecordingIdsWithSpeaker(String speakerLabel) async {
    final query = selectOnly(transcriptSegments, distinct: true).join([
      innerJoin(transcripts, transcripts.id.equalsExp(transcriptSegments.transcriptId)),
    ])
      ..addColumns([transcripts.recordingId])
      ..where(transcriptSegments.speakerLabel.equals(speakerLabel));
    final rows = await query.get();
    return {for (final r in rows) r.read(transcripts.recordingId)!};
  }

  /// Segments by database id (library source cards).
  Future<List<TranscriptSegment>> getSegmentsByIds(Iterable<int> ids) {
    final list = ids.toSet().toList();
    if (list.isEmpty) return Future.value(const []);
    return (select(transcriptSegments)..where((t) => t.id.isIn(list))).get();
  }

  // Ask across recordings (threads and messages)

  Future<List<LibraryThread>> getLibraryThreads() =>
      (select(libraryThreads)..orderBy([(t) => OrderingTerm.asc(t.createdAt), (t) => OrderingTerm.asc(t.rowId)])).get();

  Future<LibraryThread?> getLibraryThread(String id) =>
      (select(libraryThreads)..where((t) => t.id.equals(id))).getSingleOrNull();

  Future<int> insertLibraryThread(LibraryThreadsCompanion entry) => into(libraryThreads).insert(entry);

  /// Present columns only (the picks once holo chose them).
  Future<int> updateLibraryThread(LibraryThreadsCompanion entry) =>
      (update(libraryThreads)..where((t) => t.id.equals(entry.id.value))).write(entry);

  /// Every library message, oldest first (threads interleave by time; rows
  /// saved in the same second keep the order they were written in).
  Future<List<LibraryMessage>> getLibraryMessages() =>
      (select(libraryMessages)..orderBy([(t) => OrderingTerm.asc(t.createdAt), (t) => OrderingTerm.asc(t.rowId)]))
          .get();

  /// How many questions were asked across recordings, live (search's "Your
  /// questions across recordings" row).
  Stream<int> watchLibraryQuestionCount() {
    final n = libraryMessages.id.count();
    return (selectOnly(libraryMessages)
          ..addColumns([n])
          ..where(libraryMessages.role.equals('user')))
        .map((row) => row.read(n) ?? 0)
        .watchSingle();
  }

  /// Recordings whose transcript has words, live. A silent recording ("No
  /// speech found") has a transcript of spaces: it can't be asked about.
  Stream<Set<String>> watchRecordingIdsWithText() => customSelect(
        "SELECT recording_id FROM transcripts WHERE TRIM(full_text) <> ''",
        readsFrom: {transcripts},
      ).watch().map((rows) => {for (final r in rows) r.read<String>('recording_id')});

  Future<int> insertLibraryMessage(LibraryMessagesCompanion entry) => into(libraryMessages).insert(entry);

  Future<int> deleteLibraryMessage(String id) => (delete(libraryMessages)..where((t) => t.id.equals(id))).go();

  /// Past questions' Delete: these threads and their messages.
  Future<void> deleteLibraryThreads(Set<String> ids) => transaction(() async {
        await (delete(libraryMessages)..where((t) => t.threadId.isIn(ids))).go();
        await (delete(libraryThreads)..where((t) => t.id.isIn(ids))).go();
      });

  /// "Clear all": every library thread and message.
  Future<void> clearLibraryChat() => transaction(() async {
        await delete(libraryMessages).go();
        await delete(libraryThreads).go();
      });

  // Recording + transcript (Library smart lists, Home overview line)

  /// Every recording with its transcript's [TranscriptBrief], newest first,
  /// live. Reads only the brief's columns, never the transcript text.
  Stream<List<RecordingRow>> watchRecordingRows() {
    final query = select(recordings).join([
      leftOuterJoin(transcripts, transcripts.recordingId.equalsExp(recordings.id), useColumns: false),
    ])
      ..addColumns([transcripts.id, transcripts.summary, transcripts.summaryJson, transcripts.summaryStatus, transcripts.gist])
      ..orderBy([OrderingTerm.desc(recordings.createdAt)]);
    return query.watch().map((rows) => [
          for (final row in rows)
            RecordingRow(
              row.readTable(recordings),
              row.read(transcripts.id) == null
                  ? null
                  : TranscriptBrief(
                      summary: row.read(transcripts.summary),
                      summaryJson: row.read(transcripts.summaryJson),
                      summaryStatus: row.readWithConverter<SummaryStatus, String>(transcripts.summaryStatus)!,
                      gist: row.read(transcripts.gist),
                    ),
            ),
        ]);
  }

  /// Every recording with its transcript (if any), newest first.
  Future<List<RecordingWithTranscript>> getRecordingsWithTranscript() async {
    final query = select(recordings).join([
      leftOuterJoin(transcripts, transcripts.recordingId.equalsExp(recordings.id)),
    ])
      ..orderBy([OrderingTerm.desc(recordings.createdAt)]);
    final rows = await query.get();
    return rows.map((row) => RecordingWithTranscript(row.readTable(recordings), row.readTableOrNull(transcripts))).toList();
  }

  /// What Dart's `String.trim` removes, for SQL's TRIM (which by default
  /// removes only spaces).
  static const _whitespace = '\u0009\u000A\u000B\u000C\u000D\u0020\u0085\u00A0\u1680'
      '\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2007\u2008\u2009\u200A'
      '\u2028\u2029\u202F\u205F\u3000\uFEFF';

  /// The recordings whose transcript has words (`fullText.trim()` not
  /// empty: what Ask can read), newest first, each with its transcript's
  /// length in characters. Reads the lengths, never the text.
  Future<List<({Recording recording, int chars})>> getRecordingsWithText() async {
    final chars = transcripts.fullText.length;
    final query = select(recordings).join([
      innerJoin(transcripts, transcripts.recordingId.equalsExp(recordings.id), useColumns: false),
    ])
      ..addColumns([chars])
      ..where(FunctionCallExpression<String>('TRIM', [transcripts.fullText, const Variable(_whitespace)]).equals('').not())
      ..orderBy([OrderingTerm.desc(recordings.createdAt)]);
    return [for (final row in await query.get()) (recording: row.readTable(recordings), chars: row.read(chars) ?? 0)];
  }

  /// How many recordings have a transcript with any text (spaces count):
  /// Re-tag all's count.
  Future<int> countTranscriptsWithText() async {
    final n = transcripts.id.count();
    final query = selectOnly(transcripts).join([
      innerJoin(recordings, recordings.id.equalsExp(transcripts.recordingId), useColumns: false),
    ])
      ..addColumns([n])
      ..where(transcripts.fullText.equals('').not());
    return (await query.getSingle()).read(n) ?? 0;
  }

  /// folder → number of recordings in it. Folders with no recordings are not
  /// listed; merge with the `custom_folders` pref for those.
  Stream<Map<String, int>> watchFolderCounts() {
    final count = recordings.id.count();
    final query = selectOnly(recordings)
      ..addColumns([recordings.folder, count])
      ..groupBy([recordings.folder]);
    return query.watch().map((rows) => {
          for (final r in rows) r.read(recordings.folder)!: r.read(count) ?? 0,
        });
  }

  /// tag → number of distinct recordings carrying it.
  Stream<Map<String, int>> watchTagCounts() {
    final count = recordingTags.recordingId.count(distinct: true);
    final query = selectOnly(recordingTags)
      ..addColumns([recordingTags.tag, count])
      ..groupBy([recordingTags.tag]);
    return query.watch().map((rows) => {
          for (final r in rows) r.read(recordingTags.tag)!: r.read(count) ?? 0,
        });
  }

  // Voice profiles (v9)

  /// The people picked for [recordingId]'s transcription (`VoicePick` JSON);
  /// null clears it (never picked).
  Future<void> setVoicePick(String recordingId, List<String>? profileIds) =>
      (update(recordings)..where((t) => t.id.equals(recordingId)))
          .write(RecordingsCompanion(voicePick: Value(profileIds == null ? null : jsonEncode(profileIds))));

  /// Saves the transcript's `VoiceMatches` JSON (null = no matches). This
  /// column only.
  Future<void> saveVoiceMatches(String transcriptId, String? json) =>
      (update(transcripts)..where((t) => t.id.equals(transcriptId)))
          .write(TranscriptsCompanion(voiceMatches: Value(json)));

  // Speakers (cross-chunk speaker fix; S3 "Match speakers" tray)
  Future<void> saveSpeakerLinks(String transcriptId, String? json) =>
      (update(transcripts)..where((t) => t.id.equals(transcriptId)))
          .write(TranscriptsCompanion(speakerLinks: Value(json)));

  /// The label the transcript currently shows for [speakerId] (from its first
  /// segment), or [speakerId] itself when no segment uses it.
  Future<String> _labelOf(String transcriptId, String speakerId) async {
    final seg = await (select(transcriptSegments)
          ..where((t) => t.transcriptId.equals(transcriptId) & t.speakerId.equals(speakerId))
          ..orderBy([(t) => OrderingTerm.asc(t.orderIndex)])
          ..limit(1))
        .getSingleOrNull();
    return seg?.speakerLabel ?? speakerId;
  }

  /// Folds speaker [from] into [to]: every segment of [from] takes [to]'s id
  /// and the label [to] currently uses. Returns the before-state of the
  /// changed rows for Undo ([restoreSpeakerSnapshot]).
  Future<List<SegmentSpeakerSnapshot>> mergeSpeakers(String transcriptId, {required String from, required String to}) async {
    if (from == to) return const [];
    return transaction(() async {
      final toLabel = await _labelOf(transcriptId, to);
      final rows = await (select(transcriptSegments)
            ..where((t) => t.transcriptId.equals(transcriptId) & t.speakerId.equals(from)))
          .get();
      if (rows.isEmpty) return const <SegmentSpeakerSnapshot>[];
      await (update(transcriptSegments)
            ..where((t) => t.transcriptId.equals(transcriptId) & t.speakerId.equals(from)))
          .write(TranscriptSegmentsCompanion(speakerId: Value(to), speakerLabel: Value(toLabel)));
      return rows.map(SegmentSpeakerSnapshot.of).toList();
    });
  }

  /// From [fromMs] onwards, speakers [a] and [b] trade places (id and label),
  /// e.g. when a chunk boundary flipped them. Returns the before-state of the
  /// changed rows for Undo.
  Future<List<SegmentSpeakerSnapshot>> swapSpeakersFrom(String transcriptId,
      {required int fromMs, required String a, required String b}) async {
    if (a == b) return const [];
    return transaction(() async {
      final aLabel = await _labelOf(transcriptId, a);
      final bLabel = await _labelOf(transcriptId, b);
      final rows = await (select(transcriptSegments)
            ..where((t) =>
                t.transcriptId.equals(transcriptId) &
                t.startMs.isBiggerOrEqualValue(fromMs) &
                t.speakerId.isIn([a, b])))
          .get();
      if (rows.isEmpty) return const <SegmentSpeakerSnapshot>[];
      await batch((bt) {
        for (final r in rows) {
          final toA = r.speakerId == b;
          bt.update(
            transcriptSegments,
            TranscriptSegmentsCompanion(
              speakerId: Value(toA ? a : b),
              speakerLabel: Value(toA ? aLabel : bLabel),
            ),
            where: ($TranscriptSegmentsTable t) => t.id.equals(r.id),
          );
        }
      });
      return rows.map(SegmentSpeakerSnapshot.of).toList();
    });
  }

  /// Undo for [mergeSpeakers] / [swapSpeakersFrom]: writes each snapshot's
  /// speaker id + label back by segment id, in one batch.
  Future<void> restoreSpeakerSnapshot(List<SegmentSpeakerSnapshot> snapshot) async {
    if (snapshot.isEmpty) return;
    await batch((bt) {
      for (final s in snapshot) {
        bt.update(
          transcriptSegments,
          TranscriptSegmentsCompanion(speakerId: Value(s.speakerId), speakerLabel: Value(s.speakerLabel)),
          where: ($TranscriptSegmentsTable t) => t.id.equals(s.segmentId),
        );
      }
    });
  }

  /// Undo for an edit that also joined or deleted lines (a speaker merge
  /// from a duplicate name, D23): writes [rows] back exactly as they were,
  /// by id, re-inserting deleted ones; then drops any other row of
  /// [transcriptId] so the line count matches again.
  Future<void> restoreSegments(String transcriptId, List<TranscriptSegment> rows) async {
    await transaction(() async {
      await (delete(transcriptSegments)
            ..where((t) => t.transcriptId.equals(transcriptId) & t.id.isNotIn([for (final r in rows) r.id])))
          .go();
      await batch((bt) => bt.insertAllOnConflictUpdate(transcriptSegments, rows));
    });
  }

  // Segment queries
  Future<List<TranscriptSegment>> getSegments(String transcriptId) =>
      (select(transcriptSegments)
            ..where((t) => t.transcriptId.equals(transcriptId))
            ..orderBy([(t) => OrderingTerm.asc(t.orderIndex)]))
          .get();

  Future<void> insertSegments(List<TranscriptSegmentsCompanion> entries) async {
    await batch((batch) {
      batch.insertAll(transcriptSegments, entries);
    });
  }

  // Chat queries
  Stream<List<ChatMessage>> watchChatMessages(String recordingId) =>
      (select(chatMessages)
            ..where((t) => t.recordingId.equals(recordingId))
            ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
          .watch();

  Future<List<ChatMessage>> getChatMessages(String recordingId) =>
      (select(chatMessages)
            ..where((t) => t.recordingId.equals(recordingId))
            ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
          .get();

  Future<int> insertChatMessage(ChatMessagesCompanion entry) =>
      into(chatMessages).insert(entry);

  /// Updates the message whose `id` is in [entry], present columns only
  /// (e.g. the partial `content` + `stopped: true` after "Stop generating").
  Future<int> updateChatMessage(ChatMessagesCompanion entry) =>
      (update(chatMessages)..where((t) => t.id.equals(entry.id.value))).write(entry);

  Future<int> deleteChatMessages(String recordingId) =>
      (delete(chatMessages)..where((t) => t.recordingId.equals(recordingId))).go();

  /// Lines were joined: citations of each [absorbed] line (key) now point at
  /// the line it joined (value), in this transcript's recording only.
  /// Returns the old `sources` of each changed message, for
  /// [restoreChatSources].
  Future<Map<String, String>> repointChatSources(String transcriptId, Map<int, int> absorbed) async {
    if (absorbed.isEmpty) return const {};
    return transaction(() async {
      final transcript = await (select(transcripts)..where((t) => t.id.equals(transcriptId))).getSingleOrNull();
      if (transcript == null) return const <String, String>{};
      final rows = await (select(chatMessages)
            ..where((t) => t.recordingId.equals(transcript.recordingId) & t.sources.isNotNull()))
          .get();
      final originals = <String, String>{};
      for (final m in rows) {
        final next = _repointed(m.sources!, absorbed);
        if (next == null) continue;
        await (update(chatMessages)..where((t) => t.id.equals(m.id))).write(ChatMessagesCompanion(sources: Value(next)));
        originals[m.id] = m.sources!;
      }
      return originals;
    });
  }

  /// [raw] with the [absorbed] ids replaced and duplicates dropped (first seen
  /// stays), or null when it cites none of them or isn't a JSON list.
  static String? _repointed(String raw, Map<int, int> absorbed) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return null;
    }
    if (decoded is! List || !decoded.any((e) => e is num && absorbed.containsKey(e.toInt()))) return null;
    return jsonEncode({for (final e in decoded) e is num ? absorbed[e.toInt()] ?? e : e}.toList());
  }

  /// Undo for [repointChatSources].
  Future<void> restoreChatSources(Map<String, String> originals) async {
    await transaction(() async {
      for (final e in originals.entries) {
        await (update(chatMessages)..where((t) => t.id.equals(e.key))).write(ChatMessagesCompanion(sources: Value(e.value)));
      }
    });
  }

  Future<ChatStats> getChatStats(String recordingId) async =>
      _chatStatsFrom(await getChatMessages(recordingId));

  Stream<ChatStats> watchChatStats(String recordingId) => watchChatMessages(recordingId).map(_chatStatsFrom);

  static ChatStats _chatStatsFrom(List<ChatMessage> messages) {
    var questions = 0;
    var cost = 0.0;
    for (final m in messages) {
      if (m.role == 'user') questions++;
      cost += m.costUsd ?? 0;
    }
    return ChatStats(questions: questions, costUsd: cost);
  }

  // Usage log queries
  Future<int> insertUsageLog(UsageLogsCompanion entry) =>
      into(usageLogs).insert(entry);

  Future<List<UsageLog>> getAllUsageLogs() =>
      (select(usageLogs)..orderBy([(t) => OrderingTerm.desc(t.createdAt)])).get();

  Stream<List<UsageLog>> watchAllUsageLogs() =>
      (select(usageLogs)..orderBy([(t) => OrderingTerm.desc(t.createdAt)])).watch();

  /// Logs with `from <= createdAt < to`; either bound may be null.
  Future<List<UsageLog>> getUsageLogsBetween(DateTime? from, DateTime? to) =>
      (select(usageLogs)
            ..where((t) => _inRange(t.createdAt, from, to))
            ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
          .get();

  static Expression<bool> _inRange(GeneratedColumn<DateTime> col, DateTime? from, DateTime? to) {
    Expression<bool> e = const Constant(true);
    if (from != null) e = e & col.isBiggerOrEqualValue(from);
    if (to != null) e = e & col.isSmallerThanValue(to);
    return e;
  }

  Future<double> getTotalCost({DateTime? from, DateTime? to}) async {
    final sum = usageLogs.costUsd.sum();
    final query = selectOnly(usageLogs)
      ..addColumns([sum])
      ..where(_inRange(usageLogs.createdAt, from, to));
    final row = await query.getSingle();
    return row.read(sum) ?? 0;
  }

  /// The tasks ('summary', 'chat', …) of usage rows in the window whose cost
  /// holo couldn't work out: logged at $0 for an OpenAI-compatible model
  /// saved without prices (`ApiPricing.rowCostUnknown`). Empty when none.
  /// With [recordingId], only that recording's rows.
  Future<Set<String>> getUnknownCostOperations({DateTime? from, DateTime? to, String? recordingId}) async {
    var where = _inRange(usageLogs.createdAt, from, to) &
        usageLogs.provider.equals('openai_compatible') &
        usageLogs.costUsd.isSmallerOrEqualValue(0);
    if (recordingId != null) where = where & usageLogs.recordingId.equals(recordingId);
    final query = selectOnly(usageLogs, distinct: true)
      ..addColumns([usageLogs.operationType])
      ..where(where);
    final rows = await query.get();
    return {for (final r in rows) r.read(usageLogs.operationType)!};
  }

  /// [getUnknownCostOperations] for one recording, live: emits again
  /// whenever a usage row is written (the recording page's cost line and
  /// Details & cost follow a background job's row without a reopen).
  Stream<Set<String>> watchUnknownCostOperations(String recordingId) {
    final query = selectOnly(usageLogs, distinct: true)
      ..addColumns([usageLogs.operationType])
      ..where(usageLogs.recordingId.equals(recordingId) &
          usageLogs.provider.equals('openai_compatible') &
          usageLogs.costUsd.isSmallerOrEqualValue(0));
    return query.watch().map((rows) => {for (final r in rows) r.read(usageLogs.operationType)!});
  }

  Future<double> getCostByProvider(String provider) async {
    final logs = await (select(usageLogs)..where((t) => t.provider.equals(provider))).get();
    return logs.fold<double>(0, (sum, log) => sum + log.costUsd);
  }

  Future<double> getCostForRecording(String recordingId) async {
    final logs = await (select(usageLogs)..where((t) => t.recordingId.equals(recordingId))).get();
    return logs.fold<double>(0, (sum, log) => sum + log.costUsd);
  }

  /// operationType → Σ cost, optionally within a date range and/or for one
  /// recording ("Details & cost", N25).
  Future<Map<String, double>> getCostTotalsByOperation({DateTime? from, DateTime? to, String? recordingId}) async {
    final sum = usageLogs.costUsd.sum();
    final query = selectOnly(usageLogs)
      ..addColumns([usageLogs.operationType, sum])
      ..where(_inRange(usageLogs.createdAt, from, to) &
          (recordingId == null ? const Constant(true) : usageLogs.recordingId.equals(recordingId)))
      ..groupBy([usageLogs.operationType]);
    final rows = await query.get();
    return {for (final r in rows) r.read(usageLogs.operationType)!: r.read(sum) ?? 0};
  }

  /// [getCostTotalsByOperation] for one recording, live: emits again
  /// whenever a usage row is written.
  Stream<Map<String, double>> watchCostTotalsByOperation(String recordingId) {
    final sum = usageLogs.costUsd.sum();
    final query = selectOnly(usageLogs)
      ..addColumns([usageLogs.operationType, sum])
      ..where(usageLogs.recordingId.equals(recordingId))
      ..groupBy([usageLogs.operationType]);
    return query.watch().map((rows) => {for (final r in rows) r.read(usageLogs.operationType)!: r.read(sum) ?? 0});
  }

  /// provider → Σ cost (`openai`, `bedrock`, `meta`), optionally within a range.
  Future<Map<String, double>> getCostTotalsByProvider({DateTime? from, DateTime? to}) async {
    final sum = usageLogs.costUsd.sum();
    final query = selectOnly(usageLogs)
      ..addColumns([usageLogs.provider, sum])
      ..where(_inRange(usageLogs.createdAt, from, to))
      ..groupBy([usageLogs.provider]);
    final rows = await query.get();
    return {for (final r in rows) r.read(usageLogs.provider)!: r.read(sum) ?? 0};
  }

  /// Newest usage logs joined with the recording title; title is null for a
  /// deleted recording (show "Deleted recording").
  Future<List<UsageActivity>> getRecentActivity({int limit = 50, DateTime? from, DateTime? to}) async {
    final query = select(usageLogs).join([
      leftOuterJoin(recordings, recordings.id.equalsExp(usageLogs.recordingId)),
    ])
      ..where(_inRange(usageLogs.createdAt, from, to))
      ..orderBy([OrderingTerm.desc(usageLogs.createdAt)])
      ..limit(limit);
    final rows = await query.get();
    return rows
        .map((row) => UsageActivity(row.readTable(usageLogs), row.readTableOrNull(recordings)?.title))
        .toList();
  }

  // Storage
  Future<AudioStorageTotals> getAudioStorageTotals() async {
    final count = recordings.id.count();
    final bytes = recordings.fileSize.sum();
    final row = await (selectOnly(recordings)..addColumns([count, bytes])).getSingle();
    return AudioStorageTotals(recordingCount: row.read(count) ?? 0, audioBytes: row.read(bytes) ?? 0);
  }

  // Segment editing queries
  Future<int> updateSegment(int id, {String? segmentText, String? speakerLabel}) {
    return (update(transcriptSegments)..where((t) => t.id.equals(id)))
        .write(TranscriptSegmentsCompanion(
          segmentText: segmentText != null ? Value(segmentText) : const Value.absent(),
          speakerLabel: speakerLabel != null ? Value(speakerLabel) : const Value.absent(),
        ));
  }

  Future<int> updateSegmentTiming(int id, {required int startMs, required int endMs, required String segmentText}) {
    return (update(transcriptSegments)..where((t) => t.id.equals(id)))
        .write(TranscriptSegmentsCompanion(
          startMs: Value(startMs),
          endMs: Value(endMs),
          segmentText: Value(segmentText),
        ));
  }

  Future<int> deleteSegment(int id) =>
      (delete(transcriptSegments)..where((t) => t.id.equals(id))).go();

  Future<int> renameSpeaker(String transcriptId, String speakerId, String newLabel) {
    return (update(transcriptSegments)
          ..where((t) => t.transcriptId.equals(transcriptId) & t.speakerId.equals(speakerId)))
        .write(TranscriptSegmentsCompanion(speakerLabel: Value(newLabel)));
  }

  Future<void> reorderSegments(List<TranscriptSegment> segments) async {
    await batch((b) {
      for (int i = 0; i < segments.length; i++) {
        b.update(
          transcriptSegments,
          TranscriptSegmentsCompanion(orderIndex: Value(i)),
          where: ($TranscriptSegmentsTable t) => t.id.equals(segments[i].id),
        );
      }
    });
  }

  Future<int> insertSegment(TranscriptSegmentsCompanion entry) =>
      into(transcriptSegments).insert(entry);

  /// The plain `transcripts.fullText`: every line's text joined by spaces.
  static String fullTextOf(Iterable<TranscriptSegment> segs) => segs.map((s) => s.segmentText).join(' ');

  Future<void> rebuildFullText(String transcriptId) async {
    final segs = await getSegments(transcriptId);
    final fullText = fullTextOf(segs);
    await (update(transcripts)..where((t) => t.id.equals(transcriptId)))
        .write(TranscriptsCompanion(fullText: Value(fullText)));
  }

  // Tag queries
  Future<List<RecordingTag>> getTagsForRecording(String recordingId) =>
      (select(recordingTags)..where((t) => t.recordingId.equals(recordingId))).get();

  Stream<List<RecordingTag>> watchTagsForRecording(String recordingId) =>
      (select(recordingTags)..where((t) => t.recordingId.equals(recordingId))).watch();

  Future<List<String>> getAllDistinctTags() async {
    final query = selectOnly(recordingTags, distinct: true)..addColumns([recordingTags.tag]);
    final results = await query.get();
    return results.map((row) => row.read(recordingTags.tag)!).toList();
  }

  Stream<List<String>> watchAllDistinctTags() {
    final query = selectOnly(recordingTags, distinct: true)..addColumns([recordingTags.tag]);
    return query.watch().map((rows) => rows.map((row) => row.read(recordingTags.tag)!).toList());
  }

  Future<List<String>> getRecordingsByTag(String tag) async {
    final results = await (select(recordingTags)..where((t) => t.tag.equals(tag))).get();
    return results.map((r) => r.recordingId).toList();
  }

  /// tag → distinct recordings among [recordingIds] carrying it (week card
  /// "Top tags").
  Future<Map<String, int>> getTagCountsForRecordings(Set<String> recordingIds) async {
    if (recordingIds.isEmpty) return {};
    final count = recordingTags.recordingId.count(distinct: true);
    final query = selectOnly(recordingTags)
      ..addColumns([recordingTags.tag, count])
      ..where(recordingTags.recordingId.isIn(recordingIds))
      ..groupBy([recordingTags.tag]);
    final rows = await query.get();
    return {for (final r in rows) r.read(recordingTags.tag)!: r.read(count) ?? 0};
  }

  Future<int> insertTag(RecordingTagsCompanion entry) =>
      into(recordingTags).insert(entry);

  Future<void> insertTagsForRecording(String recordingId, List<String> tags, {bool isAutoGenerated = true}) async {
    final existing = await getTagsForRecording(recordingId);
    final existingTags = existing.map((t) => t.tag).toSet();
    await batch((b) {
      for (final tag in tags) {
        if (!existingTags.contains(tag)) {
          b.insert(recordingTags, RecordingTagsCompanion.insert(
            recordingId: recordingId,
            tag: tag,
            isAutoGenerated: Value(isAutoGenerated),
          ));
        }
      }
    });
  }

  Future<int> deleteTag(int id) =>
      (delete(recordingTags)..where((t) => t.id.equals(id))).go();

  Future<int> deleteTagsForRecording(String recordingId) =>
      (delete(recordingTags)..where((t) => t.recordingId.equals(recordingId))).go();

  Future<int> deleteAutoTagsForRecording(String recordingId) =>
      (delete(recordingTags)..where((t) => t.recordingId.equals(recordingId) & t.isAutoGenerated.equals(true))).go();
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final file = File(await AppDatabase.databasePath());
    return NativeDatabase.createInBackground(file);
  });
}
