// One phone model on Settings › Local inference:
// art · name (+ Optional) · what it does · status line · one action
// (Download / Pause / Resume / Delete), a thin bar while it downloads or is
// paused, and "Use mobile data" while it waits for Wi-Fi.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/config/app_text.dart';
import '../../../../core/config/phone_model_facts.dart';
import '../../../../core/local_ai/local_model_store.dart' show formatModelSize;
import '../../../../core/motion/reduced_motion.dart';
import '../../../../core/theme/holo_motion.dart';
import '../../../../core/theme/holo_theme_ext.dart';
import '../../../../core/utils/constants.dart' show ModelCreature;
import '../../../../core/widgets/creature.dart';
import '../../../../core/widgets/glass_toasts.dart';
import '../../../../core/widgets/hairline_progress.dart';
import '../../../../core/widgets/holo_icon.dart';
import '../../../local_ai/providers/local_models_provider.dart';
import '../../widgets/settings_kit.dart';
import 'local_model_lines.dart';

/// The model's art: its creature (speech and tags models) or its glyph (the
/// support models, which never appear in a model menu), from
/// phone_models.json.
Widget localModelArt(BuildContext context, PhoneModelPack p, {double size = 36}) {
  final glyph = p.glyph;
  if (glyph != null) return HoloIcon(glyph, size: 22, color: context.holo.accentInk);
  return Creature(kind: p.creature ?? ModelCreature.parrot, size: size);
}

/// [LocalModelRowView] for [pack], wired to [localModelsProvider]. Rebuilds
/// only on its own status, so the download % moves without touching the
/// rest of the page.
class LocalModelRow extends ConsumerWidget {
  const LocalModelRow(this.pack, {super.key});
  final PhoneModelPack pack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loaded = ref.watch(localModelsProvider.select((s) => s.loaded));
    final s = ref.watch(localModelsProvider.select((st) => st.status(pack)));
    // A speech model's Download brings the missing speaker packs along.
    final addedBytes = ref.watch(localModelsProvider
        .select((st) => st.speakerPacksAddedTo(pack).fold<int>(0, (sum, p) => sum + p.installedBytes)));
    final n = ref.read(localModelsProvider.notifier);
    return LocalModelRowView(
      key: ValueKey('local-model-${pack.id}'),
      pack: pack,
      status: s,
      loaded: loaded,
      addedBytes: addedBytes,
      onDownload: () => unawaited(n.download([pack])),
      onPause: () => n.pause(pack),
      onResume: () => n.resume(pack),
      onDelete: (_) => deleteLocalModel(context, ref, pack),
      onUseMobileData: () => unawaited(n.setUseMobileData(true)),
    );
  }
}

/// One model row with no providers: [LocalModelRow] wires it up; the Help
/// demo can drive it directly.
class LocalModelRowView extends StatelessWidget {
  const LocalModelRowView({
    super.key,
    required this.pack,
    required this.status,
    this.loaded = true,
    this.addedBytes = 0,
    this.onDownload,
    this.onPause,
    this.onResume,
    this.onDelete,
    this.onUseMobileData,
  });

  final PhoneModelPack pack;
  final LocalModelStatus status;

  /// False until the models were read: no action button yet.
  final bool loaded;

  /// Bytes the other models a Download also fetches take (a speech model's
  /// speaker packs, [LocalModelsState.speakerPacksAddedTo]); 0: none.
  final int addedBytes;

  /// Download fetches more than this model.
  bool get _addsModels =>
      addedBytes > 0 && (status.phase == LocalModelPhase.notDownloaded || status.phase == LocalModelPhase.failed);
  final VoidCallback? onDownload;
  final VoidCallback? onPause;
  final VoidCallback? onResume;

  /// Delete was tapped ([button]: the button, should anything grow from it).
  final void Function(BuildContext button)? onDelete;
  final VoidCallback? onUseMobileData;

  Widget _action() {
    if (!loaded) return const SizedBox.shrink();
    final name = pack.name;
    Widget btn(String label, HoloButtonKind kind, VoidCallback? onTap, String semantic) => HoloButton(
          label: label,
          kind: kind,
          minHeight: HoloSpace.touchTargetMin,
          semanticLabel: semantic,
          onTap: onTap,
        );
    final s = status;
    return switch (s.phase) {
      LocalModelPhase.ready => Builder(
          builder: (button) => btn(
              'Delete', HoloButtonKind.outline, onDelete == null ? null : () => onDelete!(button), 'Delete $name'),
        ),
      LocalModelPhase.downloading || LocalModelPhase.waitingForWifi =>
        btn('Pause', HoloButtonKind.tonal, onPause, 'Pause the $name download'),
      LocalModelPhase.checking => btn('Pause', HoloButtonKind.tonal, null, 'Pause the $name download'),
      LocalModelPhase.paused => btn('Resume', HoloButtonKind.tonal, onResume, 'Resume the $name download'),
      LocalModelPhase.failed || LocalModelPhase.notDownloaded => btn(
          s.doneBytes > 0 ? 'Resume' : 'Download',
          HoloButtonKind.tonal,
          onDownload,
          '${s.doneBytes > 0 ? 'Resume' : 'Download'} $name, '
          '${formatModelSize(pack.installedBytes + (_addsModels ? addedBytes : 0))}',
        ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final s = status;
    final bar = s.phase == LocalModelPhase.downloading ||
        s.phase == LocalModelPhase.paused ||
        s.phase == LocalModelPhase.checking;
    final art = Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Color.lerp(h.background, h.accentSoft, 0.55),
        borderRadius: BorderRadius.circular(HoloRadius.control),
      ),
      child: ExcludeSemantics(child: localModelArt(context, pack)),
    );
    final help = rowHelpStyle(h);
    // A state change (Delete, a download that ends) crossfades the status
    // line and the button. Keyed by the phase, so the % ticks without fading.
    final fade = context.reduceMotion ? Duration.zero : HoloMotion.s;
    Widget crossfade(Widget child, AlignmentDirectional align) => AnimatedSwitcher(
          duration: fade,
          switchInCurve: HoloMotion.out,
          switchOutCurve: HoloMotion.out,
          layoutBuilder: (current, previous) => Stack(alignment: align, children: [...previous, ?current]),
          child: KeyedSubtree(key: ValueKey(s.phase), child: child),
        );
    final lineColor = s.phase == LocalModelPhase.failed
        ? h.danger
        : s.ready
            ? h.textMuted
            : null;
    return Container(
      color: h.surface,
      constraints: const BoxConstraints(minHeight: 72),
      padding: const EdgeInsets.fromLTRB(HoloSpace.s4, HoloSpace.s3, HoloSpace.s3, HoloSpace.s3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: art),
          const SizedBox(width: HoloSpace.s3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: HoloSpace.s2,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(pack.name, style: rowLabelStyle(h).copyWith(fontWeight: FontWeight.w600)),
                              if (pack.optional) const _Badge('Optional'),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(pack.about, style: help.copyWith(color: h.textMuted)),
                          const SizedBox(height: 2),
                          crossfade(
                            Text(localModelLine(pack, s), style: HoloType.tabular(help.copyWith(color: lineColor))),
                            AlignmentDirectional.centerStart,
                          ),
                          if (_addsModels)
                            Text(
                              AppText.phoneDownloadAddsSpeakers(formatModelSize(pack.installedBytes + addedBytes)),
                              key: ValueKey('local-model-adds-${pack.id}'),
                              style: HoloType.tabular(help.copyWith(color: h.textMuted)),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: HoloSpace.s3),
                    crossfade(_action(), AlignmentDirectional.centerEnd),
                  ],
                ),
                if (bar)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(0, HoloSpace.s2, HoloSpace.s1, HoloSpace.s1),
                    child: HairlineProgress(
                      value: s.phase == LocalModelPhase.checking ? null : s.fraction,
                      height: 4,
                      color: s.phase == LocalModelPhase.paused ? h.textSubtle : h.accentInk,
                      trackColor: h.raisedHigh,
                      semanticsLabel: '${pack.name} download',
                    ),
                  ),
                // An older file: Update fetches the pinned one (the old one
                // keeps working until it is checked).
                if (s.ready && s.updateAvailable && loaded)
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: HoloButton(
                      key: ValueKey('local-model-update-${pack.id}'),
                      label: AppText.localModelUpdate,
                      kind: HoloButtonKind.text,
                      minHeight: HoloSpace.touchTargetMin,
                      semanticLabel: AppText.localModelUpdateSemantic(pack.name, formatModelSize(pack.downloadBytes)),
                      onTap: onDownload,
                    ),
                  ),
                if (s.phase == LocalModelPhase.waitingForWifi)
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: HoloButton(
                      label: 'Use mobile data',
                      kind: HoloButtonKind.text,
                      minHeight: HoloSpace.touchTargetMin,
                      onTap: onUseMobileData,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Delete works at once, like deleting a recording: the row reads "Not
/// downloaded" now and a toast offers Undo; the files go only when its 5 s
/// are over ([LocalModelsNotifier.delete]). The picked speech model moves to
/// the other one when that one is on the phone, and the toast says so (Undo
/// moves it back); otherwise the pick stays, "Not downloaded".
void deleteLocalModel(BuildContext context, WidgetRef ref, PhoneModelPack p) {
  final models = ref.read(localModelsProvider.notifier);
  // What its files take on the phone, read before they go (the catalog
  // size when not read).
  final onDisk = ref.read(localModelsProvider).status(p).diskBytes;
  final movedTo = models.delete(p);
  final movedName = movedTo == null ? null : phoneModelFacts.pack(speechPackIdOf(movedTo) ?? '')?.name;
  showHoloToast(
    context,
    'Deleted ${p.name}',
    kind: ToastKind.delete,
    sub: movedName == null
        ? '${formatModelSize(onDisk > 0 ? onDisk : p.installedBytes)} freed on this phone'
        : 'Speech model is now $movedName',
    undo: () => models.undoDelete(p),
  );
}

class _Badge extends StatelessWidget {
  const _Badge(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s2, vertical: 1),
      decoration: BoxDecoration(color: h.raised, borderRadius: BorderRadius.circular(HoloRadius.pill)),
      child: Text(text, style: h.textStyles.caption.copyWith(color: h.textMuted, fontWeight: FontWeight.w600)),
    );
  }
}
