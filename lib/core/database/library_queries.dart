import 'dart:convert';

import 'package:drift/drift.dart';

import 'app_database.dart';

/// Ask across recordings threads and messages, and the recording + transcript
/// rows behind the Library smart lists and Home.
extension LibraryQueries on AppDatabase {
  // Ask across recordings (threads and messages)

  Future<List<LibraryThread>> getLibraryThreads() =>
      (select(libraryThreads)..orderBy([(t) => OrderingTerm.asc(t.createdAt), (t) => OrderingTerm.asc(t.rowId)])).get();

  Future<LibraryThread?> getLibraryThread(String id) =>
      (select(libraryThreads)..where((t) => t.id.equals(id))).getSingleOrNull();

  Future<int> insertLibraryThread(LibraryThreadsCompanion entry) => into(libraryThreads).insert(entry);

  /// Present columns only (the picks once holo chose them).
  Future<int> updateLibraryThread(LibraryThreadsCompanion entry) =>
      (update(libraryThreads)..where((t) => t.id.equals(entry.id.value))).write(entry);

  /// The folder [from] is now called [to]: conversations that look in it
  /// follow (the `folder` of their scope).
  Future<void> renameFolderInLibraryThreads(String from, String to) => transaction(() async {
        for (final t in await getLibraryThreads()) {
          final Object? scope;
          try {
            scope = jsonDecode(t.scope);
          } on FormatException {
            continue; // Unreadable: it looks in no folder.
          }
          if (scope is! Map || scope['folder'] != from) continue;
          await updateLibraryThread(
              LibraryThreadsCompanion(id: Value(t.id), scope: Value(jsonEncode({...scope, 'folder': to}))));
        }
      });

  /// Every library message, oldest first (threads interleave by time; rows
  /// saved in the same second keep the order they were written in).
  Future<List<LibraryMessage>> getLibraryMessages() =>
      (select(libraryMessages)..orderBy([(t) => OrderingTerm.asc(t.createdAt), (t) => OrderingTerm.asc(t.rowId)]))
          .get();

  /// How many questions were asked across recordings, live (search's "Your
  /// questions across recordings" row): conversations with a question, as
  /// Past questions counts them (its follow-ups don't add to it).
  Stream<int> watchLibraryQuestionCount() {
    final n = libraryMessages.threadId.count(distinct: true);
    return (selectOnly(libraryMessages)
          ..addColumns([n])
          ..where(libraryMessages.role.equals('user')))
        .map((row) => row.read(n) ?? 0)
        .watchSingle();
  }

  /// Recordings whose transcript has words, live. A silent recording ("No
  /// speech found") has a transcript of spaces or line breaks: it can't be
  /// asked about.
  Stream<Set<String>> watchRecordingIdsWithText() => customSelect(
        "SELECT recording_id FROM transcripts WHERE TRIM(full_text, ?) <> ''",
        variables: [const Variable<String>(_whitespace)],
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
  /// live. Reads only the brief's columns; of the transcript text only
  /// whether it has words (SQLite answers that, the text isn't loaded).
  Stream<List<RecordingRow>> watchRecordingRows() {
    // SQLite's TRIM takes off spaces only; a silent transcript can hold
    // newlines and tabs too.
    final hasWords = CustomExpression<bool>("TRIM(transcripts.full_text, ' ' || char(9, 10, 13)) <> ''");
    final query = select(recordings).join([
      leftOuterJoin(transcripts, transcripts.recordingId.equalsExp(recordings.id), useColumns: false),
    ])
      ..addColumns(
          [transcripts.id, transcripts.summary, transcripts.summaryJson, transcripts.summaryStatus, transcripts.gist, hasWords])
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
                      hasWords: row.read(hasWords) ?? true,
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
}
