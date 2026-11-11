// The native document picker that replaced file_picker's pickFiles
// (file_picker 8.3.7 leaks the provider's input stream; Android then kills
// holo when android.process.media dies). Dart side, with the channel mocked:
// cancel, one file, several files, a failed copy, clean-up, and the restore
// and settings import still reading from a path on disk (never bytes).
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/document_picker.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/home/services/audio_import_service.dart';
import 'package:holo/features/home/widgets/import_flow.dart';

import 'c3_helpers.dart';

const _channel = MethodChannel('holo/hotkey');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;
  late Object? Function(MethodCall call) reply;
  late Directory tmp;

  setUp(() async {
    calls = [];
    reply = (_) => null;
    tmp = await Directory.systemTemp.createTemp('doc_picker_');
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      return reply(call);
    });
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(_channel, null);
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  /// A copy as the native side leaves it: cache/picked/<n>/<name>.
  File copy(String name, [List<int> bytes = const [1, 2, 3]]) =>
      File(p.join(tmp.path, DocumentPicker.folderName, '42', name))
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes);

  Map<String, Object> entry(File f, String name) => {'path': f.path, 'name': name, 'size': f.lengthSync()};

  test('cancel: null, and the request carries the type, filters and multi-select', () async {
    expect(await DocumentPicker.pick(type: 'audio/*', multiple: true), isNull);
    expect(calls.single.method, 'pickDocuments');
    expect(calls.single.arguments, {'type': 'audio/*', 'mimeTypes': null, 'multiple': true});
    expect(await DocumentPicker.pickOne(mimeTypes: ['application/zip']), isNull);
    expect(calls.last.arguments, {'type': '*/*', 'mimeTypes': ['application/zip'], 'multiple': false});
  });

  test('one file: a path on disk with its display name and size, no bytes', () async {
    final f = copy('holo_backup_20261111.zip', List.filled(10, 7));
    reply = (_) => [entry(f, 'holo_backup_20261111.zip')];
    final picked = await DocumentPicker.pickOne(mimeTypes: ['application/zip']);
    expect((picked!.path, picked.name, picked.size, picked.bytes), (f.path, 'holo_backup_20261111.zip', 10, null));
  });

  test('several files: audio import asks for audio/* with multi-select and gets every file', () async {
    final a = copy('Lecture 4.mp3');
    final b = copy('meeting.m4a');
    reply = (_) => [entry(a, 'Lecture 4.mp3'), entry(b, 'meeting.m4a')];
    final files = await AudioImportService().pickAudioFiles();
    expect(calls.single.arguments, {'type': 'audio/*', 'mimeTypes': null, 'multiple': true});
    expect(files!.map((f) => (f.name, f.path)), [('Lecture 4.mp3', a.path), ('meeting.m4a', b.path)]);
  });

  test('a copy that failed natively comes back as nothing picked', () async {
    reply = (_) => throw PlatformException(code: 'COPY_FAILED', message: 'gone');
    expect(await DocumentPicker.pick(), isNull);
  });

  test('discard deletes the copy and its folder once empty, never anything else', () async {
    final a = copy('a.m4a');
    final b = copy('b.m4a');
    await DocumentPicker.discard(a.path);
    expect((a.existsSync(), b.parent.existsSync()), (false, true), reason: 'b still in the folder');
    await DocumentPicker.discard(b.path);
    expect(b.parent.existsSync(), isFalse);
    expect(Directory(p.join(tmp.path, DocumentPicker.folderName)).existsSync(), isTrue);
    await DocumentPicker.discard(null);
    await DocumentPicker.discard(p.join(tmp.path, 'missing.m4a'));
  });

  test('app start deletes file_picker\'s old cache folder whole, and nothing else', () async {
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    messenger.setMockMethodCallHandler(pathProvider, (call) async => tmp.path);
    addTearDown(() => messenger.setMockMethodCallHandler(pathProvider, null));
    final old = File(p.join(tmp.path, 'file_picker', '1731300000000', 'meeting.m4a'))..createSync(recursive: true);
    final keep = copy('Lecture 4.mp3');
    final chunk = File(p.join(tmp.path, 'chunk_0.m4a'))..createSync();

    await DocumentPicker.deleteLegacyCache();
    expect(old.parent.parent.existsSync(), isFalse);
    expect((keep.existsSync(), chunk.existsSync()), (true, true));
    await DocumentPicker.deleteLegacyCache(); // already gone: quiet

    final main = File('lib/main.dart').readAsStringSync();
    expect(main, contains('unawaited(DocumentPicker.deleteLegacyCache())'), reason: 'not awaited: off the start path');
  });

  testWidgets('import: a file holo can’t take is refused and its cache copy deleted', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final memo = await tester.runAsync(() async => copy('memo.amr'));
    reply = (_) => [entry(memo!, 'memo.amr')];
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    late BuildContext ctx;
    late WidgetRef wref;
    await tester.pumpWidget(c3App(
      Consumer(builder: (c, ref, _) {
        ctx = c;
        wref = ref;
        return const SizedBox();
      }),
      overrides: [databaseProvider.overrideWithValue(db)],
    ));
    await tester.runAsync(() => runAudioImport(ctx, wref));
    await tester.pump();
    final toasts = ProviderScope.containerOf(tester.element(find.byType(Scaffold))).read(glassToastsProvider);
    expect(toasts.toasts.map((t) => t.message), ['Can’t import “memo.amr”']);
    expect(memo!.existsSync(), isFalse, reason: 'the picker copy is cleaned up');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 7));
    await tester.runAsync(db.close);
  });

  test('restore and settings import read the picked copy from disk, never its bytes', () {
    final page = File('lib/features/settings/screens/storage_page.dart').readAsStringSync();
    expect(page.contains('FilePicker.platform.pickFiles'), isFalse);
    final restore = page.substring(page.indexOf('Future<void> _restoreBackup()'), page.indexOf('// Settings only'));
    expect(restore, contains("DocumentPicker.pickOne(mimeTypes: ['application/zip'])"));
    expect(restore, contains('importBackup(path)'));
    expect(restore, contains('DocumentPicker.discard(path)'));
    for (final whole in ['withData', '.bytes', 'readAsBytes']) {
      expect(restore.contains(whole), isFalse, reason: 'restore uses $whole');
    }
    final settings = page.substring(page.indexOf('Future<void> _importSettings()'));
    expect(settings, contains("DocumentPicker.pickOne(mimeTypes: ['application/json'])"));
    expect(settings, contains('importSettings(path)'));
    expect(settings.contains('withData'), isFalse);
    // No pickFiles anywhere in the app (getDirectoryPath opens no stream).
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      expect(f.readAsStringSync().contains('pickFiles('), isFalse, reason: f.path);
    }
  });
}
