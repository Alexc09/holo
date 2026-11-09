import 'package:flutter/material.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/holo_logo.dart';

/// A 48 dp icon button straight on the page (no box, band or ripple).
class HomeBarButton extends StatelessWidget {
  const HomeBarButton({super.key, required this.icon, required this.label, required this.onTap, this.color});
  final HoloIcons icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return HoloPressable(
      semanticLabel: label,
      onTap: onTap,
      scale: .94,
      focusRadius: HoloRadius.pill,
      child: SizedBox.square(
        dimension: HoloSpace.touchTarget,
        child: Center(child: HoloIcon(icon, size: 24, color: color ?? h.text)),
      ),
    );
  }
}

/// Home top bar: ☰ · Voice-bars mark + "holo" (tap → list to
/// the top) · 🔍 · ⚙. Fully transparent; the scroll-linked veil behind it is
/// `ScrollBlurHeader`, which hosts this as its child.
class HomeTopBar extends StatelessWidget {
  const HomeTopBar({
    super.key,
    required this.onMenu,
    required this.onBrand,
    required this.onSearch,
    required this.onSettings,
  });

  final VoidCallback onMenu;
  final VoidCallback onBrand;
  final VoidCallback onSearch;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return SizedBox(
      height: HoloSpace.topBar,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(HoloSpace.s1, 0, HoloSpace.s2, 0),
            child: Row(
              children: [
                HomeBarButton(icon: HoloIcons.menu, label: 'Open library', onTap: onMenu),
                const Spacer(),
                HomeBarButton(icon: HoloIcons.search, label: 'Search recordings', onTap: onSearch),
                HomeBarButton(icon: HoloIcons.gear, label: 'Settings', onTap: onSettings),
              ],
            ),
          ),
          HoloPressable(
            semanticLabel: 'holo. Back to the top of the list',
            onTap: onBrand,
            scale: .97,
            focusRadius: HoloRadius.pill,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s2, vertical: HoloSpace.s2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const HoloLogo(size: 20, gradient: true),
                  const SizedBox(width: 6),
                  Text('holo', style: h.textStyles.barTitle.copyWith(fontSize: 16, letterSpacing: -.16)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The bar in search mode: ← · a full-width field · ✕ (clear). The field
/// owns its controller (text fields live in their own
/// StatefulWidget).
class HomeSearchBar extends StatefulWidget {
  const HomeSearchBar({
    super.key,
    required this.query,
    required this.onChanged,
    required this.onSubmitted,
    required this.onClose,
  });

  final String query;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClose;

  @override
  State<HomeSearchBar> createState() => _HomeSearchBarState();
}

class _HomeSearchBarState extends State<HomeSearchBar> {
  late final TextEditingController _controller = TextEditingController(text: widget.query);

  @override
  void didUpdateWidget(HomeSearchBar old) {
    super.didUpdateWidget(old);
    if (widget.query != _controller.text) {
      _controller.value = TextEditingValue(
        text: widget.query,
        selection: TextSelection.collapsed(offset: widget.query.length),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    return SizedBox(
      height: HoloSpace.topBar,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(HoloSpace.s1, 0, HoloSpace.s4, 0),
        child: Row(
          children: [
            HomeBarButton(icon: HoloIcons.back, label: 'Close search', onTap: widget.onClose),
            Expanded(
              child: Container(
                height: 48,
                padding: const EdgeInsets.only(left: HoloSpace.s4),
                decoration: BoxDecoration(
                  color: h.surface,
                  borderRadius: BorderRadius.circular(HoloRadius.pill),
                  // Focused field: a 2 px accent ring, no leading glyph (design).
                  border: Border.all(color: h.accent, width: 2),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _controller,
                        autofocus: true,
                        textInputAction: TextInputAction.search,
                        style: type.body.copyWith(fontSize: 15),
                        decoration: InputDecoration(
                          isCollapsed: true,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          filled: false,
                          hintText: 'Search titles, tags and transcripts',
                          hintStyle: type.body.copyWith(fontSize: 15, color: h.textSubtle),
                        ),
                        onChanged: widget.onChanged,
                        onSubmitted: widget.onSubmitted,
                      ),
                    ),
                    AnimatedOpacity(
                      duration: context.motionDuration(HoloMotion.xs),
                      opacity: widget.query.isEmpty ? 0 : 1,
                      child: IgnorePointer(
                        ignoring: widget.query.isEmpty,
                        child: HomeBarButton(
                          icon: HoloIcons.close,
                          label: 'Clear search',
                          color: h.textMuted,
                          onTap: () {
                            _controller.clear();
                            widget.onChanged('');
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
