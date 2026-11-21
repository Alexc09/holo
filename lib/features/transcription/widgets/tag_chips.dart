import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/config/phone_model_facts.dart';
import '../../../core/database/app_database.dart';
import '../../../core/router/holo_routes.dart';
import '../../../core/services/local_llm_channel.dart' show LocalLlm;
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/content_direction.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/holo_logo.dart';
import '../../home/providers/recordings_provider.dart';
import '../../local_ai/providers/ai_place.dart' show resolveTagModel;
import '../../local_ai/providers/local_notes.dart';
import '../../local_ai/services/local_ai.dart' show isLocalTagModel;
import '../../settings/providers/retag_provider.dart';
import '../../settings/providers/settings_provider.dart';
import '../../settings/screens/phone/local_model_lines.dart' show downloadLocalModels;
import '../../settings/widgets/data_use_disclosure.dart' show ensureDataUseConsent;
import '../providers/phone_ai_view.dart' show localTagModelName;
import '../providers/tag_provider.dart';
import '../services/tagging_action.dart';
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
    final saved = await ref.read(settingsProvider.future);
    // Phone AI (1.1.8): the phone's tags model whenever AI runs on the
    // phone and it's there (in Phone and cloud the cloud one while it isn't);
    // the picked model in the cloud. The phone sends nothing, so no data-use
    // question; but its model must be on the phone.
    final model = await resolveTagModel(saved.defaultTagModel);
    if (!mounted) return;
    final onPhone = isLocalTagModel(model);
    if (!onPhone && (!await ensureDataUseConsent(context) || !mounted)) return;
    final settings = model == saved.defaultTagModel ? saved : saved.copyWith(defaultTagModel: model);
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
    if (onPhone && !await LocalLlm.instance.isReady()) {
      if (mounted) _showTagsModelMissing();
      return;
    }
    if (!mounted) return;
    setState(() => _tagging = true);
    try {
      final run = await TaggingAction(db, ref.read(tagServiceProvider))
          .run(widget.recordingId, settings: settings, keys: settings.providerKeys, transcript: transcript);
      final hasTags = (await db.getTagsForRecording(widget.recordingId)).isNotEmpty;
      ref.invalidate(tagsForRecordingProvider(widget.recordingId));
      if (onPhone) unawaited(ref.read(localNotesProvider.notifier).set(widget.recordingId, LocalNote.tagsSkipped, false));
      if (mounted) {
        final (message, sub) = tagRunToast((added: run!.added, removed: run.removed), hasTags: hasTags);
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

  /// Suggest tags on the phone without its tags model: say so, with
  /// Download (it then shows in Settings › Local inference).
  void _showTagsModelMissing() {
    final pack = phoneModelFacts.tagsPack;
    showHoloToast(
      context,
      'The tags model isn’t on this phone yet',
      kind: ToastKind.info,
      sub: 'Download $localTagModelName once, then tags are free.',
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
