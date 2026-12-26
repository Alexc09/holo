// R10 / E13 pins: how the provider API keys reach SettingsState and the
// background jobs. Keys live in secure storage under `<provider id>_api_key`
// (never in prefs, never in a settings export); an empty string is no key;
// a key saved on one screen is seen by the next job.
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/features/backup/services/settings_transfer.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';

import 'support/platform_mocks.dart';

/// The secure-storage names on users' phones today. Never change them.
const _storageNames = {
  ApiProvider.openai: 'openai_api_key',
  ApiProvider.anthropic: 'anthropic_api_key',
  ApiProvider.gemini: 'gemini_api_key',
  ApiProvider.openrouter: 'openrouter_api_key',
  ApiProvider.bedrock: 'bedrock_api_key',
  ApiProvider.meta: 'meta_api_key',
  ApiProvider.deepgram: 'deepgram_api_key',
};

String _secret(ApiProvider p) => 'secret-${p.id}-0000';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<(ProviderContainer, SettingsState)> load() async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    return (c, await c.read(settingsProvider.future));
  }

  test('the storage names are the provider ids plus _api_key, for exactly the keyed providers', () {
    expect(ApiProvider.keyed.toSet(), _storageNames.keys.toSet());
    for (final e in _storageNames.entries) {
      expect(e.key.secureStorageKey, e.value);
    }
  });

  group('load', () {
    for (final p in ApiProvider.keyed) {
      test('only ${p.id}\'s key saved: it alone is present, everywhere', () async {
        mockStorage(keys: {_storageNames[p]!: _secret(p)});
        final (_, s) = await load();
        final fromJob = await loadProviderKeys();
        for (final q in ApiProvider.keyed) {
          final want = q == p ? _secret(p) : null;
          expect(s.apiKeyFor(q), want ?? '', reason: '${q.id} in SettingsState');
          expect(s.providerKeys[q], want, reason: '${q.id} in settings.providerKeys');
          expect(fromJob[q], want, reason: '${q.id} in loadProviderKeys()');
        }
        expect(s.apiKeyFor(ApiProvider.openaiCompatible), '');
        expect(fromJob[ApiProvider.openaiCompatible], isNull);
      });
    }

    test('every key saved: all seven load, plus the Bedrock region from prefs', () async {
      mockStorage(
        prefs: {PrefKeys.bedrockRegion: 'us-west-2'},
        keys: {for (final p in ApiProvider.keyed) _storageNames[p]!: _secret(p)},
      );
      final (_, s) = await load();
      final fromJob = await loadProviderKeys();
      for (final p in ApiProvider.keyed) {
        expect(s.apiKeyFor(p), _secret(p));
        expect(fromJob[p], _secret(p));
      }
      expect(s.bedrockRegion, 'us-west-2');
      expect(s.providerKeys.bedrockRegion, 'us-west-2');
      expect(fromJob.bedrockRegion, 'us-west-2');
    });

    test('no keys: everything missing, the default region', () async {
      mockStorage(keys: {}); // writable: the kit's default map is const
      final (_, s) = await load();
      final fromJob = await loadProviderKeys();
      for (final p in ApiProvider.keyed) {
        expect(s.apiKeyFor(p), '');
        expect(s.providerKeys.has(p), isFalse);
        expect(fromJob.has(p), isFalse);
      }
      expect(s.bedrockRegion, 'ap-southeast-1');
      expect(fromJob.bedrockRegion, isNull, reason: 'null = ApiConfig.defaultBedrockRegion');
    });

    test('an empty or blank stored key counts as missing for requests', () async {
      mockStorage(keys: {'openai_api_key': '', 'gemini_api_key': '   '});
      final (_, s) = await load();
      expect(s.apiKeyFor(ApiProvider.openai), '');
      expect(s.providerKeys.has(ApiProvider.openai), isFalse);
      expect(s.providerKeys.has(ApiProvider.gemini), isFalse);
      expect((await loadProviderKeys()).has(ApiProvider.gemini), isFalse);
    });

    test('loadApiKeysSecure: the seven storage names (missing = \'\') plus bedrock_region', () async {
      mockStorage(keys: {'meta_api_key': 'm-1'});
      final m = await loadApiKeysSecure();
      expect(m.keys.toSet(), {..._storageNames.values, PrefKeys.bedrockRegion});
      expect(m['meta_api_key'], 'm-1');
      expect(m['openai_api_key'], '');
      expect(m[PrefKeys.bedrockRegion], isNull);
    });
  });

  group('saveApiKey', () {
    for (final p in ApiProvider.keyed) {
      test('${p.id}: secure storage under ${_storageNames[p]}, state updated, nothing in prefs', () async {
        mockStorage(keys: {}); // writable: the kit's default map is const
        final (c, _) = await load();
        await c.read(settingsProvider.notifier).saveApiKey(p.secureStorageKey, _secret(p));
        expect(await secureStorage.read(key: _storageNames[p]!), _secret(p));
        final s = c.read(settingsProvider).value!;
        for (final q in ApiProvider.keyed) {
          expect(s.apiKeyFor(q), q == p ? _secret(p) : '');
        }
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getKeys().any((k) => (prefs.get(k)?.toString() ?? '').contains(_secret(p))), isFalse);
      });
    }

    test('the Bedrock region goes to prefs and state', () async {
      mockStorage(keys: {}); // writable: the kit's default map is const
      final (c, _) = await load();
      await c.read(settingsProvider.notifier).saveApiKey(PrefKeys.bedrockRegion, 'eu-west-1');
      expect((await SharedPreferences.getInstance()).getString(PrefKeys.bedrockRegion), 'eu-west-1');
      expect(c.read(settingsProvider).value!.bedrockRegion, 'eu-west-1');
      expect((await loadProviderKeys()).bedrockRegion, 'eu-west-1');
    });

    test('removing a key (saving \'\') makes it missing; a reload agrees', () async {
      mockStorage(keys: {'anthropic_api_key': 'sk-ant-x'});
      final (c, _) = await load();
      await c.read(settingsProvider.notifier).saveApiKey(ApiProvider.anthropic.secureStorageKey, '');
      expect(c.read(settingsProvider).value!.apiKeyFor(ApiProvider.anthropic), '');
      expect((await loadProviderKeys()).has(ApiProvider.anthropic), isFalse);
      final (_, reloaded) = await load();
      expect(reloaded.apiKeyFor(ApiProvider.anthropic), '');
    });

    test('copyWith keeps the keys', () async {
      mockStorage(keys: {'deepgram_api_key': 'dg-1'});
      final (_, s) = await load();
      expect(s.copyWith(autoTag: false).apiKeyFor(ApiProvider.deepgram), 'dg-1');
    });
  });

  group('freshness for jobs', () {
    test('a key saved on a settings screen is used by the very next job', () async {
      mockStorage(keys: {'gemini_api_key': 'AIza-old'});
      final (c, _) = await load();
      expect((await loadProviderKeys())[ApiProvider.gemini], 'AIza-old');
      await c.read(settingsProvider.notifier).saveApiKey(ApiProvider.gemini.secureStorageKey, 'AIza-new');
      expect((await loadProviderKeys())[ApiProvider.gemini], 'AIza-new');
      // A key added for a provider that had none, then removed again.
      await c.read(settingsProvider.notifier).saveApiKey(ApiProvider.openai.secureStorageKey, 'sk-added');
      expect((await loadProviderKeys())[ApiProvider.openai], 'sk-added');
      await c.read(settingsProvider.notifier).saveApiKey(ApiProvider.openai.secureStorageKey, '');
      expect((await loadProviderKeys()).has(ApiProvider.openai), isFalse);
    });

    test('a key written to secure storage outside the notifier is still seen by the next job', () async {
      mockStorage(keys: {}); // writable: the kit's default map is const
      expect((await loadProviderKeys()).has(ApiProvider.meta), isFalse);
      await secureStorage.write(key: 'meta_api_key', value: 'm-direct');
      expect((await loadProviderKeys())[ApiProvider.meta], 'm-direct');
    });

    test('a region changed in prefs (e.g. by a settings import) is seen by the next job', () async {
      mockStorage(prefs: {PrefKeys.bedrockRegion: 'us-east-1'});
      expect((await loadProviderKeys()).bedrockRegion, 'us-east-1');
      await (await SharedPreferences.getInstance()).setString(PrefKeys.bedrockRegion, 'eu-west-1');
      expect((await loadProviderKeys()).bedrockRegion, 'eu-west-1');
    });

    test('a saved region holo doesn\'t offer counts as none, for the settings and for a job', () async {
      for (final bad in <Object>['evil.example/x', 'eu-central-1', '', 5]) {
        mockStorage(prefs: {PrefKeys.bedrockRegion: bad}, keys: {});
        final (_, s) = await load();
        expect(s.bedrockRegion, 'ap-southeast-1', reason: '$bad');
        expect(s.providerKeys.bedrockRegion, 'ap-southeast-1', reason: '$bad');
        expect((await loadProviderKeys()).bedrockRegion, isNull, reason: '$bad');
      }
    });
  });

  group('export / import', () {
    test('round trip: settings come back, keys never travel and are never touched', () async {
      mockStorage(
        prefs: {PrefKeys.bedrockRegion: 'us-west-2', PrefKeys.autoTag: false},
        keys: {for (final p in ApiProvider.keyed) _storageNames[p]!: _secret(p)},
      );
      await load();
      final exported = await SettingsTransfer().buildSettingsMap();
      final json = jsonEncode(exported);
      for (final p in ApiProvider.keyed) {
        expect(exported.containsKey(_storageNames[p]), isFalse);
        expect(json.contains(_secret(p)), isFalse, reason: '${p.id} key leaked into the export');
      }

      // Another phone with its own keys imports the file (plus a planted key).
      mockStorage(keys: {'openai_api_key': 'sk-this-phone'});
      await SettingsTransfer().applySettingsMap({...exported, 'openai_api_key': 'sk-planted', 'gemini_api_key': 'g-planted'});
      final (_, s) = await load();
      expect(s.bedrockRegion, 'us-west-2');
      expect(s.autoTag, isFalse);
      expect(s.apiKeyFor(ApiProvider.openai), 'sk-this-phone');
      expect(s.apiKeyFor(ApiProvider.gemini), '');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('openai_api_key'), isFalse);
      expect(prefs.containsKey('gemini_api_key'), isFalse);
    });
  });

  test('ProviderKeys from a SettingsState routes per model like the named constructor', () async {
    mockStorage(keys: {'openrouter_api_key': 'sk-or-1'});
    final (_, s) = await load();
    const named = ProviderKeys(openrouter: 'sk-or-1');
    for (final p in ApiProvider.values) {
      expect(s.providerKeys[p], named[p], reason: p.id);
    }
  });
}
