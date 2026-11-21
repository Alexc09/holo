// The Voice profiles demo's add-a-clip tray (its last two steps), split out
// of voice_profiles_demo.dart to keep that file to the timeline. A part, so
// the drawn-to-match pieces stay private.

part of 'voice_profiles_demo.dart';

/// The add-a-clip tray on its last two steps: "Keep the best part" (the
/// real trimmer, its sub, Play selection and the Cancel / Next footer, as
/// add_clip_flow.dart's first step from picked lines) cross-fading to "Save
/// to" at [step]. [cut] 0 → 1 drags the window's end in from the picked
/// lines' length to the kept length, the end handle drawn [held] meanwhile;
/// [picked] lights Sarah's row (and turns Save on).
class _AddClipTray extends StatelessWidget {
  const _AddClipTray({
    required this.step,
    required this.cut,
    required this.held,
    required this.picked,
    required this.handleKey,
    required this.nextKey,
    required this.sarahKey,
    required this.saveKey,
    required this.speakerColor,
    required this.otherColor,
  });

  final double step, cut, picked;
  final bool held;
  final GlobalKey handleKey, nextKey, sarahKey, saveKey;
  final Color speakerColor, otherColor;

  static final _peaks = waveformBars('voice-profiles-demo', count: 64);

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    const clipMs = _StageState._clipMs, keptMs = _StageState._keptMs;
    // The window covers both passages, then its end comes in.
    final window = TrimWindow(sourceMs: clipMs, endMs: (clipMs - (clipMs - keptMs) * cut).round());
    final trim = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: HoloSpace.s3),
          // add_clip_bodies.dart `_TrimBody`: trimSourceName · length.
          child: Text(
            'Speaker B · ${_StageState._passages} passages · ${DurationFormat.length(const Duration(milliseconds: clipMs))}. '
            'Drag the handles to keep the clearest part.',
            style: type.secondary,
          ),
        ),
        VoiceTrimmer(
          window: window,
          peaks: _peaks,
          onChanged: (_) {},
          held: held ? TrimHandle.end : null,
          endHandleKey: handleKey,
        ),
        const SizedBox(height: HoloSpace.s3),
        Center(child: HoloTonalButton(label: 'Play selection', icon: HoloIcons.play, onTap: () {})),
        // The tray's pinned footer (16 above it, the body's padding below).
        const SizedBox(height: HoloSpace.s4),
        Row(
          children: [
            Expanded(child: HoloTonalButton(label: 'Cancel', expand: true, onTap: () {})),
            const SizedBox(width: HoloSpace.s2),
            Expanded(child: KeyedSubtree(key: nextKey, child: HoloPrimaryButton(label: 'Next', expand: true, onTap: () {}))),
          ],
        ),
      ],
    );
    // add_clip_flow.dart `_SaveToBody`: the sub, then the radio rows.
    final saveTo = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: HoloSpace.s3),
          child: Text('Whose voice is this ${voiceSec(keptMs)} clip?', style: type.secondary),
        ),
        _Bleed(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _OptRow(lead: HoloIcon(HoloIcons.plus, size: 22, color: h.textMuted), label: 'New person'),
              const SizedBox(height: 2),
              KeyedSubtree(
                key: sarahKey,
                child: _OptRow(
                  lead: SpeakerAvatar(name: _StageState._person, color: speakerColor, size: 36),
                  label: _StageState._person,
                  help: '${voiceSec(14000)} left',
                  on: picked,
                ),
              ),
              const SizedBox(height: 2),
              _OptRow(
                lead: SpeakerAvatar(name: 'Mike', color: otherColor, size: 36),
                label: 'Mike',
                help: '${voiceSec(18000)} left',
              ),
            ],
          ),
        ),
        const SizedBox(height: HoloSpace.s4),
        Row(
          children: [
            Expanded(child: HoloTonalButton(label: 'Back', expand: true, onTap: () {})),
            const SizedBox(width: HoloSpace.s2),
            Expanded(
              child: KeyedSubtree(
                key: saveKey,
                child: HoloPrimaryButton(label: 'Save', expand: true, enabled: picked >= 1, onTap: () {}),
              ),
            ),
          ],
        ),
      ],
    );
    return DemoTray(
      title: step < .5 ? 'Keep the best part' : 'Save to',
      back: step,
      // The tray's height goes from the trimmer's to Save to's as the steps
      // cross-fade (MorphingTray morphs its size between steps).
      body: _MorphHeight(
        t: step,
        children: [
          Visibility.maintain(visible: step < 1, child: Opacity(opacity: 1 - step, child: trim)),
          Visibility.maintain(visible: step > 0, child: Opacity(opacity: step, child: saveTo)),
        ],
      ),
    );
  }
}

/// A Save to radio row, drawn as add_clip_flow.dart's `_Opt` (radio): 52 dp
/// min, the lead (22 dp icon or 36 dp avatar), 16/500 label, 12 help;
/// accent-soft with a ✓ at the end when [on] (0 → 1).
class _OptRow extends StatelessWidget {
  const _OptRow({required this.lead, required this.label, this.help, this.on = 0});
  final Widget lead;
  final String label;
  final String? help;
  final double on;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final o = on.clamp(0.0, 1.0);
    return Container(
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3, vertical: HoloSpace.s2),
      decoration: BoxDecoration(
        color: h.accentSoft.withValues(alpha: h.accentSoft.a * o),
        borderRadius: BorderRadius.circular(HoloRadius.control),
      ),
      child: Row(
        children: [
          lead,
          const SizedBox(width: HoloSpace.s3),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: h.textStyles.body.copyWith(fontWeight: FontWeight.w500, color: h.text),
                ),
                if (help != null)
                  Text(help!, style: HoloType.tabular(h.textStyles.caption.copyWith(fontWeight: FontWeight.w400))),
              ],
            ),
          ),
          if (o > 0) ...[
            const SizedBox(width: HoloSpace.s3),
            Opacity(opacity: o, child: HoloIcon(HoloIcons.check, size: 20, color: h.accentText)),
          ],
        ],
      ),
    );
  }
}

/// `.opt-list`'s bleed: lays its child out [HoloSpace.s3] wider on each side
/// (CSS `margin: 0 -12px`), as add_clip_flow.dart's `_OptList`.
class _Bleed extends SingleChildRenderObjectWidget {
  const _Bleed({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderBleed();
}

class _RenderBleed extends RenderShiftedBox {
  _RenderBleed() : super(null);

  static const _b = HoloSpace.s3;

  @override
  void performLayout() {
    final c = child!;
    final w = constraints.maxWidth + 2 * _b;
    c.layout(constraints.copyWith(minWidth: w, maxWidth: w), parentUsesSize: true);
    (c.parentData! as BoxParentData).offset = const Offset(-_b, 0);
    size = constraints.constrain(Size(constraints.maxWidth, c.size.height));
  }
}

/// Two children laid out at the full width, top-aligned on each other; its
/// height goes from the first's ([t] 0) to the second's ([t] 1), clipped.
class _MorphHeight extends MultiChildRenderObjectWidget {
  const _MorphHeight({required this.t, required super.children});
  final double t;

  @override
  _RenderMorphHeight createRenderObject(BuildContext context) => _RenderMorphHeight(t);

  @override
  void updateRenderObject(BuildContext context, _RenderMorphHeight renderObject) => renderObject.t = t;
}

class _RenderMorphHeight extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, StackParentData>, RenderBoxContainerDefaultsMixin<RenderBox, StackParentData> {
  _RenderMorphHeight(this._t);
  double _t;
  set t(double v) {
    if (v == _t) return;
    _t = v;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! StackParentData) child.parentData = StackParentData();
  }

  @override
  void performLayout() {
    final w = constraints.maxWidth;
    final heights = <double>[];
    for (var c = firstChild; c != null; c = childAfter(c)) {
      c.layout(BoxConstraints.tightFor(width: w), parentUsesSize: true);
      heights.add(c.size.height);
    }
    final a = heights.isEmpty ? 0.0 : heights.first, b = heights.isEmpty ? 0.0 : heights.last;
    size = constraints.constrain(Size(w, a + (b - a) * _t.clamp(0.0, 1.0)));
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      context.pushClipRect(needsCompositing, offset, Offset.zero & size, defaultPaint);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
