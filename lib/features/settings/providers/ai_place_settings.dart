// Settings' side of Where AI runs (1.1.8). features/local_ai must not import
// features/settings (test/architecture_layering_test.dart), so the app hands
// it these: main.dart adds [aiPlaceSettingsOverrides] to its ProviderScope
// (a test that needs Settings to move with the place adds them too).
// - SettingsAiModelPicks: the speech and tag picks go through
//   SettingsNotifier, so Settings' screens show the move at once.
// - The key check behind cloudAiLockProvider: a summary or chat model has
//   its key.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/custom_models.dart' show CustomModelKeys;
import '../../../core/services/key_health.dart';
import '../../../core/utils/constants.dart';
import '../../local_ai/providers/ai_place.dart';
import 'custom_models_provider.dart';
import 'settings_provider.dart';

class SettingsAiModelPicks implements AiModelPicks {
  SettingsAiModelPicks(this._ref);

  final Ref _ref;

  @override
  Future<({String? speech, String? tags})> read() async {
    final s = await _ref.read(settingsProvider.future);
    return (speech: s.defaultTranscriptionModel, tags: s.defaultTagModel);
  }

  @override
  Future<void> setSpeech(ApiProvider provider, String modelId) async {
    final n = _ref.read(settingsProvider.notifier);
    await n.setVoiceProvider(provider);
    await n.setTranscriptionModel(modelId);
  }

  @override
  Future<void> setTags(String modelId) => _ref.read(settingsProvider.notifier).saveTagModel(modelId);
}

/// A summary or a chat model has its key; null until Settings has loaded.
bool? _cloudKeyReady(Ref ref) {
  final s = ref.watch(settingsProvider).valueOrNull;
  if (s == null) return null;
  ref.watch(customModelsProvider); // a saved custom key comes with a saved model
  final models = ref.watch(allModelsProvider);
  bool hasKeyFor(String id, String fallback) {
    final m = resolveModel(models, id, fallback);
    return m.apiProvider.perModelKey
        ? CustomModelKeys.keyForModel(m.id) != null
        : ref.watch(hasKeyProvider(m.apiProvider));
  }

  return hasKeyFor(s.defaultSummaryModel, AppConstants.defaultSummaryModel) ||
      hasKeyFor(s.defaultChatModel, AppConstants.defaultChatModel);
}

/// Settings' answers for Where AI runs (main.dart's ProviderScope).
final List<Override> aiPlaceSettingsOverrides = [
  aiModelPicksProvider.overrideWith(SettingsAiModelPicks.new),
  cloudKeyReadyProvider.overrideWith(_cloudKeyReady),
];
