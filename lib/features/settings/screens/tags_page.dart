// Settings › Tags: ALLOWED TAGS (chips with ×, "Add a tag"), the existing
// tags in your recordings (tap = allow, × = delete everywhere, the purge
// tool, D-S4), the AI-suggestion and auto-tag switches, and BULK re-tag.
// Removing an allowed tag only changes the list (with Undo).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_text.dart';
import '../../../core/database/app_database.dart';
import '../../../core/router/holo_routes.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/widgets/confirm_dialog.dart';
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/hairline_progress.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../home/providers/recordings_provider.dart';
import '../../local_ai/providers/ai_place.dart' show resolveTagModel;
import '../../local_ai/providers/local_notes.dart' show localNotesProvider;
import '../../local_ai/services/local_ai.dart' show isLocalTagModel;
import '../../transcription/providers/tag_provider.dart';
import '../../transcription/widgets/tag_chips.dart' show hasTagKey, tagWithoutKey;
import '../providers/custom_models_provider.dart';
import '../providers/retag_provider.dart';
import '../providers/settings_provider.dart';
import '../widgets/data_use_disclosure.dart' show ensureDataUseConsent;
import '../widgets/settings_kit.dart';
import 'settings_screen.dart';

/// Normalises typed tag text the way v1 stored it.
String normaliseTag(String raw) => raw.trim().toLowerCase();

/// Why [raw] can't be added to [existing], or null when it can.
String? tagAddError(String raw, List<String> existing) {
  final v = normaliseTag(raw);
  if (v.isEmpty) return 'Type a tag name first.';
  if (existing.contains(v)) return '“$v” is already in the list.';
  return null;
}

class TagsPage extends ConsumerStatefulWidget {
  const TagsPage({super.key});

  @override
  ConsumerState<TagsPage> createState() => _TagsPageState();
}

class _TagsPageState extends ConsumerState<TagsPage> {
  // Purged this visit: hide them before the tag stream catches up.
  final Set<String> _purged = {};

  SettingsNotifier get _n => ref.read(settingsProvider.notifier);

  Future<void> _add(String tag) async {
    await _n.addConfiguredTag(tag);
    if (mounted) showHoloToast(context, 'Added “$tag”', kind: ToastKind.success, sub: 'Allowed tags');
  }

  Future<void> _remove(String tag, List<String> before) async {
    await _n.removeConfiguredTag(tag);
    if (!mounted) return;
    final n = _n;
    showHoloToast(
      context,
      'Removed “$tag”',
      kind: ToastKind.delete,
      sub: 'Allowed tags',
      undo: () => n.setConfiguredTags(before),
    );
  }

  Future<void> _purge(String tag) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Delete “$tag” everywhere?',
      message: 'It comes off every recording that has it. This can’t be undone.',
      confirmLabel: 'Delete everywhere',
      destructive: true,
      icon: HoloIcons.trash,
    );
    if (!ok || !mounted) return;
    setState(() => _purged.add(tag));
    final db = ref.read(databaseProvider);
    final recordings = await db.getRecordingsByTag(tag);
    for (final recId in recordings) {
      final tags = await db.getTagsForRecording(recId);
      for (final t in tags) {
        if (t.tag == tag) await db.deleteTag(t.id);
      }
    }
    ref.invalidate(allDistinctTagsProvider);
    if (mounted) {
      showHoloToast(context, 'Deleted “$tag”', kind: ToastKind.delete, sub: plural(recordings.length, 'recording'));
    }
  }

  Future<void> _retag() async {
    if (ref.read(retagProvider).isRunning) return;
    final s = await ref.read(settingsProvider.future);
    if (!mounted) return;
    // Tags on the phone send nothing: no data-use disclosure. A phone pick
    // without LFM2.5 on the phone says so (Re-tag all), like auto-tag.
    var tagModel = await resolveTagModel(s.defaultTagModel);
    if (!mounted) return;
    if (tagRunScope(s) == null) {
      showHoloToast(context, noTagsAllowedMessage.$1, kind: ToastKind.error, sub: noTagsAllowedMessage.$2);
      return;
    }
    // The same recordings the run tags (it skips a phone transcript in a
    // language the phone doesn't know), so the number matches.
    final missed = await ref.read(localNotesProvider.notifier).missedSpeechIds();
    final db = ref.read(databaseProvider);
    final targets = await retagTargets(db, missed);
    final count = targets.length;
    if (!mounted) return;
    if (count == 0) {
      showHoloToast(context, 'Nothing to re-tag yet', kind: ToastKind.info, sub: 'Transcribe a recording first');
      return;
    }
    // A cloud model without its key: say so before anything is asked or
    // sent, with Add key; in Both the phone's ready model is offered too,
    // for this run only (the pick stays). Same as Suggest tags.
    if (!isLocalTagModel(tagModel) && !hasTagKey(s, tagModel)) {
      final instead = await tagWithoutKey(context, ref, s, tagModel, many: true);
      if (instead == null || !mounted) return;
      tagModel = instead;
    }
    final onPhone = isLocalTagModel(tagModel);
    if (!onPhone && (!await ensureDataUseConsent(context) || !mounted)) return;
    // On a local model: each long recording's parts count (M7).
    final seconds = onPhone ? await localRetagSeconds(db, targets, tagModel, firstPartOnly: s.localTagsFirstPartOnly) : 0;
    if (!mounted) return;
    final model = resolveModel(
        [...ref.read(allModelsProvider), ...AppConstants.phoneModels], tagModel, AppConstants.defaultTagModel);
    final estimate = ApiPricing.estimateRetagCost(modelId: model.id, recordingCount: count);
    final costLine = onPhone
        ? '${AppText.retagLocalEstimate(localRetagDuration(seconds))} '
        : estimate.unknown
            ? 'Uses ${model.displayName}. Its cost is unknown: no prices were entered for it. '
            : 'Uses ${model.displayName} and costs about ${holoMoney(estimate.costUsd)}. ';
    final ok = await showConfirmDialog(
      context,
      title: 'Re-tag ${plural(count, 'recording')}?',
      message: '$costLine'
          'Tags the AI added are replaced; tags you added stay. '
          'It runs in the background, so you can leave this page.',
      confirmLabel: 'Re-tag all',
      icon: HoloIcons.tag,
    );
    if (!ok) return;
    unawaited(ref.read(retagProvider.notifier).startRetag(phoneModel: onPhone ? tagModel : null));
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final s = ref.watch(settingsProvider).valueOrNull ?? const SettingsState();
    final existing = (ref.watch(allDistinctTagsProvider).valueOrNull ?? const <String>[])
        .where((t) => !s.configuredTags.contains(t) && !_purged.contains(t))
        .toList();

    return SettingsSubPageScaffold(
      page: SettingsPage.tags,
      children: [
        const GroupLabel('Allowed tags'),
        SettingsPanel(
          bottom: HoloSpace.s5,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (s.configuredTags.isEmpty)
                const LegalText('No allowed tags yet. Add the ones you want the AI to use.')
              else
                Semantics(
                  label: 'Allowed tags',
                  container: true,
                  child: Wrap(
                    // Visible pills 8 apart across, 20 down (each chip's hit box
                    // reaches 6 past its pill and 4 above / below it).
                    spacing: 2,
                    runSpacing: 12,
                    children: [
                      for (final t in s.configuredTags)
                        RemovableChip(
                          label: t,
                          removeLabel: 'Remove $t from allowed tags',
                          onRemove: () => _remove(t, List.of(s.configuredTags)),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: HoloSpace.s4),
              AddTagField(existing: s.configuredTags, onAdd: _add),
              if (existing.isNotEmpty) ...[
                const SizedBox(height: HoloSpace.s5),
                Text(
                  'Already in your recordings',
                  style: h.textStyles.secondary.copyWith(color: h.text, fontWeight: FontWeight.w500),
                ),
                const SizedBox(height: 2),
                Text(
                  'Tap one to allow it. × deletes it from every recording.',
                  style: h.textStyles.caption.copyWith(fontWeight: FontWeight.w400),
                ),
                const SizedBox(height: HoloSpace.s2),
                Wrap(
                  // Visible pills 8 apart across, 20 down (see above).
                  spacing: 2,
                  runSpacing: 12,
                  children: [
                    for (final t in existing)
                      RemovableChip(
                        label: t,
                        onTap: () => _add(t),
                        removeLabel: 'Delete $t from every recording',
                        onRemove: () => _purge(t),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        SettingsGroup(
          children: [
            SwitchRow(
              label: 'Let AI suggest new tags',
              help: 'When on, the AI prefers tags from the list above but can add new ones. When off, it only uses tags from the list.',
              value: s.allowAiSuggestedTags,
              onChanged: (_) => _n.toggleAllowAiSuggestedTags(),
            ),
            SwitchRow(
              label: 'Auto-tag after transcription',
              // Auto-tag skips recordings it may tag nothing on (Q1 #2: kept
              // off, but say why). Row help, so TalkBack reads it with the switch.
              help: s.autoTag && tagRunScope(s) == null ? autoTagNeedsTagsHint : null,
              value: s.autoTag,
              onChanged: (_) => _n.toggleAutoTag(),
            ),
          ],
        ),
        const GroupLabel('Bulk'),
        RetagPanel(onStart: _retag),
      ],
    );
  }
}

/// Under "Auto-tag after transcription" while auto-tag is on but may not
/// return anything (no allowed tags, new tags off).
const autoTagNeedsTagsHint = 'Nothing gets tagged until you add a tag above or turn on “Let AI suggest new tags”.';

/// "Add a tag" field + Add (its own State: it owns the controller).
class AddTagField extends StatefulWidget {
  const AddTagField({super.key, required this.existing, required this.onAdd});
  final List<String> existing;
  final Future<void> Function(String tag) onAdd;

  @override
  State<AddTagField> createState() => _AddTagFieldState();
}

class _AddTagFieldState extends State<AddTagField> {
  final _c = TextEditingController();
  final _focus = FocusNode(debugLabel: 'AddTag');
  String? _error;

  @override
  void initState() {
    super.initState();
    _c.addListener(() {
      if (_error != null) setState(() => _error = null);
    });
  }

  @override
  void dispose() {
    _c.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final err = tagAddError(_c.text, widget.existing);
    if (err != null) {
      setState(() => _error = err);
      _focus.requestFocus();
      return;
    }
    final tag = normaliseTag(_c.text);
    _c.clear();
    _focus.requestFocus();
    await widget.onAdd(tag);
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const FieldLabel('Add a tag'),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Semantics(
                label: 'Add a tag',
                hint: _error,
                textField: true,
                child: TextField(
                  controller: _c,
                  focusNode: _focus,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _submit(),
                  style: h.textStyles.body,
                  decoration: holoInputDecoration(context, hint: 'e.g. follow-up', invalid: _error != null),
                ),
              ),
            ),
            const SizedBox(width: HoloSpace.s2),
            HoloButton(label: 'Add', icon: HoloIcons.plus, kind: HoloButtonKind.tonal, onTap: _submit),
          ],
        ),
        if (_error != null) Semantics(liveRegion: true, child: FieldNote(_error!, error: true)),
      ],
    );
  }
}

/// Re-tag button → "Re-tagging recordings… n of N" with a bar that springs as
/// it moves → "Re-tagged N recordings · Cost $x · model" + Dismiss.
class RetagPanel extends ConsumerWidget {
  const RetagPanel({super.key, required this.onStart});
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = context.holo;
    final r = ref.watch(retagProvider);
    final label = h.textStyles.secondary.copyWith(color: h.text, fontWeight: FontWeight.w500);

    if (r.isRunning) {
      return SettingsPanel(
        child: Semantics(
          liveRegion: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                r.line,
                style: label.copyWith(fontFeatures: HoloFonts.tabular),
              ),
              const SizedBox(height: HoloSpace.s2),
              HairlineProgress(
                value: r.progress,
                height: 6,
                color: h.accentInk,
                trackColor: h.raisedHigh,
                semanticsLabel: 'Re-tag progress',
              ),
              const SizedBox(height: HoloSpace.s3),
              // Every long job can be stopped where it shows; what is
              // already re-tagged stays.
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: HoloButton(
                  label: r.stopping ? AppText.stoppingTagging : AppText.stopRetag,
                  icon: HoloIcons.stop,
                  kind: HoloButtonKind.outline,
                  onTap: r.stopping ? null : () => ref.read(retagProvider.notifier).stop(),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (r.isDone || r.error != null) {
      // Refused up front, or every call failed: an error panel. Some failed:
      // "Re-tagged 12 · 3 failed" with the reason.
      final failed = !r.isDone || (r.completed == 0 && r.failed > 0);
      final partial = r.isDone && r.completed > 0 && r.failed > 0;
      final s = ref.watch(settingsProvider).valueOrNull;
      final model = s == null
          ? null
          : resolveModel([...ref.watch(allModelsProvider), ...AppConstants.phoneModels], s.defaultTagModel,
              AppConstants.defaultTagModel);
      return SettingsPanel(
        child: Semantics(
          liveRegion: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  HoloIcon(
                    failed || partial ? HoloIcons.alert : HoloIcons.checkCircle,
                    size: 20,
                    color: failed ? h.danger : (partial ? h.warning : h.success),
                  ),
                  const SizedBox(width: HoloSpace.s2),
                  Expanded(
                    child: Text(
                      r.stopped
                          ? AppText.retagStopped(r.completed, r.total)
                          : failed
                          ? 'Couldn’t re-tag'
                          : [
                              'Re-tagged ${plural(r.completed, 'recording')}',
                              if (r.failed > 0) plural(r.failed, 'failed', 'failed'),
                            ].join(' · '),
                      style: label,
                    ),
                  ),
                ],
              ),
              FieldNote(
                !r.isDone
                    ? r.error!
                    : failed
                        ? [
                            '${plural(r.failed, 'recording')} failed and kept their tags.',
                            if (r.failureDetail != null) r.failureDetail!,
                          ].join(' ')
                        : [
                            [
                              model != null && ApiPricing.answerCostUnknown(model.id, r.totalCost)
                                  ? ApiPricing.costUnknownLabel
                                  : 'Cost ${holoMoney(r.totalCost)}',
                              if (model != null) model.displayName,
                            ].join(' · '),
                            if (partial)
                              'The ${r.failed == 1 ? 'failed one kept its' : 'failed ones kept their'} tags'
                                  '${r.failureDetail == null ? '.' : ': ${r.failureDetail}'}',
                          ].join('\n'),
                error: failed,
              ),
              const SizedBox(height: HoloSpace.s3),
              HoloButton(
                label: 'Dismiss',
                kind: HoloButtonKind.tonal,
                onTap: () => ref.read(retagProvider.notifier).dismiss(),
              ),
            ],
          ),
        ),
      );
    }

    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: HoloButton(
        label: 'Re-tag all recordings',
        icon: HoloIcons.refresh,
        kind: HoloButtonKind.outline,
        onTap: onStart,
      ),
    );
  }
}
