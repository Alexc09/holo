import 'package:flutter/widgets.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloRoundButton;
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/rich_select.dart';

/// The recorder's top row, the sheet's drag region: a spacer · the
/// RECORDING / PAUSED chip and the folder chip (centred) · expand/shrink.
class RecorderHeader extends StatelessWidget {
  const RecorderHeader({
    super.key,
    required this.paused,
    required this.folder,
    required this.folders,
    required this.onFolderChanged,
    required this.expanded,
    required this.onToggleSize,
  });

  final bool paused;
  final String folder;

  /// Ordered folder names (see `orderRecorderFolders`).
  final List<String> folders;
  final ValueChanged<String>? onFolderChanged;
  final bool expanded;
  final VoidCallback onToggleSize;

  @override
  Widget build(BuildContext context) {
    // `.rec-top`: a 48 dp row (the design's 48 dp icon button), no bottom
    // padding; the body starts right below it.
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            const SizedBox(width: 44),
            const SizedBox(width: HoloSpace.s2),
            Expanded(
              child: LayoutBuilder(
                builder: (context, c) {
                  final state = _StateChip(paused: paused);
                  final chip = _FolderChip(folder: folder, folders: folders, onChanged: onFolderChanged);
                  // Side by side while the folder chip keeps room for a few
                  // letters; at large text sizes it moves to its own line.
                  if (c.maxWidth >= _StateChip.widthFor(context) + HoloSpace.s2 + _FolderChip.minWidthFor(context)) {
                    return Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        state,
                        const SizedBox(width: HoloSpace.s2),
                        Flexible(child: chip),
                      ],
                    );
                  }
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      state,
                      const SizedBox(height: HoloSpace.s1),
                      chip,
                    ],
                  );
                },
              ),
            ),
            const SizedBox(width: HoloSpace.s2),
            HoloRoundButton(
              icon: expanded ? HoloIcons.collapse : HoloIcons.expand,
              semanticLabel: expanded ? 'Shrink recorder' : 'Expand recorder to full screen',
              onTap: onToggleSize,
            ),
          ],
        ),
      ),
    );
  }
}

/// "● RECORDING" / "‖ PAUSED". The dot is still:
/// there is no idle loop here; the running timer is the live sign.
class _StateChip extends StatelessWidget {
  const _StateChip({required this.paused});

  final bool paused;

  static TextStyle _style(BuildContext context) =>
      context.holo.textStyles.caption.copyWith(fontWeight: FontWeight.w600, letterSpacing: 12 * 0.04);

  /// Width at the current text size; the wider of both labels, so the row
  /// does not reflow when pausing.
  static double widthFor(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    var label = 0.0;
    for (final t in const ['RECORDING', 'PAUSED']) {
      final p = TextPainter(
        text: TextSpan(text: t, style: _style(context)),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      label = label > p.width ? label : p.width;
      p.dispose();
    }
    return 2 * HoloSpace.s3 + 14 + HoloSpace.s2 + label;
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final reduce = context.reduceMotion;
    final color = paused ? h.textMuted : h.text;
    return Semantics(
      liveRegion: true,
      label: paused ? 'Paused' : 'Recording',
      excludeSemantics: true,
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3),
        decoration: BoxDecoration(color: h.surface, borderRadius: BorderRadius.circular(HoloRadius.pill)),
        child: AnimatedSwitcher(
          duration: reduce ? Duration.zero : HoloMotion.xs,
          switchInCurve: HoloMotion.out,
          switchOutCurve: const FlippedCurve(HoloMotion.out),
          child: Row(
            key: ValueKey(paused),
            mainAxisSize: MainAxisSize.min,
            children: [
              if (paused)
                HoloIcon(HoloIcons.pause, size: 14, color: color)
              else
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(color: h.record, shape: BoxShape.circle),
                ),
              const SizedBox(width: HoloSpace.s2),
              Text(paused ? 'PAUSED' : 'RECORDING', maxLines: 1, style: _style(context).copyWith(color: color)),
            ],
          ),
        ),
      ),
    );
  }
}

/// The "Save to folder" chip: C3's RichSelect in its chip style. The current
/// folder is always listed, even before the folder list has loaded.
class _FolderChip extends StatelessWidget {
  const _FolderChip({required this.folder, required this.folders, required this.onChanged});

  final String folder;
  final List<String> folders;
  final ValueChanged<String>? onChanged;

  /// The chip's padding, icon, gaps and chevron (C3 chip style) plus about
  /// four letters of the name.
  static double minWidthFor(BuildContext context) {
    final p = TextPainter(
      text: TextSpan(
        text: 'Work…',
        style: context.holo.textStyles.secondary.copyWith(fontWeight: FontWeight.w500),
      ),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final w = p.width;
    p.dispose();
    return 8 + 20 + 6 + w + 6 + 16 + 12;
  }

  @override
  Widget build(BuildContext context) {
    return RichSelect<String>(
      style: RichSelectStyle.chip,
      title: 'Save to folder',
      semanticLabel: 'Save to folder',
      items: [
        for (final f in folders.contains(folder) ? folders : [folder, ...folders])
          RichSelectItem<String>(
            value: f,
            label: f,
            // C3 draws the bare glyph on the chip and the accent-soft tile in
            // menu rows (`.vi-ic.is-glyph`).
            icon: HoloIcons.folder,
          ),
      ],
      value: folder,
      onChanged: onChanged,
      searchHint: 'Search folders', // over 8 folders: a filter field above the rows (C3)
    );
  }
}
