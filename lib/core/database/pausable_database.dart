import 'dart:async';

import 'package:drift/drift.dart';

/// A database opened at its first use that can let go of its file and open it
/// again ([pause], [resume]): a restore swaps the file, and when it has to
/// put the old one back, everything that holds this database goes on with it.
/// Queries asked for while it is paused wait; [close] fails them.
class PausableDatabase extends QueryExecutor {
  PausableDatabase(this._opener);

  final FutureOr<QueryExecutor> Function() _opener;

  Future<QueryExecutor>? _opening;
  QueryExecutor? _open;
  Completer<void>? _paused;
  bool _closed = false;

  QueryExecutor get _live => _open ?? (throw StateError('The database file is not open'));

  /// Queries that are running, and [pause] waiting for the last of them.
  int _running = 0;
  Completer<void>? _idle;

  Future<T> _run<T>(Future<T> Function() query) async {
    _running++;
    try {
      return await query();
    } finally {
      if (--_running == 0) {
        _idle?.complete();
        _idle = null;
      }
    }
  }

  /// Closes the file once the queries that are running are done; nothing
  /// touches it until [resume].
  Future<void> pause() async {
    _paused ??= Completer<void>();
    // The delay: a query just past [ensureOpen] starts within it.
    do {
      if (_running > 0) await (_idle ??= Completer<void>()).future;
      await Future<void>.delayed(Duration.zero);
    } while (_running > 0);
    await _letGo();
  }

  void resume() {
    _paused?.complete();
    _paused = null;
  }

  Future<void> _letGo() async {
    final opening = _opening;
    _opening = null;
    if (opening == null) return;
    final database = await opening;
    _open = null;
    await database.close();
  }

  @override
  SqlDialect get dialect => SqlDialect.sqlite;

  @override
  Future<bool> ensureOpen(QueryExecutorUser user) async {
    while (true) {
      await _paused?.future;
      if (_paused != null) continue;
      if (_closed) throw StateError('The database was closed');
      final database = await (_opening ??= Future.sync(_opener).then((opened) => _open = opened));
      // Paused while it opened: that one is closed again.
      if (_paused == null && identical(_open, database)) return _run(() => database.ensureOpen(user));
    }
  }

  @override
  Future<void> close() async {
    _closed = true;
    await _letGo();
    resume();
  }

  @override
  QueryExecutor beginExclusive() => _live.beginExclusive();

  @override
  TransactionExecutor beginTransaction() => _live.beginTransaction();

  @override
  Future<void> runBatched(BatchedStatements statements) => _run(() => _live.runBatched(statements));

  @override
  Future<void> runCustom(String statement, [List<Object?>? args]) => _run(() => _live.runCustom(statement, args));

  @override
  Future<int> runDelete(String statement, List<Object?> args) => _run(() => _live.runDelete(statement, args));

  @override
  Future<int> runInsert(String statement, List<Object?> args) => _run(() => _live.runInsert(statement, args));

  @override
  Future<List<Map<String, Object?>>> runSelect(String statement, List<Object?> args) =>
      _run(() => _live.runSelect(statement, args));

  @override
  Future<int> runUpdate(String statement, List<Object?> args) => _run(() => _live.runUpdate(statement, args));
}
