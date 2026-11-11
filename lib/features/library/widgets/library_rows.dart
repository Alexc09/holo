import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/content_direction.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/holo_icon.dart';
import '../../home/widgets/home_formatting.dart';

/// "FOLDERS" style group label.
class GroupLabel extends StatelessWidget {
  const GroupLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(HoloSpace.s1, HoloSpace.s2, HoloSpace.s1, HoloSpace.s2),
      child: Semantics(header: true, child: Text(text.toUpperCase(), style: context.holo.textStyles.sectionLabel)),
    );
  }
}

/// A solid `surface` card of rows with 2 px gaps and r16 corners (core `.group`).
class LibraryGroup extends StatelessWidget {
  const LibraryGroup({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(HoloRadius.panel),
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: 2), children[i]],
        ],
      ),
    );
  }
}

/// One full-width row: icon · label (wraps to 2 lines, then "…") · count · ›.
/// Every folder row is the same box, so highlight, width and press match.
class LibraryRow extends StatelessWidget {
  const LibraryRow({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.leading,
    this.count,
    this.chevron = true,
    this.chevronTurned = false,
    this.current = false,
    this.quiet = false,
    this.expanded,
    this.trailing,
    this.onHold,
    this.semanticHint,
  });

  final String label;
  final VoidCallback onTap;
  final HoloIcons? icon;
  final Widget? leading;
  final int? count;
  final bool chevron;
  final bool chevronTurned;
  final bool current;

  /// Secondary rows (New folder, Import audio): muted label.
  final bool quiet;
  final bool? expanded;

  /// Replaces count + chevron (a folder row's fixed-width trail).
  final Widget? trailing;
  final VoidCallback? onHold;
  final String? semanticHint;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    final row = Container(
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4, vertical: HoloSpace.s3),
      // Row parity: the current row is not tinted; `current`
      // only feeds the semantics.
      color: h.surface,
      child: Row(
        children: [
          if (leading != null) leading! else if (icon != null) HoloIcon(icon!, size: 22, color: h.textMuted),
          const SizedBox(width: HoloSpace.s3),
          Expanded(
            child: ExcludeSemantics(
              child: Text(
                label,
                // Folder names are user content; chrome labels detect as LTR.
                textDirection: contentDirection(label),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: type.body.copyWith(
                  fontWeight: FontWeight.w500,
                  height: 1.25,
                  color: quiet ? h.textMuted : h.text,
                ),
              ),
            ),
          ),
          // `.row-item` gap s3 between every part (label · count · ›).
          if (trailing != null) ...[
            const SizedBox(width: HoloSpace.s3),
            ExcludeSemantics(child: trailing!),
          ] else ...[
            if (count != null) ...[
              const SizedBox(width: HoloSpace.s3),
              Text('$count', style: HoloType.tabular(type.meta)),
            ],
            if (chevron) ...[
              const SizedBox(width: HoloSpace.s3),
              AnimatedRotation(
                duration: context.motionDuration(HoloMotion.s),
                curve: HoloMotion.out,
                turns: chevronTurned ? .25 : 0,
                child: HoloIcon(HoloIcons.chevRight, size: 20, color: h.textSubtle),
              ),
            ],
          ],
        ],
      ),
    );
    return Semantics(
      button: true,
      selected: current ? true : null,
      expanded: expanded,
      label: count == null ? label : '$label, ${plural(count!, 'recording')}',
      hint: semanticHint ?? (onHold == null ? null : 'Press and hold for folder options'),
      excludeSemantics: true,
      child: HoloPressable(
        onTap: onTap,
        scale: HoloMotionFixes.rowPressScale,
        focusRadius: 0,
        child: onHold == null
            ? row
            : GestureDetector(
                behavior: HitTestBehavior.opaque,
                onLongPress: () {
                  HoloHaptics.light();
                  onHold!();
                },
                child: row,
              ),
      ),
    );
  }
}

/// A folder's dot colour, from its place in the folder list: the speaker
/// palette, wrapping every 8 (`max(0, i) % 8`), so
/// the 9th folder starts over at the first colour. Library and All folders
/// share it.
Color folderDotColor(HoloTheme h, int index) => h.speakers[math.max(0, index) % 8];

/// A folder row: colour dot, name, count + › which cross-fade (160 ms, nothing
/// moves) into Rename / Delete in edit mode. Default: a quiet lock instead of
/// the trash.
///
/// The count + › sit in an 84 dp trail (`.hl-trail`, gap
/// 8) inside the row's 16 dp padding, and the two 48 dp buttons (`.hf-acts`)
/// lie over the row at 4 dp from its end edge: both end 100 dp from the edge,
/// so the label's width is the same in both modes.
class FolderRow extends StatelessWidget {
  const FolderRow({
    super.key,
    required this.folder,
    required this.count,
    required this.colorIndex,
    required this.current,
    required this.editing,
    required this.onTap,
    required this.onHold,
    required this.onRename,
    required this.onDelete,
  });

  final String folder;
  final int count;
  final int colorIndex;
  final bool current;
  final bool editing;
  final VoidCallback onTap;
  final VoidCallback onHold;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  /// `.hl-trail` min-width.
  static const double trailWidth = 84;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    final dot = Container(
      width: 12,
      height: 12,
      margin: const EdgeInsets.symmetric(horizontal: 5),
      decoration: BoxDecoration(color: folderDotColor(h, colorIndex), shape: BoxShape.circle),
    );
    final dur = context.motionDuration(HoloMotion.xs);
    final trail = SizedBox(
      width: trailWidth,
      child: AnimatedOpacity(
        duration: dur,
        curve: HoloMotion.out,
        opacity: editing ? 0 : 1,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Text('$count', style: HoloType.tabular(type.meta)),
            const SizedBox(width: HoloSpace.s2),
            HoloIcon(HoloIcons.chevRight, size: 20, color: h.textSubtle),
          ],
        ),
      ),
    );
    final row = LibraryRow(
      label: folder,
      leading: dot,
      count: count,
      current: current,
      onTap: onTap,
      onHold: editing ? null : onHold,
      trailing: trail,
      semanticHint: editing
          ? (folder == defaultFolder ? null : 'Double tap to rename')
          : 'Press and hold for folder options',
    );
    return Stack(
      children: [
        row,
        PositionedDirectional(
          top: 0,
          bottom: 0,
          end: 4,
          child: IgnorePointer(
            ignoring: !editing,
            child: ExcludeSemantics(
              excluding: !editing,
              child: AnimatedOpacity(
                duration: dur,
                curve: HoloMotion.out,
                opacity: editing ? 1 : 0,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Default: no Rename (its 48 dp slot stays, so the lock
                    // lines up with the other rows' trash).
                    if (folder == defaultFolder) ...[
                      const SizedBox(width: 48),
                      const DefaultFolderLock(),
                    ] else ...[
                      _ActButton(icon: HoloIcons.edit, label: 'Rename $folder', color: h.textMuted, onTap: onRename),
                      _ActButton(icon: HoloIcons.trash, label: 'Delete $folder', color: h.danger, onTap: onDelete),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// `.hf-act.is-locked`: Default's quiet lock in the trash's place (18 dp,
/// textSubtle at 55 %), with "Default can’t be renamed or deleted" on
/// long-press.
class DefaultFolderLock extends StatelessWidget {
  const DefaultFolderLock({super.key});

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return Tooltip(
      message: 'Default can’t be renamed or deleted',
      child: SizedBox.square(
        dimension: 48,
        child: Center(
          child: Opacity(opacity: .55, child: HoloIcon(HoloIcons.lock, size: 18, color: h.textSubtle)),
        ),
      ),
    );
  }
}

/// `.hf-hint`: one line per mode stacked in one cell (its height is the
/// taller one), cross-fading in 160 ms, so Edit ⇄ Done never moves anything
/// below it. Only the shown line is read out.
class FolderEditHint extends StatelessWidget {
  const FolderEditHint({super.key, required this.editing, required this.off, required this.on, required this.style});
  final bool editing;
  final String off;
  final String on;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final dur = context.motionDuration(HoloMotion.xs);
    Widget line(String text, bool shown) => ExcludeSemantics(
          excluding: !shown,
          child: AnimatedOpacity(
            duration: dur,
            curve: HoloMotion.out,
            opacity: shown ? 1 : 0,
            child: Text(text, style: style),
          ),
        );
    return Semantics(
      liveRegion: true,
      container: true,
      child: Stack(
        children: [
          SizedBox(width: double.infinity, child: line(off, !editing)),
          SizedBox(width: double.infinity, child: line(on, editing)),
        ],
      ),
    );
  }
}

class _ActButton extends StatelessWidget {
  const _ActButton({required this.icon, required this.label, required this.color, required this.onTap});
  final HoloIcons icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return HoloPressable(
      semanticLabel: label,
      onTap: onTap,
      scale: .94,
      focusRadius: HoloRadius.pill,
      child: SizedBox.square(
        dimension: 48,
        child: Center(child: HoloIcon(icon, size: 20, color: color)),
      ),
    );
  }
}

/// "customer 3" chip (Library tags, All folders).
class TagCountChip extends StatelessWidget {
  const TagCountChip({super.key, required this.tag, required this.count, required this.on, required this.onTap});
  final String tag;
  final int count;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    return HoloPressable(
      semanticLabel: '$tag, ${plural(count, 'recording')}',
      selected: on,
      onTap: onTap,
      scale: .96,
      focusRadius: HoloRadius.pill,
      // `.hl-tags .chip`: 36 tall, padding 0 s4, `--surface-2` fill. The 4 dp
      // above and below make the tap target 44 (callers drop the run gap).
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Container(
          constraints: const BoxConstraints(minHeight: 36, maxWidth: 260),
          padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4),
          decoration: BoxDecoration(color: on ? h.pill : h.raised, borderRadius: BorderRadius.circular(HoloRadius.pill)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  tag,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  // `.chip`: 14 w500 in `--text-2`; the count sits 6 + 6 away.
                  style: type.chip.copyWith(fontSize: 14, color: on ? h.onPill : h.textMuted),
                ),
              ),
              const SizedBox(width: HoloSpace.s3),
              Text(
                '$count',
                style: HoloType.tabular(type.caption).copyWith(color: on ? h.onPill.withValues(alpha: .7) : h.textSubtle),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
