import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:vesper/core/config/pref_keys.dart';
import 'package:vesper/core/utils/constants.dart';

/// A model the user added themselves by pasting its ID: an AWS Bedrock model
/// ID or an OpenRouter `maker/model` ID. The user supplies the per-1M-token
/// rates so cost tracking keeps working for them.
class CustomModel {
  final String id;
  final String displayName;
  final double inputPricePerMillion;
  final double outputPricePerMillion;

  /// `'bedrock'` (default; entries saved before OpenRouter existed carry no
  /// provider) or `'openrouter'`.
  final String provider;

  const CustomModel({
    required this.id,
    required this.displayName,
    required this.inputPricePerMillion,
    required this.outputPricePerMillion,
    this.provider = providerBedrock,
  });

  static const providerBedrock = 'bedrock';
  static const providerOpenRouter = 'openrouter';

  /// Providers a custom model can belong to, in the tray's order.
  static const providers = [providerBedrock, providerOpenRouter];

  static final _openRouterId = RegExp(r'^[\w.-]+/[\w.:-]+$');

  /// The design's red sentence for a model id that can't be right for
  /// [provider], or null when it's fine. Checked on blur in the custom-model
  /// tray.
  static String? idError(String provider, String id) {
    final v = id.trim();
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

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': displayName,
        'input': inputPricePerMillion,
        'output': outputPricePerMillion,
        'provider': provider,
      };

  static CustomModel? fromJson(Map<String, dynamic> json) {
    final id = (json['id'] as String?)?.trim();
    if (id == null || id.isEmpty) return null;
    final name = (json['name'] as String?)?.trim();
    final provider = json['provider'] as String?;
    return CustomModel(
      id: id,
      displayName: name == null || name.isEmpty ? id : name,
      inputPricePerMillion: (json['input'] as num?)?.toDouble() ?? 0,
      outputPricePerMillion: (json['output'] as num?)?.toDouble() ?? 0,
      provider: providers.contains(provider) ? provider! : providerBedrock,
    );
  }

  CustomModel copyWith({
    String? id,
    String? displayName,
    double? inputPricePerMillion,
    double? outputPricePerMillion,
    String? provider,
  }) {
    return CustomModel(
      id: id ?? this.id,
      displayName: displayName ?? this.displayName,
      inputPricePerMillion: inputPricePerMillion ?? this.inputPricePerMillion,
      outputPricePerMillion: outputPricePerMillion ?? this.outputPricePerMillion,
      provider: provider ?? this.provider,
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
  static Map<String, (double, double)> get pricing => {
        for (final m in _models)
          m.id: (m.inputPricePerMillion, m.outputPricePerMillion),
      };

  /// Provider id of a custom model, or null when [id] isn't one.
  static String? providerOf(String id) {
    for (final m in _models) {
      if (m.id == id) return m.provider;
    }
    return null;
  }

  static Future<List<CustomModel>> load() async {
    final prefs = await SharedPreferences.getInstance();
    _models = _decode(prefs.getStringList(PrefKeys.customModels));
    return _models;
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
    final result = <CustomModel>[];
    for (final entry in raw) {
      try {
        final decoded = jsonDecode(entry);
        if (decoded is! Map<String, dynamic>) continue;
        final model = CustomModel.fromJson(decoded);
        if (model != null) result.add(model);
      } catch (_) {
        // Skip malformed entries rather than losing the whole list.
      }
    }
    return List.unmodifiable(result);
  }
}
