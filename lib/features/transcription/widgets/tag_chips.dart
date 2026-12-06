import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/database/app_database.dart';
import '../../../core/router/holo_routes.dart';
import '../../../core/config/app_text.dart';
import '../../../core/services/local_llm_channel.dart' show LocalLlm, LocalLlmCancelled;
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/content_direction.dart';
import '../../../core/utils/constants.dart' show AppConstants;
import '../../../core/widgets/confirm_dialog.dart' show DialogButtonStyle, DialogChoice, showChoiceDialog;
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/holo_logo.dart';
import '../../home/providers/recordings_provider.dart';
import '../../chat/services/chat_service.dart' show ChatService;
import '../../local_ai/providers/ai_place.dart' show AiPlace, loadAiPlace, resolveTagModel;
import '../../local_ai/providers/local_notes.dart';
import '../../local_ai/services/local_ai.dart' show isLocalTagModel, localTagModelFor, localTextPackFor;
import '../../settings/providers/custom_models_provider.dart' show allModelsProvider, resolveModel;
import '../../settings/providers/retag_provider.dart';
import '../../settings/providers/settings_provider.dart';
import '../../settings/screens/phone/local_model_lines.dart' show downloadLocalModels;
import '../../settings/widgets/data_use_disclosure.dart' show ensureDataUseConsent;
import '../providers/local_tag_jobs.dart';
import '../providers/phone_ai_view.dart' show localTextModelName;
import '../providers/tag_provider.dart';
import '../services/tagging_action.dart';
import 'cloud_lock.dart' show CloudLockCard, addKeyFor, keyNameFor;
import 'tag_tray.dart';

/// The toast after Suggest tags / Retag (message, sub): what actually changed
/// on the recording, not how many tags the model returned.
(String, String?) tagRunToast(({int added, int removed}) change, {required bool hasTags}) {
  String tags(int n) => '$n tag${n == 1 ? '' : 's'}';
  const keep = 'Your own tags always stay';
  final (added, removed) = (change.added, change.removed);
  if (added > 0 && removed > 0) return ('Added ${tags(added)}, removed $removed', keep);
  if (added > 0) return ('Added ${tags(added)}', keep);
  if (removed > 0) return ('Removed ${tags(removed)}', keep);
  return hasTags ? ('No new tags', 'Your tags didn’t change') : ('No tags suggested', null);
}

/// [model]'s key is saved (an unknown model is left to the job, which
/// names it).
bool hasTagKey(SettingsState saved, String model) {
  final provider = ChatService.providerOf(model);
  return provider == null || saved.providerKeys.hasForModel(model, provider);
}

/// Suggest tags or Re-tag all ([many]) with [model], a cloud model without
/// its key: "No Gemini key yet" with Add key. In Both with a local text
/// model on the phone, a dialog offers it too, for this run only (the pick
/// stays); returns that model when picked, else null.
Future<String?> tagWithoutKey(BuildContext context, WidgetRef ref, SettingsState saved, String model,
    {bool many = false}) async {
  final cloud = resolveModel(ref.read(allModelsProvider), model, model);
  final title = AppText.missingKeyTitle(keyNameFor(cloud));
  final phone = await readyPhoneTagModel(saved.defaultTagModel);
  if (!context.mounted) return null;
  if (phone == null) {
    showHoloToast(
      context,
      title,
      kind: ToastKind.error,
      sub: AppText.tagsNoKey(cloud.displayName),
      action: ToastAction(CloudLockCard.addKeyLabel, () => addKeyFor(context, cloud)),
    );
    return null;
  }
  final phoneName = localTextModelName(phone);
  final choice = await showChoiceDialog<bool>(
    context,
    icon: HoloIcons.key,
    title: title,
    message: many
        ? AppText.tagsNoKeyPhoneAll(cloud.displayName, phoneName)
        : AppText.tagsNoKeyPhone(cloud.displayName, phoneName),
    choices: [
      const DialogChoice(label: CloudLockCard.addKeyLabel, value: false, style: DialogButtonStyle.primary),
      DialogChoice(label: AppText.tagOnThisPhone, value: true),
    ],
  );
  if (choice == false && context.mounted) addKeyFor(context, cloud);
  return choice == true ? phone : null;
}

/// In Both, the local tags pick the phone can run now: [pick]'s own when
/// it is local, else the default local text model's, else any other
/// downloaded one. Null elsewhere, or with none on the phone.
Future<String?> readyPhoneTagModel(String? pick) async {
  if (await loadAiPlace() != AiPlace.both) return null;
  final first = localTagModelFor(pick);
  for (final m in [first, ...AppConstants.localTextPicks.values.map((p) => p.tags).where((t) => t != first)]) {
    if (await LocalLlm.instance.isReady(model: m)) return m;
  }
  return null;
}

/// Tag chips under the title: tinted chips with ×, "+ Add tag",
/// and the AI chip (Suggest tags / Retag / Tagging…). Removing a tag shows an
/// Undo toast; Retag keeps manual tags (`TagService.applyAutoTags`).
class TagChips extends ConsumerStatefulWidget {
  const TagChips({super.key, required this.recordingId, required this.hasTranscript, this.trailing = const []});

  final String recordingId;
  final bool hasTranscript;

  /// Extra chips at the end of the same Wrap (the "$0.39 spent" cost chip).
  final List<Widget> trailing;

  @override
  ConsumerState<TagChips> createState() => TagChipsState();
}

class TagChipsState extends ConsumerState<TagChips> {
  bool _tagging = false;

  /// Suggest tags is running (the ⋮ menu hides its row meanwhile), here or
  /// as a local job (one started before this page opened, auto-tag, or
  /// Re-tag all's current recording): one local job per recording.
  bool get tagging => _tagging || ref.read(localTagJobsProvider).containsKey(widget.recordingId);

  /// ⋮ › Suggest tags calls this too.
  Future<void> runAutoTag() async {
    if (tagging) return;
    final saved = await ref.read(settingsProvider.future);
    // Phone AI (1.1.8): the phone's tags model whenever AI runs on the
    // phone (without its model it says so below, never the cloud);
    // the picked model in the cloud. The phone sends nothing, so no data-use
    // question; but its model must be on the phone.
    var model = await resolveTagModel(saved.defaultTagModel);
    if (!mounted) return;
    // Same rule as Settings › Tags › Retag: allowed tags only, new ones only
    // with "Let AI suggest new tags" on; with neither, no API call.
    if (tagRunScope(saved) == null) {
      showHoloToast(
        context,
        noTagsAllowedMessage.$1,
        kind: ToastKind.error,
        sub: noTagsAllowedMessage.$2,
        action: ToastAction('Tag settings', () => context.push(HoloRoutes.settingsPage(SettingsPage.tags))),
      );
      return;
    }
    final db = ref.read(databaseProvider);
    final transcript = await db.getTranscriptForRecording(widget.recordingId);
    if (transcript == null || transcript.fullText.isEmpty) {
      if (mounted) showHoloToast(context, 'Transcribe this recording first', kind: ToastKind.info);
      return;
    }
    // A cloud model without its key: say so before anything is asked or
    // sent, with Add key; in Both the phone's ready model is offered too,
    // for this recording only (the pick stays).
    if (!isLocalTagModel(model) && !hasTagKey(saved, model)) {
      if (!mounted) return;
      final instead = await tagWithoutKey(context, ref, saved, model);
      if (instead == null || !mounted) return;
      model = instead;
    }
    final onPhone = isLocalTagModel(model);
    // Only a job that sends the transcript asks about data use.
    if (!onPhone && (!await ensureDataUseConsent(context) || !mounted)) return;
    final settings = model == saved.defaultTagModel ? saved : saved.copyWith(defaultTagModel: model);
    if (onPhone && !await LocalLlm.instance.isReady(model: model)) {
      if (mounted) _showTagsModelMissing(model);
      return;
    }
    if (!mounted) return;
    setState(() => _tagging = true);
    try {
      final action = TaggingAction(db, ref.read(tagServiceProvider));
      // A local job: its part progress and Stop tagging (a long recording),
      // here and in the notification.
      final run = onPhone
          ? await ref.read(localTagJobsProvider.notifier).run(
                widget.recordingId,
                title: (await db.getRecording(widget.recordingId))?.title ?? '',
                mergeRequest: localTagMergeRequest(model),
                job: (onProgress, stop) => action.run(widget.recordingId,
                    settings: settings,
                    keys: settings.providerKeys,
                    transcript: transcript,
                    onProgress: onProgress,
                    stop: stop),
              )
          : await action.run(widget.recordingId, settings: settings, keys: settings.providerKeys, transcript: transcript);
      // Null: the recording was deleted meanwhile; nothing was saved.
      if (run == null) return;
      final hasTags = (await db.getTagsForRecording(widget.recordingId)).isNotEmpty;
      ref.invalidate(tagsForRecordingProvider(widget.recordingId));
      if (onPhone) unawaited(ref.read(localNotesProvider.notifier).set(widget.recordingId, LocalNote.tagsSkipped, false));
      // Tagged in the cloud: an earlier phone run's "Tagging stopped" goes
      // too (a phone run clears it as it starts).
      unawaited(ref.read(localNotesProvider.notifier).set(widget.recordingId, LocalNote.tagsInterrupted, false));
      if (mounted) {
        final (message, sub) = tagRunToast((added: run.added, removed: run.removed), hasTags: hasTags);
        showHoloToast(context, message, kind: ToastKind.ai, sub: sub);
      }
    } on LocalLlmCancelled {
      // Stop tagging: nothing was saved.
      if (mounted) showHoloToast(context, AppText.taggingStopped, kind: ToastKind.info, sub: AppText.taggingStoppedKept);
    } catch (e) {
      if (mounted) {
        showHoloToast(context, 'Couldn’t suggest tags', kind: ToastKind.error, sub: tagFailureText(e, settings.defaultTagModel));
      }
    } finally {
      if (mounted) setState(() => _tagging = false);
    }
  }

  /// Suggest tags on the phone without its tags model: say so, with
  /// Download (it then shows in Settings › Local inference).
  void _showTagsModelMissing(String model) {
    final pack = localTextPackFor(model);
    showHoloToast(
      context,
      'The tags model isn’t on this phone yet',
      kind: ToastKind.info,
      sub: 'Download ${localTextModelName(model)} once, then tags are free.',
      action: pack == null ? null : ToastAction('Download', () => downloadLocalModels(context, ref, [pack])),
    );
  }

  Future<void> _removeTag(RecordingTag tag) async {
    final db = ref.read(databaseProvider);
    await db.deleteTag(tag.id);
    if (!mounted) return;
    showHoloToast(
      context,
      'Removed “${tag.tag}”',
      kind: ToastKind.delete,
      undo: () => db.insertTagsForRecording(widget.recordingId, [tag.tag], isAutoGenerated: tag.isAutoGenerated),
    );
  }

  /// ⋮ › Add tags calls this too. The same tray as Home's Tag (tag_tray.dart).
  Future<void> showAddTags({BuildContext? origin}) =>
      openTagTray(context, ref, recordingIds: [widget.recordingId], title: 'Add tags', origin: origin);

  /// Showing every tag, after "+N more" (Q3 #10).
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final tags = ref.watch(tagsForRecordingProvider(widget.recordingId)).valueOrNull ?? const <RecordingTag>[];
    final job = ref.watch(localTagJobsProvider.select((jobs) => jobs[widget.recordingId]));
    final tagging = _tagging || job != null;
    final long = job != null && job.long;
    return LayoutBuilder(
      builder: (context, box) {
        // Many tags (34 in the worst case) would push the player and tabs
        // two screens down: show the tags that fit in two rows, then
        // "+N more", which shows them all (and "Show fewer" after).
        final fit = _tagsInTwoRows(context, tags, box.maxWidth);
        final shown = _expanded ? tags.length : fit;
        final hidden = tags.length - shown;
        return Wrap(
          spacing: HoloSpace.s2,
          runSpacing: HoloSpace.s2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (var i = 0; i < shown; i++)
              _TagChip(
                label: tags[i].tag,
                onRemove: () => _removeTag(tags[i]),
              ),
            if (hidden > 0)
              _ActionChip(
                label: '+$hidden more',
                semanticLabel: 'Show $hidden more tag${hidden == 1 ? '' : 's'}',
                onTap: () => setState(() => _expanded = true),
              )
            else if (_expanded && fit < tags.length)
              _ActionChip(label: 'Show fewer', onTap: () => setState(() => _expanded = false)),
            _ActionChip(
              label: 'Add tag',
              icon: HoloIcon(HoloIcons.plus, size: 18, color: holo.textMuted),
              onTap: () => showAddTags(),
            ),
            if (widget.hasTranscript)
              _ActionChip(
                // After Stop: the model finishes reading first (any job).
                label: job != null && job.stopping
                    ? job.stoppingLine
                    : long
                    ? (job.merging ? AppText.taggingMerging : AppText.taggingPart(job.part, job.total))
                    : tagging
                        ? 'Tagging…'
                        : (tags.isEmpty ? 'Suggest tags' : 'Retag'),
                icon: HoloLogo(gradient: true, thinking: tagging, size: 18),
                onTap: tagging ? null : runAutoTag,
              ),
            // A long local job can be stopped where it shows (the
            // transcription's Stop transcribing pattern).
            if (widget.hasTranscript && long)
              _ActionChip(
                label: job.stopping ? AppText.stoppingTagging : AppText.stopTagging,
                icon: HoloIcon(HoloIcons.stop, size: 18, color: holo.textMuted),
                onTap: job.stopping ? null : () => ref.read(localTagJobsProvider.notifier).stop(widget.recordingId),
              ),
            ...widget.trailing,
          ],
        );
      },
    );
  }

  /// How many of [tags] fit in two Wrap rows of [maxWidth] with room left
  /// for the "+N more" chip; all of them if they fit without it. Chip widths
  /// are measured with the same text styles and text scale as the chips.
  int _tagsInTwoRows(BuildContext context, List<RecordingTag> tags, double maxWidth) {
    if (tags.isEmpty || !maxWidth.isFinite) return tags.length;
    final holo = context.holo;
    final scaler = MediaQuery.textScalerOf(context);
    double textWidth(String text, TextStyle style) {
      final p = TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr, textScaler: scaler, maxLines: 1)
        ..layout();
      final w = p.width;
      p.dispose();
      return w.ceilToDouble() + 1; // rounding slack: never under-measure
    }

    final chip = holo.textStyles.chip;
    final widths = [
      for (final t in tags)
        (HoloSpace.s3 + textWidth(t.tag, chip) + HoloSpace.touchTargetMin).clamp(0.0, _TagChip.maxWidth).toDouble(),
    ];
    double moreWidth(int hidden) =>
        HoloSpace.s4 * 2 + textWidth('+$hidden more', chip.copyWith(fontWeight: FontWeight.w500));

    int rows(Iterable<double> items) {
      var count = 1;
      var x = -1.0;
      for (final w in items) {
        final c = w.clamp(0.0, maxWidth).toDouble();
        if (x < 0) {
          x = c;
        } else if (x + HoloSpace.s2 + c <= maxWidth) {
          x += HoloSpace.s2 + c;
        } else {
          count++;
          x = c;
        }
      }
      return count;
    }

    if (rows(widths) <= 2) return tags.length;
    for (var k = tags.length - 1; k > 0; k--) {
      if (rows([...widths.take(k), moreWidth(tags.length - k)]) <= 2) return k;
    }
    return 0;
  }
}

class _TagChip extends StatelessWidget {
  const _TagChip({required this.label, required this.onRemove});
  final String label;
  final VoidCallback onRemove;

  static const double maxWidth = 240;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    // `.tag-chip`: a 32 dp pill (6 dp transparent border above and below) in
    // a 44 dp row, so the remove button keeps its 44 dp target (Q2 #6).
    return Stack(
      children: [
        Positioned.fill(
          top: 6,
          bottom: 6,
          child: DecoratedBox(
            decoration: BoxDecoration(color: holo.surface, borderRadius: BorderRadius.circular(HoloRadius.pill)),
          ),
        ),
        Container(
          constraints: const BoxConstraints(minHeight: HoloSpace.touchTargetMin, maxWidth: maxWidth),
          padding: const EdgeInsets.only(left: HoloSpace.s3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(label, textDirection: contentDirection(label), style: holo.textStyles.chip.copyWith(color: holo.text), maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              HoloPressable(
                onTap: onRemove,
                semanticLabel: 'Remove tag $label',
                focusRadius: HoloRadius.pill,
                child: SizedBox(
                  width: HoloSpace.touchTargetMin,
                  height: HoloSpace.touchTargetMin,
                  child: Center(child: HoloIcon(HoloIcons.close, size: 16, color: holo.textSubtle)),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ActionChip extends StatelessWidget {
  const _ActionChip({required this.label, this.icon, this.semanticLabel, required this.onTap});
  final String label;
  final Widget? icon;
  final String? semanticLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    return HoloPressable(
      onTap: onTap,
      semanticLabel: semanticLabel ?? label,
      focusRadius: HoloRadius.pill,
      // `.chip`: a 36 dp pill in a 44 dp tap target (Q2 #6).
      child: Container(
        constraints: const BoxConstraints(minHeight: 36),
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4),
        decoration: BoxDecoration(color: holo.surface, borderRadius: BorderRadius.circular(HoloRadius.pill)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[icon!, const SizedBox(width: 6)],
            // Wraps rather than overflows (the stopping line at a large
            // font on a narrow phone).
            Flexible(
              child: Text(label, style: holo.textStyles.chip.copyWith(color: holo.textMuted, fontWeight: FontWeight.w500)),
            ),
          ],
        ),
      ),
    );
  }
}
