// QA (settings) import bugs: Import settings refuses a broken file and
// any JSON that isn't a holo settings export, with one plain sentence
// ("This isn’t a holo settings file.") instead of a raw FormatException or a
// false "Settings imported". Files exported by this build still import.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/features/backup/services/backup_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final service = BackupService();
  late Directory dir;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('holo_settings_import_');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  String write(String content) {
    final f = File('${dir.path}/in.json')..writeAsStringSync(content);
    return f.path;
  }

  Future<void> expectRefused(String content) async {
    final before = (await SharedPreferences.getInstance()).getKeys();
    Object? error;
    try {
      await service.importSettings(write(content));
    } catch (e) {
      error = e;
    }
    expect(error, isA<SettingsImportException>(), reason: 'refused: $content');
    expect(BackupService.settingsImportFailureReason(error!), 'This isn’t a holo settings file.');
    expect((await SharedPreferences.getInstance()).getKeys(), before, reason: 'nothing was written');
  }

  test('broken JSON is refused with a plain sentence, not a FormatException', () async {
    await expectRefused('{"auto_tag": tru');
    await expectRefused('not json at all');
  });

  test('a binary file renamed .json is refused the same way', () async {
    final f = File('${dir.path}/photo.json')..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0xC3, 0x28]);
    Object? error;
    try {
      await service.importSettings(f.path);
    } catch (e) {
      error = e;
    }
    expect(BackupService.settingsImportFailureReason(error!), 'This isn’t a holo settings file.');
  });

  test('JSON that is not a holo settings export is refused', () async {
    await expectRefused('{"hello":"world"}');
    await expectRefused('[1, 2, 3]');
    await expectRefused('"auto_tag"');
    await expectRefused('{"version": 1}');
  });

  test('a file exported by this build (the same map, pretty-printed) still imports', () async {
    SharedPreferences.setMockInitialValues({'auto_transcribe': true, 'app_theme_mode': 'midnight'});
    final exported = const JsonEncoder.withIndent('  ').convert(await service.buildSettingsMap());
    SharedPreferences.setMockInitialValues({});
    await service.importSettings(write(exported));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('auto_transcribe'), isTrue);
    expect(prefs.getString('app_theme_mode'), 'midnight');
  });

  test('a newer-version file keeps its own plain reason', () async {
    Object? error;
    try {
      await service.importSettings(write('{"version": 99, "auto_tag": false}'));
    } catch (e) {
      error = e;
    }
    final reason = BackupService.settingsImportFailureReason(error!);
    expect(reason, contains('newer version'));
    expect(reason, isNot(startsWith('Exception')));
  });

  test('any other failure is a plain sentence too', () {
    expect(BackupService.settingsImportFailureReason(const FileSystemException('Cannot open file', '/x', OSError('Permission denied', 13))),
        isNot(contains('Exception')));
  });
}
