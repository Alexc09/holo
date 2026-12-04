// Save to phone remembers its folder (SaveFolderMemory, shared by a backup,
// a settings file and a voice profile file), and Import settings never
// changes the Recordings folder or that remembered folder (user, 2026-11-23).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/services/ios_save_folders.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/backup/providers/backup_provider.dart';
import 'package:holo/features/backup/services/backup_service.dart';
import 'package:holo/features/backup/services/save_folder.dart';
import 'package:holo/features/backup/widgets/backup_progress_dialog.dart';
import 'package:holo/features/settings/widgets/settings_kit.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SaveFolderMemory', () {
    late Directory root;
    late SharedPreferences prefs;
    late int picks;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('holo_save_folder');
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      picks = 0;
    });
    tearDown(() => root.delete(recursive: true));

    /// A fresh "backup" in a cache folder each time (a save deletes it).
    Future<String> backup() async {
      final cache = Directory(p.join(root.path, 'cache'))..createSync(recursive: true);
      final f = File(p.join(cache.path, 'holo_backup_20261123.zip'));
      await f.writeAsString('zip');
      return f.path;
    }

    Future<String> Function(String) saver() => (dir) async => BackupService().saveBackupTo(await backup(), dir);

    Future<String?> Function() picker(String? dir) => () async {
          picks++;
          return dir;
        };

    test('the first save opens the picker and remembers the folder; the next goes straight there', () async {
      final download = Directory(p.join(root.path, 'Download'))..createSync();
      final memory = SaveFolderMemory(prefs);
      expect(memory.folder, isNull);

      final first = await memory.save(save: saver(), pickFolder: picker(download.path));
      expect(picks, 1);
      expect(first!.folder, download.path);
      expect(memory.folder, download.path);
      expect(prefs.getString(PrefKeys.saveToPhoneFolder), download.path);

      final second = await memory.save(save: saver(), pickFolder: picker('/never'));
      expect(picks, 1, reason: 'the remembered folder needs no picker');
      expect(second!.folder, download.path);
      // Never overwrites: the same name gets " (1)".
      expect(p.basename(second.path), 'holo_backup_20261123 (1).zip');
      expect(File(first.path).readAsStringSync(), 'zip');
    });

    test('Pick another folder opens the picker and remembers the new folder', () async {
      final download = Directory(p.join(root.path, 'Download'))..createSync();
      final backups = Directory(p.join(root.path, 'Backups'))..createSync();
      SharedPreferences.setMockInitialValues({PrefKeys.saveToPhoneFolder: download.path});
      final memory = SaveFolderMemory(await SharedPreferences.getInstance());

      final saved = await memory.save(save: saver(), pickFolder: picker(backups.path), pickAnother: true);
      expect(picks, 1);
      expect(saved!.folder, backups.path);
      expect(memory.folder, backups.path);
    });

    test('a deleted folder says why, is forgotten, and the picker opens', () async {
      final gone = p.join(root.path, 'Old');
      final backups = Directory(p.join(root.path, 'Backups'))..createSync();
      SharedPreferences.setMockInitialValues({PrefKeys.saveToPhoneFolder: gone});
      final memory = SaveFolderMemory(await SharedPreferences.getInstance());
      final failed = <(String, String)>[];

      final saved = await memory.save(
        save: saver(),
        pickFolder: picker(backups.path),
        onRememberedFailed: (folder, reason) => failed.add((folder, reason)),
      );
      expect(failed, [('Old', 'That folder isn’t there any more. Pick another folder.')]);
      expect(picks, 1);
      expect(saved!.folder, backups.path);
      expect(memory.folder, backups.path);
      expect(Directory(gone).existsSync(), isFalse, reason: 'a deleted folder is never made again');
    });

    test('backing out of the picker after a failed folder saves nothing and forgets it', () async {
      SharedPreferences.setMockInitialValues({PrefKeys.saveToPhoneFolder: p.join(root.path, 'Old')});
      final memory = SaveFolderMemory(await SharedPreferences.getInstance());
      final saved = await memory.save(save: saver(), pickFolder: picker(null), onRememberedFailed: (_, _) {});
      expect(saved, isNull);
      expect(memory.folder, isNull);
    });

    test('a failure in a picked folder throws the reason and remembers nothing', () async {
      final memory = SaveFolderMemory(prefs);
      await expectLater(
        memory.save(save: (_) async => throw const BackupSaveException('Full'), pickFolder: picker('/x')),
        throwsA(isA<BackupSaveException>()),
      );
      expect(memory.folder, isNull);
    });

    test('iPhone: the Files picker, then each save opens the folder (where it is now) and closes it', () async {
      final download = Directory(p.join(root.path, 'Downloads'))..createSync();
      final moved = Directory(p.join(root.path, 'Moved'))..createSync();
      final ios = _FakeIosFolders(download.path, {download.path: download.path});
      final memory = SaveFolderMemory(prefs, ios: ios);

      final first = await memory.save(save: saver(), pickFolder: picker('/never'));
      expect(picks, 0, reason: 'iPhone uses the Files picker, not file_picker');
      expect(ios.picks, 1);
      expect(first!.folder, download.path);
      expect(ios.log, ['open ${download.path}', 'close ${download.path}']);
      expect(SaveFolderMemory.displayName(download.path), 'On My iPhone', reason: 'the name Files shows');
      expect(prefs.getString(PrefKeys.saveToPhoneFolderName), 'On My iPhone');

      // After a restart the bookmark resolves to the folder's new place.
      ios.where[download.path] = moved.path;
      ios.log.clear();
      final second = await memory.save(save: saver(), pickFolder: picker('/never'));
      expect(ios.picks, 1, reason: 'the remembered folder needs no picker');
      expect(second!.folder, download.path);
      expect(p.dirname(second.path), moved.path);
      expect(ios.log, ['open ${download.path}', 'close ${download.path}']);

      // Access lost: says why, forgets it and opens the picker.
      ios.where.remove(download.path);
      ios.next = null;
      final failed = <(String, String)>[];
      final third = await memory.save(
        save: saver(),
        pickFolder: picker('/never'),
        onRememberedFailed: (folder, reason) => failed.add((folder, reason)),
      );
      expect(third, isNull);
      expect(failed.single.$1, 'On My iPhone');
      expect(ios.picks, 2);
      expect(memory.folder, isNull);
    });

    test('the button shows the folder name', () {
      expect(SaveFolderMemory.displayName('/storage/emulated/0/Download'), 'Download');
      expect(SaveFolderMemory.displayName('/storage/emulated/0/Download/Backups'), 'Backups');
    });
  });

  group('Backup ready buttons', () {
    const ready = BackupState(progress: 1, label: 'Export complete', resultPath: '/c/holo_backup_20261123.zip', resultBytes: 1000);
    Widget app(Widget child) => MaterialApp(theme: AppTheme.fromMode(HoloThemeId.light), home: Scaffold(body: child));

    testWidgets('after a save: Share, Pick another folder, Save to Download again', (tester) async {
      var saved = 0, other = 0;
      await tester.pumpWidget(app(BackupProgressDialog(
        state: ready,
        restoring: false,
        onShare: () {},
        onSave: () => saved++,
        saveFolder: 'Download',
        onPickAnother: () => other++,
      )));
      final labels = tester.widgetList<HoloButton>(find.byType(HoloButton)).map((b) => b.label).toList();
      expect(labels, ['Share', 'Pick another folder', 'Save to Download again']);
      await tester.tap(find.text('Save to Download again'));
      await tester.tap(find.text('Pick another folder'));
      expect((saved, other), (1, 1));
    });

    testWidgets('no folder yet: Share and Save to phone', (tester) async {
      await tester.pumpWidget(app(BackupProgressDialog(state: ready, restoring: false, onShare: () {}, onSave: () {})));
      final labels = tester.widgetList<HoloButton>(find.byType(HoloButton)).map((b) => b.label).toList();
      expect(labels, ['Share', 'Save to phone']);
    });
  });

  group('Import settings', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('holo_import_settings');
      FlutterSecureStorage.setMockInitialValues({});
    });
    tearDown(() => dir.delete(recursive: true));

    Future<String> file(Map<String, Object> settings) async {
      final f = File(p.join(dir.path, 'holo_settings.json'));
      await f.writeAsString(jsonEncode({'version': 1, ...settings}));
      return f.path;
    }

    test('keeps the Recordings folder and the Save to phone folder, applies the rest', () async {
      SharedPreferences.setMockInitialValues({
        PrefKeys.storageFolder: '/storage/emulated/0/Download/holo',
        PrefKeys.saveToPhoneFolder: '/storage/emulated/0/Download',
        PrefKeys.appThemeMode: 'pastel',
      });
      // A file saved before a folder was picked carries ''.
      await BackupService().importSettings(await file({'storage_folder': '', 'app_theme_mode': 'midnight'}));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(PrefKeys.storageFolder), '/storage/emulated/0/Download/holo');
      expect(prefs.getString(PrefKeys.saveToPhoneFolder), '/storage/emulated/0/Download');
      expect(prefs.getString(PrefKeys.appThemeMode), 'midnight');
    });

    test('a file with another folder doesn’t change it either', () async {
      SharedPreferences.setMockInitialValues({});
      await BackupService().importSettings(await file({'storage_folder': '/storage/emulated/0/Music'}));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(PrefKeys.storageFolder), isNull);
    });

    test('export still carries the Recordings folder; a full restore still applies it', () async {
      SharedPreferences.setMockInitialValues({PrefKeys.storageFolder: '/storage/emulated/0/Download/holo'});
      final map = await BackupService().buildSettingsMap();
      expect(map['storage_folder'], '/storage/emulated/0/Download/holo');
      expect(map.containsKey(PrefKeys.saveToPhoneFolder), isFalse, reason: 'per install, never exported');

      SharedPreferences.setMockInitialValues({});
      await BackupService().applySettingsMap(map);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(PrefKeys.storageFolder), '/storage/emulated/0/Download/holo');
    });
  });
}

/// The iPhone folder access: [next] is what the picker returns, [where]
/// maps a remembered path to where its bookmark resolves now.
class _FakeIosFolders implements IosSaveFolders {
  _FakeIosFolders(this.next, this.where);
  String? next;
  final Map<String, String> where;
  final log = <String>[];
  int picks = 0;

  @override
  Future<({String path, String name})?> pick() async {
    picks++;
    final dir = next;
    return dir == null ? null : (path: dir, name: 'On My iPhone');
  }

  @override
  Future<String?> open(String dir) async {
    log.add('open $dir');
    return where[dir];
  }

  @override
  Future<void> close(String dir) async => log.add('close $dir');
}
