import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import 'home_formatting.dart';

/// Controls the two Home loops (greeting and
/// aura drift). `live` = Home is the visible route, the recorder is
/// closed and search is off; `wave` is bumped each time Home is shown.
class HomeGreetingController extends ChangeNotifier {
  bool _live = true;
  int _wave = 0;
  bool get live => _live;
  int get waveToken => _wave;

  set live(bool v) {
    if (_live == v) return;
    _live = v;
    notifyListeners();
  }

  /// One soft letter wave (never on a list refresh).
  void wave() {
    _wave++;
    notifyListeners();
  }
}

/// "Good afternoon" + the week line, over the drifting aura.
class HomeGreeting extends StatefulWidget {
  const HomeGreeting({
    super.key,
    required this.controller,
    required this.subtitle,
    this.now,
  });

  final HomeGreetingController controller;
  final String subtitle;
  final DateTime? now;

  @override
  State<HomeGreeting> createState() => _HomeGreetingState();
}

class _HomeGreetingState extends State<HomeGreeting> with TickerProviderStateMixin {
  late final AnimationController _flow =
      AnimationController(vsync: this, duration: const Duration(seconds: 8));
  late final AnimationController _wave =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 600));
  late final AnimationController _aura =
      AnimationController(vsync: this, duration: const Duration(seconds: 24));
  int _seenWave = 0;
  bool _loopsOn = false;
  bool _visible = true;

  @override
  void initState() {
    super.initState();
    _seenWave = widget.controller.waveToken;
    widget.controller.addListener(_onController);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncLoops();
  }

  @override
  void didUpdateWidget(HomeGreeting old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_onController);
      widget.controller.addListener(_onController);
    }
  }

  /// The controllers' vsync is this State, above any TickerMode, so the two
  /// loops are started and stopped by hand: live route + hero on screen + app
  /// resumed + no reduced motion. `repeat()` continues from the current value,
  /// so a pause never restarts the drift.
  void _syncLoops() {
    final on = !context.reduceMotion && widget.controller.live && _visible;
    if (on == _loopsOn) return;
    _loopsOn = on;
    if (on) {
      _flow.repeat(reverse: true);
      _aura.repeat();
    } else {
      _flow.stop();
      _aura.stop();
      if (context.reduceMotion) {
        _flow.value = 0; // static: the whole gradient, first stop to last
        _aura.value = 0;
      }
    }
  }

  void _onController() {
    if (widget.controller.waveToken != _seenWave) {
      _seenWave = widget.controller.waveToken;
      if (!context.reduceMotion && widget.controller.live && mounted) {
        _wave.forward(from: 0);
      }
    }
    _syncLoops();
    setState(() {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onController);
    _flow.dispose();
    _wave.dispose();
    _aura.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    final now = widget.now ?? DateTime.now();
    final word = greetingWord(now);
    final prefix = greetingPrefix(now);
    final live = widget.controller.live && !context.reduceMotion;

    return WhenVisible(
      onActiveChanged: (v) {
        _visible = v;
        _syncLoops();
      },
      child: TickerMode(
        enabled: live,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: -24,
              right: -24,
              top: -72,
              bottom: -8,
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: _Aura(animation: _aura, part: timeOfDay(now), dark: h.isDark),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(HoloSpace.homeSide, HoloSpace.s4, HoloSpace.homeSide, HoloSpace.s4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    label: '$prefix $word',
                    excludeSemantics: true,
                    child: _GreetingText(prefix: prefix, word: word, flow: _flow, wave: _wave, style: type.hero),
                  ),
                  const SizedBox(height: HoloSpace.s2),
                  Text(
                    widget.subtitle,
                    style: type.body.copyWith(color: h.textMuted),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Good afternoon" painted by ONE gradient across the whole line, prefix
/// included (D28): the theme's accent gradient stops made legible as text
/// ([HoloTheme.accentTextGradient]), laid out two line-widths wide and
/// mirrored so the 8 s back-and-forth flow always shows tinted ink. The time
/// word's letters rise 3 px, 40 ms apart, when Home is shown.
class _GreetingText extends StatelessWidget {
  const _GreetingText(
      {required this.prefix, required this.word, required this.flow, required this.wave, required this.style});
  final String prefix;
  final String word;
  final Animation<double> flow;
  final Animation<double> wave;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final stops = context.holo.accentTextGradient;
    // first → last → first: the window (one line wide) shows first → last at
    // flow 0 and last → first at flow 1, never an untinted edge.
    final colors = [...stops, ...stops.reversed.skip(1)];
    final ink = style.copyWith(color: Colors.white);

    final letters = word.characters.toList();
    final count = letters.length;
    // 40 ms apart, the whole wave ends at 600 ms.
    final per = math.max(240, 600 - (count - 1) * 40) / 600;

    // The phrase is English, so its words and letters always run left to
    // right, and the gradient starts at its first letter. (Under an RTL
    // Directionality the letter Row used to reverse: "noonretfa Good".) The
    // Column still puts the line on the start edge.
    const dir = TextDirection.ltr;
    final line = Wrap(
      textDirection: dir,
      crossAxisAlignment: WrapCrossAlignment.end,
      spacing: 0,
      children: [
        Text('$prefix ', style: ink, textDirection: dir),
        // The time word is a letter-by-letter Row and can't break: when it
        // alone is wider than the line (large text on a narrow phone), it
        // scales down to fit instead of overflowing (Q3 #12).
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            textDirection: dir,
            children: [
              for (var i = 0; i < count; i++)
                AnimatedBuilder(
                  animation: wave,
                  builder: (context, child) {
                    final start = (i * 40) / 600;
                    final t = ((wave.value - start) / per).clamp(0.0, 1.0);
                    // rise to -3 px at 40 %, settle (ease-out both legs)
                    final y = t <= .4
                        ? -3 * HoloMotion.out.transform(t / .4)
                        : -3 * (1 - HoloMotion.out.transform((t - .4) / .6));
                    return Transform.translate(offset: Offset(0, wave.isAnimating ? y : 0), child: child);
                  },
                  child: Text(letters[i], style: ink, textDirection: dir),
                ),
            ],
          ),
        ),
      ],
    );

    return AnimatedBuilder(
      animation: flow,
      child: line,
      builder: (context, child) => ShaderMask(
        blendMode: BlendMode.srcIn,
        // Sized to the whole line box (prefix + word), sliding one line width over the loop.
        shaderCallback: (rect) => LinearGradient(
          colors: colors,
          transform: _SlideTransform(dx: -rect.width * flow.value, scaleX: 2),
        ).createShader(rect, textDirection: dir),
        child: child,
      ),
    );
  }
}

class _SlideTransform extends GradientTransform {
  const _SlideTransform({required this.dx, required this.scaleX});
  final double dx;
  final double scaleX;

  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) {
    // Shear the gradient to ~100° like the CSS, scale it to two words and slide.
    const skew = -0.176; // tan(10°)
    return Matrix4.identity()
      ..translateByDouble(bounds.left + dx, bounds.top, 0, 1)
      ..multiply(Matrix4(
        scaleX, 0, 0, 0, //
        skew, 1, 0, 0, //
        0, 0, 1, 0, //
        0, 0, 0, 1,
      ))
      ..translateByDouble(-bounds.left, -bounds.top, 0, 1);
  }
}

/// Three pre-feathered colour blobs; each moves ≤ 3 %, scales .97–1.05 and
/// breathes its opacity on a 24 s ease-in-out loop, 8 s apart.
class _Aura extends StatelessWidget {
  const _Aura({required this.animation, required this.part, required this.dark});
  final Animation<double> animation;
  final DayPart part;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final colors = context.holo.auraColors(part.name);
    return CustomPaint(
      painter: _AuraPainter(animation: animation, colors: colors, opacity: dark ? .55 : .7),
    );
  }
}

class _AuraPainter extends CustomPainter {
  _AuraPainter({required this.animation, required this.colors, required this.opacity}) : super(repaint: animation);
  final Animation<double> animation;
  final List<Color> colors;
  final double opacity;

  static const _blobs = [
    // centre (fractions), radii (fractions of w/h), alpha, dx, dy, scale amplitude, opacity dip
    (cx: .22, cy: .30, rx: .60, ry: .55, a: .60, dx: .03, dy: .02, s: .04, o: .20, phase: 0.0),
    (cx: .78, cy: .24, rx: .55, ry: .50, a: .50, dx: -.03, dy: .025, s: .05, o: .15, phase: 1 / 3),
    (cx: .50, cy: .85, rx: .70, ry: .60, a: .40, dx: .02, dy: -.03, s: -.03, o: .22, phase: 2 / 3),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.saveLayer(rect, Paint());
    for (var i = 0; i < _blobs.length; i++) {
      final b = _blobs[i];
      // ease-in-out over the loop, offset per blob (CSS 0% → 50% → 100%)
      final t = (animation.value + b.phase) % 1;
      final k = HoloMotion.inOut.transform(t <= .5 ? t * 2 : (1 - t) * 2);
      final cx = size.width * (b.cx + b.dx * k);
      final cy = size.height * (b.cy + b.dy * k);
      final scale = 1 + b.s * k;
      final alpha = b.a * (1 - b.o * k) * opacity;
      final rx = size.width * b.rx * scale;
      final ry = size.height * b.ry * scale;
      final paint = Paint()
        ..shader = RadialGradient(
          colors: [colors[i % colors.length].withValues(alpha: alpha), colors[i % colors.length].withValues(alpha: 0)],
          stops: const [0, .7],
        ).createShader(Rect.fromCenter(center: Offset(cx, cy), width: rx * 2, height: ry * 2));
      canvas.drawOval(Rect.fromCenter(center: Offset(cx, cy), width: rx * 2, height: ry * 2), paint);
    }
    // Fade in at the top (first 88 px) and out at the bottom, like the CSS mask.
    final mask = Paint()
      ..blendMode = BlendMode.dstIn
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: const [Color(0x00000000), Color(0xFF000000), Color(0xFF000000), Color(0x00000000)],
        stops: [0, (88 / size.height).clamp(0.0, .5), .55, 1],
      ).createShader(rect);
    canvas.drawRect(rect.inflate(2), mask); // also clears the rounded-out edge row (seam)
    canvas.restore();
  }

  @override
  bool shouldRepaint(_AuraPainter old) => !listEquals(old.colors, colors) || old.opacity != opacity || old.animation != animation;
}
