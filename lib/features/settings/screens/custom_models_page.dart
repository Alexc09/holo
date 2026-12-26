// Settings › Custom models: the Bedrock, OpenRouter and OpenAI-compatible models the user
// added, with edit and delete, and "Add custom model" (2-step tray). Defaults are always
// repointed BEFORE a model goes away, so no picker ever points at a missing model.
// An OpenAI-compatible model's key is saved per base URL (CustomModelKeys); deleting the
// last model at an address deletes its key, and Undo puts it back.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/openrouter_client.dart';
import '../../../core/config/api_provider.dart';
import '../../../core/config/custom_models.dart';
import '../../../core/config/pref_keys.dart';
import '../../../core/router/holo_routes.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/widgets/confirm_dialog.dart';
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../chat/services/chat_service.dart';
import '../providers/custom_models_provider.dart';
import '../providers/settings_provider.dart';
import '../widgets/custom_model_tray.dart';
import '../widgets/settings_kit.dart';
import 'settings_screen.dart';

/// Which defaults point at a model id.
enum DefaultSlot { chat, summary, tag }

/// The default slots in [s] that use [id].
Set<DefaultSlot> slotsUsing(SettingsState s, String id) => {
      if (s.defaultChatModel == id) DefaultSlot.chat,
      if (s.defaultSummaryModel == id) DefaultSlot.summary,
      if (s.defaultTagModel == id) DefaultSlot.tag,
    };

/// Points [slots] at [id]. When [id] is null (its custom model was deleted),
/// at [provider]'s own default model, so the default stays on the provider
/// the user has a key for (Bedrock: Claude Haiku 5.5, OpenRouter: DeepSeek
/// V4.1 Flash); the global default only without a [provider].
Future<void> setSlots(SettingsNotifier n, Set<DefaultSlot> slots, String? id, {ApiProvider? provider}) async {
  final text = provider == null ? null : AppConstants.defaultTextModelFor(provider);
  final tag = provider == null ? null : AppConstants.defaultTagModelFor(provider);
  for (final slot in slots) {
    switch (slot) {
      case DefaultSlot.chat:
        await n.saveModel(PrefKeys.defaultChatModel, id ?? text ?? AppConstants.defaultChatModel);
      case DefaultSlot.summary:
        await n.saveModel(PrefKeys.defaultSummaryModel, id ?? text ?? AppConstants.defaultSummaryModel);
      case DefaultSlot.tag:
        await n.saveTagModel(id ?? tag ?? AppConstants.defaultTagModel);
    }
  }
}

class CustomModelsPage extends ConsumerWidget {
  const CustomModelsPage({super.key});

  Future<void> _edit(BuildContext context, WidgetRef ref, CustomModel? existing, BuildContext origin) async {
    final custom = ref.read(customModelsProvider);
    final result = await openCustomModelTray(
      context,
      initial: existing,
      origin: origin,
      customIds: {for (final m in custom) m.id},
      builtInIds: {for (final m in AppConstants.availableModels) m.id},
      customModels: custom,
      check: (m) async => ChatService().checkModel(
        m.id,
        ApiProvider.fromId(m.provider) ?? ApiProvider.bedrock,
        await loadProviderKeys(),
      ),
      lookupPrices: OpenRouterClient(apiKey: '').fetchModelPricing,
      testConnection: ChatService().testCompatible,
      saveKey: ref.read(customModelsProvider.notifier).saveKey,
    );
    if (result == null) return;
    final models = ref.read(customModelsProvider.notifier);
    final settings = ref.read(settingsProvider.notifier);
    if (existing == null || existing.id == result.id) {
      await models.upsert(result);
    } else {
      // The id changed: add the new entry, move any default onto it, and only
      // then drop the old one.
      await models.upsert(result);
      final s = await ref.read(settingsProvider.future);
      await setSlots(settings, slotsUsing(s, existing.id), result.id);
      await models.remove(existing.id);
    }
    if (context.mounted) {
      showHoloToast(context, 'Saved “${result.displayName}”', kind: ToastKind.success, sub: 'Custom model · ${customProviderLabel(result.provider)}');
    }
  }

  Future<void> _delete(BuildContext context, WidgetRef ref, CustomModel m) async {
    final custom = ref.read(customModelsProvider);
    // The last model at its address takes the key with it.
    final lastAtAddress = m.isOpenAiCompatible &&
        !custom.any((o) => o.id != m.id && o.isOpenAiCompatible && o.baseUrl == m.baseUrl);
    final key = lastAtAddress ? CustomModelKeys.keyFor(m.baseUrl) : null;
    // Its id stays in the pickers as the built-in, and so do defaults on it.
    final isBuiltIn = isNowBuiltIn(m);
    final ok = await showConfirmDialog(
      context,
      title: 'Delete “${m.displayName}”?',
      message: '${isBuiltIn ? '' : 'It will disappear from every model picker. '}Past costs stay in API usage.'
          '${key != null ? ' Its key is deleted from this phone.' : ''}',
      confirmLabel: 'Delete',
      destructive: true,
      icon: HoloIcons.trash,
    );
    if (!ok) return;
    final models = ref.read(customModelsProvider.notifier);
    final settings = ref.read(settingsProvider.notifier);
    final s = await ref.read(settingsProvider.future);
    final moved = isBuiltIn ? const <DefaultSlot>{} : slotsUsing(s, m.id);
    // Repoint first (to the same provider's default model), then remove.
    await setSlots(settings, moved, null, provider: ApiProvider.fromId(m.provider));
    await models.remove(m.id);
    if (!context.mounted) return;
    showHoloToast(
      context,
      'Deleted “${m.displayName}”',
      kind: ToastKind.delete,
      sub: 'Custom model',
      undo: () async {
        if (key != null) await models.saveKey(m.baseUrl!, key);
        await models.upsert(m);
        await setSlots(settings, moved, m.id);
      },
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = context.holo;
    final custom = ref.watch(customModelsProvider);
    return SettingsSubPageScaffold(
      page: SettingsPage.custom,
      children: [
        // 16 dp above the panel, as on API keys.
        const SheetSub(
          'Add any Bedrock or OpenRouter model by its ID, or a model at any OpenAI-compatible address. '
          'holo uses the prices to estimate and track costs.\n'
          'Custom models can be used for summaries, chat and tags, not for transcription.',
          bottom: HoloSpace.s4,
        ),
        SettingsPanel(
          bottom: HoloSpace.s4,
          padding: const EdgeInsets.all(HoloSpace.s4),
          child: custom.isEmpty
              ? const LegalText('No custom models yet.')
              : Column(
                  children: [
                    for (var i = 0; i < custom.length; i++)
                      Container(
                        decoration: BoxDecoration(
                          border: i == 0 ? null : Border(top: BorderSide(color: h.line)),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: HoloSpace.s3),
                        child: _CustomModelRow(
                          model: custom[i],
                          onEdit: (origin) => _edit(context, ref, custom[i], origin),
                          onDelete: () => _delete(context, ref, custom[i]),
                        ),
                      ),
                  ],
                ),
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Builder(
            builder: (origin) => HoloButton(
              label: 'Add custom model',
              icon: HoloIcons.plus,
              kind: HoloButtonKind.outline,
              onTap: () => _edit(context, ref, null, origin),
            ),
          ),
        ),
      ],
    );
  }
}

class _CustomModelRow extends StatelessWidget {
  const _CustomModelRow({required this.model, required this.onEdit, required this.onDelete});
  final CustomModel model;
  final ValueChanged<BuildContext> onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final small = h.textStyles.caption.copyWith(fontWeight: FontWeight.w400);
    // Money format: "$5.40", not "$5.4"; "$0.075" stays exact. An
    // OpenAI-compatible model names its address, and says "cost unknown"
    // when it has no prices.
    final price = [
      customProviderLabel(model.provider),
      ?model.host,
      if (model.priced)
        '${ApiPricing.formatRate(model.inputPricePerMillion)} in · '
            '${ApiPricing.formatRate(model.outputPricePerMillion)} out per 1M tokens'
      else
        'cost unknown',
    ].join(' · ');
    // Restored from a backup (keys never are), or the key was removed.
    final needsKey = model.isOpenAiCompatible && CustomModelKeys.keyFor(model.baseUrl) == null;
    final text = MergeSemantics(
      // `.od-field`: lines 2 apart.
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 2,
        children: [
          Text(
            model.displayName,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: h.textStyles.body.copyWith(fontWeight: FontWeight.w600),
          ),
          if (model.displayName != model.modelId)
            Semantics(
              label: model.modelId,
              child: ExcludeSemantics(
                child: Text(model.modelId, maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
              ),
            ),
          Text(price, style: small.copyWith(fontFeatures: HoloFonts.tabular)),
          if (needsKey)
            Text(
              'Needs a key · tap Edit to add it',
              style: small.copyWith(color: h.danger, fontWeight: FontWeight.w500),
            ),
        ],
      ),
    );
    final actions = [
      Builder(
        builder: (origin) => HoloIconButton(
          icon: HoloIcons.edit,
          semanticLabel: 'Edit ${model.displayName}',
          onTap: () => onEdit(origin),
        ),
      ),
      HoloIconButton(
        icon: HoloIcons.trash,
        semanticLabel: 'Delete ${model.displayName}',
        onTap: onDelete,
      ),
    ];
    // At very large text the actions move under the text, right-aligned, so
    // the name and id keep the full width (Q3 #14; as the API keys rows).
    if (largeText(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          text,
          Row(mainAxisAlignment: MainAxisAlignment.end, children: actions),
        ],
      );
    }
    return Row(
      children: [
        Expanded(child: text),
        const SizedBox(width: HoloSpace.s2),
        ...actions,
      ],
    );
  }
}
