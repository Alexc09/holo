// T1: FolderNotifier — create, rename, pending delete with Undo / commit,
// move + restore (the "Moved to X · Undo" toast), and the Home filter
// following renames and deletes.
import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/features/chat/services/library_ask.dart';
import 'package:holo/features/library/providers/library_filter_provider.dart';
import 'package:holo/features/library/services/folder_service.dart';
import 'support/app_harness.dart';
import 'support/seed.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late ProviderContainer container;

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 30));

  Future<FolderNotifier> start({Map<String, Object> prefs = const {}}) async {
    SharedPreferences.setMockInitialValues(prefs);
    db = memoryDb();
    container = dbContainer(db);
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
    await seedRecording(db, id, title: 'Rec $id', audioPath: '/nowhere/$id.m4a', folder: folder);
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

  test('a rename to the name of a folder waiting to be deleted: only the old folder goes', () async {
    final n = await start(prefs: {
      PrefKeys.customFolders: ['Work', 'Gym'],
      PrefKeys.folderOrder: ['Work', 'Gym'],
    });
    await addRec('w', 'Work');
    await addRec('g', 'Gym');
    final pending = n.deletePending('Work');
    await n.rename('Gym', 'Work');
    expect(pending.isPending, isFalse);
    // The toast's time is up.
    await pending.commit();
    await settle();
    expect((await db.getRecording('g'))!.folder, 'Work');
    expect((await db.getRecording('w'))!.folder, 'Default');
    expect(folders(), ['Default', 'Work']);
    expect((await prefs()).getStringList(PrefKeys.customFolders), ['Work']);
  });

  test('a rename that changes only upper and lower case keeps the recordings, order and last-used date', () async {
    final used = DateTime(2026, 12, 1);
    final n = await start(prefs: {
      PrefKeys.customFolders: ['work', 'Gym'],
      PrefKeys.folderOrder: ['work', 'Gym'],
      PrefKeys.folderLastUsed: jsonEncode({'work': used.millisecondsSinceEpoch}),
    });
    await addRec('w', 'work');
    expect(n.exists('Work', except: 'work'), isFalse);
    expect(n.exists('GYM', except: 'work'), isTrue);
    await n.rename('work', 'Work');
    await settle();
    expect((await db.getRecording('w'))!.folder, 'Work');
    expect(folders(), ['Default', 'Work', 'Gym']);
    expect(container.read(folderProvider).lastUsed, {'Work': used});
    final p = await prefs();
    expect(p.getStringList(PrefKeys.customFolders), ['Work', 'Gym']);
    expect(p.getStringList(PrefKeys.folderOrder), ['Work', 'Gym']);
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

  test('a rename takes the saved Ask conversations about the folder with it; a delete leaves them', () async {
    final n = await start(prefs: {
      PrefKeys.customFolders: ['Work', 'Gym'],
    });
    const scopes = {
      'work': LibraryScope.filters(folder: 'Work', tag: 'budget'),
      'gym': LibraryScope.filters(folder: 'Gym'),
      'all': LibraryScope.all(),
    };
    for (final e in scopes.entries) {
      await db.insertLibraryThread(
          LibraryThreadsCompanion.insert(id: e.key, scope: e.value.encode(), createdAt: Value(DateTime(2026, 12))));
    }
    await db.insertLibraryThread(
        LibraryThreadsCompanion.insert(id: 'odd', scope: 'not json', createdAt: Value(DateTime(2026, 12))));
    await n.rename('Work', 'Office');
    await n.delete('Gym', moveToDefault: true);
    final saved = {for (final t in await db.getLibraryThreads()) t.id: t.scope};
    expect(LibraryScope.decode(saved['work']), const LibraryScope.filters(folder: 'Office', tag: 'budget'));
    expect(LibraryScope.decode(saved['gym']), scopes['gym'], reason: 'never widened to other recordings');
    expect((saved['all'], saved['odd']), (scopes['all']!.encode(), 'not json'));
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
    await seedRecording(db, 'a', title: 'a', folder: 'Work');
    await seedRecording(db, 'b', title: 'b', folder: 'Work');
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

  group('a folder found only on recordings', () {
    Future<List<String>?> saved() async => (await prefs()).getStringList(PrefKeys.customFolders);

    test('is saved, so it outlives its last recording and a restart; the order stays', () async {
      final n = await start(prefs: {PrefKeys.customFolders: ['Work'], PrefKeys.folderOrder: ['Work']});
      await addRec('a', 'Gym');
      expect(folders(), ['Default', 'Work', 'Gym']);
      expect(await saved(), ['Work', 'Gym']);
      expect((await prefs()).getStringList(PrefKeys.folderOrder), ['Work']);

      await n.moveRecordings([(await db.getRecording('a'))!], 'Default');
      await settle();
      expect(folders(), ['Default', 'Work', 'Gym']);
      final again = dbContainer(db)..listen(folderProvider, (_, _) {});
      addTearDown(again.dispose);
      await settle();
      expect(again.read(folderProvider).folders, ['Default', 'Work', 'Gym']);
    });

    test('is not brought back by its delete, waiting or done', () async {
      final n = await start();
      await addRec('a', 'Gym');
      final pending = n.deletePending('Gym');
      await addRec('b', 'Gym'); // a count while it waits
      expect(folders(), ['Default']);
      await pending.commit();
      await settle();
      expect(folders(), ['Default']);
      expect(await saved(), isEmpty);
      // Used again later, it is a new folder.
      await addRec('c', 'Gym');
      expect(await saved(), ['Gym']);
    });

    test('is renamed, not kept under both names', () async {
      final n = await start();
      await addRec('a', 'Gym');
      await n.rename('Gym', 'Fitness');
      await settle();
      expect(folders(), ['Default', 'Fitness']);
      expect(await saved(), ['Fitness']);
    });

    test('is added to a list a restore replaced, not written over it', () async {
      await start(prefs: {PrefKeys.customFolders: ['Work']});
      await (await prefs()).setStringList(PrefKeys.customFolders, ['Study']);
      await addRec('a', 'Gym');
      expect(await saved(), ['Study', 'Gym']);
    });
  });

  group('lists replaced by Import settings', () {
    /// What the import writes, then what the Storage page does.
    Future<void> import(List<String> custom, List<String> order) async {
      final p = await prefs();
      await p.setStringList(PrefKeys.customFolders, custom);
      await p.setStringList(PrefKeys.folderOrder, order);
      container.invalidate(folderProvider);
    }

    test('show at once, in the file’s order, and a later folder action keeps them', () async {
      final n = await start(prefs: {
        PrefKeys.customFolders: ['Old'],
        PrefKeys.folderOrder: ['Old'],
      });
      await import(['Study', 'Work'], ['Work', 'Study']);
      await settle();
      expect(folders(), ['Default', 'Work', 'Study']);

      await n.markUsed('Work');
      await n.create('Gym');
      expect(folders(), ['Default', 'Work', 'Study', 'Gym']);
      expect((await prefs()).getStringList(PrefKeys.customFolders), ['Study', 'Work', 'Gym']);
      expect((await prefs()).getStringList(PrefKeys.folderOrder), ['Work', 'Study', 'Gym']);
    });

    test('a folder action before they are read again adds to the new lists', () async {
      final n = await start(prefs: {PrefKeys.customFolders: ['Old']});
      await (await prefs()).setStringList(PrefKeys.customFolders, ['Study']);
      await n.create('Gym');
      expect((await prefs()).getStringList(PrefKeys.customFolders), ['Study', 'Gym']);
    });

    test('a folder made while they load is kept with them', () async {
      final n = await start(prefs: {PrefKeys.customFolders: ['Old']});
      await import(['Study'], ['Study']);
      container.read(folderProvider);
      await n.create('Gym');
      await settle();
      expect(folders(), ['Default', 'Study', 'Gym']);
      expect((await prefs()).getStringList(PrefKeys.customFolders), ['Study', 'Gym']);
    });

    test('a delete waiting for its Undo stays hidden, comes back with Undo, and its commit keeps the others', () async {
      final n = await start(prefs: {PrefKeys.customFolders: ['Gym']});
      await addRec('g', 'Gym');
      final undone = n.deletePending('Gym');
      await import(['Gym', 'Study'], ['Gym', 'Study']);
      await settle();
      expect(folders(), ['Default', 'Study']);
      undone.undo();
      expect(folders(), ['Default', 'Gym', 'Study']);

      await n.deletePending('Gym').commit();
      await settle();
      expect(folders(), ['Default', 'Study']);
      expect((await prefs()).getStringList(PrefKeys.customFolders), ['Study']);
      expect((await db.getRecording('g'))!.folder, 'Default');
    });
  });
}
