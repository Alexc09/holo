import 'package:flutter/material.dart';

import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/glass_mic.dart';

/// Empty library (copy per D-H7): the 3D glass microphone,
/// "Nothing recorded yet", one line, "Record is right below" and Import audio.
/// Short screens use the 58 dp mic so nothing scrolls.
class HomeEmptyState extends StatelessWidget {
  const HomeEmptyState({super.key, required this.onImport, this.onMicShown, required this.short});
  final VoidCallback onImport;
  /// Fires once when the mic has had its first frame (the Record pill's
  /// beckon ring pulses once).
  final VoidCallback? onMicShown;
  final bool short;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    return Padding(
      padding: EdgeInsets.fromLTRB(HoloSpace.s6, 0, HoloSpace.s6, short ? HoloSpace.s2 : HoloSpace.s6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          GlassMic(size: short ? GlassMic.short : GlassMic.large, onFirstVisible: onMicShown),
          SizedBox(height: short ? 4 : HoloSpace.s2),
          Semantics(
            header: true,
            child: Text(
              'Nothing recorded yet',
              textAlign: TextAlign.center,
              style: type.dialogTitle.copyWith(fontWeight: FontWeight.w600, letterSpacing: -.44),
            ),
          ),
          const SizedBox(height: HoloSpace.s2),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 300),
            child: Text(
              'Tap Record and talk. holo writes it down and sums it up. You can ask it questions too.',
              textAlign: TextAlign.center,
              style: type.secondary.copyWith(height: 1.5),
            ),
          ),
          SizedBox(height: short ? HoloSpace.s2 : HoloSpace.s4),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 20,
                height: 20,
                decoration: BoxDecoration(color: h.surface, shape: BoxShape.circle),
                child: Center(
                  child: RotatedBox(quarterTurns: 2, child: HoloIcon(HoloIcons.arrowUp, size: 14, color: h.textMuted)),
                ),
              ),
              const SizedBox(width: 6),
              Text('Record is right below',
                  style: type.caption.copyWith(fontWeight: FontWeight.w600, color: h.textMuted, letterSpacing: .24)),
            ],
          ),
          SizedBox(height: short ? HoloSpace.s2 : HoloSpace.s5),
          HoloPressable(
            semanticLabel: 'Import audio',
            onTap: onImport,
            scale: .97,
            focusRadius: HoloRadius.pill,
            // Tonal button (design): raised fill, text ink, 14 w600.
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s5),
              decoration: BoxDecoration(color: h.raised, borderRadius: BorderRadius.circular(HoloRadius.pill)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  HoloIcon(HoloIcons.fileUp, size: 20, color: h.text),
                  const SizedBox(width: HoloSpace.s2),
                  Text('Import audio', style: type.button.copyWith(fontSize: 14, color: h.text)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The smaller empties: "This folder is empty", "Nothing matches", search.
/// The small (40 dp) glass mic, stage 124 × 100, over the copy.
class SmallEmptyState extends StatelessWidget {
  const SmallEmptyState({
    super.key,
    required this.title,
    required this.body,
    this.actionLabel,
    this.onAction,
  });
  final String title;
  final String body;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    return Padding(
      padding: const EdgeInsets.fromLTRB(HoloSpace.s6, HoloSpace.s5, HoloSpace.s6, HoloSpace.s6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const GlassMic(size: GlassMic.small),
          const SizedBox(height: HoloSpace.s2),
          Text(title, textAlign: TextAlign.center, style: type.barTitle),
          const SizedBox(height: HoloSpace.s2),
          // `.empty p`: max-width 30ch.
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: _ch(context, type.secondary) * 30),
            child: Text(body, textAlign: TextAlign.center, style: type.secondary.copyWith(height: 1.5)),
          ),
          if (actionLabel != null && onAction != null) ...[
            // `.empty-3d` gap s2 + `.btn` margin-top s2.
            const SizedBox(height: HoloSpace.s4),
            HoloPressable(
              semanticLabel: actionLabel!,
              onTap: onAction!,
              scale: .97,
              focusRadius: HoloRadius.pill,
              // `.btn-tonal`: surface fill, text ink, 14 w600, sized to its label.
              child: Container(
                // No `alignment`: with it the box would stretch to the column's width.
                constraints: const BoxConstraints(minHeight: 56),
                padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s6),
                decoration: BoxDecoration(color: h.surface, borderRadius: BorderRadius.circular(HoloRadius.pill)),
                child: Center(
                  widthFactor: 1,
                  child: Text(actionLabel!, style: type.button.copyWith(fontSize: 14, color: h.text)),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// CSS `1ch`: the advance of "0" in [style] at the current text scale.
double _ch(BuildContext context, TextStyle style) {
  final tp = TextPainter(
    text: TextSpan(text: '0', style: style),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  final w = tp.width;
  tp.dispose();
  return w;
}
