import 'dart:async' show unawaited;
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter/widgets.dart' show AppLifecycleState, VoidCallback, WidgetsBinding, WidgetsBindingObserver;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/pref_keys.dart';
import '../../../core/database/app_database.dart';
import '../../home/providers/recordings_provider.dart';
import '../../../core/services/device_storage.dart';
import '../../../core/services/folder_moves.dart';
import '../../home/widgets/home_formatting.dart';
import '../providers/library_filter_provider.dart';

/// The folder list Home and the Library page agree on: `Default` first, then
/// the saved order (`folder_order`), then anything else that has recordings.
/// Prefs are not reactive, so this notifier owns the pref-backed part and
/// every folder mutation goes through it.
class FolderState {
  final List<String> folders;
  final Map<String, DateTime> lastUsed;
  final bool loaded;
  /// Folders whose delete is waiting for its Undo toast to leave. They are
  /// already out of [folders]; their recordings keep their folder until the
  /// commit moves them to Default, but already count toward Default
  /// ([visibleFolderCountsProvider]).
  final Set<String> pendingDeletes;
  const FolderState({
    this.folders = const [defaultFolder],
    this.lastUsed = const {},
    this.loaded = false,
    this.pendingDeletes = const {},
  });
}

/// A folder delete (keeping its recordings) that has not touched storage yet:
/// the folder is hidden and the Undo toast is up. [undo] shows it again;
/// [commit] removes the folder and moves its recordings to Default. Both are
/// one-shot; the second call is a no-op. Deleting the recordings too is never
/// pending: that follows the recording rule (confirm, then gone; D8).
class PendingFolderDelete {
  PendingFolderDelete._(this._owner, this.folder);
  final FolderNotifier _owner;
  final String folder;
  bool _settled = false;
  bool get isPending => !_settled;

  /// Runs after a commit, so the UI can close a toast that still offers Undo
  /// (a commit forced by the app going to the background).
  VoidCallback? onCommitted;

  void undo() {
    if (_settled) return;
    _settled = true;
    _owner._undoPending(this);
  }

  Future<void> commit() async {
    if (_settled) return;
    _settled = true;
    await _owner._commitPending(this);
    onCommitted?.call();
  }
}

class _PauseCommitter with WidgetsBindingObserver {
  _PauseCommitter(this.onPause);
  final void Function() onPause;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) onPause();
  }
}

class FolderNotifier extends Notifier<FolderState> {
  List<String> _custom = [];
  List<String> _order = [];
  Map<String, DateTime> _lastUsed = {};
  List<String> _dbFolders = const [];
  final Map<String, PendingFolderDelete> _pending = {};

  /// The saved lists were read: only then can [_keepFound] add to them.
  bool _prefsRead = false;

  /// Names being deleted or renamed away, until the recordings' own folders
  /// stop listing them: a late count must not bring one back.
  final Set<String> _leaving = {};

  @override
  FolderState build() {
    // Listen, don't watch: `build` then runs only once and after an
    // `invalidate` (Import settings replaced the saved lists), so the async
    // paths below (prefs, DB) can keep using `ref` after the counts stream
    // has emitted. An `invalidate` keeps this notifier, and with it every
    // pending delete.
    _dbFolders = ref.read(folderCountsProvider).valueOrNull?.keys.toList() ?? const [];
    ref.listen(folderCountsProvider, (_, next) {
      final counts = next.valueOrNull;
      if (counts == null) return;
      _dbFolders = counts.keys.toList();
      _leaving.retainAll(_dbFolders);
      _keepFound();
      _emit();
    });
    Future.microtask(_load);
    // Pending deletes are committed when the app leaves the foreground: the
    // toast's timer pauses there, and nothing may stay half-deleted.
    final committer = _PauseCommitter(commitPendingDeletes);
    WidgetsBinding.instance.addObserver(committer);
    ref.onDispose(() => WidgetsBinding.instance.removeObserver(committer));
    return _state(loaded: true);
  }

  FolderState _state({required bool loaded}) => FolderState(
        folders: _merge(_dbFolders),
        lastUsed: Map.unmodifiable(_lastUsed),
        loaded: loaded,
        pendingDeletes: Set.unmodifiable(_pending.keys),
      );

  List<String> _merge(Iterable<String> dbFolders) {
    final all = <String>{defaultFolder, ..._custom, ...dbFolders}
      ..removeAll(_pending.keys)
      ..removeAll(_leaving);
    final out = <String>[defaultFolder];
    for (final f in _order) {
      if (all.contains(f) && !out.contains(f)) out.add(f);
    }
    for (final f in all) {
      if (!out.contains(f)) out.add(f);
    }
    return out;
  }

  Future<void> _load() async {
    _readSaved(await SharedPreferences.getInstance());
    _emit();
  }

  void _readSaved(SharedPreferences prefs) {
    _custom = prefs.getStringList(PrefKeys.customFolders) ?? [];
    _order = prefs.getStringList(PrefKeys.folderOrder) ?? [];
    _lastUsed = _parseLastUsed(prefs.getString(PrefKeys.folderLastUsed));
    _prefsRead = true;
    _keepFound();
  }

  /// Makes [change] to the lists as saved now, not to this notifier's copy
  /// (Import settings may have just replaced them), and saves them. Read,
  /// changed and saved in one step, so a load running at the same time
  /// always reads the lists with the change.
  Future<void> _edit(void Function() change) async {
    final prefs = await SharedPreferences.getInstance();
    _readSaved(prefs);
    change();
    await _persist(prefs);
  }

  /// A folder found only on recordings (older versions didn't save a name
  /// typed on the recording page; a backup can bring one too) becomes a saved
  /// folder, so it stays until the user deletes it, not until its last
  /// recording leaves. It joins the end of the saved names, as [_merge]
  /// already lists it, so no folder moves.
  void _keepFound() {
    if (!_prefsRead) return;
    final found = [
      for (final f in _dbFolders)
        if (f != defaultFolder && !_custom.contains(f) && !_pending.containsKey(f) && !_leaving.contains(f)) f,
    ];
    if (found.isEmpty) return;
    _custom = [..._custom, ...found];
    unawaited(_saveFound(found));
  }

  /// Adds [found] to the list as saved now, not to this notifier's copy: a
  /// restore may have just replaced it.
  Future<void> _saveFound(List<String> found) async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(PrefKeys.customFolders) ?? [];
    final still = found.where((f) => _custom.contains(f) && !saved.contains(f));
    if (still.isNotEmpty) await prefs.setStringList(PrefKeys.customFolders, [...saved, ...still]);
  }

  /// [folder] is about to leave its recordings ([_leaving]).
  void _startLeaving(String folder) {
    if (_dbFolders.contains(folder)) _leaving.add(folder);
  }

  /// Before the saved recordings move, so a recording saved in between is
  /// either moved with them or already has the new name.
  void _sayMoving(String from, String to) => ref.read(folderMoveProvider.notifier).state = FolderMove(from, to);

  static Map<String, DateTime> _parseLastUsed(String? json) {
    if (json == null || json.isEmpty) return {};
    try {
      final map = jsonDecode(json) as Map<String, dynamic>;
      return {
        for (final e in map.entries)
          if (e.value is num) e.key: DateTime.fromMillisecondsSinceEpoch((e.value as num).toInt()),
      };
    } catch (_) {
      return {};
    }
  }

  void _emit() => state = _state(loaded: true);

  /// All three at once: a value can be read back as soon as its save starts,
  /// so nobody reads one list new and the next one old.
  Future<void> _persist(SharedPreferences prefs) => Future.wait([
        prefs.setStringList(PrefKeys.customFolders, _custom),
        prefs.setStringList(PrefKeys.folderOrder, _order),
        prefs.setString(
          PrefKeys.folderLastUsed,
          jsonEncode({for (final e in _lastUsed.entries) e.key: e.value.millisecondsSinceEpoch}),
        ),
      ]);

  /// Whether a folder is called [name], upper and lower case alike. [except]
  /// is left out: a folder being renamed may change only its case.
  bool exists(String name, {String? except}) =>
      state.folders.any((f) => f != except && f.toLowerCase() == name.trim().toLowerCase());

  /// Creates a folder (no-op when it exists). Returns the trimmed name.
  /// [markUsed] false leaves it out of the "recently used" order, so it sorts
  /// after the folders already in use (Home's "+ New folder" chip: the new
  /// chip lands just before "+").
  Future<String> create(String name, {bool markUsed = true}) async {
    final n = name.trim();
    // Re-creating a folder that is still waiting to be deleted: settle that first.
    await _pending[n]?.commit();
    await _edit(() {
      _leaving.remove(n);
      if (!_custom.contains(n) && n != defaultFolder) _custom = [..._custom, n];
      if (!_order.contains(n)) _order.add(n);
      if (markUsed) _lastUsed[n] = DateTime.now();
    });
    _emit();
    return n;
  }

  Future<void> markUsed(String folder) async {
    await _edit(() => _lastUsed[folder] = DateTime.now());
    _emit();
  }

  /// Default can't be renamed (as it can't be deleted): it is always listed
  /// first and new recordings land in it, so a rename only split it in two.
  Future<void> rename(String from, String to) async {
    final n = to.trim();
    if (n.isEmpty || n == from || from == defaultFolder) return;
    // A folder of that name still waiting to be deleted: settle that first,
    // or its commit would take this folder too.
    await _pending[n]?.commit();
    final db = ref.read(databaseProvider);
    _startLeaving(from);
    _leaving.remove(n);
    _sayMoving(from, n);
    await db.renameFolder(from, n);
    await db.renameFolderInLibraryThreads(from, n);
    await _edit(() {
      // A set: the recordings' new folder may have been saved already.
      _custom = {for (final f in _custom) f == from ? n : f}.toList();
      _order = _order.map((f) => f == from ? n : f).toList();
      final t = _lastUsed.remove(from);
      if (t != null) _lastUsed[n] = t;
    });
    ref.read(libraryFilterProvider.notifier).folderRenamed(from, n);
    ref.invalidate(recordingsProvider);
    _emit();
  }

  /// Starts deleting [folder] (its recordings move to Default) without
  /// touching storage: the folder leaves the list at once (and Home's filter,
  /// if it was on it), the caller shows an Undo toast, and
  /// [PendingFolderDelete.commit] runs the real [delete] when that toast has
  /// gone. Nothing is lost until then.
  PendingFolderDelete deletePending(String folder) {
    final p = PendingFolderDelete._(this, folder);
    final earlier = _pending[folder];
    _pending[folder] = p;
    if (earlier != null) earlier.commit();
    if (folder != defaultFolder) ref.read(libraryFilterProvider.notifier).folderRemoved(folder);
    _emit();
    return p;
  }

  void _undoPending(PendingFolderDelete p) {
    if (_pending[p.folder] == p) _pending.remove(p.folder);
    _emit();
  }

  Future<void> _commitPending(PendingFolderDelete p) async {
    if (_pending[p.folder] == p) _pending.remove(p.folder);
    await delete(p.folder, moveToDefault: true);
  }

  /// Commits every pending folder delete now.
  Future<void> commitPendingDeletes() async {
    for (final p in _pending.values.toList()) {
      await p.commit();
    }
  }

  /// Removes a folder. `moveToDefault` keeps its recordings (moved to Default);
  /// otherwise they are deleted forever together with their audio files.
  Future<void> delete(String folder, {required bool moveToDefault}) async {
    if (folder == defaultFolder) return;
    final db = ref.read(databaseProvider);
    _startLeaving(folder);
    _sayMoving(folder, defaultFolder);
    // Out of the shown list first, so a new count in between never shows the
    // folder again.
    _custom = [..._custom]..remove(folder);
    if (moveToDefault) {
      await db.moveRecordingsToFolder(folder, defaultFolder);
    } else {
      for (final r in await db.getRecordingsInFolder(folder)) {
        await db.deleteRecording(r.id);
        try {
          final file = File(r.audioFilePath);
          if (await file.exists()) await file.delete();
        } on FileSystemException catch (e) {
          // The recording is gone either way; a file that won't delete only stays on disk.
          if (kDebugMode) debugPrint('[Delete] audio file left behind: ${e.osError?.message ?? e.message}');
        }
      }
      ref.invalidate(storageStatsProvider);
      ref.invalidate(deviceStorageProvider);
    }
    await _edit(() {
      _custom = [..._custom]..remove(folder);
      _order.remove(folder);
      _lastUsed.remove(folder);
    });
    ref.read(libraryFilterProvider.notifier).folderRemoved(folder);
    ref.invalidate(recordingsProvider);
    _emit();
  }

  /// Moves recordings into [folder]; returns the previous folder per id (for Undo).
  Future<Map<String, String>> moveRecordings(List<Recording> recordings, String folder) async {
    final db = ref.read(databaseProvider);
    final prev = <String, String>{};
    for (final r in recordings) {
      if (r.folder == folder) continue;
      prev[r.id] = r.folder;
      await db.updateRecording(RecordingsCompanion(id: Value(r.id), folder: Value(folder)));
    }
    if (prev.isNotEmpty) {
      await markUsed(folder);
      ref.invalidate(recordingsProvider);
    }
    return prev;
  }

  /// Undo of [moveRecordings]: puts every recording back where it was.
  Future<void> restoreFolders(Map<String, String> previous) async {
    final db = ref.read(databaseProvider);
    for (final e in previous.entries) {
      await db.updateRecording(RecordingsCompanion(id: Value(e.key), folder: Value(e.value)));
    }
    ref.invalidate(recordingsProvider);
  }
}

final folderProvider = NotifierProvider<FolderNotifier, FolderState>(FolderNotifier.new);

/// Folder counts as the user should see them: a folder whose delete is
/// pending already counts toward Default (its toast says "Its
/// recordings move to Default"), so Default never lags behind the list.
Map<String, int> visibleFolderCounts(Map<String, int> counts, Set<String> pending) {
  if (pending.isEmpty) return counts;
  final out = Map<String, int>.from(counts);
  var moved = 0;
  for (final f in pending) {
    if (f == defaultFolder) continue;
    moved += out.remove(f) ?? 0;
  }
  if (moved > 0) out[defaultFolder] = (out[defaultFolder] ?? 0) + moved;
  return out;
}

/// [folderCountsProvider] with pending deletes folded into Default.
final visibleFolderCountsProvider = Provider<Map<String, int>>((ref) {
  final counts = ref.watch(folderCountsProvider).valueOrNull ?? const <String, int>{};
  final pending = ref.watch(folderProvider.select((s) => s.pendingDeletes));
  return visibleFolderCounts(counts, pending);
});
