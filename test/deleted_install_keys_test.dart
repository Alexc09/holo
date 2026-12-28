// iOS keeps an app's saved keys when the app is deleted. A new holo must not
// find them (the privacy policy: uninstalling removes everything), and a holo
// in use must never lose its own.
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<Map<String, String>> keysAfterStart({
    required bool databaseExists,
    Map<String, Object> prefs = const {},
  }) async {
    FlutterSecureStorage.setMockInitialValues({'meta_api_key': 'test-key', 'openai_compatible_api_keys': '{}'});
    SharedPreferences.setMockInitialValues(prefs);
    await forgetKeysOfDeletedInstall(await SharedPreferences.getInstance(), databaseExists: databaseExists);
    return secureStorage.readAll();
  }

  test('a first start forgets the keys a deleted holo left', () async {
    expect(await keysAfterStart(databaseExists: false), isEmpty);
  });

  test('a holo with a database keeps its keys, also when its settings read as empty (locked iPhone)', () async {
    expect(await keysAfterStart(databaseExists: true), hasLength(2));
  });

  test('a holo that was opened before keeps its keys', () async {
    expect(await keysAfterStart(databaseExists: false, prefs: {PrefKeys.installedBefore112: false}), hasLength(2));
  });
}
