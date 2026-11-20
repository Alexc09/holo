import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../motion/motion.dart';
import '../theme/holo_theme_ext.dart';

/// The quiet tab bar: the
/// labels are the tabs. Active = full text colour, the others `textSubtle`,
/// same weight (no layout shift); no pill, no underline. The colour is the
/// indicator: it follows [TabController.animation], so while a [QuietTabView]
/// is swiped the two labels involved trade colour 1:1 with the finger.
///
/// Tap = `controller.animateTo(i)` over 120 ms (the colour cross-fade) and a
/// selection haptic. Keyboard: ← → wrap, Home/End.
///
/// Tabs are as wide as their labels and sit left-aligned (they never spread
/// across the width). Labels are never truncated: when the row does not fit
/// (large text on a narrow phone) the whole row scales down to fit.
/// `QuietTabs` = recording page (`#view-detail .tabs-quiet`: Summary ·
/// Transcript · Chat): bar padding 0 12, 48 dp tabs with 12 dp side padding,
/// 2 dp apart, 16/600, −0.01 em.
/// `QuietTabs.compact` = Usage periods (`.tabs-quiet.usage-tabs`): bar padding
/// 0 20, 44 dp tabs with 2 dp side padding, 20 dp apart, 16/600, −0.005 em.
class QuietTabs extends StatelessWidget {
  const QuietTabs({
    super.key,
    required this.controller,
    required this.labels,
    this.padding = const EdgeInsets.symmetric(horizontal: HoloSpace.s3),
    this.semanticLabel,
  }) : _height = 48,
       _tabPadding = HoloSpace.s3,
       _gap = 2,
       _tracking = -0.16;

  const QuietTabs.compact({
    super.key,
    required this.controller,
    required this.labels,
    this.padding = const EdgeInsets.symmetric(horizontal: HoloSpace.s5),
    this.semanticLabel,
  }) : _height = 44,
       _tabPadding = 2,
       _gap = HoloSpace.s5,
       _tracking = -0.08;

  final TabController controller;
  final List<String> labels;
  final EdgeInsetsGeometry padding;

  /// Name of the tab list, e.g. "Recording sections".
  final String? semanticLabel;

  final double _height;
  final double _tabPadding;
  final double _gap;
  final double _tracking;

  void _go(int i) {
    final n = labels.length;
    final target = (i % n + n) % n;
    if (target == controller.index && !controller.indexIsChanging) return;
    HoloHaptics.selection();
    controller.animateTo(target, duration: HoloMotion.tabFade, curve: HoloMotion.out);
  }

  @override
  Widget build(BuildContext context) {
    assert(labels.length == controller.length, 'QuietTabs needs one label per tab');
    final h = context.holo;
    final base = h.textStyles.rowTitle.copyWith(letterSpacing: _tracking);
    return Semantics(
      container: true,
      label: semanticLabel,
      child: Padding(
        padding: padding,
        child: AnimatedBuilder(
          animation: controller.animation!,
          builder: (context, _) {
            final pos = controller.animation!.value;
            // Natural widths; scaled down as a whole only if they don't fit.
            return FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < labels.length; i++) ...[
                    if (i > 0) SizedBox(width: _gap),
                    _QuietTab(
                      label: labels[i],
                      index: i,
                      count: labels.length,
                      selected: controller.index == i,
                      // 1 = fully this tab, 0 = not at all.
                      on: (1 - (pos - i).abs()).clamp(0.0, 1.0),
                      height: _height,
                      padding: _tabPadding,
                      style: base,
                      onTap: () => _go(i),
                      onKey: (delta) => _go(
                        delta == 2
                            ? 0
                            : delta == -2
                            ? labels.length - 1
                            : controller.index + delta,
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _QuietTab extends StatelessWidget {
  const _QuietTab({
    required this.label,
    required this.index,
    required this.count,
    required this.selected,
    required this.on,
    required this.height,
    required this.padding,
    required this.style,
    required this.onTap,
    required this.onKey,
  });

  final String label;
  final int index;
  final int count;
  final bool selected;
  final double on;
  final double height;
  final double padding;
  final TextStyle style;
  final VoidCallback onTap;

  /// +1 next, −1 previous, 2 first, −2 last.
  final ValueChanged<int> onKey;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final color = Color.lerp(h.textSubtle, h.text, on)!;
    return Semantics(
      selected: selected,
      button: true,
      label: '$label, tab ${index + 1} of $count',
      onTap: onTap,
      child: ExcludeSemantics(
        child: FocusableActionDetector(
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                onTap();
                return null;
              },
            ),
          },
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.arrowRight): _TabStep(1),
            SingleActivator(LogicalKeyboardKey.arrowLeft): _TabStep(-1),
            SingleActivator(LogicalKeyboardKey.home): _TabStep(2),
            SingleActivator(LogicalKeyboardKey.end): _TabStep(-2),
          },
          child: Builder(
            builder: (context) {
              final focused = Focus.of(context).hasFocus && FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
              return Actions(
                actions: {
                  _TabStep: CallbackAction<_TabStep>(
                    onInvoke: (i) {
                      onKey(i.delta);
                      return null;
                    },
                  ),
                },
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onTap,
                  child: Container(
                    constraints: BoxConstraints(minHeight: height),
                    padding: EdgeInsets.symmetric(horizontal: padding),
                    decoration: focused
                        ? BoxDecoration(
                            borderRadius: BorderRadius.circular(HoloRadius.sm),
                            border: Border.all(color: h.focus, width: 2),
                          )
                        : null,
                    // Content width (no `alignment` on the Container, which
                    // would make each tab fill its share of the row).
                    child: Center(
                      widthFactor: 1,
                      heightFactor: 1,
                      child: Text(label, maxLines: 1, softWrap: false, style: style.copyWith(color: color)),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _TabStep extends Intent {
  const _TabStep(this.delta);
  final int delta;
}

/// Tab content for [QuietTabs]: an [IndexedStack], so
/// every visited tab keeps its state (Transcript scroll position, Chat
/// stream). The incoming tab fades in over 120 ms ease-out; the outgoing one
/// is hidden at once. Hidden tabs have their tickers paused.
///
/// [swipeable]: the panel follows a horizontal swipe 1:1 (rubber-band past
/// the first/last tab, fading to 65 %), the tab labels trade colour with it,
/// and on release the projected distance decides: past 30 % of the width (or
/// a flick) commits to the neighbour, otherwise it springs back carrying the
/// release velocity. Reduced motion: the panel stays put and tabs swap
/// without a fade (the swipe still changes tab).
///
/// [lazy]: a tab is first built when it is first shown.
class QuietTabView extends StatefulWidget {
  const QuietTabView({super.key, required this.controller, required this.children, this.swipeable = true, this.lazy = true});

  final TabController controller;
  final List<Widget> children;
  final bool swipeable;
  final bool lazy;

  @override
  State<QuietTabView> createState() => _QuietTabViewState();
}

class _QuietTabViewState extends State<QuietTabView> with TickerProviderStateMixin {
  late int _shown = widget.controller.index;
  late final Set<int> _visited = {_shown};
  late final AnimationController _fade = AnimationController(vsync: this, duration: HoloMotion.tabFade, value: 1);
  late final CurvedAnimation _fadeCurve = CurvedAnimation(parent: _fade, curve: HoloMotion.out);
  late final SpringValue _x = SpringValue(vsync: this, spring: const HoloSpring(0.35));

  double _width = 1;
  bool _swiping = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onTab);
    _x.animation.addListener(_followLabels);
  }

  @override
  void didUpdateWidget(QuietTabView old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_onTab);
      widget.controller.addListener(_onTab);
      _onTab();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onTab);
    _fadeCurve.dispose();
    _fade.dispose();
    _x.dispose();
    super.dispose();
  }

  void _onTab() {
    final i = widget.controller.index;
    if (i == _shown) return;
    setState(() {
      _shown = i;
      _visited.add(i);
    });
    _x.stop();
    _x.set(0);
    if (context.reduceMotion) {
      _fade.value = 1;
    } else {
      _fade.forward(from: 0);
    }
  }

  // While the panel moves, the labels trade colour with it.
  void _followLabels() {
    final c = widget.controller;
    if (c.indexIsChanging) return;
    final p = _x.value / _width;
    final next = c.index + (p < 0 ? 1 : -1);
    final q = next >= 0 && next < c.length ? (p.abs() * 1.4).clamp(0.0, 1.0) : 0.0;
    final offset = p < 0 ? q : -q;
    if (c.offset != offset) c.offset = offset;
  }

  bool get _canSwipe => widget.swipeable && widget.children.length > 1;

  double _base = 0;
  double _dx = 0;

  void _start(DragStartDetails d) {
    if (widget.controller.indexIsChanging) return;
    _swiping = true;
    _x.stop();
    _base = _x.value;
    _dx = 0;
  }

  void _update(DragUpdateDetails d) {
    if (!_swiping) return;
    _dx += d.delta.dx;
    if (context.reduceMotion) return; // the panel stays put; release still decides
    final i = widget.controller.index;
    final atEdge = (_dx > 0 && i == 0) || (_dx < 0 && i == widget.controller.length - 1);
    _x.set(_base + (atEdge ? rubberBand(_dx, _width) : _dx));
  }

  void _end(DragEndDetails d) {
    if (!_swiping) return;
    _swiping = false;
    final v = d.velocity.pixelsPerSecond.dx;
    final rest = _dx + projectMomentum(v, 0.99);
    final c = widget.controller;
    final target = c.index + (rest < 0 ? 1 : -1);
    if (rest.abs() > _width * 0.3 && target >= 0 && target < c.length) {
      HoloHaptics.selection();
      c.offset = 0;
      c.index = target; // _onTab resets the panel and fades the new tab in
      return;
    }
    _x.to(0, velocity: v, spring: releaseSpring(const HoloSpring(0.35), v), jump: context.reduceMotion);
  }

  void _cancel() {
    if (!_swiping) return;
    _swiping = false;
    _x.to(0, jump: context.reduceMotion);
  }

  @override
  Widget build(BuildContext context) {
    assert(widget.children.length == widget.controller.length, 'QuietTabView needs one child per tab');
    final children = <Widget>[
      for (var i = 0; i < widget.children.length; i++)
        TickerMode(enabled: i == _shown, child: (!widget.lazy || _visited.contains(i)) ? widget.children[i] : const SizedBox.shrink()),
    ];
    Widget body = IndexedStack(index: _shown, sizing: StackFit.expand, children: children);
    body = AnimatedBuilder(
      animation: Listenable.merge([_fadeCurve, _x.animation]),
      child: body,
      builder: (context, child) {
        final x = _x.value;
        final drift = 1 - (x.abs() / _width).clamp(0.0, 0.35);
        return Opacity(
          opacity: (_fadeCurve.value * drift).clamp(0.0, 1.0),
          child: Transform.translate(offset: Offset(x, 0), child: child),
        );
      },
    );
    return LayoutBuilder(
      builder: (context, c) {
        _width = c.maxWidth.isFinite && c.maxWidth > 0 ? c.maxWidth : 320;
        // Always in the tree, swipe or not: adding or removing it rebuilt the
        // tabs, so entering select mode threw the transcript back to its
        // top (QA2 B8).
        final swipe = _canSwipe;
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragStart: swipe ? _start : null,
          onHorizontalDragUpdate: swipe ? _update : null,
          onHorizontalDragEnd: swipe ? _end : null,
          onHorizontalDragCancel: swipe ? _cancel : null,
          child: body,
        );
      },
    );
  }
}
