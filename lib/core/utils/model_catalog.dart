// The model catalog: every built-in model, its prices and the remaps for
// stale ids, read from assets/config/models.json (how to edit it:
// assets/config/README.md). AppConstants and ApiPricing read it through
// [modelCatalog]; this file only parses and checks the file.

import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/utils/constants.dart';

const modelsAsset = 'assets/config/models.json';

/// A dated price: from the start of [from] (UTC) on, [id] bills these rates
/// ([cache]: (cache write, cache read), for a model with cache rates).
typedef PriceChange = ({String id, DateTime from, double input, double output, (double, double)? cache});

/// Providers whose text models carry a token price (each has its table in
/// ApiPricing). Speech models are priced per minute instead.
const tokenPricedProviders = {'openai', 'anthropic', 'gemini', 'openrouter', 'bedrock', 'meta', _phone};

/// The phone's provider id (`ApiProvider.local`): its models are free and
/// listed only in `phoneModels`.
const _phone = 'local';

/// Providers whose clients read prompt-cache tokens from a reply, so a
/// `cache` block on their models is priced (Claude's marked cache, OpenAI's,
/// Meta's and Gemini's automatic ones).
const cachePricedProviders = {'anthropic', 'bedrock', 'openai', 'meta', 'gemini'};

/// Built-in model providers: every [ApiProvider] but the user's own
/// OpenAI-compatible address.
final Set<String> catalogProviders = {
  for (final p in ApiProvider.values)
    if (p != ApiProvider.openaiCompatible) p.id,
};

final Map<String, ModelCreature> catalogCreatures = ModelCreature.values.asNameMap();

/// The keys of `costEstimates`, each a whole number of tokens.
const costEstimateKeys = [
  'summaryPromptOverheadTokens',
  'summaryBaseOutputTokens',
  'tagInputTokens',
  'tagOutputTokens',
  'hourSummaryInputTokens',
  'hourSummaryOutputTokens',
];

const _topKeys = {
  'textModels',
  'speechModels',
  'fallbackModels',
  'retiredModels',
  'phoneModels',
  'unlistedModels',
  'unknownSpeechModelPerMinute',
  'replacements',
  'creatureRules',
  'costEstimates',
};

const _modelKeys = {
  'id',
  'name',
  'provider',
  'description',
  'creature',
  'notice',
  'maxInputTokens',
  'price',
  'cache',
  'priceChanges',
  'perMinute',
  'maxChunkSeconds',
  'endsOn',
  'note',
};

class ModelCatalog {
  const ModelCatalog({
    this.textModels = const [],
    this.speechModels = const [],
    this.fallbackModels = const [],
    this.retiredModels = const [],
    this.phoneModels = const [],
    this.tokenPricing = const {},
    this.transcriptionPricing = const {},
    this.speechChunkSeconds = const {},
    this.speechModelEnds = const {},
    this.promptCachePricing = const {},
    this.automaticCacheModels = const {},
    this.priceChanges = const [],
    this.unknownSpeechModelPerMinute = 0,
    this.replacements = const {},
    this.creatureRules = const [],
    this.costEstimates = const {},
  });

  /// What holo runs on before the file is read, or if it never could be.
  static const empty = ModelCatalog();

  /// Offered in the text model menus, in menu order.
  final List<AIModel> textModels;

  /// Offered in the speech model menu, in menu order.
  final List<AIModel> speechModels;

  /// Claude server-side fallback targets: named and priced, never offered.
  final List<AIModel> fallbackModels;

  /// Replaced built-ins: named and priced for old rows, never offered.
  final List<AIModel> retiredModels;

  /// The models that run on the phone (provider `local`, free). Not in
  /// [textModels] or [speechModels]: a menu adds them only where
  /// `PhoneAiSupport` says this phone can run them.
  final List<AIModel> phoneModels;

  /// (input, output) per 1M tokens, by provider id, then model id.
  final Map<String, Map<String, (double input, double output)>> tokenPricing;

  /// Per minute of audio, by model id.
  final Map<String, double> transcriptionPricing;

  /// A speech model's own longest piece per request (`maxChunkSeconds`), by
  /// model id; a model without one uses its provider's (providers.json).
  final Map<String, int> speechChunkSeconds;

  /// The first day a speech model no longer runs (`endsOn`), by model id:
  /// midnight in the phone's own time zone. See `speechModelEnded`.
  final Map<String, DateTime> speechModelEnds;

  /// (cache write, cache read) per 1M tokens, by model id.
  final Map<String, (double write, double read)> promptCachePricing;

  /// The models in [promptCachePricing] whose provider caches on its own
  /// (`"automatic": true`, OpenAI's GPT-5.6 and later): holo marks nothing
  /// and offers no "Save on follow-up questions", it only prices the cache
  /// tokens the reply reports.
  final Set<String> automaticCacheModels;

  /// Every model's dated price changes, each model's oldest first.
  final List<PriceChange> priceChanges;

  /// Rate for a speech model id with no price of its own.
  final double unknownSpeechModelPerMinute;

  /// Stale built-in id → its replacement.
  final Map<String, String> replacements;

  /// Creature for a custom model's name; the first match wins.
  final List<(RegExp, ModelCreature)> creatureRules;

  /// Token counts for the estimates shown before a job runs.
  final Map<String, int> costEstimates;

  Map<String, (double input, double output)> tokenPricingFor(String provider) => tokenPricing[provider] ?? const {};
}

ModelCatalog _catalog = ModelCatalog.empty;

/// The catalog as last read by [readModelCatalog].
ModelCatalog get modelCatalog => _catalog;

/// Reads [json] into [modelCatalog]. A file that can't be read keeps the
/// catalog as it was, so a broken edit can't stop holo from starting.
void readModelCatalog(String json) {
  try {
    _catalog = parseModelCatalog(json, problem: (p) => debugPrint('Models: $p'));
  } catch (e) {
    debugPrint('Models: $modelsAsset could not be read: $e');
  }
}

/// Turns models JSON into a catalog. [problem] hears each entry that had to
/// fall back or was left out: an unknown key, provider or creature, a
/// missing or bad field, a duplicate id, a missing price, a replacement to
/// an id that isn't offered, a bad pattern. Throws only when [json] is not
/// a JSON object.
ModelCatalog parseModelCatalog(String json, {void Function(String problem)? problem}) {
  final report = problem ?? (_) {};
  final root = jsonDecode(json) as Map<String, dynamic>;
  for (final k in root.keys) {
    if (!_topKeys.contains(k)) report('unknown key "$k"');
  }
  final p = _Parser(report);
  final text = p.models(root, 'textModels', needs: {'name', 'description', 'creature', 'price'});
  final speech = p.models(root, 'speechModels', needs: {'name', 'description', 'creature', 'perMinute'});
  final fallback = p.models(root, 'fallbackModels', needs: {'name', 'price'});
  final retired = p.models(root, 'retiredModels', needs: {'name', 'price'});
  final phone = p.models(root, 'phoneModels', needs: {'name', 'description', 'creature'});
  p.models(root, 'unlistedModels', needs: const {});
  for (final m in phone) {
    if (m.provider != _phone) report('phoneModels "${m.id}": provider must be "$_phone"');
    final price = p.tokenPricingFor(_phone)[m.id];
    final perMinute = p.perMinute[m.id];
    final isFree = (price == null || (price.$1 == 0 && price.$2 == 0)) && (perMinute == null || perMinute == 0);
    if (!isFree) report('phoneModels "${m.id}": the phone is free, so its price must be 0');
  }
  for (final m in [...text, ...speech, ...fallback, ...retired]) {
    if (m.provider == _phone) report('"${m.id}": a "$_phone" model belongs in phoneModels');
  }
  for (final id in p.unpriced) {
    report('"$id" has no price, or no perMinute for a speech model');
  }

  final offered = {for (final m in [...text, ...speech]) m.id};
  final replacements = <String, String>{};
  final rawReplacements = root['replacements'];
  if (rawReplacements is! Map<String, dynamic>) {
    report('"replacements" must be an object of "old id": "new id"');
  } else {
    rawReplacements.forEach((from, to) {
      if (to is! String || !offered.contains(to)) {
        report('replacements: "$from" → "$to" is not a text or speech model id');
      } else {
        if (offered.contains(from)) report('replacements: "$from" is still offered, so it is never replaced');
        replacements[from] = to;
      }
    });
  }

  final rules = <(RegExp, ModelCreature)>[];
  for (final r in p.objects(root, 'creatureRules')) {
    p.keys(r, {'pattern', 'creature'}, 'creatureRules');
    final creature = catalogCreatures[r['creature']];
    final pattern = r['pattern'];
    if (creature == null) {
      report('creatureRules: unknown creature "${r['creature']}"');
      continue;
    }
    if (pattern is! String || pattern.isEmpty) {
      report('creatureRules: "pattern" must be some text');
      continue;
    }
    try {
      rules.add((RegExp(pattern), creature));
    } on FormatException catch (e) {
      report('creatureRules: bad pattern "$pattern": ${e.message}');
    }
  }

  final estimates = <String, int>{};
  final rawEstimates = root['costEstimates'];
  final estimateMap = rawEstimates is Map<String, dynamic> ? rawEstimates : const <String, dynamic>{};
  if (rawEstimates is! Map<String, dynamic>) report('"costEstimates" must be an object');
  for (final k in estimateMap.keys) {
    if (!costEstimateKeys.contains(k)) report('costEstimates: unknown key "$k"');
  }
  for (final k in costEstimateKeys) {
    final v = estimateMap[k];
    if (v is int && v >= 0) {
      estimates[k] = v;
    } else {
      report('costEstimates: "$k" must be a whole number of 0 or more');
      estimates[k] = 0;
    }
  }

  final unknownPerMinute = p.rate(root['unknownSpeechModelPerMinute'], 'unknownSpeechModelPerMinute');

  return ModelCatalog(
    textModels: List.unmodifiable(text),
    speechModels: List.unmodifiable(speech),
    fallbackModels: List.unmodifiable(fallback),
    retiredModels: List.unmodifiable(retired),
    phoneModels: List.unmodifiable(phone),
    tokenPricing: Map.unmodifiable({for (final e in p.tokenPricing.entries) e.key: Map<String, (double, double)>.unmodifiable(e.value)}),
    transcriptionPricing: Map.unmodifiable(p.perMinute),
    speechChunkSeconds: Map.unmodifiable(p.chunkSeconds),
    speechModelEnds: Map.unmodifiable(p.ends),
    promptCachePricing: Map.unmodifiable(p.cache),
    automaticCacheModels: Set.unmodifiable(p.automaticCache),
    priceChanges: List.unmodifiable(p.changes),
    unknownSpeechModelPerMinute: unknownPerMinute ?? 0,
    replacements: Map.unmodifiable(replacements),
    creatureRules: List.unmodifiable(rules),
    costEstimates: Map.unmodifiable(estimates),
  );
}

class _Parser {
  _Parser(this.report);

  final void Function(String) report;
  final ids = <String>{};
  final unpriced = <String>[];
  final tokenPricing = <String, Map<String, (double, double)>>{};
  final perMinute = <String, double>{};
  final chunkSeconds = <String, int>{};
  final ends = <String, DateTime>{};
  final cache = <String, (double, double)>{};
  final automaticCache = <String>{};
  final changes = <PriceChange>[];

  Map<String, (double, double)> tokenPricingFor(String provider) => tokenPricing[provider] ?? const {};

  static final _date = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

  List<Map<String, dynamic>> objects(Map<String, dynamic> root, String key) {
    final list = root[key];
    if (list is! List) {
      report('"$key" must be a list');
      return const [];
    }
    final out = <Map<String, dynamic>>[];
    for (final (i, e) in list.indexed) {
      if (e is Map<String, dynamic>) {
        out.add(e);
      } else {
        report('$key[$i] must be an object');
      }
    }
    return out;
  }

  void keys(Map<String, dynamic> entry, Set<String> allowed, String where) {
    for (final k in entry.keys) {
      if (!allowed.contains(k)) report('$where: unknown key "$k"');
    }
  }

  double? rate(Object? v, String where) {
    if (v is num && v.isFinite && v >= 0) return v.toDouble();
    report('$where: must be a number of 0 or more, not "$v"');
    return null;
  }

  /// [extra] are other keys the object may have (read by the caller).
  (double, double)? pair(Object? v, String a, String b, String where, {Set<String> extra = const {}}) {
    if (v is! Map<String, dynamic>) {
      report('$where: must be {"$a": …, "$b": …}');
      return null;
    }
    keys(v, {a, b, ...extra}, where);
    final x = rate(v[a], '$where.$a');
    final y = rate(v[b], '$where.$b');
    return x == null || y == null ? null : (x, y);
  }

  List<AIModel> models(Map<String, dynamic> root, String list, {required Set<String> needs}) {
    final out = <AIModel>[];
    for (final m in objects(root, list)) {
      final model = _model(m, list, needs);
      if (model != null) out.add(model);
    }
    return out;
  }

  AIModel? _model(Map<String, dynamic> m, String list, Set<String> needs) {
    final id = m['id'];
    if (id is! String || id.trim().isEmpty) {
      report('$list: an entry has no "id"; left out');
      return null;
    }
    final where = '$list "$id"';
    keys(m, _modelKeys, where);
    if (!ids.add(id)) {
      report('$where: the id is already used; left out');
      return null;
    }
    final provider = m['provider'];
    if (provider is! String || !catalogProviders.contains(provider)) {
      report('$where: unknown provider "$provider"; left out');
      return null;
    }
    for (final k in needs) {
      if (m[k] == null) report('$where: no "$k"');
    }
    String? text(String key) {
      final v = m[key];
      if (v == null) return null;
      if (v is String && v.trim().isNotEmpty) return v;
      report('$where: "$key" must be some text');
      return null;
    }

    final creatureName = m['creature'];
    final creature = creatureName == null ? null : catalogCreatures[creatureName];
    if (creatureName != null && creature == null) report('$where: unknown creature "$creatureName"');

    final price = m['price'] == null ? null : pair(m['price'], 'input', 'output', '$where price');
    if (price != null) {
      if (tokenPricedProviders.contains(provider)) {
        (tokenPricing[provider] ??= {})[id] = price;
      } else {
        report('$where: a $provider model has no token price; use "perMinute"');
      }
    }
    if (m['perMinute'] != null) {
      final rate = this.rate(m['perMinute'], '$where perMinute');
      if (rate != null) perMinute[id] = rate;
    }
    if (m['price'] == null && m['perMinute'] == null) unpriced.add(id);
    final chunk = m['maxChunkSeconds'];
    if (chunk != null) {
      if (list != 'speechModels') {
        report('$where: "maxChunkSeconds" is only for speechModels');
      } else if (chunk is! int || chunk < 60) {
        report('$where: "maxChunkSeconds" must be a whole number of 60 or more, not "$chunk"');
      } else {
        chunkSeconds[id] = chunk;
      }
    }
    final rawEnd = m['endsOn'];
    if (rawEnd != null) {
      final day = _day(rawEnd);
      if (m['perMinute'] == null || (list != 'speechModels' && list != 'unlistedModels')) {
        report('$where: "endsOn" is only for speech models holo still calls');
      } else if (day == null) {
        report('$where: "endsOn" must be a date like 2027-01-31, not "$rawEnd"');
      } else {
        ends[id] = DateTime(day.year, day.month, day.day);
      }
    }
    final rawCache = m['cache'];
    if (rawCache != null) {
      final rates = pair(rawCache, 'write', 'read', '$where cache', extra: const {'automatic'});
      if (price == null) report('$where: "cache" needs a "price"');
      if (!cachePricedProviders.contains(provider)) report('$where: holo reads no cache tokens from $provider; drop "cache"');
      if (rates != null) cache[id] = rates;
      final automatic = rawCache is Map<String, dynamic> ? rawCache['automatic'] : null;
      if (automatic != null && automatic is! bool) report('$where cache: "automatic" must be true or false');
      if (rates != null && automatic == true) automaticCache.add(id);
    }
    _changes(m['priceChanges'], id, where, hasPrice: price != null, hasCache: rawCache != null);
    final maxInput = m['maxInputTokens'];
    if (maxInput != null && (maxInput is! int || maxInput < 1)) {
      report('$where: "maxInputTokens" must be a whole number of 1 or more, not "$maxInput"');
    }

    return AIModel(
      id: id,
      displayName: text('name') ?? id,
      provider: provider,
      strength: text('description'),
      creature: creature,
      notice: text('notice'),
      maxInputTokens: maxInput is int && maxInput >= 1 ? maxInput : null,
    );
  }

  void _changes(Object? raw, String id, String where, {required bool hasPrice, required bool hasCache}) {
    if (raw == null) return;
    if (raw is! List) {
      report('$where: "priceChanges" must be a list');
      return;
    }
    if (!hasPrice) report('$where: "priceChanges" needs a "price"');
    DateTime? last;
    for (final c in raw) {
      if (c is! Map<String, dynamic>) {
        report('$where: each price change must be an object');
        continue;
      }
      keys(c, {'from', 'input', 'output', 'cache'}, '$where priceChanges');
      final from = _day(c['from']);
      if (from == null) {
        report('$where: price change "from" must be a date like 2027-01-31, not "${c['from']}"');
        continue;
      }
      if (last != null && !from.isAfter(last)) report('$where: list price changes oldest first');
      last = from;
      final input = rate(c['input'], '$where priceChanges input');
      final output = rate(c['output'], '$where priceChanges output');
      // A model with cache rates needs them in every change, so a cache read
      // is never billed at the old (lower) rate after the change.
      if (hasCache != (c['cache'] != null)) {
        report(hasCache ? '$where: each price change needs "cache" too' : '$where: a price change has "cache" but the model has none');
      }
      final cache = c['cache'] == null ? null : pair(c['cache'], 'write', 'read', '$where priceChanges cache');
      if (input == null || output == null) continue;
      changes.add((id: id, from: from, input: input, output: output, cache: cache));
    }
  }

  static DateTime? _day(Object? v) {
    final m = v is String ? _date.firstMatch(v) : null;
    if (m == null) return null;
    final d = DateTime.utc(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
    // DateTime rolls 2026-13-01 over to 2027-01-01; that's a typo, not a date.
    return d.toIso8601String().startsWith(v as String) ? d : null;
  }
}
