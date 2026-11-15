// The bold intro:
// a full-colour scene, a heavy left-aligned headline and a stack of white
// summary cards. Every ~1.5 s the front card flicks right and tucks behind,
// tilted; the next one straightens; the colour cross-fades (300 ms ease)
// and the ink switches at the colour's midpoint; the
// Voice-bars mark squashes once. One pass, then it rests on the last card.
// Tap or swipe the stack to advance (auto-cycle then waits 4 s).
// No pause button (D25): the pass ends on its own, it stops off screen
// and in the background, and reduced motion has no auto-cycle (a tap
// cross-fades).

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/theme/holo_tokens.dart';
import '../../../core/widgets/content_column.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/holo_screen_background.dart';

/// Card texts (`OBB_CARDS`): runs of (text, bold).
const List<List<(String, bool)>> _cards = [
  [('five ', false), ('action items', true)],
  [('three ', false), ('decisions', true), (', all agreed', false)],
  [('Jack owns the ', false), ('launch plan', true)],
  [('Launch moved to ', false), ('May 12', true)],
  [('two open ', false), ('questions', true), (' for Emma', false)],
  [('Ask', true), (': what did Alex decide?', false)],
];

String _cardText(int i) => _cards[i].map((r) => r.$1).join();

String _glyph(String paths) =>
    '<svg viewBox="0 0 32 32" xmlns="http://www.w3.org/2000/svg" fill="none" stroke="#000" '
    'stroke-width="3.2" stroke-linecap="round" stroke-linejoin="round">$paths</svg>';

final List<String> _glyphs = [
  _glyph('<circle cx="16" cy="16" r="12.5"/><path d="M10 16.5l4 4 8-9"/>'),
  _glyph('<path d="M5 8h4M5 16h4M5 24h4"/><path d="M13 8h14M13 16h14M13 24h9"/>'),
  _glyph('<circle cx="16" cy="11" r="5.5"/><path d="M6 28c1.2-6 5-9 10-9s8.8 3 10 9"/>'),
  // Calendar (no money imagery anywhere).
  _glyph('<rect x="5" y="7" width="22" height="20" rx="3.5"/><path d="M5 13.5h22M11 4.5v5M21 4.5v5M20.5 20.5h.01"/>'),
  _glyph('<circle cx="16" cy="16" r="12.5"/><path d="M12.4 12.6a3.8 3.8 0 0 1 7.4 1.1c0 2.6-3.8 3.1-3.8 5.6M16 23.2h.01"/>'),
  _glyph('<path d="M5 7.5A3.5 3.5 0 0 1 8.5 4h15A3.5 3.5 0 0 1 27 7.5v11a3.5 3.5 0 0 1-3.5 3.5H14l-6 5v-5h0A3 3 0 0 1 5 19z"/>'
      '<path d="M11 12.5h10M11 16.5h6"/>'),
];

/// First scene per theme (`OBB_THEME0`), so the intro opens in the theme's colour.
const Map<HoloThemeId, int> _firstScene = {
  HoloThemeId.light: 0,
  HoloThemeId.pastel: 1,
  HoloThemeId.pastelCandy: 2,
  HoloThemeId.loom: 3,
  HoloThemeId.darkGlass: 4,
  HoloThemeId.midnight: 5,
  HoloThemeId.opal: 3,
};

const _hold = Duration(milliseconds: 1500);
const _pauseAfterTouch = Duration(milliseconds: 4000);
const _swapMs = 460.0;
const _soft = Cubic(.4, 0, .2, 1);

@immutable
class _Pose {
  const _Pose(this.x, this.y, this.r, this.s);
  final double x, y, r, s; // px, px, degrees, scale
  static const front = _Pose(0, 0, 0, 1);
  static const peek = _Pose(26, -9, 5, .95);
  static const out = _Pose(250, -12, 9, 1);
  _Pose mirrored() => _Pose(-x, y, -r, s);
  static _Pose lerp(_Pose a, _Pose b, double t) =>
      _Pose(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.r + (b.r - a.r) * t, a.s + (b.s - a.s) * t);
  static _Pose drag(double dx) => _Pose(dx, -dx.abs() * .04, dx / 22, 1);
}

class _CardView {
  _CardView(this.index, this.pose, this.opacity, this.z);
  final int index;
  final _Pose pose;
  final double opacity;
  final int z;
}

class OnboardingIntro extends StatefulWidget {
  const OnboardingIntro({super.key, required this.onGetStarted, this.arriveFresh = true});

  final VoidCallback onGetStarted;

  /// First open: the colour floods out from the stack and the headline rises.
  /// Coming back from Data use the page push carries it in instead.
  final bool arriveFresh;

  @override
  State<OnboardingIntro> createState() => _OnboardingIntroState();
}

class _OnboardingIntroState extends State<OnboardingIntro> with TickerProviderStateMixin {
  final int _n = _cards.length;
  int _s0 = 0;
  int _i = 0;

  // Swap of the front card (a → behind, b → front, c fades in at peek).
  late final AnimationController _swap = AnimationController(vsync: this, duration: const Duration(milliseconds: 460));
  int _a = 0, _b = 1, _c = 2;
  _Pose _from = _Pose.front;
  int _dir = 1;

  // Scene colour cross-fade: 100 ms delay, then 300 ms ease.
  late final AnimationController _bg = AnimationController(vsync: this, duration: const Duration(milliseconds: 400));
  int _bgFrom = 0, _bgTo = 0;

  late final AnimationController _mark = AnimationController(vsync: this, duration: const Duration(milliseconds: 440));
  late final AnimationController _arrive = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));
  late final AnimationController _settle = AnimationController(vsync: this, duration: const Duration(milliseconds: 260));
  _Pose _settleFrom = _Pose.front;

  double? _dragDx;
  Timer? _timer;
  bool _active = true;
  bool _autoDone = false;
  bool _rm = false;
  bool _started = false;

  final _stackKey = GlobalKey();
  Offset? _floodCenter;
  double? _need;
  Object? _needKey;

  HoloScene _scene(int i) => HoloShared.boldIntro[(i + _s0) % HoloShared.boldIntro.length];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final rm = context.reduceMotion;
    if (!_started) {
      _started = true;
      _s0 = _firstScene[context.holo.id] ?? 0;
      _rm = rm;
      _swap.value = 1;
      _bg.value = 1;
      _mark.value = 1;
      _settle.value = 1;
      if (widget.arriveFresh) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final box = _stackKey.currentContext?.findRenderObject() as RenderBox?;
          final root = context.findRenderObject() as RenderBox?;
          if (box != null && root != null && box.hasSize) {
            setState(() => _floodCenter = root.globalToLocal(box.localToGlobal(box.size.center(Offset.zero))));
          }
          _arrive.duration = _rm ? const Duration(milliseconds: 200) : const Duration(milliseconds: 1100);
          _arrive.forward(from: 0);
        });
      } else {
        _arrive.value = 1;
      }
      _schedule(widget.arriveFresh ? _hold + const Duration(milliseconds: 700) : _hold);
    } else if (rm != _rm) {
      _rm = rm;
      if (rm) _timer?.cancel();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _swap.dispose();
    _bg.dispose();
    _mark.dispose();
    _arrive.dispose();
    _settle.dispose();
    super.dispose();
  }

  // ---------- Timing ----------

  void _schedule(Duration delay) {
    _timer?.cancel();
    if (_rm || !_active || _autoDone) return;
    _timer = Timer(delay, () {
      if (!mounted || !_active) return;
      _advance();
      if (_i == _n - 1) {
        // One pass: rest on the last card.
        setState(() => _autoDone = true);
      } else {
        _schedule(_hold);
      }
    });
  }

  void _setActive(bool active) {
    _active = active;
    if (active) {
      _schedule(_hold);
    } else {
      _timer?.cancel();
    }
  }

  void _advance({bool manual = false, _Pose? from, int dir = 1}) {
    final shownBg = _bgColor();
    setState(() {
      _a = _i;
      _b = (_i + 1) % _n;
      _c = (_i + 2) % _n;
      _i = _b;
      _from = from ?? _Pose.front;
      _dir = dir;
      _bgFrom = _bgTo;
      _bgTo = _b;
      _bgShown = shownBg;
      _dragDx = null;
    });
    _swap.duration = Duration(milliseconds: _rm ? 200 : _swapMs.round());
    _swap.forward(from: 0);
    _bg.duration = Duration(milliseconds: _rm ? 220 : 400);
    _bg.forward(from: 0);
    if (!_rm) _mark.forward(from: 0);
    if (manual) {
      HoloHaptics.selection();
      _timer?.cancel();
      _schedule(_pauseAfterTouch);
    }
  }

  // ---------- Colour ----------

  Color? _bgShown;

  double get _bgT {
    if (_rm) return Curves.ease.transform(_bg.value);
    return const Interval(.25, 1, curve: Curves.ease).transform(_bg.value);
  }

  Color _bgColor() {
    final from = _bgShown ?? _scene(_bgFrom).background;
    return Color.lerp(from, _scene(_bgTo).background, _bgT)!;
  }

  /// The scene whose ink is showing: switches at the colour's midpoint.
  HoloScene get _inkScene => _scene(_bg.value >= (_rm ? .5 : .625) ? _bgTo : _bgFrom);

  // ---------- Cards ----------

  List<_CardView> _layout() {
    final views = <_CardView>[];
    final animating = _swap.isAnimating;
    if (!animating) {
      final dx = _dragDx;
      _Pose front = _Pose.front;
      if (dx != null && !_rm) {
        front = _Pose.drag(dx);
      } else if (_settle.isAnimating) {
        front = _Pose.lerp(_settleFrom, _Pose.front, HoloMotion.out.transform(_settle.value));
      }
      views.add(_CardView((_i + 1) % _n, _Pose.peek, 1, 1));
      views.add(_CardView(_i, front, 1, 3));
      return _arrival(views);
    }
    if (_rm) {
      final v = _swap.value;
      views.add(_CardView(_c, _Pose.peek, 1, 1));
      views.add(_CardView(_b, _Pose.front, v, 3));
      views.add(_CardView(_a, _Pose.front, 1 - v, 4));
      return views;
    }
    final ms = _swap.value * _swapMs;
    final out = _dir < 0 ? _Pose.out.mirrored() : _Pose.out;
    // A: front → out (110 ms) → tucks behind → peek (300 ms) → fades.
    _Pose pa;
    double oa = 1;
    if (ms < 110) {
      pa = _Pose.lerp(_from, out, HoloMotion.out.transform(ms / 110));
    } else if (ms < 112) {
      pa = out;
    } else if (ms < 300) {
      pa = _Pose.lerp(out, _Pose.peek, HoloMotion.inOut.transform((ms - 112) / 188));
    } else {
      pa = _Pose.peek;
      oa = 1 - _soft.transform((ms - 300) / 160);
    }
    final za = ms < 112 ? 4 : 1;
    // B: peek → front (230 ms).
    final pb = _Pose.lerp(_Pose.peek, _Pose.front, HoloMotion.out.transform((ms / 230).clamp(0, 1)));
    final zb = ms < 112 ? 2 : 3;
    // C: fades in at peek after 300 ms.
    final oc = ms < 300 ? 0.0 : _soft.transform((ms - 300) / 160);
    if (_c != _a) views.add(_CardView(_c, _Pose.peek, oc, 0));
    views.add(_CardView(_a, pa, oa, za));
    views.add(_CardView(_b, pb, 1, zb));
    views.sort((x, y) => x.z.compareTo(y.z));
    return views;
  }

  /// Arrival: card 0 rises in (180 ms, 520), card 1 settles to peek (420, 420).
  List<_CardView> _arrival(List<_CardView> views) {
    if (_arrive.isCompleted || _i != 0 || _rm) return views;
    final ms = _arrive.value * 1100;
    double p(double delay, double dur) => HoloMotion.out.transform(((ms - delay) / dur).clamp(0, 1));
    final p0 = p(180, 520), p1 = p(420, 420);
    return [
      _CardView(1, _Pose.lerp(_Pose.front, _Pose.peek, p1), p1, 1),
      _CardView(0, _Pose(0, 24 * (1 - p0), 0, .92 + .08 * p0), p0, 3),
    ];
  }

  void _onDragUpdate(DragUpdateDetails d) {
    if (_swap.isAnimating) {
      _swap.value = 1;
    }
    _timer?.cancel();
    setState(() => _dragDx = (_dragDx ?? 0) + d.delta.dx);
  }

  void _onDragEnd(DragEndDetails d) {
    final dx = _dragDx ?? 0;
    final v = d.velocity.pixelsPerSecond.dx;
    if (dx.abs() > 56 || v.abs() > 500) {
      final dir = (dx != 0 ? dx : v) < 0 ? -1 : 1;
      _advance(manual: true, from: _rm ? null : _Pose.drag(dx), dir: dir);
      return;
    }
    setState(() {
      _settleFrom = _Pose.drag(dx);
      _dragDx = null;
    });
    if (!_rm) _settle.forward(from: 0);
    _schedule(_pauseAfterTouch);
  }

  // ---------- Build ----------

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final size = mq.size;
    final scaler = mq.textScaler;
    // Display text is already huge; it grows with the font setting, capped,
    // so the stack and the button stay on screen.
    final displayScaler = scaler.clamp(maxScaleFactor: 1.3);
    final h = context.holo;

    return WhenVisible(
      onActiveChanged: _setActive,
      child: AnimatedBuilder(
        animation: Listenable.merge([_swap, _bg, _mark, _arrive, _settle]),
        builder: (context, _) {
          final ink = _inkScene;
          final bg = _bgColor();
          final arriving = widget.arriveFresh && !_arrive.isCompleted;
          final ams = _arrive.value * 1100;
          double rise(double delay, double dur) =>
              (!arriving || _rm) ? 1 : HoloMotion.out.transform(((ams - delay) / dur).clamp(0, 1));

          // Wide screens: the scene's colour fills the screen, the words and
          // the button sit in the content column.
          final inner = HoloContentColumn(
            child: Builder(builder: (context) {
              final mq = MediaQuery.of(context);
              final size = mq.size;
              final pad = mq.padding;
              return Padding(
                padding:
                    EdgeInsets.fromLTRB(HoloSpace.s5, pad.top + HoloSpace.s3, HoloSpace.s5, pad.bottom + HoloSpace.s4),
                // Sizes follow the content box.
                child: _content(
                  context,
                  Size(
                    size.width - 2 * HoloSpace.s5,
                    size.height - pad.top - pad.bottom - HoloSpace.s3 - HoloSpace.s4,
                  ),
                  ink,
                  displayScaler,
                  rise,
                ),
              );
            }),
          );

          Widget ground = ColoredBox(color: bg);
          if (arriving && !_rm) {
            final r = 1200 * HoloMotion.out.transform((ams / 620).clamp(0, 1));
            final c = _floodCenter ?? Offset(size.width / 2, size.height * .7);
            ground = Stack(fit: StackFit.expand, children: [
              const HoloScreenBackground(),
              ClipPath(clipper: _CircleClip(c, r), child: ColoredBox(color: bg)),
            ]);
          }

          Widget page = Stack(fit: StackFit.expand, children: [ground, inner]);
          if (arriving && _rm) page = Opacity(opacity: _arrive.value, child: page);
          return HoloScreenBackground(
            systemOverlay: HoloTheme.overlayStyleFor(dark: ink.dark),
            capContent: false,
            child: Semantics(
              container: true,
              label: 'Welcome',
              child: DefaultTextStyle.merge(
                style: TextStyle(color: ink.text, fontFamily: h.textStyles.body.fontFamily),
                child: page,
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _content(
    BuildContext context,
    Size size,
    HoloScene ink,
    TextScaler displayScaler,
    double Function(double delay, double dur) rise,
  ) {
    final h = context.holo;
    final w = size.width, hgt = size.height;
    final headSize = (w * .146).clamp(40.0, 60.0);
    final headStyle = h.textStyles.introHeadline.copyWith(
      fontSize: headSize,
      letterSpacing: -.045 * headSize,
      height: .96,
      color: ink.text,
    );
    final cardInk = HoloShared.boldIntro.firstWhere((s) => !s.dark).text;

    Widget fadeUp(double delay, Widget child) {
      final t = rise(delay, 420);
      return Opacity(opacity: t, child: Transform.translate(offset: Offset(0, 10 * (1 - t)), child: child));
    }

    Widget line(int i, String text, {bool hi = false}) {
      final t = rise(140 + i * 70.0, 520);
      // `.l { overflow: hidden; padding-bottom: .07em; margin-bottom: -.07em }`:
      // the mask reaches .07em below the line box (descenders) without
      // adding to the line pitch.
      return ClipRect(
        clipper: _LineMask(headSize * .07),
        child: FractionalTranslation(
          translation: Offset(0, 1.12 * (1 - t)),
          // One line each, as designed: a line that no longer fits (large
          // font, narrow phone) shrinks instead of breaking mid-word.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              text,
              maxLines: 1,
              softWrap: false,
              textScaler: displayScaler,
              style: hi ? headStyle.copyWith(color: ink.highlight) : headStyle,
            ),
          ),
        ),
      );
    }

    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 48,
          child: Row(
            children: [
              fadeUp(220, _Mark(color: ink.text, squash: _mark, animate: !_rm)),
            ],
          ),
        ),
        SizedBox(height: (hgt * .08).clamp(20.0, 76.0)),
        Semantics(
          header: true,
          label: 'Your conversations, remembered.',
          child: ExcludeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [line(0, 'Your'), line(1, 'conversations,'), line(2, 'remembered.', hi: true)],
            ),
          ),
        ),
        SizedBox(height: (hgt * .03).clamp(16.0, 28.0)),
        fadeUp(
          300,
          Text(
            'Record, transcribe, then ask it anything.',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500, height: 1.35, letterSpacing: -.16, color: ink.text),
          ),
        ),
        Expanded(
          child: Align(
            alignment: AlignmentDirectional.bottomStart,
            child: Padding(
              padding: EdgeInsets.only(top: HoloSpace.s6, bottom: (hgt * .06).clamp(28.0, 56.0)),
              child: _stack(context, size, cardInk, displayScaler),
            ),
          ),
        ),
      ],
    );

    final foot = fadeUp(
      380,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _GetStarted(onTap: widget.onGetStarted, ink: cardInk, keyColor: ink.keyWord),
          const SizedBox(height: HoloSpace.s3),
          Text(
            'No holo server. Your recordings stay on this phone.',
            style: TextStyle(fontSize: 13, height: 1.35, fontWeight: FontWeight.w500, color: ink.text),
          ),
        ],
      ),
    );

    // Get started stays pinned; at the largest font on a short screen the
    // headline and cards above it scroll instead.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, c) => SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: c.maxHeight),
                child: IntrinsicHeight(child: column),
              ),
            ),
          ),
        ),
        foot,
      ],
    );
  }

  Widget _stack(BuildContext context, Size size, Color cardInk, TextScaler displayScaler) {
    final h = context.holo;
    final w = size.width;
    final stackW = math.min(w * .8, 312.0);
    final cardSize = (w * .079).clamp(22.0, 31.0);
    final cardStyle = h.textStyles.introCard.copyWith(
      fontSize: cardSize,
      letterSpacing: -.035 * cardSize,
      height: 1.04,
      color: cardInk,
    );
    // Cards grow with their longest text (large fonts); never below the
    // design height. Measured once per size, not every animation frame.
    final measureKey = (stackW, cardSize, displayScaler.scale(100));
    if (_need == null || _needKey != measureKey) {
      var need = 0.0;
      for (var i = 0; i < _n; i++) {
        final tp = TextPainter(
          text: TextSpan(text: _cardText(i), style: cardStyle),
          textDirection: Directionality.of(context),
          textScaler: displayScaler,
        )..layout(maxWidth: (stackW - 44) * .74);
        need = math.max(need, tp.height + 40);
        tp.dispose();
      }
      _need = need;
      _needKey = measureKey;
    }
    final stackH = math.max((size.height * .185).clamp(118.0, 162.0), _need!);
    // Every card stays mounted under its own key, hidden ones at opacity 0.
    // Without keys the z-sort and the cards coming and going handed a card's
    // element to a different card mid-swap (at 112 ms, 300 ms and the end),
    // so the front glyph's fade restarted from 0: the flicker.
    final views = _layout();
    final shown = {for (final v in views) v.index};
    final ordered = [
      for (var i = 0; i < _n; i++)
        if (!shown.contains(i)) _CardView(i, _Pose.peek, 0, -1),
      ...views,
    ];
    final front = _i;

    return Semantics(
      button: true,
      label: 'What a summary gives you. Next card',
      value: '${front + 1} of $_n: ${_cardText(front)}',
      onTap: () => _advance(manual: true),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _advance(manual: true),
        onHorizontalDragStart: (_) => _timer?.cancel(),
        onHorizontalDragUpdate: _onDragUpdate,
        onHorizontalDragEnd: _onDragEnd,
        onHorizontalDragCancel: () => _onDragEnd(DragEndDetails()),
        child: ExcludeSemantics(
          child: RepaintBoundary(
            key: _stackKey,
            child: SizedBox(
              width: stackW,
              height: stackH,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  for (final v in ordered)
                    Positioned.fill(
                      key: ValueKey(v.index),
                      child: Opacity(
                        opacity: v.opacity.clamp(0.0, 1.0),
                        child: Transform(
                          alignment: Alignment.center,
                          transform: Matrix4.identity()
                            ..translateByDouble(v.pose.x, v.pose.y, 0, 1)
                            ..rotateZ(v.pose.r * math.pi / 180)
                            ..scaleByDouble(v.pose.s, v.pose.s, 1, 1),
                          child: _Card(
                            index: v.index,
                            style: cardStyle,
                            textScaler: displayScaler,
                            keyColor: _scene(v.index).keyWord,
                            showGlyph: v.index == front,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({
    required this.index,
    required this.style,
    required this.textScaler,
    required this.keyColor,
    required this.showGlyph,
  });

  final int index;
  final TextStyle style;
  final TextScaler textScaler;
  final Color keyColor;
  final bool showGlyph;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: HoloShared.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          HoloTheme.cssShadow(0, 16, 32, -14, HoloShared.black.withValues(alpha: .38)),
          HoloTheme.cssShadow(0, 3, 8, -3, HoloShared.black.withValues(alpha: .18)),
        ],
      ),
      child: Stack(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
          child: FractionallySizedBox(
            widthFactor: .74,
            alignment: AlignmentDirectional.topStart,
            child: Text.rich(
              TextSpan(children: [
                for (final (t, b) in _cards[index]) TextSpan(text: t, style: b ? TextStyle(color: keyColor) : null),
              ]),
              style: style,
              textScaler: textScaler,
            ),
          ),
        ),
        PositionedDirectional(
          end: 16,
          top: 16,
          child: AnimatedOpacity(
            opacity: showGlyph ? 1 : 0,
            duration: HoloMotion.xs,
            curve: HoloMotion.out,
            child: SvgPicture.string(
              _glyphs[index],
              width: 26,
              height: 26,
              colorFilter: ColorFilter.mode(keyColor, BlendMode.srcIn),
            ),
          ),
        ),
      ]),
    );
  }
}

/// The Voice-bars mark + "holo"; each bar squashes once per card swap
/// (scaleY 1 → .58 → 1.08 → 1, 360 ms, 40 ms apart).
class _Mark extends StatelessWidget {
  const _Mark({required this.color, required this.squash, required this.animate});
  final Color color;
  final Animation<double> squash;
  final bool animate;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return Semantics(
      label: 'holo',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CustomPaint(size: const Size.square(26), painter: _MarkPainter(color, animate ? squash : null)),
          const SizedBox(width: 8),
          ExcludeSemantics(
            child: Text(
              'holo',
              style: h.textStyles.barTitle.copyWith(
                fontWeight: FontWeight.w700,
                fontSize: 18,
                letterSpacing: -.36,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.color, this.squash) : super(repaint: squash);
  final Color color;
  final Animation<double>? squash;

  static const _bars = [(6.5, 10.5, 15.5), (12.0, 4.5, 19.5), (17.5, 8.0, 17.0)];

  static double _scale(double t) {
    // Keyframes 1 → .58 (30 %) → 1.08 (65 %) → 1, ease-out per segment.
    if (t <= 0 || t >= 1) return 1;
    double seg(double a, double b, double from, double to) =>
        from + (to - from) * Curves.easeOut.transform((t - a) / (b - a));
    if (t < .3) return seg(0, .3, 1, .58);
    if (t < .65) return seg(.3, .65, .58, 1.08);
    return seg(.65, 1, 1.08, 1);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 24;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3 * k
      ..strokeCap = StrokeCap.round;
    final ms = (squash?.value ?? 1) * 440;
    for (var i = 0; i < _bars.length; i++) {
      final (x, y0, y1) = _bars[i];
      final s = squash == null ? 1.0 : _scale((ms - i * 40) / 360);
      final cy = (y0 + y1) / 2, half = (y1 - y0) / 2 * s;
      canvas.drawLine(Offset(x * k, (cy - half) * k), Offset(x * k, (cy + half) * k), paint);
    }
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.color != color || old.squash != squash;
}

/// `.obb-cta`: a white pill with the mark in the scene's key colour.
class _GetStarted extends StatelessWidget {
  const _GetStarted({required this.onTap, required this.ink, required this.keyColor});
  final VoidCallback onTap;
  final Color ink;
  final Color keyColor;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return HoloPressable(
      onTap: onTap,
      semanticLabel: 'Get started',
      focusRadius: HoloRadius.pill,
      child: Container(
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.symmetric(horizontal: 26, vertical: HoloSpace.s3),
        decoration: BoxDecoration(
          color: HoloShared.white,
          borderRadius: BorderRadius.circular(HoloRadius.pill),
          boxShadow: [HoloTheme.cssShadow(0, 12, 26, -14, HoloShared.black.withValues(alpha: .40))],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CustomPaint(size: const Size.square(20), painter: _MarkPainter(keyColor, null)),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                'Get started',
                style: h.textStyles.button.copyWith(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: -.255, color: ink),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CircleClip extends CustomClipper<Path> {
  _CircleClip(this.center, this.radius);
  final Offset center;
  final double radius;

  @override
  Path getClip(Size size) => Path()..addOval(Rect.fromCircle(center: center, radius: radius));

  @override
  bool shouldReclip(_CircleClip old) => old.center != center || old.radius != radius;
}

/// A clip that reaches [below] px under its box (`.obb-h .l` mask).
class _LineMask extends CustomClipper<Rect> {
  _LineMask(this.below);
  final double below;

  @override
  Rect getClip(Size size) => Rect.fromLTRB(-size.width, 0, size.width * 2, size.height + below);

  @override
  bool shouldReclip(_LineMask old) => old.below != below;
}
