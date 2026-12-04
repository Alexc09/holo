import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/services/recordings_folder.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

/// QA 1.1.2: picking Music/holoqa showed it in Settings, but recordings and
/// imports silently went to holo's own storage, because the folder test wrote
/// an extension-less file that scoped storage refuses in Music/. The recorder,
/// imports and restore now share one test that writes a file named like a
/// recording.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Directory docs;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('recordings_folder_');
    docs = await Directory(p.join(root.path, 'docs')).create();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => call.method == 'getApplicationDocumentsDirectory' ? docs.path : null,
    );
  });

  tearDown(() async {
    await root.delete(recursive: true);
  });

  test('the probe is named like a recording, so shared audio folders accept it', () {
    expect(p.extension(recordingsFolderProbe), '.m4a');
  });

  test('a writable folder passes, is created if missing, and the probe is removed', () async {
    final music = p.join(root.path, 'Music', 'holoqa');
    expect(await canSaveRecordingsIn(music), isTrue);
    expect(Directory(music).existsSync(), isTrue);
    expect(Directory(music).listSync(), isEmpty);
  });

  test('a folder that can’t be created or written fails without throwing', () async {
    final file = await File(p.join(root.path, 'not-a-folder')).writeAsString('x');
    expect(await canSaveRecordingsIn(p.join(file.path, 'holo')), isFalse);
  });

  test('recordings go to the picked folder when holo can save there', () async {
    final picked = await Directory(p.join(root.path, 'Download', 'holo')).create(recursive: true);
    SharedPreferences.setMockInitialValues({PrefKeys.storageFolder: picked.path});
    expect(await recordingsFolderPath(), picked.path);
  });

  test('an unusable picked folder falls back to holo’s own storage', () async {
    final file = await File(p.join(root.path, 'not-a-folder')).writeAsString('x');
    SharedPreferences.setMockInitialValues({PrefKeys.storageFolder: p.join(file.path, 'holo')});
    expect(await recordingsFolderPath(), p.join(docs.path, 'holo'));
    expect(await internalRecordingsPath(), p.join(docs.path, 'holo'));
  });

  test('no folder picked uses holo’s own storage', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await recordingsFolderPath(), p.join(docs.path, 'holo'));
  });

  // iOS lets holo into a folder picked in Files only until holo closes, so
  // the iPhone never uses one, even a folder saved earlier or restored.
  test('iPhone: recordings stay in holo’s own storage even with a usable picked folder', () async {
    addTearDown(() => recordingsFolderFixed = () => Platform.isIOS);
    recordingsFolderFixed = () => true;
    final picked = await Directory(p.join(root.path, 'Download', 'holo')).create(recursive: true);
    SharedPreferences.setMockInitialValues({PrefKeys.storageFolder: picked.path});
    expect(await recordingsFolderPath(), p.join(docs.path, 'holo'));
  });
}
