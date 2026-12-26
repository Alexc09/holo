// The provider facts and limits in assets/config/providers.json (how to edit
// it: assets/config/README.md): each provider's names, key help and key
// shapes, its API addresses, paths, versions and waits, its speech limits,
// plus the chat retry, the key check and the voice clip limits. ApiProvider,
// ApiConfig, ProviderRegistry.speechTraits and voice_limits.dart read it;
// this file only parses and checks the file.

import 'package:flutter/foundation.dart' show debugPrint, immutable;

import '../api/speech_traits.dart';
import '../utils/model_catalog.dart' show modelCatalog;
import 'api_provider.dart';
import 'config_file.dart';
import 'config_reader.dart';

const providersAsset = 'assets/config/providers.json';

/// Every file this part reads at startup (see lib/config_files.dart).
final List<ConfigFile> providerConfigFiles = [(asset: providersAsset, read: readProviderFacts)];

/// What one provider's key looks like and what the key tray says about it.
@immutable
class KeyFacts {
  const KeyFacts({
    required this.label,
    required this.placeholder,
    required this.help,
    required this.where,
    required this.pageUrl,
    required this.noneHint,
    required this.rejectedMessage,
    required this.forms,
    required this.formatIsStrict,
  });

  final String label, placeholder, help, where, pageUrl, noneHint, rejectedMessage;
  final List<(String prefix, int minLength)> forms;
  final bool formatIsStrict;
}

/// One provider's API: its address, named paths and full URLs (`{model}`
/// and `{region}` are filled in by the caller), version header values,
/// extra headers, regions, named waits, the fields that keep a one-off
/// request out of the provider's own prompt cache, and those that ask for
/// the model's thinking.
@immutable
class ApiFacts {
  const ApiFacts({
    this.baseUrl = '',
    this.paths = const {},
    this.urls = const {},
    this.version = '',
    this.fallbackBeta = '',
    this.headers = const {},
    this.regions = const [],
    this.waits = const {},
    this.noCacheFields = const {},
    this.noCacheModelPrefix = '',
    this.noCacheModelPrefixes = const [],
    this.cacheWriteMinTokens = 0,
    this.awsReviewErrors = const [],
    this.thinkingFields = const {},
    this.thinkingModelPrefixes = const [],
  });

  final String baseUrl;
  final Map<String, String> paths;
  final Map<String, String> urls;
  final String version;
  final String fallbackBeta;
  final Map<String, String> headers;
  final List<String> regions;
  final Map<String, Duration> waits;

  /// Added to the body of a one-off request (a summary, tags: nothing will
  /// reuse its prompt) to a model that caches by itself and bills the
  /// write. Empty for a provider with no such switch.
  final Map<String, Object?> noCacheFields;

  /// How the provider names those models: "openai/" on OpenRouter, "" for
  /// OpenAI itself.
  final String noCacheModelPrefix;

  /// Gemini: only models whose id starts with one of these ("gemini-4-",
  /// "gemini-helium") get [noCacheFields].
  final List<String> noCacheModelPrefixes;

  /// Gemini: the shortest prompt (in tokens) the models named by
  /// [noCacheModelPrefixes] cache by themselves. A reply never says what was
  /// written, so a request that long counts its uncached tokens as written.
  final int cacheWriteMinTokens;

  /// Bedrock: words in an error that mean the model needs the AWS account
  /// opted in to AWS review in this region (data retention mode
  /// `aws_review`; Claude Fable 5 and later), compared in lower case.
  final List<String> awsReviewErrors;

  /// Added to the body of a streamed chat answer so the provider sends the
  /// model's thinking (a summary of it) along.
  final Map<String, Object?> thinkingFields;

  /// Only models whose id starts with one of these get [thinkingFields]:
  /// the ones that think anyway, so asking changes neither the answer nor
  /// its price.
  final List<String> thinkingModelPrefixes;

  /// The fields that make [model] tell its thinking; empty when it can't.
  Map<String, Object?> thinkingFieldsFor(String model) =>
      thinkingModelPrefixes.any(model.startsWith) ? thinkingFields : const {};

  String path(String name) => paths[name] ?? '';
  String url(String name) => urls[name] ?? '';
  Duration wait(String name) => waits[name] ?? _safeWait(name);
}

@immutable
class ProviderFacts {
  const ProviderFacts({required this.label, required this.longLabel, required this.key, required this.api, this.speech});

  final String label;
  final String longLabel;
  final KeyFacts key;
  final ApiFacts api;

  /// Null for a provider without speech models.
  final SpeechTraits? speech;
}

/// The voice profile limits and the lead-in's silences.
typedef VoiceClipLimits = ({
  int maxMsPerPerson,
  int minClipMs,
  int leadInGapSameMs,
  int leadInGapPeopleMs,
  int leadInGapRecordingMs,
});

@immutable
class ProviderFactsFile {
  const ProviderFactsFile({
    required this.providers,
    required this.chatRetryMaxAttempts,
    required this.chatRetryFirstDelay,
    required this.keyCheckTimeout,
    required this.keyCheckBedrockMaxTokens,
    required this.voiceClips,
  });

  final Map<ApiProvider, ProviderFacts> providers;
  final int chatRetryMaxAttempts;
  final Duration chatRetryFirstDelay;
  final Duration keyCheckTimeout;
  final int keyCheckBedrockMaxTokens;
  final VoiceClipLimits voiceClips;

  ProviderFacts of(ApiProvider p) => providers[p] ?? _fallbackFacts(p);
}

ProviderFactsFile _facts = parseProviderFacts('{}');

/// The facts as last read by [readProviderFacts] (safe values until then).
ProviderFactsFile get providerFacts => _facts;

/// [p]'s speech limits; safe values for a speech provider whose entry is
/// missing. Throws [ArgumentError] for a provider without speech models.
SpeechTraits speechFactsOf(ApiProvider p) {
  if (!p.speech) throw ArgumentError('${p.id} has no speech models');
  return _facts.of(p).speech ?? _fallbackSpeech;
}

/// The longest piece of a recording one request to the speech [model] of
/// [p] takes: the model's own `maxChunkSeconds` in models.json when it has
/// one (Gemini Transcribe 1 labels speakers only up to 15 minutes), else
/// [p]'s ([speechFactsOf]).
int speechChunkSecondsOf(ApiProvider p, String? model) =>
    modelCatalog.speechChunkSeconds[model] ?? speechFactsOf(p).maxChunkSeconds;

/// Reads [json] into [providerFacts]. A file that can't be read at all (not
/// a JSON object, or any other failure) keeps the facts as they were, so a
/// broken edit can't stop holo from starting.
void readProviderFacts(String json) {
  try {
    _facts = parseProviderFacts(json, problem: (p) => debugPrint('Providers: $p'));
  } catch (e) {
    debugPrint('Providers: $providersAsset could not be read: $e');
  }
}

/// What each provider's `api` must hold (the code
/// names the parts it calls; the file says where they are).
const Map<ApiProvider, Set<String>> apiNeeds = {
  ApiProvider.openai: {
    'baseUrl',
    'paths.chat',
    'paths.responses',
    'paths.transcribe',
    'paths.models',
    'seconds.connectTimeout',
    'seconds.receiveTimeout',
    'seconds.transcribeReceiveTimeout',
    'noCacheFields',
    'thinkingFields',
    'thinkingModelPrefixes',
  },
  ApiProvider.anthropic: {
    'baseUrl',
    'paths.messages',
    'paths.models',
    'version',
    'fallbackBeta',
    'seconds.connectTimeout',
    'seconds.receiveTimeout',
    'thinkingFields',
    'thinkingModelPrefixes',
  },
  ApiProvider.gemini: {
    'baseUrl',
    'paths.generate',
    'paths.stream',
    'paths.models',
    'paths.interactions',
    'paths.upload',
    'paths.files',
    'version',
    'seconds.connectTimeout',
    'seconds.receiveTimeout',
    'seconds.transcribeReceiveTimeout',
    'seconds.filePollInterval',
    'seconds.fileMaxWait',
    'seconds.rateLimitWait',
    'seconds.rateLimitWaitPerPart',
    'seconds.rateLimitDelay',
    'noCacheFields',
    'noCacheModelPrefixes',
    'cacheWriteMinTokens',
    'thinkingFields',
    'thinkingModelPrefixes',
  },
  ApiProvider.openrouter: {'baseUrl', 'paths.chat', 'paths.key', 'paths.models', 'headers', 'noCacheFields', 'noCacheModelPrefix'},
  ApiProvider.bedrock: {
    'urls.converse',
    'urls.converseStream',
    'regions',
    'seconds.connectTimeout',
    'seconds.receiveTimeout',
    'awsReviewErrors',
    'thinkingFields',
    'thinkingModelPrefixes',
  },
  ApiProvider.meta: {
    'baseUrl',
    'paths.chat',
    'paths.responses',
    'paths.transcribe',
    'seconds.connectTimeout',
    'seconds.receiveTimeout',
    'seconds.transcribeReceiveTimeout',
    'thinkingFields',
    'thinkingModelPrefixes',
  },
  ApiProvider.deepgram: {
    'baseUrl',
    'paths.listen',
    'paths.projects',
    'seconds.connectTimeout',
    'seconds.transcribeReceiveTimeout',
  },
  ApiProvider.openaiCompatible: {},
  // The phone: no address, nothing sent.
  ApiProvider.local: {},
};

/// The `{name}` placeholders a path or URL may hold.
const templateNames = {'model', 'region'};

/// Turns providers JSON into facts. [problem] hears each entry that had to
/// fall back: an unknown key or provider, a missing provider, a wrong type,
/// a non-https address, an unknown voice strategy. Throws only a
/// [FormatException] when [json] is not a JSON object.
ProviderFactsFile parseProviderFacts(String json, {void Function(String problem)? problem}) {
  final root = ConfigReader.root(json, 'providers.json', problem ?? (_) {});
  root.onlyKeys({'providers', 'chatRetry', 'keyCheck', 'voiceClips'});

  final list = root.object('providers');
  final byId = {for (final p in ApiProvider.values) p.id: p};
  for (final id in list.keys) {
    if (!byId.containsKey(id)) root.report('providers: unknown provider "$id"');
  }
  final providers = <ApiProvider, ProviderFacts>{};
  for (final p in ApiProvider.values) {
    if (!list.has(p.id)) {
      root.report('providers: "${p.id}" is missing');
      continue;
    }
    providers[p] = _provider(p, list.object(p.id));
  }

  final retry = root.object('chatRetry')..onlyKeys({'maxAttempts', 'firstDelaySeconds'});
  final check = root.object('keyCheck')..onlyKeys({'timeoutSeconds', 'bedrockMaxTokens'});
  final clips = root.object('voiceClips')
    ..onlyKeys({'maxMsPerPerson', 'minClipMs', 'leadInGapSameMs', 'leadInGapPeopleMs', 'leadInGapRecordingMs'});
  return ProviderFactsFile(
    providers: Map.unmodifiable(providers),
    chatRetryMaxAttempts: retry.whole('maxAttempts', fallback: 1, min: 1),
    chatRetryFirstDelay: retry.seconds('firstDelaySeconds', fallback: const Duration(seconds: 3)),
    keyCheckTimeout: check.seconds('timeoutSeconds', fallback: const Duration(seconds: 30)),
    keyCheckBedrockMaxTokens: check.whole('bedrockMaxTokens', fallback: 1, min: 1),
    voiceClips: (
      maxMsPerPerson: clips.whole('maxMsPerPerson', fallback: 30000, min: 1000),
      minClipMs: clips.whole('minClipMs', fallback: 2000, min: 100),
      leadInGapSameMs: clips.whole('leadInGapSameMs', fallback: 1000),
      leadInGapPeopleMs: clips.whole('leadInGapPeopleMs', fallback: 3000),
      leadInGapRecordingMs: clips.whole('leadInGapRecordingMs', fallback: 3000),
    ),
  );
}

ProviderFacts _provider(ApiProvider p, ConfigReader r) {
  r.onlyKeys({'label', 'longLabel', if (p.needsKey) 'key', 'api', if (p.speech) 'speech'});
  final label = r.text('label', fallback: p.id);
  return ProviderFacts(
    label: label,
    longLabel: r.text('longLabel', fallback: label),
    // The phone has no key: nothing to describe.
    key: p.needsKey ? _key(r.object('key')) : _noKey,
    api: _api(p, r.object('api', optional: apiNeeds[p]!.isEmpty)),
    speech: p.speech ? _speech(r.object('speech')) : null,
  );
}

KeyFacts _key(ConfigReader r) {
  r.onlyKeys({'label', 'placeholder', 'help', 'where', 'pageUrl', 'noneHint', 'rejectedMessage', 'forms', 'formatIsStrict'});
  final forms = <(String, int)>[];
  for (final f in r.objects('forms')) {
    f.onlyKeys({'prefix', 'minLength'});
    // "" is a prefix too: keys with no known start.
    final prefix = f.textOrEmpty('prefix');
    if (prefix == null) f.report('${f.where}: "prefix" must be text ("" for none)');
    final min = f.whole('minLength', fallback: 0, min: 1);
    if (prefix != null && min > 0) forms.add((prefix, min));
  }
  if (forms.isEmpty) r.report('${r.where}: "forms" needs at least one {"prefix", "minLength"}');
  return KeyFacts(
    label: r.text('label', fallback: 'API key'),
    placeholder: r.text('placeholder', fallback: 'Paste key'),
    help: r.text('help', fallback: ''),
    where: r.text('where', fallback: ''),
    pageUrl: r.url('pageUrl', fallback: '', optional: true),
    noneHint: r.text('noneHint', fallback: 'Not added'),
    rejectedMessage: r.text('rejectedMessage', fallback: 'The key was refused. Check that you copied all of it.'),
    // No usable form: any key is a hint only, never refused for its shape.
    forms: forms.isEmpty ? const [('', 1)] : List.unmodifiable(forms),
    formatIsStrict: forms.isNotEmpty && r.flag('formatIsStrict', fallback: false),
  );
}

ApiFacts _api(ApiProvider p, ConfigReader r) {
  final needs = apiNeeds[p]!;
  final groups = {for (final n in needs) n.split('.').first};
  r.onlyKeys(groups);

  Map<String, String> named(String group, String Function(ConfigReader g, String name) read) {
    if (!groups.contains(group)) return const {};
    final g = r.object(group);
    final wanted = {for (final n in needs) if (n.startsWith('$group.')) n.substring(group.length + 1)};
    g.onlyKeys(wanted);
    return Map.unmodifiable({for (final name in wanted) name: read(g, name)});
  }

  String checkTokens(String where, String value) {
    for (final m in RegExp(r'\{(\w+)\}').allMatches(value)) {
      if (!templateNames.contains(m[1])) r.report('$where: unknown placeholder "${m[0]}"');
    }
    return value;
  }

  final waits = groups.contains('seconds') ? r.object('seconds') : null;
  final wantedWaits = {for (final n in needs) if (n.startsWith('seconds.')) n.substring(8)};
  waits?.onlyKeys(wantedWaits);
  return ApiFacts(
    baseUrl: needs.contains('baseUrl') ? r.url('baseUrl', fallback: '') : '',
    paths: named('paths', (g, n) => checkTokens('${g.where}.$n', g.path(n, fallback: ''))),
    urls: named('urls', (g, n) => checkTokens('${g.where}.$n', g.url(n, fallback: ''))),
    version: needs.contains('version') ? r.text('version', fallback: '') : '',
    fallbackBeta: needs.contains('fallbackBeta') ? r.text('fallbackBeta', fallback: '') : '',
    headers: needs.contains('headers') ? r.textMap('headers') : const {},
    regions: needs.contains('regions') ? r.texts('regions') : const [],
    waits: waits == null
        ? const {}
        : Map.unmodifiable({for (final n in wantedWaits) n: waits.seconds(n, fallback: _safeWait(n))}),
    noCacheFields: needs.contains('noCacheFields') ? r.jsonObject('noCacheFields') : const {},
    noCacheModelPrefix: needs.contains('noCacheModelPrefix') ? r.text('noCacheModelPrefix', fallback: '') : '',
    noCacheModelPrefixes: needs.contains('noCacheModelPrefixes') ? r.texts('noCacheModelPrefixes') : const [],
    cacheWriteMinTokens: needs.contains('cacheWriteMinTokens') ? r.whole('cacheWriteMinTokens', fallback: 0, min: 1) : 0,
    awsReviewErrors: needs.contains('awsReviewErrors') ? r.texts('awsReviewErrors') : const [],
    thinkingFields: needs.contains('thinkingFields') ? r.jsonObject('thinkingFields') : const {},
    thinkingModelPrefixes: needs.contains('thinkingModelPrefixes') ? r.texts('thinkingModelPrefixes') : const [],
  );
}

SpeechTraits _speech(ConfigReader r) {
  r.onlyKeys({
    'maxChunkSeconds',
    'maxConcurrentRequests',
    'maxUploadMiB',
    'voiceStrategy',
    'maxVoicePeople',
    'minReferenceMs',
    'maxReferenceMs',
    'progressSecondsPerAudioSecond',
    'minProgressSeconds',
  });
  final strategies = VoiceStrategy.values.asNameMap();
  final strategyName = r.text('voiceStrategy', fallback: _fallbackSpeech.voiceStrategy.name);
  final strategy = strategies[strategyName];
  if (strategy == null) {
    r.report('${r.where}: unknown voiceStrategy "$strategyName" (one of ${strategies.keys.join(', ')})');
  }
  final minRef = r.wholeOrNull('minReferenceMs', min: 100);
  final maxRef = r.wholeOrNull('maxReferenceMs', min: 100);
  if ((minRef == null) != (maxRef == null)) r.report('${r.where}: give both minReferenceMs and maxReferenceMs, or neither');
  return SpeechTraits(
    maxChunkSeconds: r.whole('maxChunkSeconds', fallback: _fallbackSpeech.maxChunkSeconds, min: 60),
    maxConcurrentRequests: r.whole('maxConcurrentRequests', fallback: 1, min: 1),
    maxUploadBytes: r.whole('maxUploadMiB', fallback: 24, min: 1) * 1024 * 1024,
    voiceStrategy: strategy ?? _fallbackSpeech.voiceStrategy,
    maxVoicePeople: r.wholeOrNull('maxVoicePeople', min: 1),
    minReferenceMs: minRef,
    maxReferenceMs: maxRef,
    easeSecondsPerAudioSecond: r.number('progressSecondsPerAudioSecond', fallback: 0.6, max: 10),
    minEaseSeconds: r.number('minProgressSeconds', fallback: 20, max: 600),
  );
}

/// The wait used when [name] is missing or bad: long enough never to cut
/// a working request short; the poll and rate-limit waits stay short.
Duration _safeWait(String name) => switch (name) {
      'connectTimeout' => const Duration(seconds: 30),
      'filePollInterval' => const Duration(seconds: 2),
      'rateLimitDelay' => const Duration(seconds: 30),
      _ => const Duration(minutes: 20),
    };

/// A speech provider whose entry is missing: small pieces, one at a time.
const _fallbackSpeech = SpeechTraits(
  maxChunkSeconds: 300,
  maxConcurrentRequests: 1,
  maxUploadBytes: 24 * 1024 * 1024,
  voiceStrategy: VoiceStrategy.leadIn,
  easeSecondsPerAudioSecond: 0.6,
  minEaseSeconds: 20,
);

ProviderFacts _fallbackFacts(ApiProvider p) => ProviderFacts(
      label: p.id,
      longLabel: p.id,
      key: p.needsKey ? _fallbackKey : _noKey,
      api: const ApiFacts(),
    );

const _fallbackKey = KeyFacts(
  label: 'API key',
  placeholder: 'Paste key',
  help: '',
  where: '',
  pageUrl: '',
  noneHint: 'Not added',
  rejectedMessage: 'The key was refused. Check that you copied all of it.',
  forms: [('', 1)],
  formatIsStrict: false,
);

/// A provider that needs no key ([ApiProvider.needsKey] false): no key
/// tray or key page ever shows it.
const _noKey = KeyFacts(
  label: '',
  placeholder: '',
  help: '',
  where: '',
  pageUrl: '',
  noneHint: '',
  rejectedMessage: '',
  forms: [],
  formatIsStrict: false,
);
