// Theme option card:
// a mini screen drawn in that theme's own colours. The "✓ In use"
// pill is simply there; only the card presses.

import 'package:flutter/material.dart';

import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/theme/holo_tokens.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/holo_icon.dart';

class ThemeCard extends StatelessWidget {
  const ThemeCard({super.key, required this.id, required this.selected, required this.onTap});
  final HoloThemeId id;
  final bool selected;
  final VoidCallback onTap;

  /// The selected card's "✓ In use" pill.
  static const Key inUseKey = ValueKey('theme-card-in-use');

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final p = id.palette;
    final sw = p.swatches;
    final bg = sw[0], surf = sw[1], ink = sw[2];
    final g = p.gradientAccent;
    const aaStyle = TextStyle(
      fontFamily: HoloFonts.display,
      fontSize: 22,
      fontWeight: FontWeight.w600,
      height: 1,
      letterSpacing: -0.44,
    );
    // Room the corner pill must leave for "Aa" (padding + glyphs + 4).
    final aa = TextPainter(
      text: const TextSpan(text: 'Aa', style: aaStyle),
      textDirection: TextDirection.ltr,
      textScaler: TextScaler.noScaling,
    )..layout();
    final aaRoom = HoloSpace.s3 + aa.width + 4;
    aa.dispose();

    final preview = AspectRatio(
      aspectRatio: 4 / 3,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(HoloRadius.control),
          border: Border.all(color: h.line),
          color: bg,
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            // radial-gradient(120% 90% at 100% 0%, g2 40%) + (110% 80% at 0% 0%, g1 33%)
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: Alignment.topRight,
                    radius: 1.1,
                    colors: [g[1].withValues(alpha: .4), g[1].withValues(alpha: 0)],
                    stops: const [0, .62],
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: Alignment.topLeft,
                    radius: 1,
                    colors: [g[0].withValues(alpha: .33), g[0].withValues(alpha: 0)],
                    stops: const [0, .58],
                  ),
                ),
              ),
            ),
            // .preview.tp is a grid (auto auto 1fr auto, gap 8) with
            // overflow: hidden: on a narrow card the rows spill into the
            // bottom padding and get clipped instead of overflowing.
            LayoutBuilder(
              builder: (context, c) => SingleChildScrollView(
                physics: const NeverScrollableScrollPhysics(),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: c.maxHeight),
                  child: IntrinsicHeight(
                    child: Padding(
                      padding: const EdgeInsets.all(HoloSpace.s3),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Aa',
                            textScaler: TextScaler.noScaling,
                            style: aaStyle.copyWith(color: ink),
                          ),
                          const SizedBox(height: HoloSpace.s2),
                          // .tp-row: the design's generic `.preview i` rules win here,
                          // so the bars are 60 % × 10 and 90 % × 8 with 4 px ends.
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                            decoration: BoxDecoration(color: surf, borderRadius: BorderRadius.circular(HoloRadius.sm)),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                FractionallySizedBox(widthFactor: .6, child: _bar(ink.withValues(alpha: .8), 10)),
                                const SizedBox(height: 4),
                                FractionallySizedBox(widthFactor: .9, child: _bar(ink.withValues(alpha: .45), 8)),
                              ],
                            ),
                          ),
                          const SizedBox(height: HoloSpace.s2),
                          const Spacer(),
                          FractionallySizedBox(
                            widthFactor: .56,
                            child: Container(
                              height: 14,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(HoloRadius.pill),
                                gradient: HoloTheme.cssLinearGradient(g, 100, const [0, .55, 1]),
                              ),
                            ),
                          ),
                          const SizedBox(height: HoloSpace.s2),
                          // .tp-sw: four outlined pills (page, surface, ink, accent)
                          // squeezed into one row, as the design renders them.
                          _strip(c.maxWidth - 2 * HoloSpace.s3, sw, h.lineStrong),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // `.tp-check`: one "✓ In use" pill in the corner (24 tall,
            // padding 0 8 0 6, gap 4, check 14, xs/600, accent-ink fill, page
            // colour ink). Large text on a narrow card shrinks it to the room
            // beside "Aa" instead of covering it.
            if (selected)
              Positioned(
                top: HoloSpace.s2,
                right: HoloSpace.s2,
                left: aaRoom,
                child: Align(
                  alignment: Alignment.topRight,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.topRight,
                    child: Container(
                      key: inUseKey,
                      constraints: const BoxConstraints(minHeight: 24),
                      padding: const EdgeInsets.fromLTRB(6, 3, HoloSpace.s2, 3),
                      decoration: BoxDecoration(
                        color: h.accentInk,
                        borderRadius: BorderRadius.circular(HoloRadius.pill),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          HoloIcon(HoloIcons.check, size: 14, color: h.background),
                          const SizedBox(width: 4),
                          Text(
                            'In use',
                            maxLines: 1,
                            style: h.textStyles.caption
                                .copyWith(color: h.background, fontWeight: FontWeight.w600, height: 1),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );

    final card = Container(
      padding: const EdgeInsets.all(HoloSpace.s2),
      decoration: BoxDecoration(
        color: h.surface,
        borderRadius: BorderRadius.circular(HoloRadius.panel),
        border: Border.all(color: selected ? h.accentInk : h.surface, width: 2),
        boxShadow: selected
            ? [
                BoxShadow(color: h.background, spreadRadius: 2),
                BoxShadow(color: h.accentInk.withValues(alpha: .35), spreadRadius: 4),
              ]
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          preview,
          const SizedBox(height: HoloSpace.s2),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s1),
            child: Text(
              id.label,
              style: h.textStyles.secondary.copyWith(color: h.text, fontWeight: FontWeight.w600, height: 1.5),
            ),
          ),
          const SizedBox(height: HoloSpace.s2),
          Padding(
            padding: const EdgeInsets.fromLTRB(HoloSpace.s1, 0, HoloSpace.s1, HoloSpace.s1),
            child: Text(p.description, style: h.textStyles.caption.copyWith(fontWeight: FontWeight.w400)),
          ),
        ],
      ),
    );

    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      child: HoloPressable(
        onTap: onTap,
        semanticLabel: '${id.label} theme',
        semanticValue: p.description,
        selected: selected,
        scale: .97,
        focusRadius: HoloRadius.panel,
        child: card,
      ),
    );
  }

  static Widget _bar(Color c, double height) => Container(
    height: height,
    decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(4)),
  );

  /// Flex-basis 60 % / 90 % / 75 % / 12 px with 4 px gaps, shrunk to fit
  /// (CSS flex-shrink by basis); heights 10 / 8 / 8 / 8.
  static Widget _strip(double w, List<Color> sw, Color line) {
    const gap = 4.0;
    final basis = [w * .6, w * .9, w * .75, 12.0];
    final total = basis.fold<double>(0, (a, b) => a + b);
    final scale = ((w - gap * 3) / total).clamp(0.0, 1.0);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < 4; i++) ...[
          if (i > 0) const SizedBox(width: gap),
          Container(
            width: basis[i] * scale,
            height: i == 0 ? 10 : 8,
            decoration: BoxDecoration(
              color: sw[i],
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: line),
            ),
          ),
        ],
      ],
    );
  }
}
