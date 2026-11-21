import 'package:flutter/material.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/content_column.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/glass_surface.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/quiet_tabs.dart';
import '../../../core/widgets/scroll_blur_header.dart';

/// Sticky tabs: a page-colour wash at 82 % over strong glass,
/// then a 16 dp fade below (`.tabs::after`, 88 % → 0). Public for the Help
/// demos (D26), which draw the same bar.
class RecordingTabsBar extends StatelessWidget {
  const RecordingTabsBar({super.key, required this.controller, required this.height});
  final TabController controller;
  final double height;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final bg = holo.background.withValues(alpha: .82);
    // Wide screens: the bar's glass and fade run to the screen edges; the
    // tabs stay in the content column.
    return HoloBleed(
      background: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GlassSurface(
            strong: true,
            borderRadius: BorderRadius.zero,
            edge: false,
            shadow: const [],
            child: Container(height: height, color: bg),
          ),
          IgnorePointer(
            child: Container(
              height: 16,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [holo.background.withValues(alpha: .88), holo.background.withValues(alpha: 0)],
                ),
              ),
            ),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        // Stretch, or the content-width tab row is centred in the bar.
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: height,
            child: QuietTabs(
              controller: controller,
              labels: const ['Summary', 'Transcript', 'Chat'],
              semanticLabel: 'Recording sections',
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}

/// Back · title (once scrolled under) · trailing actions. Public, with
/// [RecordingBarIcon], for the Help demos (D26).
class RecordingTopBar extends StatelessWidget {
  const RecordingTopBar({
    super.key,
    required this.title,
    required this.showTitle,
    required this.onBack,
    required this.trailing,
    this.veilProgress = 0,
  });
  final String title;
  final bool showTitle;
  final VoidCallback onBack;
  final List<Widget> trailing;
  final double veilProgress;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final top = MediaQuery.paddingOf(context).top;
    final bleed = HoloBleed.sidesOf(context);
    return SizedBox(
      height: top + HoloSpace.topBar,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // Opaque (C1): the design's .d-bar sits above the scroll area, so
          // nothing shows between it and the mini-player; 1 px hairline once scrolled.
          // Wide screens: ground and hairline run to the screen edges.
          Positioned(
            left: -bleed.left,
            right: -bleed.right,
            top: 0,
            bottom: 0,
            child: IgnorePointer(
              child: HoloBleed.ground(context, ScrollBlurVeil(progress: veilProgress, opaque: true)),
            ),
          ),
          Positioned(
            top: top,
            left: HoloSpace.s2,
            right: HoloSpace.s2,
            height: HoloSpace.topBar,
            child: Row(
              children: [
                RecordingBarIcon(icon: HoloIcons.back, label: 'Back', onTap: onBack),
                Expanded(
                  child: AnimatedOpacity(
                    opacity: showTitle ? 1 : 0,
                    duration: context.motionDuration(HoloMotion.xs),
                    curve: HoloMotion.out,
                    child: IgnorePointer(
                      child: ExcludeSemantics(
                        excluding: !showTitle,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s1),
                          child: Text(
                            title,
                            style: holo.textStyles.barTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.start,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                ...trailing,
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class RecordingBarIcon extends StatelessWidget {
  const RecordingBarIcon({super.key, required this.icon, required this.label, required this.onTap});
  final HoloIcons icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return HoloPressable(
      onTap: onTap,
      semanticLabel: label,
      focusRadius: 24,
      child: SizedBox(
        width: HoloSpace.touchTarget,
        height: HoloSpace.touchTarget,
        child: Center(child: HoloIcon(icon, size: 24, color: context.holo.text)),
      ),
    );
  }
}
