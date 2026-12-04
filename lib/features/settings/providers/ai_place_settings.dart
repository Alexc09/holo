// Settings' side of Where AI runs (1.1.8). features/local_ai must not import
// features/settings (test/architecture_layering_test.dart), so the app hands
// it these: main.dart adds [aiPlaceSettingsOverrides] to its ProviderScope
// (a test that needs Settings to move with the place adds them too).
// - SettingsAiModelPicks: the speech and tag picks go through
//   SettingsNotifier, so Settings' screens show the move at once.
// - The key checks behind cloudAiLockProvider (the chat model has its key)
//   and summaryAiLockProvider (the summary model has its key).
// - Whether the Summaries and Speech to text picks are the phone's.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/custom_models.dart' show CustomModelKeys;
import '../../../core/config/pref_keys.dart';
import '../../../core/services/key_health.dart';
import '../../../core/utils/constants.dart';
import '../../local_ai/providers/ai_place.dart';
import '../../local_ai/services/local_ai.dart' show isLocalSummaryModel, isLocalTranscriptionModel;
import 'custom_models_provider.dart';
import 'settings_provider.dart';

class SettingsAiModelPicks implements AiModelPicks {
  SettingsAiModelPicks(this._ref);

  final Ref _ref;

  @override
  Future<({String? speech, String? tags, String? summary})> read() async {
    final s = await _ref.read(settingsProvider.future);
    return (speech: s.defaultTranscriptionModel, tags: s.defaultTagModel, summary: s.defaultSummaryModel);
  }

  @override
  Future<void> setSpeech(ApiProvider provider, String modelId) async {
    final n = _ref.read(settingsProvider.notifier);
    await n.setVoiceProvider(provider);
    await n.setTranscriptionModel(modelId);
  }

  @override
  Future<void> setTags(String modelId) => _ref.read(settingsProvider.notifier).saveTagModel(modelId);

  @override
  Future<void> setSummary(String modelId) =>
      _ref.read(settingsProvider.notifier).saveModel(PrefKeys.defaultSummaryModel, modelId);
}

/// Whether [id] (else [fallback]) has its key; null until Settings has
/// loaded.
bool? _hasKeyFor(Ref ref, String? Function(SettingsState s) pick, String fallback) {
  final s = ref.watch(settingsProvider).valueOrNull;
  if (s == null) return null;
  ref.watch(customModelsProvider); // a saved custom key comes with a saved model
  final m = resolveModel(ref.watch(allModelsProvider), pick(s), fallback);
  return m.apiProvider.perModelKey
      ? CustomModelKeys.keyForModel(m.id) != null
      : ref.watch(hasKeyProvider(m.apiProvider));
}

/// Chat and Ask: the chat model has its key. Only the chat pick counts (QA
/// 1.1.8 B1): a key for the summary model doesn't open chat, and a keyless
/// summary pick doesn't hide it.
bool? _chatKeyReady(Ref ref) => _hasKeyFor(ref, (s) => s.defaultChatModel, AppConstants.defaultChatModel);

/// Summaries: the summary model has its key; the phone summary model needs
/// none.
bool? _summaryKeyReady(Ref ref) {
  final pick = ref.watch(settingsProvider.select((s) => s.valueOrNull?.defaultSummaryModel));
  if (isLocalSummaryModel(pick)) return true;
  return _hasKeyFor(ref, (s) => s.defaultSummaryModel, AppConstants.defaultSummaryModel);
}

/// Null until Settings has loaded.
bool? _speechPickOnPhone(Ref ref) {
  final pick = ref.watch(settingsProvider.select((s) => s.valueOrNull?.defaultTranscriptionModel));
  return pick == null ? null : isLocalTranscriptionModel(pick);
}

bool _summaryOnPhone(Ref ref) =>
    isLocalSummaryModel(ref.watch(settingsProvider.select((s) => s.valueOrNull?.defaultSummaryModel)));

String? _tagModelPick(Ref ref) => ref.watch(settingsProvider.select((s) => s.valueOrNull?.defaultTagModel));

/// Settings' answers for Where AI runs (main.dart's ProviderScope).
final List<Override> aiPlaceSettingsOverrides = [
  aiModelPicksProvider.overrideWith(SettingsAiModelPicks.new),
  cloudKeyReadyProvider.overrideWith(_chatKeyReady),
  summaryKeyReadyProvider.overrideWith(_summaryKeyReady),
  summaryOnPhoneProvider.overrideWith(_summaryOnPhone),
  tagModelPickProvider.overrideWith(_tagModelPick),
  speechPickOnPhoneProvider.overrideWith(_speechPickOnPhone),
];
