// The Download step's rows (private to onboarding_download_page.dart): the
// tick rows before the tap, the per-model rows after it, the GPU line.

part of 'onboarding_download_page.dart';

/// `.obm-row`: tick box · name (+ Needed / Optional) over its purpose · size
/// (or Ready, on the phone already). Needed and ready rows are locked.
class _TickRow extends StatelessWidget {
  const _TickRow({
    required this.pack,
    required this.on,
    required this.locked,
    required this.ready,
    required this.onTap,
  });

  final PhoneModelPack pack;
  final bool on;
  final bool locked;
  final bool ready;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final size = formatModelSize(pack.installedBytes);
    final badge = pack.needed ? 'Needed' : (pack.optional ? 'Optional' : null);
    void tap() {
      if (locked) return;
      HoloHaptics.selection();
      onTap();
    }

    return Semantics(
      container: true,
      checked: on,
      enabled: !locked,
      label: [pack.name, ?badge, pack.purpose, ready ? 'Ready, on this phone' : size].join('. '),
      onTap: locked ? null : tap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: locked ? null : tap,
        child: Container(
          key: ValueKey('ob-model-${pack.id}'),
          constraints: const BoxConstraints(minHeight: 72),
          color: h.surface,
          padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4, vertical: HoloSpace.s3),
          child: Row(
            children: [
              _TickBox(on: on, locked: locked),
              const SizedBox(width: HoloSpace.s3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: HoloSpace.s2,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(pack.name, style: h.textStyles.body.copyWith(fontWeight: FontWeight.w600, color: h.text)),
                        if (badge != null) _Badge(badge, needed: pack.needed),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(pack.purpose, style: h.textStyles.secondary.copyWith(color: h.textMuted, height: 1.35)),
                  ],
                ),
              ),
              const SizedBox(width: HoloSpace.s3),
              if (ready)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    HoloIcon(HoloIcons.checkCircle, size: 18, color: h.success),
                    const SizedBox(width: 4),
                    Text('Ready', style: h.textStyles.secondary.copyWith(fontWeight: FontWeight.w500, color: h.textMuted)),
                  ],
                )
              else
                Text(
                  size,
                  softWrap: false,
                  style: h.textStyles.secondary.copyWith(
                    fontWeight: FontWeight.w500,
                    color: h.textMuted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// `.obm-box`: 24 px, 7 px corners; ticked = accent ink with the tick drawn
/// in (220 ms, 40 ms late; reduced motion: it fades); locked = a paler ink.
class _TickBox extends StatelessWidget {
  const _TickBox({required this.on, required this.locked});
  final bool on;
  final bool locked;

  static const _size = 24.0;
  static const _drawTime = Duration(milliseconds: 260);
  static const _drawDelayMs = 40;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final rm = context.reduceMotion;
    final fill = !on ? null : (locked ? Color.lerp(h.surface, h.accentInk, .55) : h.accentInk);
    return AnimatedContainer(
      duration: rm ? Duration.zero : HoloMotion.xs,
      curve: HoloMotion.out,
      width: _size,
      height: _size,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(7),
        border: on ? null : Border.all(color: h.lineStrong, width: 2),
      ),
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: on ? 1 : 0),
        duration: rm ? HoloMotion.xs : _drawTime,
        curve: rm ? Curves.linear : Interval(_drawDelayMs / _drawTime.inMilliseconds, 1, curve: HoloMotion.out),
        builder: (context, t, _) => CustomPaint(
          size: const Size.square(_size),
          painter: _TickPainter(color: h.background, draw: rm ? (on ? 1 : 0) : t, opacity: rm ? t : 1),
        ),
      ),
    );
  }
}

class _TickPainter extends CustomPainter {
  _TickPainter({required this.color, required this.draw, required this.opacity});
  final Color color;

  /// How much of the tick is drawn, 0..1.
  final double draw;
  final double opacity;

  @override
  void paint(Canvas canvas, Size size) {
    if (draw <= 0 || opacity <= 0) return;
    // `M6 12.5 l4 4 8-9` in an 18 px box centred in the 24 px square.
    const k = 18 / 24;
    final o = (size.width - 18) / 2;
    final path = Path()
      ..moveTo(o + 6 * k, o + 12.5 * k)
      ..lineTo(o + 10 * k, o + 16.5 * k)
      ..lineTo(o + 18 * k, o + 7.5 * k);
    final metric = path.computeMetrics().first;
    canvas.drawPath(
      metric.extractPath(0, metric.length * draw),
      Paint()
        ..color = color.withValues(alpha: opacity)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6 * k
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_TickPainter old) => old.draw != draw || old.color != color || old.opacity != opacity;
}

/// `.badge` (Optional) / `.badge.is-req` with a lock (Needed).
class _Badge extends StatelessWidget {
  const _Badge(this.text, {required this.needed});
  final String text;
  final bool needed;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final ink = needed ? h.text : h.textMuted;
    return Container(
      constraints: const BoxConstraints(minHeight: 22),
      padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s2),
      decoration: BoxDecoration(
        color: needed ? h.accentSoft : h.raisedHigh,
        borderRadius: BorderRadius.circular(HoloRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (needed) ...[HoloIcon(HoloIcons.lock, size: 12, color: ink), const SizedBox(width: 4)],
          // A narrow row (a wide action button, large text) shortens the
          // label instead of overflowing.
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: h.textStyles.caption.copyWith(fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: .22, color: ink),
            ),
          ),
        ],
      ),
    );
  }
}

/// `.obm-gpu`: spinner / ✓ / ⓘ and one line.
class _GpuLine extends StatelessWidget {
  const _GpuLine({required this.phase, required this.text, required this.style});
  final GpuCheckPhase phase;
  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final Widget lead = switch (phase) {
      GpuCheckPhase.ok => HoloIcon(HoloIcons.checkCircle, size: 18, color: h.success),
      GpuCheckPhase.failed => HoloIcon(HoloIcons.info, size: 18, color: h.warning),
      _ => SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: h.accentInk)),
    };
    return Row(
      key: const ValueKey('ob-gpu-line'),
      children: [
        SizedBox(width: 18, child: Center(child: lead)),
        const SizedBox(width: HoloSpace.s2),
        Expanded(child: Text(text, style: style)),
      ],
    );
  }
}

/// A model row once the download started (`.phone-pk`, as on Settings ›
/// Local inference): creature or glyph · name (+ Optional) · purpose · line
/// · ✓ / Pause / Resume / Download · its own bar while it loads · "Use
/// mobile data" while it waits for Wi-Fi.
class _ModelRow extends StatelessWidget {
  const _ModelRow({
    required this.pack,
    required this.status,
    required this.onDownload,
    required this.onPause,
    required this.onResume,
    required this.onUseMobileData,
  });

  final PhoneModelPack pack;
  final LocalModelStatus status;

  final VoidCallback onDownload;
  final VoidCallback onPause;
  final VoidCallback onResume;
  final VoidCallback onUseMobileData;

  static const _artSize = 40.0;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final s = status;
    final name = pack.name;
    final creature = pack.creature;
    final Widget action = switch (s.phase) {
      LocalModelPhase.ready => Semantics(
          label: 'Ready',
          child: SizedBox(
            width: HoloSpace.touchTargetMin,
            height: HoloSpace.touchTargetMin,
            child: Center(child: HoloIcon(HoloIcons.checkCircle, size: 24, color: h.success)),
          ),
        ),
      LocalModelPhase.downloading || LocalModelPhase.checking || LocalModelPhase.waitingForWifi => HoloButton(
          label: 'Pause',
          kind: HoloButtonKind.tonal,
          minHeight: HoloSpace.touchTargetMin,
          semanticLabel: 'Pause the $name download',
          onTap: onPause,
        ),
      LocalModelPhase.paused => HoloButton(
          label: 'Resume',
          kind: HoloButtonKind.tonal,
          minHeight: HoloSpace.touchTargetMin,
          semanticLabel: 'Resume the $name download',
          onTap: onResume,
        ),
      LocalModelPhase.notDownloaded || LocalModelPhase.failed => HoloButton(
          label: 'Download',
          kind: HoloButtonKind.tonal,
          minHeight: HoloSpace.touchTargetMin,
          semanticLabel: 'Download $name, ${formatModelSize(pack.installedBytes)}',
          onTap: onDownload,
        ),
    };
    final showBar =
        s.phase == LocalModelPhase.downloading || s.phase == LocalModelPhase.checking || s.phase == LocalModelPhase.paused;

    return Container(
      key: ValueKey('ob-model-${pack.id}'),
      constraints: const BoxConstraints(minHeight: 72),
      color: h.surface,
      padding: const EdgeInsets.fromLTRB(HoloSpace.s4, HoloSpace.s3, HoloSpace.s3, HoloSpace.s3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ExcludeSemantics(
                child: Container(
                  width: _artSize,
                  height: _artSize,
                  decoration: BoxDecoration(
                    color: Color.lerp(h.background, h.accentSoft, .55),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  alignment: Alignment.center,
                  child: creature != null
                      ? OverflowBox(maxWidth: 36, maxHeight: 36, child: Creature(kind: creature, size: 36))
                      : HoloIcon(pack.glyph ?? HoloIcons.cpu, size: 22, color: h.accentInk),
                ),
              ),
              const SizedBox(width: HoloSpace.s3),
              Expanded(
                child: MergeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: HoloSpace.s2,
                        runSpacing: 2,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(name, style: h.textStyles.body.copyWith(fontWeight: FontWeight.w600, color: h.text)),
                          if (pack.optional) const _Badge('Optional', needed: false),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        pack.purpose,
                        style: h.textStyles.caption.copyWith(fontWeight: FontWeight.w400, color: h.textMuted, height: 1.35),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        phoneModelLine(pack, s),
                        style: h.textStyles.caption.copyWith(
                          fontWeight: FontWeight.w400,
                          color: s.phase == LocalModelPhase.failed ? h.danger : (s.ready ? h.textMuted : h.textSubtle),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: HoloSpace.s3),
              action,
            ],
          ),
          if (showBar)
            Padding(
              padding: const EdgeInsets.fromLTRB(_artSize + HoloSpace.s3, HoloSpace.s2, HoloSpace.s1, HoloSpace.s1),
              child: HairlineProgress(
                value: s.fraction,
                height: 4,
                color: s.phase == LocalModelPhase.paused ? h.textSubtle : h.accentInk,
                trackColor: h.raisedHigh,
                semanticsLabel: '$name download',
              ),
            ),
          if (s.phase == LocalModelPhase.waitingForWifi)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: HoloButton(
                label: 'Use mobile data',
                kind: HoloButtonKind.text,
                minHeight: HoloSpace.touchTargetMin,
                onTap: onUseMobileData,
              ),
            ),
        ],
      ),
    );
  }
}
