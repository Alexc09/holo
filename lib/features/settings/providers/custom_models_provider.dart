import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/custom_models.dart';
import '../../../core/utils/constants.dart';

/// The user's custom models (Bedrock, OpenRouter, OpenAI-compatible).
///
/// Seeded synchronously from [CustomModelStore], which `main()` loads before
/// the app starts, so the model dropdowns never have to await.
class CustomModelsNotifier extends Notifier<List<CustomModel>> {
  @override
  List<CustomModel> build() => CustomModelStore.models;

  /// Saves the list, then drops the key of any address no OpenAI-compatible
  /// model uses any more (the last model there was deleted or moved).
  Future<void> _persist(List<CustomModel> models) async {
    await CustomModelStore.save(models);
    await CustomModelKeys.prune(models);
    state = CustomModelStore.models;
  }

  /// Saves [key] for [baseUrl] (an OpenAI-compatible model's address), then
  /// rebuilds the menus' "Needs a key" lines. Call before saving the model.
  Future<void> saveKey(String baseUrl, String key) async {
    await CustomModelKeys.save(baseUrl, key);
    state = [...CustomModelStore.models];
  }

  /// Adds a model, or replaces the existing entry with the same id.
  Future<void> upsert(CustomModel model) async {
    final updated = [...state];
    final index = updated.indexWhere((m) => m.id == model.id);
    if (index >= 0) {
      updated[index] = model;
    } else {
      updated.add(model);
    }
    await _persist(updated);
  }

  /// Replaces the model previously stored under [originalId]. Handles the case
  /// where the user edited the model ID itself.
  Future<void> replace(String originalId, CustomModel model) async {
    final updated = [...state];
    final index = updated.indexWhere((m) => m.id == originalId);
    if (index >= 0) {
      updated[index] = model;
      // Drop any other entry that now collides with the new id.
      updated.removeWhere((m) => m.id == model.id && updated.indexOf(m) != index);
      await _persist(updated);
    } else {
      await upsert(model);
    }
  }

  Future<void> remove(String id) async {
    await _persist(state.where((m) => m.id != id).toList());
  }
}

final customModelsProvider =
    NotifierProvider<CustomModelsNotifier, List<CustomModel>>(
  CustomModelsNotifier.new,
);

/// Built-in models plus the user's custom ones — the single list every model
/// picker should render. A Bedrock or OpenRouter model the user added before
/// holo built it in ([isNowBuiltIn]) is listed once, as the built-in; the
/// saved entry stays on the Custom models page.
final allModelsProvider = Provider<List<AIModel>>((ref) {
  final custom = ref.watch(customModelsProvider);
  return [
    ...AppConstants.availableModels,
    // Custom models always get the neutral chip badge (ModelCreature.blob),
    // never a creature guessed from the id ("…llama-4-maverick" → fox; Q3).
    for (final m in custom.where((m) => !isNowBuiltIn(m)))
      AIModel(
        id: m.id,
        displayName: m.displayName,
        provider: m.provider,
        creature: ModelCreature.blob,
        // "Your model at api.groq.com": the address is what tells two apart.
        strength: m.isOpenAiCompatible && m.host != null ? 'Your model at ${m.host}' : null,
      ),
  ];
});

/// Whether holo has since built in the model [custom] names: same id,
/// provider and key, at holo's own price. Never an OpenAI-compatible one: it
/// runs at the user's address.
bool isNowBuiltIn(CustomModel custom) =>
    !custom.isOpenAiCompatible && AppConstants.availableModels.any((m) => m.id == custom.id);

/// Resolves a stored model id to an [AIModel], falling back to [fallbackId]
/// and finally to the first available model.
AIModel resolveModel(List<AIModel> models, String? id, String fallbackId) {
  return models.firstWhere(
    (m) => m.id == id,
    orElse: () => models.firstWhere(
      (m) => m.id == fallbackId,
      orElse: () => models.first,
    ),
  );
}
