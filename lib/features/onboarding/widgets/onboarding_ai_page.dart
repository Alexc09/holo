// Step 2 · Choose your AI: two jobs,
// one radio group each. Speech to text: Google Gemini · OpenAI · Meta
// (Gemini first and picked by default since 1.1.2; OpenAI's row says "Ends
// Feb 2027"); summaries, chat and tags: OpenAI · Anthropic · Google Gemini ·
// OpenRouter · AWS Bedrock, Gemini by default since 1.1.2, so one Google
// Gemini key covers both (P1's ApiProvider lists and default models). Each row reads provider · model · "$/hr" (the model-menu anatomy,
// S3); the button is just "Continue" and the muted line
// under it says how many keys come next. Continue saves the defaults shown.
// Continue stays greyed until the page has been scrolled to its end (or fits
// without scrolling), so the second job is seen too; until then a fade and a
// bobbing down-arrow over the body's bottom edge show there is more.

import 'dart:math' as math;

import 'package:flutter/gestures.dart' show Drag;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/motion/motion.dart';
import '../../../core/services/key_health.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/theme/holo_tokens.dart' show HoloShared;
import '../../../core/utils/constants.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/holo_icon.dart';
import '../providers/onboarding_provider.dart';
import 'onboarding_kit.dart';

/// A built-in model by id; null for ids the app doesn't list yet.
AIModel? _model(String id) {
  for (final m in [...AppConstants.transcriptionModels, ...AppConstants.availableModels]) {
    if (m.id == id) return m;
  }
  return null;
}

/// One choice row's text: the provider, the model it will use (led by its
/// notice: "Ends Feb 2027 · GPT-4o Transcribe") and that model's hour price
/// ("$0.36/hr", "<1¢/hr"; "" when the rate is unknown).
typedef _Row = ({ApiProvider p, String model, String meta});

_Row _row(ApiProvider p, String modelId) {
  final m = _model(modelId);
  final name = m?.displayName ?? '';
  final notice = m?.notice;
  return (p: p, model: notice == null ? name : '$notice · $name', meta: ApiPricing.formatCostPerHour(modelId));
}

/// `.oc-t` (16/600) and `.oc-meta` (12, text-2, tabular).
TextStyle _titleStyle(HoloTheme h) => h.textStyles.body.copyWith(fontWeight: FontWeight.w600, color: h.text);
TextStyle _metaStyle(HoloTheme h) =>
    HoloType.tabular(h.textStyles.caption.copyWith(fontWeight: FontWeight.w400, color: h.textMuted, height: 1.35));

double _textWidth(BuildContext context, String text, TextStyle style) {
  final tp = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final w = tp.width;
  tp.dispose();
  return w;
}

/// Row glyph per provider: a non-creature tile and
/// the same generic icons as Settings → API keys; no brand logos. The design
/// shows each row's default-model creature, but every default is the
/// cheapest tier, so those creatures were identical and told nothing apart.
HoloIcons _glyph(ApiProvider p) => switch (p) {
      ApiProvider.openai => HoloIcons.globe,
      ApiProvider.anthropic => HoloIcons.prompt,
      ApiProvider.gemini => HoloIcons.sun,
      ApiProvider.openrouter => HoloIcons.share,
      ApiProvider.bedrock => HoloIcons.cpu,
      ApiProvider.meta => HoloIcons.captions,
      ApiProvider.deepgram => HoloIcons.waveform,
      ApiProvider.openaiCompatible => HoloIcons.sliders,
    };

/// How close to the end of the body counts as "scrolled to the bottom".
const _bottomSlack = 4.0;

class OnboardingAiPage extends ConsumerStatefulWidget {
  const OnboardingAiPage({super.key});

  @override
  ConsumerState<OnboardingAiPage> createState() => _OnboardingAiPageState();
}

class _OnboardingAiPageState extends ConsumerState<OnboardingAiPage> {
  final _scroll = ScrollController();

  /// Null until the body has been laid out once.
  bool? _seenAll;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Once the end of the body has been on screen (scrolled to, or it fits),
  /// Continue stays on; re-checked on every scroll and layout change.
  bool _onScroll(Notification n) {
    final ScrollMetrics? m = switch (n) {
      ScrollMetricsNotification(depth: 0) => n.metrics,
      ScrollUpdateNotification(depth: 0) => n.metrics,
      _ => null,
    };
    if (m == null || _seenAll == true) return false;
    final seen = m.extentAfter <= _bottomSlack;
    if (seen != _seenAll) setState(() => _seenAll = seen);
    return false;
  }

  void _scrollToEnd() {
    if (!_scroll.hasClients) return;
    final end = _scroll.position.maxScrollExtent;
    if (context.reduceMotion) {
      _scroll.jumpTo(end);
    } else {
      _scroll.animateTo(end, duration: const Duration(milliseconds: 500), curve: HoloMotion.inOut);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(onboardingProvider);
    final notifier = ref.read(onboardingProvider.notifier);

    final names = s.keyProviders.map(providerName).toList();
    final note = names.length == 1
        ? 'One ${names.first} key covers both.'
        : 'You’ll add two keys next: ${names.join(' and ')}.';

    final voice = [for (final p in voiceProviders) _row(p, voiceModelFor(p))];
    final text = [for (final p in textProviders) _row(p, textModelsFor(p).chat)];

    // With large text, a row whose name and price don't fit side by side
    // stacks the price under the model, decided for the whole page (widest
    // name + price) so the prices line up, as the model menu does.
    final h = context.holo;
    double stackAbove = 0;
    for (final r in [...voice, ...text]) {
      if (r.meta.isEmpty) continue;
      final w = _textWidth(context, providerName(r.p), _titleStyle(h)) +
          HoloSpace.s3 +
          _textWidth(context, r.meta, _metaStyle(h));
      if (w > stackAbove) stackAbove = w;
    }

    Widget choice(_Row r, {required bool selected, required VoidCallback onTap}) => _Choice(
          selected: selected,
          title: providerName(r.p),
          sub: r.model,
          meta: r.meta,
          stackAbove: stackAbove,
          glyph: _glyph(r.p),
          onTap: onTap,
        );

    final seenAll = _seenAll == true;
    return NotificationListener<Notification>(
      onNotification: _onScroll,
      child: ObPage(
        controller: _scroll,
        wrapScroll: (scroll) =>
            _ScrollCue(show: _seenAll == false, onTap: _scrollToEnd, controller: _scroll, child: scroll),
        body: [
          const ObTitle('Which AI should holo use?'),
          const ObLead('holo uses AI for two jobs. Bring your own key and pay the provider only for what you use.'),
          _Job(
            title: 'Turn speech into text',
            sub: 'Transcripts, who said what',
            children: [
              for (final r in voice) choice(r, selected: s.voice == r.p, onTap: () => notifier.pickVoice(r.p)),
            ],
          ),
          _Job(
            title: 'Summaries, chat and tags',
            sub: 'Reads the transcript',
            children: [
              for (final r in text) choice(r, selected: s.text == r.p, onTap: () => notifier.pickText(r.p)),
            ],
          ),
        ],
        // `.ob-foot` (gap s2): "Continue", then the key line under it, so two
        // long provider names can't widen the button.
        footer: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ObPrimaryButton(label: 'Continue', onPressed: seenAll ? () => notifier.next(from: OnboardingStep.ai) : null),
            const SizedBox(height: HoloSpace.s2),
            _KeyLine(note),
          ],
        ),
      ),
    );
  }
}

/// While the body still hides its end: its last 48 dp fade into the page
/// ground (a mask, so the ambient glow shows through) and a muted down-arrow
/// sits in that fade, bobbing 4 dp once every 3 s (it stays still under reduced
/// motion). Tapping the arrow scrolls to the end; a drag that starts on it
/// scrolls the body like a drag anywhere else (the arrow sits over the scroll
/// view, so it hands the drag to [controller]). Both fade out in 180 ms.
class _ScrollCue extends StatefulWidget {
  const _ScrollCue({required this.show, required this.onTap, required this.controller, required this.child});
  final bool show;
  final VoidCallback onTap;
  final ScrollController controller;
  final Widget child;

  @override
  State<_ScrollCue> createState() => _ScrollCueState();
}

class _ScrollCueState extends State<_ScrollCue> with SingleTickerProviderStateMixin {
  static const _fade = 48.0;
  static const _fadeTime = Duration(milliseconds: 180);
  static const _bobRise = 4.0;

  /// One bob (700 ms) then a rest, per 3 s cycle.
  late final AnimationController _bob = AnimationController(vsync: this, duration: const Duration(seconds: 3));
  bool _still = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = context.reduceMotion || MediaQuery.accessibleNavigationOf(context);
    _syncBob();
  }

  @override
  void didUpdateWidget(_ScrollCue old) {
    super.didUpdateWidget(old);
    if (old.show != widget.show) _syncBob();
  }

  void _syncBob() {
    if (widget.show && !_still) {
      if (!_bob.isAnimating) _bob.repeat();
    } else {
      _bob.stop();
      _bob.value = 0;
    }
  }

  @override
  void dispose() {
    _bob.dispose();
    super.dispose();
  }

  /// The body's drag while a drag that started on the arrow lasts.
  Drag? _drag;

  void _dragStart(DragStartDetails d) {
    final c = widget.controller;
    if (!c.hasClients) return;
    _drag = c.position.drag(d, () => _drag = null);
  }

  void _dragEnd(DragEndDetails d) {
    _drag?.end(d);
    _drag = null;
  }

  void _dragCancel() {
    _drag?.cancel();
    _drag = null;
  }

  double get _bobOffset {
    final p = _bob.value * 3000 / 700;
    if (p >= 1) return 0;
    return _bobRise * Curves.easeInOut.transform(p < .5 ? p * 2 : (1 - p) * 2);
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return Stack(
      children: [
        Positioned.fill(
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: widget.show ? 1 : 0),
            duration: _fadeTime,
            curve: HoloMotion.out,
            child: widget.child,
            builder: (context, v, child) => ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (rect) => LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [HoloShared.white, HoloShared.white, HoloShared.white.withValues(alpha: 1 - v)],
                stops: [0, math.max(0, 1 - _fade / math.max(rect.height, 1)), 1],
              ).createShader(rect),
              child: child,
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: IgnorePointer(
            ignoring: !widget.show,
            child: ExcludeSemantics(
              excluding: !widget.show,
              child: AnimatedOpacity(
                key: const ValueKey('ob-scroll-cue'),
                opacity: widget.show ? 1 : 0,
                duration: _fadeTime,
                curve: HoloMotion.out,
                child: Center(
                  // Taps scroll to the end; a drag scrolls the body.
                  child: GestureDetector(
                    onVerticalDragStart: _dragStart,
                    onVerticalDragUpdate: (d) => _drag?.update(d),
                    onVerticalDragEnd: _dragEnd,
                    onVerticalDragCancel: _dragCancel,
                    excludeFromSemantics: true,
                    child: HoloPressable(
                    onTap: widget.onTap,
                    semanticLabel: 'Scroll down to see summaries, chat and tags',
                    focusRadius: HoloRadius.pill,
                    child: SizedBox(
                      width: 48,
                      height: 48,
                      child: Center(
                        child: AnimatedBuilder(
                          animation: _bob,
                          builder: (context, child) => Transform.translate(
                            key: const ValueKey('ob-scroll-cue-arrow'),
                            offset: Offset(0, _bobOffset),
                            child: child,
                          ),
                          child: HoloIcon(HoloIcons.chevDown, size: 22, color: h.textMuted),
                        ),
                      ),
                    ),
                  ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// `.ob-cta-note`: a muted centred line under the CTA (14/1.35, text-2) led
/// by a 16 px key, announced when it changes (`role="status"`).
class _KeyLine extends StatelessWidget {
  const _KeyLine(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final style = h.textStyles.secondary.copyWith(color: h.textMuted, height: 1.35);
    return Semantics(
      liveRegion: true,
      container: true,
      label: text,
      excludeSemantics: true,
      child: Text.rich(
        TextSpan(children: [
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: const EdgeInsetsDirectional.only(end: 6),
              child: HoloIcon(HoloIcons.key, size: 16, color: h.textMuted),
            ),
          ),
          TextSpan(text: text),
        ]),
        textAlign: TextAlign.center,
        style: style,
      ),
    );
  }
}

class _Job extends StatelessWidget {
  const _Job({required this.title, required this.sub, required this.children});
  final String title;
  final String sub;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      // `.ob-job { margin-top: s5 }` on top of the page gap: 40 between jobs.
      child: Padding(
        padding: const EdgeInsets.only(top: HoloSpace.s5),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                title,
                style: h.textStyles.body.copyWith(fontWeight: FontWeight.w600, color: h.text),
              ),
            ),
            const SizedBox(height: 2),
            Text(sub, style: h.textStyles.secondary.copyWith(color: h.textMuted)),
            const SizedBox(height: HoloSpace.s3),
            for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: HoloSpace.s2), children[i]],
          ],
        ),
      ),
    );
  }
}

/// `.ob-choice`: a radio tile (provider glyph, provider name over the model
/// it will use, the model's hour price, radio).
class _Choice extends StatelessWidget {
  const _Choice({
    required this.selected,
    required this.title,
    required this.sub,
    required this.meta,
    required this.stackAbove,
    required this.glyph,
    required this.onTap,
  });

  final bool selected;
  final String title;
  final String sub;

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
      if (selected) return;
      HoloHaptics.selection();
      onTap();
    }

    return Semantics(
      container: true,
      inMutuallyExclusiveGroup: true,
      checked: selected,
      label: [title, if (sub.isNotEmpty) sub, if (meta.isNotEmpty) meta].join('. '),
      onTap: tap,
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
                    final metaText = Text(meta, style: _metaStyle(h), maxLines: 1, softWrap: false);
                    final text = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: _titleStyle(h)),
                        // `.oc-d` (compact): 12 px, text-2, one line,
                        // ellipsised; margin-top 2.
                        if (sub.isNotEmpty) ...[
                          const SizedBox(height: 3.5),
                          Text(
                            sub,
                            maxLines: 1,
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
  }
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
