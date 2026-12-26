// How to use holo: a swipeable pager. Each page (words in
// assets/text/help_en.json, read by help_pages.dart, D26) opens with a live
// mini demo of the real UI, with a finger showing the tap, hold or pull,
// then its tips. The design's Help pages' content is folded into these, plus
// the app's own tricks (D-S7).
//
// Motion: the page follows the finger 1:1 and rubber-bands at the first and
// last page; on release the flick's projected resting point decides (past
// 30 % of the width turns), carrying the release velocity into the spring.
// The dot ink glides and stretches to the new dot (300 ms ease-out).
// Reduced motion: no slide or stretch; pages cross-fade (150 ms).

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/holo_logo.dart';
import '../../settings/widgets/settings_kit.dart';
import '../help_pages.dart';

export '../help_pages.dart';

enum _Phase { idle, dragging, leaving, entering }

class TutorialScreen extends StatefulWidget {
  const TutorialScreen({super.key, this.pages});

  /// Defaults to [helpPages], read from assets/text/help_en.json at startup.
  final List<HelpPage>? pages;

  /// The current page's title (tests find the page by it).
  static const titleKey = ValueKey('help-page-title');

  @override
  State<TutorialScreen> createState() => _TutorialScreenState();
}

class _TutorialScreenState extends State<TutorialScreen> with TickerProviderStateMixin {
  static const _enterDistance = 40.0;
  static const _turnSpring = HoloSpring(0.2);
  static const _settleSpring = HoloSpring(0.3);

  late final SpringValue _x = SpringValue(vsync: this, spring: _settleSpring);
  late final AnimationController _fade = AnimationController(vsync: this, duration: HoloMotion.reducedMotionFade, value: 1);
  int _index = 0;
  _Phase _phase = _Phase.idle;
  double _width = 320;
  double _dragRaw = 0;
  int _turnToken = 0;

  List<HelpPage> get _pages => widget.pages ?? helpPages;
  int get _count => _pages.length;

  @override
  void dispose() {
    _x.dispose();
    _fade.dispose();
    _scroll.dispose();
    super.dispose();
  }

  double _opacity(double x) => switch (_phase) {
        _Phase.leaving => (1 - x.abs() / (_width * 0.6)).clamp(0.0, 1.0),
        _Phase.entering => (1 - x.abs() / _enterDistance).clamp(0.0, 1.0),
        _ => 1 - math.min(0.35, x.abs() / _width * 0.5),
      };

  void _onDragStart(DragStartDetails _) {
    if (context.reduceMotion) return;
    _turnToken++;
    _x.stop();
    _dragRaw = _phase == _Phase.idle || _phase == _Phase.dragging ? _x.value : 0;
    setState(() => _phase = _Phase.dragging);
  }

  void _onDragUpdate(DragUpdateDetails d) {
    if (_phase != _Phase.dragging) return;
    _dragRaw += d.delta.dx;
    final atEdge = (_dragRaw > 0 && _index == 0) || (_dragRaw < 0 && _index == _count - 1);
    _x.set(atEdge ? rubberBand(_dragRaw, _width) : _dragRaw);
  }

  void _onDragEnd(DragEndDetails d) {
    final v = d.velocity.pixelsPerSecond.dx;
    if (context.reduceMotion) {
      // No tracking under reduced motion: a clear swipe still turns.
      if (v.abs() > kFlickVelocity) _turn(v < 0 ? 1 : -1);
      return;
    }
    if (_phase != _Phase.dragging) return;
    final rest = _x.value + projectMomentum(v);
    final dir = rest < -_width * 0.3
        ? 1
        : rest > _width * 0.3
            ? -1
            : 0;
    final ok = dir != 0 && _index + dir >= 0 && _index + dir < _count;
    if (!ok) {
      setState(() => _phase = _Phase.idle);
      _x.to(0, spring: releaseSpring(_settleSpring, v), velocity: v);
      return;
    }
    _turn(dir, velocity: v);
  }

  final _scroll = ScrollController();

  /// A new page opens at its top, not as far down as the last one was read.
  void _toTop() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _turn(int dir, {double velocity = 0}) async {
    final next = _index + dir;
    if (next < 0 || next >= _count) return;
    final token = ++_turnToken;
    HoloHaptics.selection();
    if (context.reduceMotion) {
      setState(() => _index = next);
      _toTop();
      _fade.forward(from: 0);
      return;
    }
    setState(() => _phase = _Phase.leaving);
    // The old page leaves with the finger's velocity; the new one comes in
    // from the other side once it is mostly gone (~140 ms).
    unawaited(_x.to(-dir * _width * 0.6, spring: _turnSpring, velocity: velocity));
    await Future<void>.delayed(const Duration(milliseconds: 140));
    if (!mounted || token != _turnToken) return;
    setState(() {
      _index = next;
      _phase = _Phase.entering;
    });
    _toTop();
    _x.set(dir * _enterDistance);
    await _x.to(0, spring: _settleSpring, velocity: 0);
    if (mounted && token == _turnToken) setState(() => _phase = _Phase.idle);
  }

  @override
  Widget build(BuildContext context) {
    // Only if the help file couldn't be read: an empty Help, not a crash.
    if (_count == 0) return const SettingsScaffold(barTitle: 'How to use holo', children: []);
    final h = context.holo;
    final page = _pages[_index];
    final last = _index == _count - 1;
    final bottom = MediaQuery.viewPaddingOf(context).bottom;

    final footer = Padding(
      padding: EdgeInsets.fromLTRB(HoloSpace.s5, HoloSpace.s3, HoloSpace.s5, HoloSpace.s5 + bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          HelpDots(count: _count, index: _index),
          const SizedBox(height: HoloSpace.s4),
          Row(
            children: [
              if (_index > 0) ...[
                Expanded(
                  child: HoloButton(
                    label: 'Back',
                    kind: HoloButtonKind.outline,
                    expand: true,
                    onTap: () => _turn(-1),
                  ),
                ),
                const SizedBox(width: HoloSpace.s2),
              ],
              Expanded(
                child: HoloButton(
                  label: last ? 'Done' : 'Next',
                  expand: true,
                  onTap: last ? () => settingsBack(context) : () => _turn(1),
                ),
              ),
            ],
          ),
        ],
      ),
    );

    return SettingsScaffold(
      barTitle: 'How to use holo',
      padded: false,
      controller: _scroll,
      footer: footer,
      children: [
        LayoutBuilder(
          builder: (context, c) {
            _width = c.maxWidth > 0 ? c.maxWidth : _width;
            return GestureDetector(
              behavior: HitTestBehavior.translucent,
              onHorizontalDragStart: _onDragStart,
              onHorizontalDragUpdate: _onDragUpdate,
              onHorizontalDragEnd: _onDragEnd,
              child: AnimatedBuilder(
                animation: Listenable.merge([_x.animation, _fade]),
                builder: (context, child) {
                  final x = _x.value;
                  return Opacity(
                    opacity: (_opacity(x) * _fade.value).clamp(0.0, 1.0),
                    child: Transform.translate(offset: Offset(x, 0), child: child),
                  );
                },
                child: KeyedSubtree(
                  key: ValueKey(_index),
                  // The outgoing page's demo stops as it leaves.
                  child: _HelpPageView(page: page, index: _index, count: _count, active: _phase != _Phase.leaving),
                ),
              ),
            );
          },
        ),
        SizedBox(height: h.textStyles.body.fontSize ?? 16),
      ],
    );
  }
}

class _HelpPageView extends StatelessWidget {
  const _HelpPageView({required this.page, required this.index, required this.count, required this.active});
  final HelpPage page;
  final int index;
  final int count;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    Widget icon(HoloIcons? i, double size, Color color) =>
        i == null ? HoloLogo(size: size, gradient: true) : HoloIcon(i, size: size, color: color);

    return Padding(
      padding: const EdgeInsets.fromLTRB(HoloSpace.s5, HoloSpace.s2, HoloSpace.s5, HoloSpace.s5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            liveRegion: true,
            label: 'Page ${index + 1} of $count: ${page.title}',
            child: ExcludeSemantics(
              // `.help-page h2` keeps the page's 1.5 line height (42 tall).
              child: Text(page.title, key: TutorialScreen.titleKey, style: h.textStyles.screenTitle.copyWith(letterSpacing: -0.015 * 28, height: 1.5)),
            ),
          ),
          const SizedBox(height: HoloSpace.s3),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: page.demo(active),
            ),
          ),
          const SizedBox(height: HoloSpace.s4),
          for (final tip in page.tips) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: HoloSpace.s2),
              child: MergeSemantics(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ExcludeSemantics(
                      child: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: h.surface,
                          borderRadius: BorderRadius.circular(HoloRadius.control),
                        ),
                        alignment: Alignment.center,
                        child: icon(tip.icon, 20, h.textMuted),
                      ),
                    ),
                    const SizedBox(width: HoloSpace.s3),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 2, // `.od-field` gap
                        children: [
                          Text(tip.title, style: h.textStyles.secondary.copyWith(color: h.text, fontWeight: FontWeight.w600)),
                          Text(tip.text, style: h.textStyles.secondary),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            // A still under the tip (`.help-fig`: 8 below), help_pictures.dart.
            if (tip.picture case final picture?)
              Padding(padding: const EdgeInsets.only(bottom: HoloSpace.s2), child: picture()),
          ],
        ],
      ),
    );
  }
}

/// Progress dots (8 px, 8 apart) with one ink dot that glides to the current
/// page and stretches on the way (300 ms ease-out). Reduced motion: jumps.
class HelpDots extends StatefulWidget {
  const HelpDots({super.key, required this.count, required this.index});
  final int count;
  final int index;

  static const double dot = 8, step = 16;

  @override
  State<HelpDots> createState() => _HelpDotsState();
}

class _HelpDotsState extends State<HelpDots> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: HoloMotion.m, value: 1);
  late int _from = widget.index;

  @override
  void didUpdateWidget(HelpDots old) {
    super.didUpdateWidget(old);
    if (old.index != widget.index) {
      // Start from where the ink is now if it is still moving.
      _from = old.index;
      if (context.reduceMotion) {
        _c.value = 1;
      } else {
        _c.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final n = widget.count;
    final a = _from * HelpDots.step, b = widget.index * HelpDots.step;
    final double peak = 1 + math.min(1.2, (b - a).abs() / HelpDots.step * 0.6);
    final stretch = TweenSequence<double>([
      TweenSequenceItem(tween: Tween<double>(begin: 1, end: peak), weight: 45),
      TweenSequenceItem(tween: Tween<double>(begin: peak, end: 1), weight: 55),
    ]);
    return ExcludeSemantics(
      child: SizedBox(
        width: (n - 1) * HelpDots.step + HelpDots.dot,
        height: HelpDots.dot,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final t = HoloMotion.out.transform(_c.value);
            final x = a + (b - a) * t;
            return Stack(
              clipBehavior: Clip.none,
              children: [
                for (var i = 0; i < n; i++)
                  Positioned(
                    left: i * HelpDots.step,
                    child: Container(
                      width: HelpDots.dot,
                      height: HelpDots.dot,
                      decoration: BoxDecoration(color: h.raisedHigh, shape: BoxShape.circle),
                    ),
                  ),
                Positioned(
                  left: x,
                  child: Transform.scale(
                    scaleX: _c.isAnimating ? stretch.transform(_c.value) : 1,
                    child: Container(
                      width: HelpDots.dot,
                      height: HelpDots.dot,
                      decoration: BoxDecoration(color: h.text, borderRadius: BorderRadius.circular(HoloRadius.pill)),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
