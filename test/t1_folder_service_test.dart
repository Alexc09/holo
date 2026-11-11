// T1: FolderNotifier — create, rename, pending delete with Undo / commit,
// move + restore (the "Moved to X · Undo" toast), and the Home filter
// following renames and deletes.
import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/library/providers/library_filter_provider.dart';
import 'package:holo/features/library/services/folder_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  late AppDatabase db;
  late ProviderContainer container;

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 30));

  Future<FolderNotifier> start({Map<String, Object> prefs = const {}}) async {
    SharedPreferences.setMockInitialValues(prefs);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);
    container.listen(folderProvider, (_, _) {});
    await settle();
    return container.read(folderProvider.notifier);
  }

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  // Waits for the folder-count stream to re-emit, so setup writes never race
  // the notifier.
  Future<void> addRec(String id, String folder) async {
    await db.insertRecording(RecordingsCompanion.insert(
      id: id,
      title: 'Rec $id',
      folder: Value(folder),
      audioFilePath: '/nowhere/$id.m4a',
    ));
    await settle();
  }

  List<String> folders() => container.read(folderProvider).folders;
  Future<SharedPreferences> prefs() => SharedPreferences.getInstance();

  test('Default is always first; saved order, then folders that only exist in the DB', () async {
    final n = await start(prefs: {
      PrefKeys.customFolders: ['Study', 'Work'],
      PrefKeys.folderOrder: ['Work', 'Study'],
    });
    await addRec('a', 'Imported');
    await settle();
    expect(folders(), ['Default', 'Work', 'Study', 'Imported']);
    expect(container.read(folderProvider).loaded, isTrue);
    expect(n.exists('  work '), isTrue, reason: 'case- and space-insensitive');
    expect(n.exists('Gym'), isFalse);
  });

  test('create trims, persists, never duplicates, and never stores Default as custom', () async {
    final n = await start();
    expect(await n.create('  Gym  '), 'Gym');
    await n.create('Gym');
    await n.create('Default');
    expect(folders(), ['Default', 'Gym']);
    final p = await prefs();
    expect(p.getStringList(PrefKeys.customFolders), ['Gym']);
    final lastUsed = jsonDecode(p.getString(PrefKeys.folderLastUsed)!) as Map;
    expect(lastUsed.keys, containsAll(['Gym']));
  });

  test('bad folder_last_used JSON is ignored instead of crashing', () async {
    await start(prefs: {PrefKeys.folderLastUsed: '{not json', PrefKeys.customFolders: ['A']});
    expect(folders(), ['Default', 'A']);
    expect(container.read(folderProvider).lastUsed, isEmpty);
  });

  test('rename moves the recordings, the prefs, last-used and the Home filter', () async {
    final n = await start(prefs: {PrefKeys.customFolders: ['Work'], PrefKeys.folderOrder: ['Work']});
    await addRec('a', 'Work');
    await n.markUsed('Work');
    container.read(libraryFilterProvider.notifier).setFolder('Work');

    await n.rename('Work', '  Office ');
    await settle();

    expect((await db.getRecording('a'))!.folder, 'Office');
    expect(folders(), ['Default', 'Office']);
    final p = await prefs();
    expect(p.getStringList(PrefKeys.customFolders), ['Office']);
    expect(p.getStringList(PrefKeys.folderOrder), ['Office']);
    expect(container.read(folderProvider).lastUsed.keys, ['Office']);
    expect(container.read(libraryFilterProvider).folder, 'Office');
  });

  test('rename to blank or the same name does nothing', () async {
    final n = await start(prefs: {PrefKeys.customFolders: ['Work']});
    await addRec('a', 'Work');
    await n.rename('Work', '   ');
    await n.rename('Work', 'Work');
    expect((await db.getRecording('a'))!.folder, 'Work');
  });

  test('a pending delete hides the folder at once and Undo brings it back untouched', () async {
    final n = await start(prefs: {PrefKeys.customFolders: ['Work']});
    await addRec('a', 'Work');
    await settle();
    container.read(libraryFilterProvider.notifier).setFolder('Work');

    final pending = n.deletePending('Work');
    expect(folders(), ['Default']);
    expect(container.read(folderProvider).pendingDeletes, {'Work'});
    expect(container.read(libraryFilterProvider).folder, isNull, reason: 'Home leaves the deleted folder');
    expect(await db.getRecording('a'), isNotNull, reason: 'nothing is deleted before the toast goes');

    pending.undo();
    expect(pending.isPending, isFalse);
    expect(folders(), ['Default', 'Work']);
    expect(container.read(folderProvider).pendingDeletes, isEmpty);
    expect((await db.getRecording('a'))!.folder, 'Work');

    await pending.commit(); // one-shot: a commit after Undo is a no-op
    expect(await db.getRecording('a'), isNotNull);
    expect((await prefs()).getStringList(PrefKeys.customFolders), ['Work']);
  });

  test('commit with "keep recordings" moves them to Default and forgets the folder', () async {
    final n = await start(prefs: {PrefKeys.customFolders: ['Work'], PrefKeys.folderOrder: ['Work']});
    await addRec('a', 'Work');
    await addRec('b', 'Work');
    final pending = n.deletePending('Work');
    expect((await db.getRecording('a'))!.folder, 'Work', reason: 'recordings keep their folder until the commit');
    var committed = false;
    pending.onCommitted = () => committed = true;

    await pending.commit();
    await settle();
    expect(committed, isTrue);
    expect((await db.getRecording('a'))!.folder, 'Default');
    expect((await db.getRecording('b'))!.folder, 'Default');
    expect(folders(), ['Default']);
    expect((await prefs()).getStringList(PrefKeys.customFolders), isEmpty);
    expect((await prefs()).getStringList(PrefKeys.folderOrder), isEmpty);
  });

  // Q1 #16: Default's count moves together with the folder leaving the list,
  // and never steps back while the commit lands.
  test('Default count includes a pending delete and never lags through the commit', () async {
    final n = await start(prefs: {PrefKeys.customFolders: ['Work'], PrefKeys.folderOrder: ['Work']});
    container.listen(visibleFolderCountsProvider, (_, _) {});
    await addRec('k', 'Default');
    await addRec('a', 'Work');
    await addRec('b', 'Work');
    expect(container.read(visibleFolderCountsProvider), {'Default': 1, 'Work': 2});

    final pending = n.deletePending('Work');
    expect(folders(), ['Default']);
    expect(container.read(visibleFolderCountsProvider), {'Default': 3});

    final seen = <Map<String, int>>[];
    final seenFolders = <List<String>>[];
    container.listen(visibleFolderCountsProvider, (_, next) => seen.add(next));
    container.listen(folderProvider, (_, next) => seenFolders.add(next.folders));
    await pending.commit();
    await settle();
    expect(seen, everyElement({'Default': 3}));
    expect(seenFolders, everyElement(['Default']), reason: 'the folder never flashes back');
    expect(container.read(visibleFolderCountsProvider), {'Default': 3});
    expect(container.read(folderProvider).pendingDeletes, isEmpty, reason: 'settled once the stream caught up');
  });

  // D8: deleting the recordings too is never pending (confirm, then gone).
  test('deleting a folder with its recordings is immediate and keeps their usage logs', () async {
    final n = await start(prefs: {PrefKeys.customFolders: ['Work']});
    await addRec('a', 'Work');
    await addRec('keep', 'Default');
    await db.insertUsageLog(UsageLogsCompanion.insert(
        operationType: 'chat', model: 'm', provider: 'openai', costUsd: 0.5, recordingId: const Value('a')));

    await n.delete('Work', moveToDefault: false);
    expect(await db.getRecording('a'), isNull);
    expect(await db.getRecording('keep'), isNotNull);
    expect(await db.getTotalCost(), 0.5);
  });

  test('going to the background commits every pending delete', () async {
    final n = await start(prefs: {PrefKeys.customFolders: ['A', 'B']});
    await addRec('a', 'A');
    final pa = n.deletePending('A');
    final pb = n.deletePending('B');
    await n.commitPendingDeletes();
    expect(pa.isPending, isFalse);
    expect(pb.isPending, isFalse);
    expect((await db.getRecording('a'))!.folder, 'Default');
    expect((await prefs()).getStringList(PrefKeys.customFolders), isEmpty);
  });

  test('re-creating a folder that is waiting to be deleted settles the delete first', () async {
    final n = await start(prefs: {PrefKeys.customFolders: ['Work']});
    await addRec('a', 'Work');
    final pending = n.deletePending('Work');
    await n.create('Work');
    await settle();
    expect(pending.isPending, isFalse);
    expect(folders(), contains('Work'));
    expect((await db.getRecording('a'))!.folder, 'Default', reason: 'the delete ran, then the new empty folder was made');
  });

  // Any write to `recordings` (a transcription progress tick every 2 s, the
  // recorder saving, a rename) makes folderCountsProvider re-emit; until the
  // notifier rebuilds, its own `ref.read` in `_emit` trips Riverpod's
  // "dependency changed but not rebuilt" assert (debug builds).
  test('a folder action right after an unrelated recordings write does not throw', () async {
    final n = await start();
    await db.insertRecording(RecordingsCompanion.insert(
        id: 'a', title: 'a', folder: const Value('Work'), audioFilePath: '/a.m4a'));
    await db.insertRecording(RecordingsCompanion.insert(
        id: 'b', title: 'b', folder: const Value('Work'), audioFilePath: '/b.m4a'));
    expect(() => n.deletePending('Work'), returnsNormally);
    await expectLater(n.markUsed('Work'), completes);
  });

  // A2: renaming Default used to move its recordings to the new name while an
  // empty Default came straight back (it is always listed first).
  test('Default can never be renamed', () async {
    final n = await start();
    await addRec('a', 'Default');
    await n.rename('Default', 'Inbox');
    await settle();
    expect((await db.getRecording('a'))!.folder, 'Default');
    expect(folders(), ['Default']);
    final p = await prefs();
    expect(p.getStringList(PrefKeys.customFolders) ?? const <String>[], isNot(contains('Inbox')));
  });

  test('Default can never be deleted', () async {
    final n = await start();
    await addRec('a', 'Default');
    await n.delete('Default', moveToDefault: false);
    expect(await db.getRecording('a'), isNotNull);
  });

  test('move returns where each recording was, skips ones already there, and restore puts them back', () async {
    final n = await start(prefs: {PrefKeys.customFolders: ['Work', 'Study']});
    await addRec('a', 'Default');
    await addRec('b', 'Study');
    await addRec('c', 'Work');
    final recs = [(await db.getRecording('a'))!, (await db.getRecording('b'))!, (await db.getRecording('c'))!];

    final prev = await n.moveRecordings(recs, 'Work');
    expect(prev, {'a': 'Default', 'b': 'Study'});
    for (final id in ['a', 'b', 'c']) {
      expect((await db.getRecording(id))!.folder, 'Work');
    }
    expect(container.read(folderProvider).lastUsed.containsKey('Work'), isTrue);

    await n.restoreFolders(prev);
    expect((await db.getRecording('a'))!.folder, 'Default');
    expect((await db.getRecording('b'))!.folder, 'Study');
    expect((await db.getRecording('c'))!.folder, 'Work');
  });

  test('a move where nothing changes does not mark the folder used', () async {
    final n = await start(prefs: {PrefKeys.customFolders: ['Work']});
    await addRec('a', 'Work');
    final prev = await n.moveRecordings([(await db.getRecording('a'))!], 'Work');
    expect(prev, isEmpty);
    expect(container.read(folderProvider).lastUsed, isEmpty);
  });
}
