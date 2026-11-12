import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/database/app_database.dart';
import '../../../core/router/holo_routes.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/content_direction.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/holo_logo.dart';
import '../../../core/widgets/morphing_tray.dart';
import '../../home/providers/recordings_provider.dart';
import '../../settings/providers/retag_provider.dart';
import '../../settings/providers/settings_provider.dart';
import '../../settings/widgets/data_use_disclosure.dart' show ensureDataUseConsent;
import '../providers/recording_page_providers.dart';
import '../providers/tag_provider.dart';
import '../services/tag_service.dart';
import 'transcript_states.dart';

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

  /// Suggest tags is running (the ⋮ menu hides its row meanwhile).
  bool get tagging => _tagging;

  /// ⋮ › Suggest tags calls this too.
  Future<void> runAutoTag() async {
    if (_tagging) return;
    if (!await ensureDataUseConsent(context) || !mounted) return;
    final settings = await ref.read(settingsProvider.future);
    // Same rule as Settings › Tags › Retag: allowed tags only, new ones only
    // with "Let AI suggest new tags" on; with neither, no API call.
    final scope = tagRunScope(settings);
    if (scope == null) {
      if (mounted) {
        showHoloToast(
          context,
          noTagsAllowedMessage.$1,
          kind: ToastKind.error,
          sub: noTagsAllowedMessage.$2,
          action: ToastAction('Tag settings', () => context.push(HoloRoutes.settingsPage(SettingsPage.tags))),
        );
      }
      return;
    }
    final db = ref.read(databaseProvider);
    final transcript = await db.getTranscriptForRecording(widget.recordingId);
    if (transcript == null || transcript.fullText.isEmpty) {
      if (mounted) showHoloToast(context, 'Transcribe this recording first', kind: ToastKind.info);
      return;
    }
    setState(() => _tagging = true);
    try {
      final model = settings.defaultTagModel;
      final result = await ref.read(tagServiceProvider).suggestTags(
        transcript.fullText,
        model: model,
        keys: settings.providerKeys,
        allowedTags: scope.allowedTags,
        customPrompt: settings.effectiveTagPrompt,
        allowAiSuggestedTags: scope.allowNew,
        summary: transcript.summary,
      );
      final change = await TagService.applyAutoTags(db, widget.recordingId, result.tags);
      final hasTags = (await db.getTagsForRecording(widget.recordingId)).isNotEmpty;
      final cost = ApiPricing.calculateChatCost(result.billedModel, result.inputTokens, result.outputTokens);
      await db.insertUsageLog(UsageLogsCompanion(
        operationType: const Value('tagging'),
        model: Value(result.billedModel),
        provider: Value(ApiPricing.getProvider(result.billedModel)),
        inputTokens: Value(result.inputTokens),
        outputTokens: Value(result.outputTokens),
        costUsd: Value(cost),
        recordingId: Value(widget.recordingId),
        createdAt: Value(DateTime.now()),
      ));
      ref.invalidate(tagsForRecordingProvider(widget.recordingId));
      ref.invalidate(recordingCostProvider(widget.recordingId));
      if (mounted) {
        final (message, sub) = tagRunToast(change, hasTags: hasTags);
        showHoloToast(context, message, kind: ToastKind.ai, sub: sub);
      }
    } catch (e) {
      if (mounted) {
        showHoloToast(context, 'Couldn’t suggest tags', kind: ToastKind.error, sub: tagFailureText(e, settings.defaultTagModel));
      }
    } finally {
      if (mounted) setState(() => _tagging = false);
    }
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

  /// ⋮ › Add tags calls this too.
  Future<void> showAddTags({BuildContext? origin}) async {
    final settings = await ref.read(settingsProvider.future);
    if (!mounted || (origin != null && !origin.mounted)) return;
    final existing = (ref.read(tagsForRecordingProvider(widget.recordingId)).valueOrNull ?? [])
        .map((t) => t.tag)
        .toSet();
    final available = settings.configuredTags.where((t) => !existing.contains(t)).toList();
    final picked = await MorphingTray.show<List<String>>(
      context,
      origin: origin,
      step: TrayStep(
        title: 'Add tags',
        builder: (ctx) => _AddTagsStep(available: available, onDone: (v) => MorphingTray.of(ctx).close(v)),
      ),
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    final names = picked.map((t) => t.toLowerCase()).toList();
    final newForConfig = names.where((n) => !settings.configuredTags.contains(n)).toList();
    if (newForConfig.isNotEmpty) {
      await ref.read(settingsProvider.notifier).setConfiguredTags({...settings.configuredTags, ...newForConfig}.toList());
    }
    if (!mounted) return;
    await ref.read(databaseProvider).insertTagsForRecording(widget.recordingId, names, isAutoGenerated: false);
    if (!mounted) return;
    showHoloToast(context, names.length == 1 ? 'Tagged “${names.first}”' : 'Added ${names.length} tags');
  }

  /// Showing every tag, after "+N more" (Q3 #10).
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final tags = ref.watch(tagsForRecordingProvider(widget.recordingId)).valueOrNull ?? const <RecordingTag>[];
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
                label: _tagging ? 'Tagging…' : (tags.isEmpty ? 'Suggest tags' : 'Retag'),
                icon: HoloLogo(gradient: true, thinking: _tagging, size: 18),
                onTap: _tagging ? null : runAutoTag,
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
            Text(label, style: holo.textStyles.chip.copyWith(color: holo.textMuted, fontWeight: FontWeight.w500)),
          ],
        ),
      ),
    );
  }
}

/// Add-tags step: configured tags to pick, plus a field for a new one. Owns
/// its text controller (the `_dependents.isEmpty` trap).
class _AddTagsStep extends StatefulWidget {
  const _AddTagsStep({required this.available, required this.onDone});
  final List<String> available;
  final ValueChanged<List<String>> onDone;

  @override
  State<_AddTagsStep> createState() => _AddTagsStepState();
}

class _AddTagsStepState extends State<_AddTagsStep> {
  final _controller = TextEditingController();
  final Set<String> _selected = {};
  final List<String> _created = [];

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _addNew() {
    final v = _controller.text.trim();
    if (v.isEmpty) return;
    setState(() {
      if (!_created.contains(v)) _created.add(v);
      _controller.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    final total = _selected.length + _created.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(HoloSpace.s5, 0, HoloSpace.s5, HoloSpace.s5),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.available.isNotEmpty) ...[
            Text('Tap to pick', style: t.caption),
            const SizedBox(height: HoloSpace.s2),
            Wrap(
              spacing: HoloSpace.s2,
              runSpacing: HoloSpace.s2,
              children: [
                for (final tag in widget.available)
                  _PickChip(
                    label: tag,
                    selected: _selected.contains(tag),
                    onTap: () => setState(() => _selected.contains(tag) ? _selected.remove(tag) : _selected.add(tag)),
                  ),
              ],
            ),
            const SizedBox(height: HoloSpace.s4),
          ],
          Text(widget.available.isEmpty ? 'New tag' : 'Or a new tag', style: t.caption),
          const SizedBox(height: HoloSpace.s2),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  autofocus: widget.available.isEmpty,
                  style: t.body,
                  decoration: const InputDecoration(hintText: 'Tag name'),
                  // onEditingComplete (not onSubmitted) so Enter keeps the
                  // keyboard up for the next tag; onSubmitted would unfocus.
                  onEditingComplete: _addNew,
                ),
              ),
              const SizedBox(width: HoloSpace.s2),
              HoloPressable(
                onTap: _addNew,
                semanticLabel: 'Add this tag',
                focusRadius: 24,
                child: SizedBox(
                  width: HoloSpace.touchTarget,
                  height: HoloSpace.touchTarget,
                  child: Center(child: HoloIcon(HoloIcons.plus, size: 22, color: holo.accentInk)),
                ),
              ),
            ],
          ),
          if (_created.isNotEmpty) ...[
            const SizedBox(height: HoloSpace.s3),
            Wrap(
              spacing: HoloSpace.s2,
              runSpacing: HoloSpace.s2,
              children: [
                for (final c in _created)
                  _PickChip(label: c, selected: true, onTap: () => setState(() => _created.remove(c))),
              ],
            ),
          ],
          const SizedBox(height: HoloSpace.s4),
          HoloPrimaryButton(
            label: total == 0 ? 'Pick a tag' : 'Add $total tag${total == 1 ? '' : 's'}',
            expand: true,
            enabled: total > 0,
            onTap: () {
              FocusScope.of(context).unfocus();
              widget.onDone([..._selected, ..._created]);
            },
          ),
        ],
      ),
    );
  }
}

class _PickChip extends StatelessWidget {
  const _PickChip({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    return HoloPressable(
      onTap: onTap,
      semanticLabel: label,
      selected: selected,
      focusRadius: HoloRadius.pill,
      child: Container(
        constraints: const BoxConstraints(minHeight: 36),
        padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? holo.pill : holo.surface,
          borderRadius: BorderRadius.circular(HoloRadius.pill),
        ),
        // A Row centres the label in the 36 dp pill (a bare Text paints at its top).
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                label,
                style: holo.textStyles.chip.copyWith(color: selected ? holo.onPill : holo.text, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
