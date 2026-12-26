import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/provider_registry.dart';
import '../../../core/config/custom_models.dart';
import '../../../core/services/key_health.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/model_end.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/widgets/creature.dart';
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/rich_select.dart';
import '../providers/custom_models_provider.dart';
import '../services/model_pick.dart';
import 'add_key.dart';

/// Group headings in menu order (short provider names, shown upper-case):
/// text menus show OpenAI · Anthropic ·
/// Gemini · OpenRouter · Bedrock · Custom models, speech menus OpenAI · Gemini · Meta · Deepgram
/// (one order serves both).
const List<String> kModelGroups = ['OpenAI', 'Anthropic', 'Gemini', 'OpenRouter', 'Bedrock', 'Meta', 'Deepgram', 'Custom models'];

/// The phone's own models' group ([ApiProvider.local]'s label), first in the
/// Transcription and Tagging menus where the phone can run them (1.1.8).
const String kPhoneModelGroup = 'This phone';

/// Group order of the speech-to-text menu: the phone's models first where
/// they're listed, then Gemini (the default since 1.1.2; OpenAI's
/// transcription models end in Feb 2027).
const List<String> kSpeechModelGroups = [kPhoneModelGroup, 'Gemini', 'OpenAI', 'Meta', 'Deepgram', 'Custom models'];

/// Group order of the Tagging menu: the phone's model first where it's
/// listed, then [kModelGroups].
const List<String> kTagModelGroups = [kPhoneModelGroup, ...kModelGroups];

/// A model's line under its name in a menu: its strength ("Fastest · great
/// for tags"), led by "Needs a key" when its provider has no saved key (the
/// row is then greyed and can't be picked: [RichSelectItem.needsKey]) and by
/// the model's notice ("Ends Feb 2027", then "Ended Feb 2027").
String modelSubLine(AIModel m, {bool needsKey = false}) =>
    [if (needsKey) 'Needs a key', ?modelNotice(m), m.strengthLabel].join(' · ');

/// Screen readers' name for the Add key button of [m]'s greyed row: "Add an
/// Anthropic key for Claude Opus 5.5" (an OpenAI-compatible model: its
/// address's host).
String addKeySemanticLabel(AIModel m) {
  final provider = m.apiProvider.perModelKey ? CustomModelStore.serviceLabel(m) : m.apiProvider.longLabel;
  return 'Add ${RegExp('^[AEIOU]').hasMatch(provider) ? 'an' : 'a'} $provider key for ${m.displayName}';
}

/// The providers with no saved key, for [modelSelectItems]' `needsKey`
/// (empty while settings load, so nothing flashes "Needs a key").
/// OpenAI-compatible models have a key each: see [modelNeedsKey].
Set<ApiProvider> keylessProviders(WidgetRef ref) => {
  for (final p in ApiProvider.keyed)
    if (!ref.watch(hasKeyProvider(p))) p,
};

/// Whether [m] still needs a key: its provider is in [keyless], or, for an
/// OpenAI-compatible custom model, no key is saved for its address (e.g.
/// after a restore, which never brings keys back).
bool modelNeedsKey(AIModel m, Set<ApiProvider> keyless) {
  // The phone's models need no key (ask needsKey).
  if (!m.apiProvider.needsKey) return false;
  return m.apiProvider.perModelKey ? CustomModelKeys.keyForModel(m.id) == null : keyless.contains(m.apiProvider);
}

/// Menu items for [models]: grouped by provider in [groups] order (default [kModelGroups]; custom =
/// not a built-in id), each with its creature, strength line and
/// cost per hour. Order inside a group is kept. Every model with a known rate
/// gets a hold-for-price ([modelPrice]); [estimate] adds the caller's sentence
/// (from D3's ApiPricing estimators, via [aboutCostSentence]). [needsKey]
/// marks models whose provider has no key ([modelSubLine]; greyed, not
/// pickable: [RichSelectItem.needsKey]); custom models count through their
/// provider's key (Bedrock, OpenRouter) or, OpenAI-compatible, their own.
/// [enabled] false greys a model out so it can't be picked (a phone model
/// that isn't downloaded); a speech model its provider has ended is always
/// greyed out. The phone's models (any `this-phone#…` menu id
/// too) go in [kPhoneModelGroup].
List<RichSelectItem<AIModel>> modelSelectItems(
  List<AIModel> models, {
  String? Function(AIModel model)? estimate,
  bool Function(AIModel model)? needsKey,
  bool Function(AIModel model)? enabled,
  List<String> groups = kModelGroups,
}) {
  final builtIn = {
    for (final m in AppConstants.availableModels) m.id,
    for (final m in AppConstants.transcriptionModels) m.id,
    for (final m in AppConstants.phoneModels) m.id,
  };
  String groupOf(AIModel m) => builtIn.contains(AppConstants.menuBaseId(m.id))
      ? (ApiProvider.fromId(m.provider)?.label ?? m.providerLabel)
      : 'Custom models';
  int rank(String g) {
    final i = groups.indexOf(g);
    return i < 0 ? groups.length : i;
  }

  final indexed = [for (var i = 0; i < models.length; i++) (i, models[i])];
  indexed.sort((a, b) {
    final r = rank(groupOf(a.$2)).compareTo(rank(groupOf(b.$2)));
    return r != 0 ? r : a.$1.compareTo(b.$1);
  });
  // An ended model can't run, so a key wouldn't help it either.
  bool lacksKey(AIModel m) => !speechModelEnded(m.id) && (needsKey?.call(m) ?? false);
  return [
    for (final (_, m) in indexed)
      RichSelectItem<AIModel>(
        value: m,
        label: m.displayName,
        sub: modelSubLine(m, needsKey: lacksKey(m)),
        needsKey: lacksKey(m),
        addKeyLabel: lacksKey(m) ? addKeySemanticLabel(m) : null,
        meta: switch (ApiPricing.formatCostPerHour(AppConstants.menuBaseId(m.id))) {
          '' => null,
          final s => s,
        },
        group: groupOf(m),
        enabled: !speechModelEnded(m.id) && (enabled?.call(m) ?? true),
        price: modelPrice(m, estimate: estimate?.call(m)),
        leading: (context, slot) => Creature.model(
          m,
          size: slot == RichSelectSlot.menu ? 36 : 32,
          motion: switch (slot) {
            RichSelectSlot.menu => CreatureMotion.idle,
            RichSelectSlot.picked => CreatureMotion.hop,
            RichSelectSlot.field => CreatureMotion.still,
          },
        ),
      ),
  ];
}

/// [m]'s rates from [ApiPricing] (per audio minute for speech-to-text, per 1M
/// tokens otherwise, custom models included), with its short provider name
/// ("OpenAI", "Gemini", "OpenRouter", "Bedrock", "Meta" — as the design's
/// bubble line 1); null when the id has no known rate. Speech-to-text without
/// an [estimate] gets the hour figure: "About $0.36 for an hour of audio".
/// Built-in OpenRouter models add "Price set by OpenRouter", custom models
/// "Price you entered".
RichSelectPrice? modelPrice(AIModel m, {String? estimate}) {
  final provider = ApiProvider.fromId(m.provider)?.label ?? m.providerLabel;
  // A custom model's rates are the ones the user typed in the tray.
  final custom = CustomModelStore.byId(m.id);
  final note = custom != null && !isNowBuiltIn(custom)
      ? 'Price you entered'
      : m.provider == ApiProvider.openrouter.id
          ? 'Price set by OpenRouter'
          : null;
  final perMinute = ApiPricing.transcriptionPricing[AppConstants.menuBaseId(m.id)];
  if (perMinute != null) {
    return RichSelectPrice.perMinute(
      perMinute,
      provider: provider,
      estimate: estimate ??
          (perMinute == 0 ? 'Free: runs on this phone' : aboutCostSentence(perMinute * 60, 'for an hour of audio')),
      note: note,
    );
  }
  final rates = ApiPricing.chatRates(m.id);
  if (rates == null) return null;
  return RichSelectPrice.tokens(input: rates.$1, output: rates.$2, provider: provider, estimate: estimate, note: note);
}

/// The model in [models] with [value]'s id, or null (shown blank) when it is
/// missing — e.g. a custom model that was deleted.
AIModel? matchModel(List<AIModel> models, AIModel? value) {
  if (value == null) return null;
  for (final m in models) {
    if (m.id == value.id) return m;
  }
  return null;
}

/// A [RichSelect] of models. Reads [allModelsProvider] (built-in + custom)
/// unless [models] is given (e.g. `AppConstants.transcriptionModels`).
/// Compares by id; a [value] that is not in the list shows [placeholder].
/// Models whose provider has no saved key say "Needs a key", are greyed and
/// can't be picked; their Add key opens that provider's key tray.
class ModelSelect extends ConsumerWidget {
  const ModelSelect({
    super.key,
    required this.value,
    required this.onChanged,
    this.onChangedAsync,
    this.models,
    this.title,
    this.semanticLabel,
    this.placeholder = 'Choose a model',
    this.priceEstimate,
    this.groups = kModelGroups,
    this.enabled,
  });

  final AIModel? value;
  final ValueChanged<AIModel>? onChanged;

  /// In place of [onChanged] when a pick can be refused ([pickJobModel]'s
  /// "Switch to Both?"): completes with whether it was saved; false shows
  /// [value] again ([RichSelect.onChangedAsync]).
  final Future<bool> Function(AIModel model)? onChangedAsync;
  final List<AIModel>? models;
  final String? title;
  final String? semanticLabel;
  final String placeholder;

  /// Optional estimate sentence per model for the hold-for-price bubble,
  /// e.g. `(m) => aboutCostSentence(ApiPricing.estimateSummaryCost(...).costUsd, 'for this recording')`.
  final String? Function(AIModel model)? priceEstimate;

  /// Group order of the menu ([kSpeechModelGroups] for speech to text).
  final List<String> groups;

  /// False for a model that can't be picked now (greyed out in the menu).
  final bool Function(AIModel model)? enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<AIModel> list = models ?? ref.watch(allModelsProvider);
    final keyless = keylessProviders(ref);
    return RichSelect<AIModel>(
      items: modelSelectItems(list,
          estimate: priceEstimate, needsKey: (m) => modelNeedsKey(m, keyless), enabled: enabled, groups: groups),
      value: matchModel(list, value),
      onChanged: onChanged,
      onChangedAsync: onChangedAsync,
      title: title,
      semanticLabel: semanticLabel ?? title,
      placeholder: placeholder,
      onAddKey: (m) => openAddKey(context, m, origin: context),
    );
  }
}

/// The toast after a model menu pick, the same everywhere a default model is
/// saved: "Model saved" · "Gemini 3.5 Transcribe · Gemini".
void showModelSavedToast(BuildContext context, AIModel m) =>
    showHoloToast(context, 'Model saved', kind: ToastKind.success, sub: '${m.displayName} · ${m.providerLabel}');

/// The Transcription model menu of Settings › Models & defaults (the same
/// items, groups, greyed keyless rows and Add key), opened from any control
/// at [anchor] (its GLOBAL rect): "Any known speakers?"'s Change model (D3
/// notes 17–19). A pick goes through [pickJobModel] like the Settings row
/// (on this phone only, a cloud pick first asks "Switch to Both?"); completes with the new model, or
/// null when dismissed, unchanged, cancelled or sent to Add key. Only cloud models are
/// listed: a model on the phone would change where AI runs (D3 note 19).
Future<AIModel?> showTranscriptionModelMenu(
  BuildContext context,
  WidgetRef ref, {
  required Rect anchor,
  required String current,
  String? note,
}) async {
  final models = [
    for (final m in AppConstants.transcriptionModels)
      if (ProviderRegistry.speechProviderOf(m.id) != null) m,
  ];
  final keyless = {
    for (final p in ApiProvider.keyed)
      if (!ref.read(hasKeyProvider(p))) p,
  };
  final picked = await showRichSelectMenu<AIModel>(
    context,
    anchor: anchor,
    items: modelSelectItems(models, needsKey: (m) => modelNeedsKey(m, keyless), groups: kSpeechModelGroups),
    value: matchModel(models, AIModel(id: current, displayName: '', provider: '')),
    title: 'Transcription model',
    semanticLabel: 'Transcription model',
    note: note,
    onAddKey: (m) => openAddKey(context, m, origin: context),
  );
  if (picked == null || picked.id == current || !context.mounted) return null;
  if (!await pickJobModel(context, ref, job: ModelJob.speech, modelId: picked.id)) return null;
  return picked;
}
