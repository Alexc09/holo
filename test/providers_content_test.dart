// assets/config/providers.json: the shipped file reads with no problem, and
// a bad edit is named and falls back instead of stopping holo (an unknown
// key, a missing provider, a wrong type, a non-https address).

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/speech_traits.dart' show VoiceStrategy;
import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/provider_facts.dart';

final _text = File(providersAsset).readAsStringSync();

List<String> _problems(String json) {
  final out = <String>[];
  parseProviderFacts(json, problem: out.add);
  return out;
}

/// The shipped file with [edit] applied to its JSON.
String _edited(void Function(Map<String, dynamic> root) edit) {
  final root = jsonDecode(_text) as Map<String, dynamic>;
  edit(root);
  return jsonEncode(root);
}

Map<String, dynamic> _provider(Map<String, dynamic> root, String id) =>
    (root['providers'] as Map<String, dynamic>)[id] as Map<String, dynamic>;

/// Every string in [json], with where it is.
Iterable<(String, String)> _strings(Object? json, [String at = '']) sync* {
  if (json is String) yield (at, json);
  if (json is Map) {
    for (final e in json.entries) {
      yield* _strings(e.value, '$at.${e.key}');
    }
  }
  if (json is List) {
    for (final (i, e) in json.indexed) {
      yield* _strings(e, '$at[$i]');
    }
  }
}

void main() {
  group('the shipped file', () {
    test('reads with no problem', () => expect(_problems(_text), isEmpty));

    test('has every provider, and speech limits exactly for the speech providers', () {
      final facts = parseProviderFacts(_text);
      expect(facts.providers.keys.toSet(), ApiProvider.values.toSet());
      for (final p in ApiProvider.values) {
        expect(facts.of(p).speech != null, p.speech, reason: p.id);
      }
    });

    test('every address is https', () {
      for (final (at, s) in _strings(jsonDecode(_text))) {
        if (s.contains('://')) expect(s, startsWith('https://'), reason: at);
      }
    });

    test('Bedrock offers the default region, and OpenAI has its reference lengths', () {
      expect(ApiConfig.bedrockRegions, contains(ApiConfig.defaultBedrockRegion));
      final openai = speechFactsOf(ApiProvider.openai);
      expect(openai.minReferenceMs, isNotNull);
      expect(openai.maxReferenceMs, greaterThan(openai.minReferenceMs!));
      expect(openai.maxVoicePeople, isNotNull);
    });

    test('the phone needs no key and matches voices on the phone', () {
      final local = parseProviderFacts(_text).of(ApiProvider.local);
      expect(local.key.forms, isEmpty);
      expect(local.speech!.voiceStrategy, VoiceStrategy.onPhone);
    });

    test('no key text uses a straight apostrophe', () {
      for (final (at, s) in _strings(jsonDecode(_text))) {
        expect(s.contains("'"), isFalse, reason: at);
      }
    });
  });

  group('a bad edit is named and falls back', () {
    test('an unknown key', () {
      final json = _edited((r) {
        r['extra'] = 1;
        _provider(r, 'openai')['colour'] = 'red';
        (_provider(r, 'gemini')['speech'] as Map)['maxChunkMinutes'] = 20;
      });
      expect(_problems(json), [
        'providers.json: unknown key "extra"',
        'providers.json.providers.openai: unknown key "colour"',
        'providers.json.providers.gemini.speech: unknown key "maxChunkMinutes"',
      ]);
    });

    test('an unknown or missing provider', () {
      final json = _edited((r) {
        final list = r['providers'] as Map<String, dynamic>;
        list.remove('meta');
        list['mistral'] = {'label': 'Mistral'};
      });
      expect(_problems(json), ['providers: unknown provider "mistral"', 'providers: "meta" is missing']);
      final facts = parseProviderFacts(json);
      expect(facts.of(ApiProvider.meta).label, 'meta');
      expect(facts.of(ApiProvider.meta).key.formatIsStrict, isFalse, reason: 'never refuses a key for its shape');
    });

    test('a wrong type', () {
      final json = _edited((r) {
        (_provider(r, 'deepgram')['speech'] as Map)['maxChunkSeconds'] = '1800';
        (_provider(r, 'openai')['key'] as Map)['formatIsStrict'] = 'yes';
        (_provider(r, 'gemini')['api'] as Map)['cacheWriteMinTokens'] = -1;
        (_provider(r, 'gemini')['api'] as Map)['seconds'] = {
          ...((_provider(r, 'gemini')['api'] as Map)['seconds'] as Map),
          'rateLimitDelay': 0.5,
        };
        (r['chatRetry'] as Map)['maxAttempts'] = 0;
      });
      expect(_problems(json), [
        'providers.json.providers.openai.key: "formatIsStrict" must be true or false, not "yes"',
        'providers.json.providers.gemini.api.seconds: "rateLimitDelay" must be a whole number of 1 or more, not "0.5"',
        'providers.json.providers.gemini.api: "cacheWriteMinTokens" must be a whole number of 1 or more, not "-1"',
        'providers.json.providers.deepgram.speech: "maxChunkSeconds" must be a whole number of 60 or more, not "1800"',
        'providers.json.chatRetry: "maxAttempts" must be a whole number of 1 or more, not "0"',
      ]);
      final facts = parseProviderFacts(json);
      expect(facts.of(ApiProvider.deepgram).speech!.maxChunkSeconds, 300);
      expect(facts.of(ApiProvider.gemini).api.wait('rateLimitDelay'), const Duration(seconds: 30));
      expect(facts.chatRetryMaxAttempts, 1);
    });

    test('a non-https address or a path without "/"', () {
      final json = _edited((r) {
        (_provider(r, 'openai')['api'] as Map)['baseUrl'] = 'http://api.openai.com';
        (_provider(r, 'anthropic')['key'] as Map)['pageUrl'] = 'console.anthropic.com';
        ((_provider(r, 'deepgram')['api'] as Map)['paths'] as Map)['listen'] = 'v1/listen';
        ((_provider(r, 'bedrock')['api'] as Map)['urls'] as Map)['converse'] = 'https://x/{modle}';
      });
      expect(_problems(json), [
        'providers.json.providers.openai.api: "baseUrl" must be an https:// address, not "http://api.openai.com"',
        'providers.json.providers.anthropic.key: "pageUrl" must be an https:// address, not "console.anthropic.com"',
        'providers.json.providers.bedrock.api.urls.converse: unknown placeholder "{modle}"',
        'providers.json.providers.deepgram.api.paths: "listen" must start with "/", not "v1/listen"',
      ]);
      expect(parseProviderFacts(json).of(ApiProvider.openai).api.baseUrl, '');
    });

    test('a key on the phone, which never asks for one', () {
      final json = _edited((r) => _provider(r, 'local')['key'] = {'label': 'Key'});
      expect(_problems(json), ['providers.json.providers.local: unknown key "key"']);
      expect(parseProviderFacts(json).of(ApiProvider.local).key.forms, isEmpty);
    });

    test('an unknown voice strategy', () {
      final json = _edited((r) => (_provider(r, 'meta')['speech'] as Map)['voiceStrategy'] = 'clips');
      expect(_problems(json).single, contains('unknown voiceStrategy "clips"'));
    });

    test('a file that is not a JSON object keeps the facts as they were', () {
      final before = providerFacts;
      readProviderFacts('[1, 2]');
      readProviderFacts('{ not json');
      expect(identical(providerFacts, before), isTrue);
      expect(ApiProvider.gemini.longLabel, 'Google Gemini');
    });
  });
}
