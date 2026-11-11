import 'package:flutter/material.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/content_direction.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/holo_icon.dart';
import 'home_formatting.dart';

/// Drop-target state for one chip while a row is being dragged.
class ChipDropState {
  const ChipDropState({this.hover = false, this.showCount = false});
  final bool hover;
  final bool showCount;
}

/// The horizontal folder rail (All · Default · Work · …): `pill` for the
/// selected one, `surface` for the others, 44 dp tall, hold a folder (not
/// All) for its sheet. Each chip registers a key so the drag logic can hit
/// test it. With [onNewFolder] the last chip is "+ New folder" (an action,
/// not a filter: never selected, never a drop target, no hold).
class FolderChipRail extends StatelessWidget {
  const FolderChipRail({
    super.key,
    required this.folders,
    required this.counts,
    required this.selected,
    required this.onSelect,
    required this.onHold,
    required this.chipKeys,
    this.dropStates = const {},
    this.dragging = false,
    this.onNewFolder,
    this.newFolderKey,
  });

  final List<String> folders;
  final Map<String, int> counts;
  /// null = All.
  final String? selected;
  final ValueChanged<String?> onSelect;
  final ValueChanged<String> onHold;
  final Map<String, GlobalKey> chipKeys;
  final Map<String, ChipDropState> dropStates;
  final bool dragging;

  /// Tap on the "+ New folder" chip; null = no such chip.
  final VoidCallback? onNewFolder;

  /// Key on the "+ New folder" chip (the tray grows out of it).
  final GlobalKey? newFolderKey;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 52,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: HoloSpace.screenSide, vertical: HoloSpace.s1),
        physics: const BouncingScrollPhysics(),
        children: [
          _FolderChip(
            label: 'All',
            selected: selected == null,
            onTap: () => onSelect(null),
            chipKey: chipKeys.putIfAbsent('', () => GlobalKey()),
            dimmed: dragging,
          ),
          for (final f in folders) ...[
            const SizedBox(width: HoloSpace.s2),
            _FolderChip(
              label: f,
              count: counts[f] ?? 0,
              selected: selected == f,
              onTap: () => onSelect(f),
              onHold: () => onHold(f),
              chipKey: chipKeys.putIfAbsent(f, () => GlobalKey()),
              drop: dropStates[f] ?? const ChipDropState(),
            ),
          ],
          if (onNewFolder != null) ...[
            const SizedBox(width: HoloSpace.s2),
            NewFolderChip(key: newFolderKey, onTap: onNewFolder!, dimmed: dragging),
          ],
        ],
      ),
    );
  }
}

class _FolderChip extends StatelessWidget {
  const _FolderChip({
    required this.label,
    required this.selected,
    required this.onTap,
    required this.chipKey,
    this.count,
    this.onHold,
    this.drop = const ChipDropState(),
    this.dimmed = false,
  });

  final String label;
  final int? count;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onHold;
  final GlobalKey chipKey;
  final ChipDropState drop;
  /// "All" cannot be a drop target: it fades while a row is dragged.
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    final bg = selected ? h.pill : h.surface;
    final ink = selected ? h.onPill : h.textMuted;
    final showCount = count != null && (drop.showCount || drop.hover);
    final semantics = count == null ? label : '$label, ${plural(count!, 'recording')}';

    // The pill keeps the label's width: the count is a badge on its end
    // corner, so no chip moves or resizes when a drag starts (A5: the chips
    // used to grow with their counts and slide out from under the finger).
    final pill = AnimatedContainer(
      key: chipKey,
      duration: context.motionDuration(HoloMotion.xs),
      curve: HoloMotion.out,
      // `.chip`: a 36 dp pill in a 44 dp tap target (4 dp transparent
      // border above and below; Q2 #6). The margin stays inside the box,
      // so taps and drop hits still cover all 44 dp.
      constraints: const BoxConstraints(minHeight: 36, maxWidth: 220),
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4),
      decoration: BoxDecoration(color: drop.hover ? h.accentSoft : bg, borderRadius: BorderRadius.circular(HoloRadius.pill)),
      // The hover ring is painted on top: as a border it took 1.5 dp a side
      // and pushed the neighbours.
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(HoloRadius.pill),
        border: Border.all(color: drop.hover ? h.accentText : h.accentText.withValues(alpha: 0), width: 1.5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              label,
              textDirection: contentDirection(label),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: type.secondary.copyWith(color: drop.hover ? h.accentText : ink, fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );

    Widget chip = AnimatedScale(
      scale: drop.hover ? 1.06 : 1,
      duration: context.motionDuration(HoloMotion.s),
      curve: HoloMotion.out,
      child: AnimatedOpacity(
        duration: context.motionDuration(HoloMotion.xs),
        opacity: dimmed ? .5 : 1,
        child: count == null
            ? pill
            : Stack(
                clipBehavior: Clip.none,
                children: [
                  pill,
                  // Over the pill's top end corner, 4 dp above it (inside the
                  // rail's own 4 dp padding) and 6 dp past its end.
                  PositionedDirectional(
                    top: -4,
                    end: -6,
                    child: IgnorePointer(
                      child: ExcludeSemantics(
                        child: AnimatedOpacity(
                          duration: context.motionDuration(HoloMotion.xs),
                          curve: HoloMotion.out,
                          opacity: showCount ? 1 : 0,
                          child: Container(
                            constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
                            padding: const EdgeInsets.symmetric(horizontal: 5),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(color: h.accent, borderRadius: BorderRadius.circular(HoloRadius.pill)),
                            child: Text(
                              '$count',
                              style: HoloType.tabular(type.caption).copyWith(color: h.onAccent, height: 1.2),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );

    return HoloPressable(
      semanticLabel: semantics,
      semanticValue: selected ? 'selected' : null,
      selected: selected,
      onTap: onTap,
      scale: .96,
      focusRadius: HoloRadius.pill,
      child: onHold == null
          ? chip
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onLongPress: () {
                HoloHaptics.light();
                onHold!();
              },
              child: chip,
            ),
    );
  }
}

/// "+ New folder", the rail's last chip: the folder chips' 36 dp pill in a
/// 44 dp target with the same 16 dp padding, filled `accentSoft` with no
/// outline (user, 2026-11-10; was a dashed accent outline), "+" (16 dp) and
/// the label in `accentText`, 4 dp apart.
/// It dims to 40 % while a row is dragged (it is never a drop target).
class NewFolderChip extends StatelessWidget {
  const NewFolderChip({super.key, required this.onTap, this.dimmed = false});
  final VoidCallback onTap;
  final bool dimmed;

  static const label = 'New folder';

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return HoloPressable(
      semanticLabel: label,
      onTap: onTap,
      scale: .96,
      focusRadius: HoloRadius.pill,
      child: AnimatedOpacity(
        duration: context.motionDuration(HoloMotion.xs),
        opacity: dimmed ? .4 : 1,
        child: Container(
          constraints: const BoxConstraints(minHeight: 36, maxWidth: 220),
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4),
          decoration: BoxDecoration(color: h.accentSoft, borderRadius: BorderRadius.circular(HoloRadius.pill)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              HoloIcon(HoloIcons.plus, size: 16, color: h.accentText),
              const SizedBox(width: HoloSpace.s1),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: h.textStyles.secondary.copyWith(color: h.accentText, fontWeight: FontWeight.w500),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
