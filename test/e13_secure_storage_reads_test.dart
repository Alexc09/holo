// E13: how many secure-storage calls the settings load and each job make.
// Before E13 the settings load read 8 entries one after another (7 provider
// keys + the custom-model keys) and every loadProviderKeys() 7 more; now each
// is one readAll. Freshness (a key saved elsewhere is seen by the next job) is
// pinned in r10_settings_keys_test.dart.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';

import 'support/platform_mocks.dart';

class _CountingStorage extends TestFlutterSecureStoragePlatform {
  _CountingStorage(super.data);

  int reads = 0;
  int readAlls = 0;

  int get calls => reads + readAlls;

  void reset() => reads = readAlls = 0;

  @override
  Future<String?> read({required String key, required Map<String, String> options}) {
    reads++;
    return super.read(key: key, options: options);
  }

  @override
  Future<Map<String, String>> readAll({required Map<String, String> options}) {
    readAlls++;
    return super.readAll(options: options);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _CountingStorage storage;

  setUp(() {
    mockStorage();
    storage = _CountingStorage({
      'gemini_api_key': 'AIza-1',
      'openai_api_key': 'sk-1',
      CustomModelKeys.storageKey: '{"https://llm.example.com/v1":"ck-1"}',
    });
    FlutterSecureStoragePlatform.instance = storage;
  });

  test('settings load: one secure-storage call for every key, custom-model keys included', () async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final s = await c.read(settingsProvider.future);
    expect(storage.calls, 1);
    expect(s.apiKeyFor(ApiProvider.gemini), 'AIza-1');
    expect(CustomModelKeys.keyFor('https://llm.example.com/v1'), 'ck-1');
  });

  test('a job\'s loadProviderKeys(): one call, every time (fresh, not cached)', () async {
    final keys = await loadProviderKeys();
    expect(storage.calls, 1);
    expect(keys[ApiProvider.openai], 'sk-1');
    storage.reset();
    for (var i = 0; i < 4; i++) {
      await loadProviderKeys();
    }
    expect(storage.calls, 4, reason: 'a transcription job asks 4 times; each one reads storage');
  });

  test('loadApiKeysSecure(): one call', () async {
    await loadApiKeysSecure();
    expect(storage.calls, 1);
  });
}
