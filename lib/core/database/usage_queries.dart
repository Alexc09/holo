import 'package:drift/drift.dart';

import 'app_database.dart';

/// Usage logs and their cost totals.
extension UsageQueries on AppDatabase {
  // Usage log queries
  Future<int> insertUsageLog(UsageLogsCompanion entry) =>
      into(usageLogs).insert(entry);

  Future<List<UsageLog>> getAllUsageLogs() =>
      (select(usageLogs)..orderBy([(t) => OrderingTerm.desc(t.createdAt)])).get();

  Stream<List<UsageLog>> watchAllUsageLogs() =>
      (select(usageLogs)..orderBy([(t) => OrderingTerm.desc(t.createdAt)])).watch();

  /// One recording's usage rows, oldest first, live (1.1.8: which jobs ran
  /// on the phone, for the recording page and its cost tray).
  Stream<List<UsageLog>> watchUsageLogsForRecording(String recordingId) => (select(usageLogs)
        ..where((t) => t.recordingId.equals(recordingId))
        ..orderBy([(t) => OrderingTerm.asc(t.createdAt), (t) => OrderingTerm.asc(t.id)]))
      .watch();

  /// recording id → the model of its latest transcription row, live, in one
  /// query for the whole list (1.1.8: Home's " · On this phone" marker).
  Stream<Map<String, String>> watchLatestTranscriptionModels() {
    final query = selectOnly(usageLogs)
      ..addColumns([usageLogs.recordingId, usageLogs.model])
      ..where(usageLogs.operationType.equals('transcription') & usageLogs.recordingId.isNotNull())
      ..orderBy([OrderingTerm.asc(usageLogs.createdAt), OrderingTerm.asc(usageLogs.id)]);
    // Oldest first, so a later row of the same recording overwrites it.
    return query.watch().map((rows) => {
          for (final r in rows) r.read(usageLogs.recordingId)!: r.read(usageLogs.model)!,
        });
  }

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
}
