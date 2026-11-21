import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/select_all_label.dart';
import '../../../core/widgets/glass_surface.dart';
import '../../../core/widgets/holo_icon.dart';
import '../widgets/transcript_states.dart';
import 'recording_bars.dart';

/// Select mode bar: "Save as voice clip" on its own row (D1, note 6: a
/// fifth button doesn't fit at 360 dp), then ✕ · "N lines selected" ·
/// Select all (Deselect all once all [total] are picked) · Copy.
class RecordingSelectBar extends StatelessWidget {
  const RecordingSelectBar({
    super.key,
    required this.count,
    required this.total,
    required this.onClose,
    required this.onSelectAll,
    required this.onCopy,
    required this.clipFrom,
    required this.onSaveClip,
  });
  final int count;

  /// Lines in the transcript.
  final int total;
  final VoidCallback onClose;
  final VoidCallback onSelectAll;
  final VoidCallback? onCopy;

  /// Whose lines are picked ("From Sarah"); null = not one speaker's, so
  /// Save as voice clip is off ("Pick lines from one speaker").
  final String? clipFrom;
  final void Function(BuildContext origin) onSaveClip;

  /// What the transcript list keeps clear above the bottom edge.
  static const double height = 116;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    final on = clipFrom != null;
    return GlassSurface(
      strong: true,
      borderRadius: BorderRadius.circular(HoloRadius.panel),
      padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s2, vertical: HoloSpace.s1),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(HoloSpace.s1, HoloSpace.s2, HoloSpace.s1, 0),
            child: Row(
              children: [
                // At the largest text on a narrow phone the label wraps
                // instead of pushing the row off the bar.
                Flexible(
                  flex: 3,
                  child: Builder(
                    builder: (ctx) => Opacity(
                      opacity: on ? 1 : .45,
                      child: HoloTonalButton(
                        label: 'Save as voice clip',
                        icon: HoloIcons.voiceMark,
                        onTap: on ? () => onSaveClip(ctx) : null,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: HoloSpace.s3),
                Expanded(
                  flex: 2,
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      on ? 'From $clipFrom' : 'Pick lines from one speaker',
                      style: t.caption.copyWith(color: holo.textMuted),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
          ),
          _selectRow(holo, t),
        ],
      ),
    );
  }

  /// ✕ · "N lines selected" · Select all · Copy.
  Widget _selectRow(HoloTheme holo, HoloType t) {
    return LayoutBuilder(
        builder: (context, c) => Row(
          children: [
            RecordingBarIcon(icon: HoloIcons.close, label: 'Leave selection', onTap: onClose),
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text(
                  '$count line${count == 1 ? '' : 's'} selected',
                  style: HoloType.tabular(t.rowTitle),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            // At the largest text on a narrow phone the pair shrinks to the
            // room left of the close button instead of overflowing.
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: math.max(0, c.maxWidth - HoloSpace.touchTarget)),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    HoloTextButton(label: selectAllLabel(picked: count, total: total), onTap: onSelectAll, color: holo.textMuted),
                    HoloTextButton(label: 'Copy', icon: HoloIcons.copy, onTap: onCopy),
                  ],
                ),
              ),
            ),
          ],
        ),
    );
  }
}
