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

    Widget chip = AnimatedScale(
      scale: drop.hover ? 1.06 : 1,
      duration: context.motionDuration(HoloMotion.s),
      curve: HoloMotion.out,
      child: AnimatedOpacity(
        duration: context.motionDuration(HoloMotion.xs),
        opacity: dimmed ? .5 : 1,
        child: AnimatedContainer(
          key: chipKey,
          duration: context.motionDuration(HoloMotion.xs),
          curve: HoloMotion.out,
          // `.chip`: a 36 dp pill in a 44 dp tap target (4 dp transparent
          // border above and below; Q2 #6). The margin stays inside the box,
          // so taps and drop hits still cover all 44 dp.
          constraints: const BoxConstraints(minHeight: 36, maxWidth: 220),
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4),
          decoration: BoxDecoration(
            color: drop.hover ? h.accentSoft : bg,
            borderRadius: BorderRadius.circular(HoloRadius.pill),
            border: drop.hover ? Border.all(color: h.accentText, width: 1.5) : null,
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
              AnimatedSize(
                duration: context.motionDuration(HoloMotion.xs),
                curve: HoloMotion.out,
                alignment: Alignment.centerLeft,
                child: showCount
                    ? Padding(
                        padding: const EdgeInsetsDirectional.only(start: 6),
                        child: Text(
                          '$count',
                          style: HoloType.tabular(type.caption).copyWith(color: drop.hover ? h.accentText : ink),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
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

/// "+ New folder", the rail's last chip: a
/// 36 dp pill in a 44 dp target, a dashed 1.5 dp `accent` outline, no fill,
/// "+" (16 dp) and the label in `accentText`, 4 dp apart, 12 / 16 dp padding.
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
          child: CustomPaint(
            foregroundPainter: DashedPillPainter(color: h.accent),
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(HoloSpace.s3, 0, HoloSpace.s4, 0),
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
        ),
      ),
    );
  }
}

/// A dashed pill outline (CSS `1.5px dashed`, drawn inside the box).
class DashedPillPainter extends CustomPainter {
  const DashedPillPainter({required this.color, this.width = 1.5, this.dash = 4, this.gap = 3});
  final Color color;
  final double width;
  final double dash;
  final double gap;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(r.deflate(width / 2), Radius.circular(size.height / 2));
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width;
    for (final m in (Path()..addRRect(rrect)).computeMetrics()) {
      // Even dashes all the way round (no half dash where the path closes).
      final n = (m.length / (dash + gap)).floor().clamp(1, 1 << 20);
      final step = m.length / n;
      final on = step * dash / (dash + gap);
      for (var i = 0; i < n; i++) {
        canvas.drawPath(m.extractPath(i * step, i * step + on), paint);
      }
    }
  }

  @override
  bool shouldRepaint(DashedPillPainter old) =>
      old.color != color || old.width != width || old.dash != dash || old.gap != gap;
}
