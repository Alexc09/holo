import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/utils/constants.dart';

/// A model the user added themselves by pasting its ID: an AWS Bedrock model
/// ID, an OpenRouter `maker/model` ID, or any model at an OpenAI-compatible
/// address ([baseUrl]). The user supplies the per-1M-token rates so cost
/// tracking keeps working for them (optional for OpenAI-compatible models:
/// without them the cost shows as unknown, see [priced]).
class CustomModel {
  /// The id holo knows the model by (pickers, defaults, usage rows). Equal
  /// to [modelId], except for an OpenAI-compatible model whose model ID is
  /// already taken (a built-in id like `gpt-5.6-mini`, or the same ID at
  /// another address): then it is [namespacedId], so the built-in keeps its
  /// own provider and key.
  final String id;

  /// The model ID sent to the provider, as the user typed it.
  String get modelId => _modelId ?? id;
  final String? _modelId;

  final String displayName;
  final double inputPricePerMillion;
  final double outputPricePerMillion;

  /// `'bedrock'` (default; entries saved before OpenRouter existed carry no
  /// provider), `'openrouter'` or `'openai_compatible'`.
  final String provider;

  /// OpenAI-compatible models only: the normalized https base URL that
  /// `/chat/completions` is added to ([parseBaseUrl]). Its key lives in
  /// [CustomModelKeys], never here, so it never reaches a settings export.
  final String? baseUrl;

  /// False when the user left both prices blank on an OpenAI-compatible
  /// model: its costs show as unknown instead of $0. Bedrock and OpenRouter
  /// models are always priced (a blank price there is $0, as before).
  final bool priced;

  const CustomModel({
    required this.id,
    required this.displayName,
    required this.inputPricePerMillion,
    required this.outputPricePerMillion,
    this.provider = providerBedrock,
    this.baseUrl,
    this.priced = true,
    String? modelId,
  }) : _modelId = modelId == id ? null : modelId;

  static const providerBedrock = 'bedrock';
  static const providerOpenRouter = 'openrouter';
  static const providerOpenAiCompatible = 'openai_compatible';

  /// Providers a custom model can belong to, in the tray's order.
  static const providers = [providerBedrock, providerOpenRouter, providerOpenAiCompatible];

  bool get isOpenAiCompatible => provider == providerOpenAiCompatible;

  /// The [id] of an OpenAI-compatible model whose [modelId] is taken:
  /// `https://api.groq.com/openai/v1#gpt-5.6-mini`. No built-in or Bedrock
  /// or OpenRouter id has `://` in it.
  static String namespacedId(String baseUrl, String modelId) => '$baseUrl#$modelId';

  /// The model ID to show for a stored [id] holo may no longer know (a
  /// deleted custom model): the part after `#` of a [namespacedId]
  /// ("gpt-5.6-mini"), any other id as it is. A base URL never holds `#`
  /// ([parseBaseUrl] refuses one).
  static String shownModelId(String id) {
    final hash = id.indexOf('#');
    return hash > 0 && id.substring(0, hash).contains('://') ? id.substring(hash + 1) : id;
  }

  /// The [id] to save an OpenAI-compatible [modelId] at [baseUrl] under:
  /// [modelId] itself while no other model uses it ([taken]), else
  /// [namespacedId]. A plain id holo builds in later moves to it too
  /// ([CustomModelStore.moveTakenIds]).
  static String compatibleId(String baseUrl, String modelId, Set<String> taken) =>
      taken.contains(modelId) ? namespacedId(baseUrl, modelId) : modelId;

  /// The host requests go to ("api.groq.com"), for OpenAI-compatible models.
  String? get host => baseUrl == null ? null : Uri.tryParse(baseUrl!)?.host;

  static final _openRouterId = RegExp(r'^[\w.-]+/[\w.:-]+$');

  static const _chatCompletions = '/chat/completions';

  /// Reads the Base URL field of an OpenAI-compatible model: returns the
  /// normalized address (`https://host[:port]/path`, no trailing slash, a
  /// pasted `…/chat/completions` taken off) or the red sentence for it.
  /// Only https: holo never sends data or a key over a plain connection.
  static ({String? url, String? error}) parseBaseUrl(String raw) {
    const example = 'It should look like https://api.groq.com/openai/v1.';
    final v = raw.trim();
    if (v.isEmpty) return (url: null, error: 'Enter the base URL. $example');
    if (v.contains(RegExp(r'\s'))) {
      return (url: null, error: 'Addresses can’t contain spaces. Copy the base URL exactly.');
    }
    final uri = Uri.tryParse(v);
    if (uri == null || !uri.hasScheme || !v.contains('://')) {
      return (url: null, error: 'Start the address with https://. $example');
    }
    if (uri.scheme.toLowerCase() != 'https') {
      return (url: null, error: 'Use an https:// address. holo only sends your data over encrypted connections.');
    }
    if (uri.userInfo.isNotEmpty) {
      return (
        url: null,
        error: 'Don’t put a user name or password in the address. Paste the key under API key instead.',
      );
    }
    if (uri.host.isEmpty) return (url: null, error: 'That address has no host name. $example');
    if (uri.hasQuery || uri.hasFragment) {
      return (url: null, error: 'Leave out anything after ? or # in the address.');
    }
    var path = uri.path.replaceFirst(RegExp(r'/+$'), '');
    if (path.toLowerCase().endsWith(_chatCompletions)) {
      path = path.substring(0, path.length - _chatCompletions.length).replaceFirst(RegExp(r'/+$'), '');
    }
    final normalized = Uri(
      scheme: 'https',
      host: uri.host.toLowerCase(),
      port: uri.hasPort ? uri.port : null,
      path: path,
    ).toString();
    return (url: normalized, error: null);
  }

  /// The design's red sentence for a model id that can't be right for
  /// [provider], or null when it's fine. Checked on blur in the custom-model
  /// tray.
  static String? idError(String provider, String id) {
    final v = id.trim();
    if (provider == providerOpenAiCompatible) {
      if (v.isEmpty) return 'Enter the model ID.';
      if (v.contains(' ')) {
        return 'Model IDs can’t contain spaces. Copy the ID exactly from your provider’s model list.';
      }
      return null;
    }
    if (provider == providerOpenRouter) {
      if (v.isEmpty) return 'Enter the OpenRouter model ID.';
      if (v.contains(' ')) {
        return 'Model IDs can’t contain spaces. Copy the ID exactly from openrouter.ai/models.';
      }
      if (!_openRouterId.hasMatch(v)) {
        return 'OpenRouter IDs look like maker/model. Copy the ID exactly from openrouter.ai/models.';
      }
      return null;
    }
    if (v.isEmpty) return 'Enter the Bedrock model ID.';
    if (v.contains(' ')) {
      return 'Model IDs can’t contain spaces. Copy the ID exactly from the Bedrock console.';
    }
    return null;
  }

  AIModel toAIModel() => AIModel(id: id, displayName: displayName, provider: provider);

  /// The stored (and exported) form. Never holds a key.
  Map<String, dynamic> toJson() => {
        'id': id,
        if (modelId != id) 'model_id': modelId,
        'name': displayName,
        'input': inputPricePerMillion,
        'output': outputPricePerMillion,
        'provider': provider,
        'base_url': ?baseUrl,
        if (!priced) 'priced': false,
      };

  /// Null for an entry that can't be used: no id, or an OpenAI-compatible
  /// model without a valid https base URL (an edited or foreign file).
  static CustomModel? fromJson(Map<String, dynamic> json) {
    final id = (json['id'] as String?)?.trim();
    if (id == null || id.isEmpty) return null;
    final name = (json['name'] as String?)?.trim();
    final provider = json['provider'] as String?;
    final known = providers.contains(provider) ? provider! : providerBedrock;
    String? baseUrl;
    if (known == providerOpenAiCompatible) {
      final raw = json['base_url'];
      if (raw is! String) return null;
      baseUrl = parseBaseUrl(raw).url;
      if (baseUrl == null) return null;
    }
    final sent = (json['model_id'] as String?)?.trim();
    final modelId = known == providerOpenAiCompatible && sent != null && sent.isNotEmpty ? sent : id;
    return CustomModel(
      id: id,
      modelId: modelId,
      displayName: name == null || name.isEmpty ? modelId : name,
      inputPricePerMillion: (json['input'] as num?)?.toDouble() ?? 0,
      outputPricePerMillion: (json['output'] as num?)?.toDouble() ?? 0,
      provider: known,
      baseUrl: baseUrl,
      priced: known != providerOpenAiCompatible || json['priced'] != false,
    );
  }

  CustomModel copyWith({
    String? id,
    String? displayName,
    double? inputPricePerMillion,
    double? outputPricePerMillion,
    String? provider,
    String? baseUrl,
    bool? priced,
    String? modelId,
  }) {
    return CustomModel(
      id: id ?? this.id,
      modelId: modelId ?? _modelId,
      displayName: displayName ?? this.displayName,
      inputPricePerMillion: inputPricePerMillion ?? this.inputPricePerMillion,
      outputPricePerMillion: outputPricePerMillion ?? this.outputPricePerMillion,
      provider: provider ?? this.provider,
      baseUrl: baseUrl ?? this.baseUrl,
      priced: priced ?? this.priced,
    );
  }
}

/// In-memory registry of the user's custom models.
///
/// Held statically because cost lookups happen in static [ApiPricing] helpers
/// and in background managers that don't hold a Riverpod ref. Loaded once at
/// startup from `main()` and refreshed whenever the user edits the list.
class CustomModelStore {
  CustomModelStore._();

  static List<CustomModel> _models = const [];

  static List<CustomModel> get models => _models;

  /// Per-model (input, output) rates per 1M tokens, for [ApiPricing].
  /// Unpriced OpenAI-compatible models are left out (their cost is unknown).
  static Map<String, (double, double)> get pricing => {
        for (final m in _models)
          if (m.priced) m.id: (m.inputPricePerMillion, m.outputPricePerMillion),
      };

  /// Who runs [model] and charges for it, as a reader sees it: the host of
  /// an OpenAI-compatible custom model ("api.groq.com"), else its provider
  /// ("Google Gemini"). "OpenAI-compatible" names a kind of model, not who
  /// charges.
  static String serviceLabel(AIModel model) =>
      (model.provider == CustomModel.providerOpenAiCompatible ? byId(model.id)?.host : null) ?? model.providerLabel;

  /// Provider id of a custom model, or null when [id] isn't one.
  static String? providerOf(String id) => byId(id)?.provider;

  /// The custom model saved under [id], or null.
  static CustomModel? byId(String id) {
    for (final m in _models) {
      if (m.id == id) return m;
    }
    return null;
  }

  /// Reads the saved list. A model whose plain id holo has built in since it
  /// was saved ([moveTakenIds]) first gets its own id, together with the
  /// picks on it, so a pick remapped to the new built-in never lands on the
  /// user's address. Call it before anything remaps a saved pick, with the
  /// model catalog already read. A saved value that isn't a list counts as no
  /// models and stays as it is.
  static Future<List<CustomModel>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.get(PrefKeys.customModels);
    var saved = value is List ? value.whereType<String>().toList() : null;
    if (saved != null) {
      final (:entries, :moved) = moveTakenIds(saved);
      if (moved.isNotEmpty) {
        // The list last: if holo is closed in between, the next load finds
        // the plain id still there and moves the picks that are left.
        for (final key in PrefKeys.textModelPicks) {
          final movedTo = moved[prefs.getString(key)];
          if (movedTo != null) await prefs.setString(key, movedTo);
        }
        await prefs.setStringList(PrefKeys.customModels, entries);
        saved = entries;
      }
    }
    _models = _decode(saved);
    return _models;
  }

  /// [load] for the start of the app, which must open whatever is saved: a
  /// list that can't be used means no custom models. A [PlatformException]
  /// (storage not ready yet) is thrown on, for the caller to try again.
  static Future<void> loadAtStart() async {
    try {
      await load();
    } on PlatformException {
      rethrow;
    } catch (e) {
      debugPrint('Custom models not read at start: ${e.runtimeType}');
      _models = const [];
    }
  }

  /// The saved custom models [raw] with every OpenAI-compatible one whose
  /// plain id is now a built-in's under its [CustomModel.namespacedId], and
  /// which ids moved (old id → new id). Any other entry stays as it is.
  static ({List<String> entries, Map<String, String> moved}) moveTakenIds(List<String> raw) {
    final builtIn = AppConstants.builtInModelIds;
    final models = [for (final entry in raw) _decodeEntry(entry)];
    final ids = {for (final m in models) ?m?.id};
    final entries = <String>[];
    final moved = <String, String>{};
    for (final (i, m) in models.indexed) {
      if (m == null || !m.isOpenAiCompatible || !builtIn.contains(m.id)) {
        entries.add(raw[i]);
        continue;
      }
      final id = CustomModel.namespacedId(m.baseUrl!, m.modelId);
      // The first model under an id is the one its picks ran on ([byId]).
      moved.putIfAbsent(m.id, () => id);
      // Listed once, also when it was already added under its own id.
      if (ids.add(id)) entries.add(jsonEncode(m.copyWith(id: id, modelId: m.modelId).toJson()));
    }
    return (entries: entries, moved: moved);
  }

  static Future<void> save(List<CustomModel> models) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      PrefKeys.customModels,
      models.map((m) => jsonEncode(m.toJson())).toList(),
    );
    _models = List.unmodifiable(models);
  }

  /// Test hook: set the registry without touching prefs.
  static void setForTest(List<CustomModel> models) => _models = List.unmodifiable(models);

  static List<CustomModel> _decode(List<String>? raw) {
    if (raw == null) return const [];
    return List.unmodifiable([for (final entry in raw) ?_decodeEntry(entry)]);
  }

  static CustomModel? _decodeEntry(String entry) {
    try {
      final decoded = jsonDecode(entry);
      return decoded is Map<String, dynamic> ? CustomModel.fromJson(decoded) : null;
    } catch (_) {
      // Skip malformed entries rather than losing the whole list.
      return null;
    }
  }
}

/// The API keys of OpenAI-compatible custom models, one per base URL: models
/// at the same address share it, and it is only ever sent to that address.
///
/// Held encrypted in secure storage as one JSON map {base URL: key} under
/// [storageKey], like the provider keys, so it is never in a backup or a
/// settings export (those only copy plain prefs). Static, like
/// [CustomModelStore], because the AI services and background managers that
/// route a request hold no Riverpod ref. Loaded with the custom models at
/// startup and on every settings load.
class CustomModelKeys {
  CustomModelKeys._();

  static const storageKey = 'openai_compatible_api_keys';

  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  static Map<String, String> _keys = const {};

  /// The key saved for [baseUrl], or null.
  static String? keyFor(String? baseUrl) {
    if (baseUrl == null) return null;
    final k = _keys[baseUrl];
    return k == null || k.trim().isEmpty ? null : k;
  }

  /// The key the OpenAI-compatible custom model [modelId] sends, or null
  /// (not such a model, or its key is missing, e.g. after a restore).
  static String? keyForModel(String modelId) {
    final m = CustomModelStore.byId(modelId);
    return m == null || !m.isOpenAiCompatible ? null : keyFor(m.baseUrl);
  }

  static Future<void> load() async {
    try {
      loadFrom(await _storage.read(key: storageKey));
    } catch (_) {
      // Unreadable: keep what is in memory rather than forgetting every key.
    }
  }

  /// Sets the keys from [raw], the JSON saved under [storageKey], already
  /// read (the settings load reads all of secure storage at once).
  static void loadFrom(String? raw) {
    try {
      final decoded = raw == null ? null : jsonDecode(raw);
      _keys = decoded is Map
          ? Map.unmodifiable({
              for (final e in decoded.entries)
                if (e.key is String && e.value is String) e.key as String: e.value as String,
            })
          : const {};
    } catch (_) {
      // Unreadable: keep what is in memory rather than forgetting every key.
    }
  }

  /// Saves (or replaces) the key for [baseUrl].
  static Future<void> save(String baseUrl, String key) async {
    await _write({..._keys, baseUrl: key.trim()});
  }

  /// Deletes the keys of base URLs no OpenAI-compatible model in [models]
  /// uses any more (the last model at an address was deleted or moved).
  static Future<void> prune(Iterable<CustomModel> models) async {
    final used = {for (final m in models) if (m.isOpenAiCompatible && m.baseUrl != null) m.baseUrl!};
    if (_keys.keys.every(used.contains)) return;
    final kept = {for (final e in _keys.entries) if (used.contains(e.key)) e.key: e.value};
    try {
      await _write(kept);
    } catch (_) {
      // Storage unavailable: at least forget them in memory, so no model
      // can send them this run.
      _keys = Map.unmodifiable(kept);
    }
  }

  static Future<void> _write(Map<String, String> keys) async {
    if (keys.isEmpty) {
      await _storage.delete(key: storageKey);
    } else {
      await _storage.write(key: storageKey, value: jsonEncode(keys));
    }
    _keys = Map.unmodifiable(keys);
  }

  /// Test hook: set the keys without touching secure storage.
  @visibleForTesting
  static void setForTest(Map<String, String> keys) => _keys = Map.unmodifiable(keys);

  /// Test hook: what is in memory now.
  @visibleForTesting
  static Map<String, String> get all => _keys;
}
