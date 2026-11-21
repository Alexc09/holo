import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// A phone outline: Settings › Local inference's row and its "Phone AI is
/// off" banner, and wherever work runs "on this phone" (1.1.8). Not one of
/// the [HoloIcons] set; silent for screen readers.
class PhoneGlyph extends StatelessWidget {
  const PhoneGlyph({super.key, this.size = 16, required this.color});
  final double size;
  final Color color;

  static const _svg = '<svg viewBox="0 0 24 24" fill="none" stroke="#000" stroke-width="1.75" '
      'stroke-linecap="round" stroke-linejoin="round"><rect x="6.5" y="2.75" width="11" height="18.5" rx="2.75"/>'
      '<path d="M10.5 18h3"/></svg>';

  @override
  Widget build(BuildContext context) => SvgPicture.string(
        _svg,
        width: size,
        height: size,
        colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
        excludeFromSemantics: true,
      );
}
