import 'package:flutter/widgets.dart';

import '../theme/holo_theme_ext.dart';

/// Ghost skeletons: faint, STATIC outlines of what will appear.
/// No shimmer; the live
/// state is shown elsewhere (thinking bars, progress).
///
/// Tones (text colour at): [SkeletonTone.faint] 7 % (lines on empty tabs),
/// [SkeletonTone.base] 8 % (default), [SkeletonTone.strong] 10 % (a heading
/// line). Wrap a set in [SkeletonGroup] for spacing, the downward fade and one
/// "Loading" label for TalkBack.
enum SkeletonTone {
  faint(0.07),
  base(0.08),
  strong(0.10);

  const SkeletonTone(this.alpha);
  final double alpha;
}

Color _ink(BuildContext context, SkeletonTone tone, Color? color) =>
    color ?? context.holo.text.withValues(alpha: tone.alpha);

/// A text line placeholder. Give a fixed [width] or a [widthFactor] of the
/// available width (default 60 %).
class SkeletonLine extends StatelessWidget {
  const SkeletonLine({
    super.key,
    this.width,
    this.widthFactor = 0.6,
    this.height = 12,
    this.tone = SkeletonTone.base,
    this.color,
  });

  /// A heading line: 14 tall, 10 %.
  const SkeletonLine.heading({super.key, this.width, this.widthFactor = 0.45, this.color})
      : height = 14,
        tone = SkeletonTone.strong;

  /// A small meta line: 9 tall.
  const SkeletonLine.small({super.key, this.width, this.widthFactor = 0.35, this.tone = SkeletonTone.base, this.color})
      : height = 9;

  final double? width;
  final double widthFactor;
  final double height;
  final SkeletonTone tone;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final box = DecoratedBox(
      decoration: BoxDecoration(
        color: _ink(context, tone, color),
        borderRadius: BorderRadius.circular(height / 2),
      ),
      child: SizedBox(width: width ?? double.infinity, height: height),
    );
    if (width != null) return Align(alignment: AlignmentDirectional.centerStart, child: box);
    return FractionallySizedBox(
      alignment: AlignmentDirectional.centerStart,
      widthFactor: widthFactor.clamp(0.0, 1.0),
      child: box,
    );
  }
}

/// A round placeholder (avatar 28–32, bullet 6).
class SkeletonCircle extends StatelessWidget {
  const SkeletonCircle({super.key, this.size = 28, this.tone = SkeletonTone.faint, this.color});

  final double size;
  final SkeletonTone tone;
  final Color? color;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: size,
        child: DecoratedBox(
          decoration: BoxDecoration(color: _ink(context, tone, color), shape: BoxShape.circle),
        ),
      );
}

/// A block placeholder (tile, chat bubble, card).
class SkeletonBox extends StatelessWidget {
  const SkeletonBox({
    super.key,
    this.width,
    this.height = 44,
    this.borderRadius = const BorderRadius.all(Radius.circular(HoloRadius.panel)),
    this.tone = SkeletonTone.base,
    this.color,
  });

  final double? width;
  final double height;
  final BorderRadius borderRadius;
  final SkeletonTone tone;
  final Color? color;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: width,
        height: height,
        child: DecoratedBox(
          decoration: BoxDecoration(color: _ink(context, tone, color), borderRadius: borderRadius),
        ),
      );
}

/// Lays skeleton pieces out in a column ([gap] apart), optionally fading out
/// downward (`.d-ghost`: opaque to 25 %, gone by 96 %), and gives the set one
/// semantics label instead of N empty boxes. Never interactive.
class SkeletonGroup extends StatelessWidget {
  const SkeletonGroup({
    super.key,
    required this.children,
    this.gap = HoloSpace.s4,
    this.fadeOut = false,
    this.semanticLabel = 'Loading',
  });

  final List<Widget> children;
  final double gap;
  final bool fadeOut;

  /// Read by TalkBack; null to stay silent (the screen announces itself).
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    Widget col = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) SizedBox(height: gap),
          children[i],
        ],
      ],
    );
    if (fadeOut) {
      col = ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (r) => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF000000), Color(0xFF000000), Color(0x00000000)],
          stops: [0, 0.25, 0.96],
        ).createShader(r),
        child: col,
      );
    }
    return IgnorePointer(
      child: Semantics(
        label: semanticLabel,
        excludeSemantics: true,
        container: semanticLabel != null,
        child: col,
      ),
    );
  }
}
