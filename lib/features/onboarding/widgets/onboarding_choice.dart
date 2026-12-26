// `.ob-choice`: the radio tile of the setup steps (Choose your AI's
// provider rows; Where AI runs).

import 'package:flutter/material.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/holo_icon.dart';

/// `.oc-t` (16/600) and `.oc-meta` (12, text-2, tabular).
TextStyle obChoiceTitleStyle(HoloTheme h) => h.textStyles.body.copyWith(fontWeight: FontWeight.w600, color: h.text);
TextStyle obChoiceMetaStyle(HoloTheme h) =>
    HoloType.tabular(h.textStyles.caption.copyWith(fontWeight: FontWeight.w400, color: h.textMuted, height: 1.35));

/// `.ob-choice`: a radio tile (provider glyph, provider name over the model
/// it will use, the model's hour price, radio). Also the Where AI runs step.
class ObChoice extends StatelessWidget {
  const ObChoice({
    super.key,
    required this.selected,
    required this.title,
    required this.sub,
    required this.meta,
    required this.stackAbove,
    required this.glyph,
    required this.onTap,
    this.enabled = true,
    this.subMaxLines = 1,
    this.focusNode,
    this.onKeyEvent,
  });

  /// Keyboard focus for a radio group that arrows move through (Where AI
  /// runs); without it the tile isn't focusable, as before.
  final FocusNode? focusNode;
  final FocusOnKeyEventCallback? onKeyEvent;

  final bool selected;

  /// False greys the tile out: it can't be picked.
  final bool enabled;
  final String title;
  final String sub;

  /// Lines [sub] may take before it is cut (1 for a model name).
  final int subMaxLines;

  /// "$0.36/hr", "<1¢/hr", or "" (no price shown).
  final String meta;

  /// The page's widest name + gap + price: when the text column is narrower,
  /// the price moves under the model name.
  final double stackAbove;
  final HoloIcons glyph;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final bg = selected ? Color.lerp(h.surface, h.accentSoft, .7)! : h.surface;
    void tap() {
      if (selected || !enabled) return;
      HoloHaptics.selection();
      onTap();
    }

    final tile = Semantics(
      container: true,
      inMutuallyExclusiveGroup: true,
      checked: selected,
      enabled: enabled,
      label: [title, if (sub.isNotEmpty) sub, if (meta.isNotEmpty) meta].join('. '),
      onTap: enabled ? tap : null,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: tap,
        child: PressScale(
          child: AnimatedContainer(
            duration: HoloMotion.s,
            curve: HoloMotion.out,
            constraints: const BoxConstraints(minHeight: 64),
            padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4, vertical: HoloSpace.s3),
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(HoloRadius.panel)),
            // `box-shadow: inset 0 0 0 1.5px` (2 when picked): painted over
            // the row, so it takes no width from the text.
            foregroundDecoration: BoxDecoration(
              borderRadius: BorderRadius.circular(HoloRadius.panel),
              border: Border.all(color: selected ? h.accentInk : h.line, width: selected ? 2 : 1.5),
            ),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  // `.oc-ic`: the ground colour, 1 px inset line, 22 px icon.
                  decoration: BoxDecoration(
                    color: h.background,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: h.line),
                  ),
                  alignment: Alignment.center,
                  child: HoloIcon(glyph, size: 22, color: h.text),
                ),
                const SizedBox(width: HoloSpace.s3),
                Expanded(
                  child: LayoutBuilder(builder: (context, c) {
                    final stack = meta.isNotEmpty && stackAbove > c.maxWidth;
                    final metaText = Text(meta, style: obChoiceMetaStyle(h), maxLines: 1, softWrap: false);
                    final text = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: obChoiceTitleStyle(h)),
                        // `.oc-d` (compact): 12 px, text-2, one line,
                        // ellipsised; margin-top 2.
                        if (sub.isNotEmpty) ...[
                          const SizedBox(height: 3.5),
                          Text(
                            sub,
                            maxLines: subMaxLines,
                            overflow: TextOverflow.ellipsis,
                            style: h.textStyles.caption.copyWith(fontWeight: FontWeight.w400, color: h.textMuted, height: 1.35),
                          ),
                        ],
                        if (stack) metaText,
                      ],
                    );
                    if (meta.isEmpty || stack) return text;
                    return Row(
                      children: [
                        Expanded(child: text),
                        const SizedBox(width: HoloSpace.s3),
                        metaText,
                      ],
                    );
                  }),
                ),
                const SizedBox(width: HoloSpace.s3),
                _Radio(on: selected),
              ],
            ),
          ),
        ),
      ),
    );
    final node = focusNode;
    if (node == null) return enabled ? tile : Opacity(opacity: .45, child: tile);
    // Only the picked tile is a Tab stop; arrows move the pick (roving).
    return Focus(
      focusNode: node,
      skipTraversal: !selected,
      onKeyEvent: onKeyEvent,
      child: ListenableBuilder(
        listenable: node,
        builder: (context, child) => CustomPaint(
          foregroundPainter: node.hasFocus && FocusManager.instance.highlightMode == FocusHighlightMode.traditional
              ? _FocusRing(h.focus)
              : null,
          child: child,
        ),
        child: tile,
      ),
    );
  }
}

class _FocusRing extends CustomPainter {
  _FocusRing(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawRRect(
        RRect.fromRectAndRadius((Offset.zero & size).inflate(3), const Radius.circular(HoloRadius.panel + 3)),
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );

  @override
  bool shouldRepaint(_FocusRing old) => old.color != color;
}

class _Radio extends StatelessWidget {
  const _Radio({required this.on});
  final bool on;

  static const _pop = Cubic(.34, 1.56, .64, 1);

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final rm = context.reduceMotion;
    return Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: on ? h.accentInk : h.lineStrong, width: 2),
      ),
      padding: const EdgeInsets.all(3),
      child: AnimatedScale(
        scale: on ? 1 : .4,
        duration: rm ? Duration.zero : const Duration(milliseconds: 260),
        curve: _pop,
        child: AnimatedOpacity(
          opacity: on ? 1 : 0,
          duration: rm ? Duration.zero : HoloMotion.xs,
          curve: HoloMotion.out,
          child: DecoratedBox(
            decoration: BoxDecoration(color: h.accentInk, shape: BoxShape.circle),
          ),
        ),
      ),
    );
  }
}
