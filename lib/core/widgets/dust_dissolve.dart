import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../motion/motion.dart';
import '../theme/holo_theme_ext.dart';

/// Starts the dissolve of the [DustDissolve] it is attached to.
///
/// Create one per dissolvable thing (the recording page's content plane, a
/// list row), pass it to [DustDissolve], call [dissolve] AFTER the user has
/// confirmed the delete (confirm-then-delete, no undo), then remove the item.
class DustDissolveController {
  _DustDissolveState? _state;

  bool get isAttached => _state != null;

  /// True from [dissolve] until the last grain is gone.
  bool get isDissolving => _state?._running ?? false;

  /// True once the dissolve has finished (the content stays hidden).
  bool get isDone => _state?._done ?? false;

  /// Dissolves the content left → right into grains.
  ///
  /// - [onGap]: at 60 % of the front's travel. A list row starts closing its
  ///   gap here (300 ms `out`), so the siblings move while the row is still
  ///   disintegrating.
  /// - [onFrontPassed]: when the front has crossed (~65 % of the duration):
  ///   the content is fully gone, only grains remain. The recording page
  ///   pops / shows its toast here.
  /// - The returned future completes when the last grain is gone.
  ///
  /// Reduced motion: a 200 ms fade; both callbacks
  /// fire when it ends. Calling again while running returns the same future.
  Future<void> dissolve({VoidCallback? onGap, VoidCallback? onFrontPassed}) {
    final s = _state;
    if (s == null) {
      onGap?.call();
      onFrontPassed?.call();
      return Future<void>.value();
    }
    return s._dissolve(onGap: onGap, onFrontPassed: onFrontPassed);
  }
}

/// The delete dust:
/// the content turns into fine grains that drift up, the
/// front crossing left → right, linear (a deliberate, irreversible process).
///
/// One controller of [duration] (≤ [HoloMotion.dustMax], 500 ms; the
/// recording page uses 460 ms): the front crosses in the first 65 %, each
/// grain lives at most 35 % of it, drifting up ~40 px/s, and everything is
/// gone at the end. The content is snapshotted once with
/// `RenderRepaintBoundary.toImageSync` (stays on the GPU) in a post-frame
/// callback; a [CustomPainter] then draws the snapshot masked by a tilted,
/// grainy front (the top leads ~5 %) and ≤ 1,500 grains in a few
/// `drawRawPoints` calls. The snapshot is disposed when done.
///
/// No fragment shader: the pubspec has no `shaders:` entry; the band mask is a
/// small `saveLayer` limited to the band.
///
/// After it finishes the content stays hidden but keeps its size, so the
/// caller can collapse the gap and then remove the item. The child is
/// ignored by hit testing and semantics from the moment [dissolve] starts.
///
/// Wrap only what should turn to dust (the scrolling plane, not the top bar)
/// and keep it about one screen big: it is snapshotted at its full size.
/// From the recording page, start it 280 ms after the ⋮ overlay closes so
/// the page has settled (diet).
class DustDissolve extends StatefulWidget {
  const DustDissolve({
    super.key,
    required this.controller,
    required this.child,
    this.duration = HoloMotion.dustMax,
  });

  /// Recording page: the diet's 460 ms.
  static const Duration detailDuration = Duration(milliseconds: 460);

  /// The front finishes crossing at this fraction of [duration].
  static const double frontEnd = 0.65;

  /// [DustDissolveController.dissolve]'s `onGap` fires at this fraction of
  /// the front's travel.
  static const double gapAt = 0.6;

  /// Reduced motion fade.
  static const Duration reducedMotionDuration = Duration(milliseconds: 200);

  /// Grain budget.
  static const int maxGrains = 1500;

  final DustDissolveController controller;
  final Widget child;

  /// Total time until the last grain is gone. Clamped to
  /// [HoloMotion.dustMax].
  final Duration duration;

  @override
  State<DustDissolve> createState() => _DustDissolveState();
}

enum _Mode { idle, fade, dust }

class _DustDissolveState extends State<DustDissolve> with SingleTickerProviderStateMixin {
  final GlobalKey _boundaryKey = GlobalKey();
  late final AnimationController _anim = AnimationController(
    vsync: this,
    // The dust's timing is exact, and the reduced-motion fade must show
    // (Flutter would otherwise shorten it to 5 % under "Remove animations").
    animationBehavior: AnimationBehavior.preserve,
  );
  late final Animation<double> _fadeOpacity =
      Tween<double>(begin: 1, end: 0).animate(CurvedAnimation(parent: _anim, curve: HoloMotion.out));

  _Mode _mode = _Mode.idle;
  bool _done = false;
  Completer<void>? _completer;
  VoidCallback? _onGap, _onFrontPassed;
  bool _gapFired = false, _frontFired = false;
  ui.Image? _snapshot;
  DustField? _field;
  Color _grainColor = const Color(0xFF808080);
  bool _solid = false;

  bool get _running => _completer != null && !_done;

  @override
  void initState() {
    super.initState();
    widget.controller._state = this;
    _anim.addListener(_onTick);
    _anim.addStatusListener(_onStatus);
  }

  @override
  void didUpdateWidget(DustDissolve old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      if (old.controller._state == this) old.controller._state = null;
      widget.controller._state = this;
    }
  }

  @override
  void dispose() {
    if (widget.controller._state == this) widget.controller._state = null;
    _anim.dispose();
    _snapshot?.dispose();
    _snapshot = null;
    final c = _completer;
    if (c != null && !c.isCompleted) c.complete();
    super.dispose();
  }

  Duration get _total {
    final d = widget.duration;
    return d > HoloMotion.dustMax ? HoloMotion.dustMax : d;
  }

  Future<void> _dissolve({VoidCallback? onGap, VoidCallback? onFrontPassed}) {
    final existing = _completer;
    if (existing != null) return existing.future;
    final c = Completer<void>();
    _completer = c;
    _onGap = onGap;
    _onFrontPassed = onFrontPassed;
    final t = context.holo;
    _solid = t.solidGlass;
    // Neutral grain: text 70 % into surface (opaque tier-2 text when solid).
    _grainColor = _solid ? t.textMuted : Color.lerp(t.surface, t.text, 0.7)!;
    if (context.reduceMotion) {
      _startFade();
    } else {
      // Snapshot after the next paint, so the boundary has a fresh layer.
      SchedulerBinding.instance.addPostFrameCallback((_) => _capture());
      SchedulerBinding.instance.ensureVisualUpdate();
    }
    setState(() {}); // IgnorePointer / ExcludeSemantics from now on.
    return c.future;
  }

  void _startFade() {
    if (!mounted) return;
    setState(() => _mode = _Mode.fade);
    _anim.duration = DustDissolve.reducedMotionDuration;
    _anim.forward(from: 0);
  }

  void _capture() {
    if (!mounted) return;
    final box = _boundaryKey.currentContext?.findRenderObject();
    if (box is! RenderRepaintBoundary || !box.hasSize || box.size.isEmpty) {
      _startFade();
      return;
    }
    final dpr = math.min(MediaQuery.devicePixelRatioOf(context), 2.0);
    final ui.Image image;
    try {
      image = box.toImageSync(pixelRatio: dpr);
    } catch (_) {
      _startFade();
      return;
    }
    final total = _total.inMicroseconds / 1000;
    setState(() {
      _snapshot = image;
      _field = DustField(box.size, totalMs: total, random: math.Random());
      _mode = _Mode.dust;
    });
    _anim.duration = _total;
    _anim.forward(from: 0);
  }

  void _onTick() {
    if (_mode != _Mode.dust) return;
    final t = _anim.value;
    if (!_gapFired && t >= DustDissolve.frontEnd * DustDissolve.gapAt) {
      _gapFired = true;
      _onGap?.call();
    }
    if (!_frontFired && t >= DustDissolve.frontEnd) {
      _frontFired = true;
      _onFrontPassed?.call();
    }
  }

  void _onStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    if (!_gapFired) {
      _gapFired = true;
      _onGap?.call();
    }
    if (!_frontFired) {
      _frontFired = true;
      _onFrontPassed?.call();
    }
    if (!mounted) return;
    setState(() {
      _done = true;
      _snapshot?.dispose();
      _snapshot = null;
      _field = null;
    });
    final c = _completer;
    if (c != null && !c.isCompleted) c.complete();
  }

  @override
  Widget build(BuildContext context) {
    final started = _completer != null;
    final hideChild = _done || _mode == _Mode.dust;
    final image = _snapshot;
    final field = _field;
    return IgnorePointer(
      ignoring: started,
      child: ExcludeSemantics(
        excluding: started,
        child: Stack(
          fit: StackFit.passthrough,
          clipBehavior: Clip.none,
          children: [
            Opacity(
              opacity: hideChild ? 0 : 1,
              child: FadeTransition(
                opacity: _mode == _Mode.fade ? _fadeOpacity : kAlwaysCompleteAnimation,
                child: RepaintBoundary(key: _boundaryKey, child: widget.child),
              ),
            ),
            if (image != null && field != null && !_done)
              Positioned.fill(
                child: CustomPaint(
                  painter: DustPainter(
                    progress: _anim,
                    image: image,
                    field: field,
                    color: _grainColor,
                    solid: _solid,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Where the mask front is for a controller value [t] (0..1), in "front
/// units": `p = .95·x/w + .05·y/h` (the top leads by ~5 %). Starts left of
/// the content (−.10) and ends right of it (1.10), linear over the first
/// [DustDissolve.frontEnd] of the controller.
double dustFrontPosition(double t) {
  final f = (t / DustDissolve.frontEnd).clamp(0.0, 1.0);
  return -0.10 + 1.20 * f;
}

/// Number of grains for an area (≈ 1 per 95 px², 120 … 1,500).
int dustGrainCount(Size size) =>
    (size.width * size.height / 95).round().clamp(120, DustDissolve.maxGrains);

/// The precomputed grains for one dissolve (all times are fractions of the
/// controller, all positions logical px relative to the content).
class DustField {
  DustField(this.size, {required this.totalMs, required math.Random random})
      : count = dustGrainCount(size),
        data = Float32List(dustGrainCount(size) * stride),
        points = Float32List(dustGrainCount(size) * 2) {
    final w = size.width, h = size.height;
    final minLife = 60 / totalMs;
    for (var i = 0; i < count; i++) {
      final o = i * stride;
      final x = random.nextDouble() * w, y = random.nextDouble() * h;
      final p = 0.95 * (x / w) + 0.05 * (y / h);
      // Emerges while the grainy band passes over it.
      final d = p - 0.05 + 0.12 * random.nextDouble();
      final start = ((d + 0.10) / 1.20).clamp(0.0, 1.0) * DustDissolve.frontEnd;
      final life = math.max(minLife, math.min(0.26 + 0.09 * random.nextDouble(), 1 - start));
      data[o] = x;
      data[o + 1] = y;
      data[o + 2] = start;
      data[o + 3] = life;
      data[o + 4] = (random.nextDouble() * 2 - 1) * 8; // vx px/s
      data[o + 5] = -(35 + random.nextDouble() * 10); // vy px/s (up)
      data[o + 6] = random.nextBool() ? 0 : 1; // size bucket
    }
  }

  static const int stride = 7;

  /// Grain sizes (px) per size bucket: the reference's 1–2 pt grain.
  static const List<double> sizes = [1.2, 1.8];

  /// Opacity levels the fade is quantised to (one draw call per level and
  /// size). Each grain fades on its own clock, so the steps read as twinkle.
  static const int alphaLevels = 4;

  final Size size;
  final double totalMs;
  final int count;
  final Float32List data;

  /// Scratch buffer reused every frame.
  final Float32List points;

  /// Grains alive at controller value [t] (for tests).
  int aliveAt(double t) {
    var n = 0;
    for (var i = 0; i < count; i++) {
      final o = i * stride;
      final age = t - data[o + 2];
      if (age >= 0 && age <= data[o + 3]) n++;
    }
    return n;
  }
}

/// Paints one frame of the dust: the snapshot right of the front, the grainy
/// band, and the grains. Repaints with [progress].
class DustPainter extends CustomPainter {
  DustPainter({
    required this.progress,
    required this.image,
    required this.field,
    required this.color,
    this.solid = false,
  }) : super(repaint: progress);

  final Animation<double> progress;
  final ui.Image image;
  final DustField field;
  final Color color;

  /// Reduce transparency: opaque grains.
  final bool solid;

  static ui.Image? _noise;
  static ImageShader? _noiseShader;
  static final Paint _imagePaint = Paint()..filterQuality = FilterQuality.low;
  static final Paint _maskPaint = Paint()..blendMode = BlendMode.dstIn;
  static final Paint _grainPaint = Paint()..strokeCap = StrokeCap.square;

  /// A 64 px tile of 2 px on/off cells, drawn at
  /// .75 so cells are 1.5 px. Made once.
  static ui.Image _noiseTile() {
    final cached = _noise;
    if (cached != null) return cached;
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    final r = math.Random(7);
    final on = Paint()..color = const Color(0xFF000000);
    for (var y = 0; y < 64; y += 2) {
      for (var x = 0; x < 64; x += 2) {
        if (r.nextBool()) c.drawRect(Rect.fromLTWH(x.toDouble(), y.toDouble(), 2, 2), on);
      }
    }
    final pic = rec.endRecording();
    final img = pic.toImageSync(64, 64);
    pic.dispose();
    return _noise = img;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress.value;
    final w = size.width, h = size.height;
    if (w <= 0 || h <= 0) return;
    final d = dustFrontPosition(t);
    final src = Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());
    final dst = Offset.zero & size;

    // x where p == e, at the top (y = 0) and bottom (y = h) edges.
    double xTop(double e) => e * w / 0.95;
    double xBottom(double e) => (e - 0.05) * w / 0.95;

    if (d < 1.06) {
      // 1. Solid part, right of the band.
      final sharp = d + 0.06;
      final right = Path()
        ..moveTo(xTop(sharp), 0)
        ..lineTo(w + 1, 0)
        ..lineTo(w + 1, h)
        ..lineTo(xBottom(sharp), h)
        ..close();
      canvas.save();
      canvas.clipPath(right);
      canvas.drawImageRect(image, src, dst, _imagePaint);
      canvas.restore();

      // 2. The band: snapshot × grain noise × soft edge.
      final lo = d - 0.07;
      final band = Path()
        ..moveTo(xTop(lo), 0)
        ..lineTo(xTop(sharp), 0)
        ..lineTo(xBottom(sharp), h)
        ..lineTo(xBottom(lo), h)
        ..close();
      final bounds = band.getBounds().intersect(dst);
      if (!bounds.isEmpty && bounds.width > 0 && bounds.height > 0) {
        final gx = 0.95 / w, gy = 0.05 / h, g2 = gx * gx + gy * gy;
        Offset at(double v) => Offset(gx * v / g2, gy * v / g2);
        canvas.saveLayer(bounds, Paint());
        canvas.clipPath(band);
        canvas.drawImageRect(image, src, dst, _imagePaint);
        _maskPaint.shader = _noiseShader ??= ImageShader(
          _noiseTile(),
          TileMode.repeated,
          TileMode.repeated,
          Matrix4.diagonal3Values(0.75, 0.75, 1).storage,
        );
        canvas.drawRect(bounds, _maskPaint);
        _maskPaint.shader = ui.Gradient.linear(
          at(lo),
          at(d + 0.07),
          const [Color(0x00000000), Color(0xFF000000)],
        );
        canvas.drawRect(bounds, _maskPaint);
        _maskPaint.shader = null;
        canvas.restore();
      }
    }

    // 3. Grains, batched by size × opacity level.
    final data = field.data, pts = field.points, n = field.count;
    final totalMs = field.totalMs;
    const levels = DustField.alphaLevels;
    for (var sb = 0; sb < DustField.sizes.length; sb++) {
      for (var lv = 0; lv < (solid ? 1 : levels); lv++) {
        var k = 0;
        for (var i = 0; i < n; i++) {
          final o = i * DustField.stride;
          if (data[o + 6] != sb) continue;
          final age = t - data[o + 2];
          final life = data[o + 3];
          if (age < 0 || age > life) continue;
          if (!solid) {
            // 0.85 → 0 linear, quantised to `levels` steps.
            final level = ((1 - age / life) * levels).floor().clamp(0, levels - 1);
            if (level != lv) continue;
          }
          final s = age * totalMs / 1000;
          final ageMs = age * totalMs;
          pts[k++] = data[o] + data[o + 4] * s + math.sin(ageMs / 140 + i);
          pts[k++] = data[o + 1] + data[o + 5] * s;
        }
        if (k == 0) continue;
        final alpha = solid ? 1.0 : 0.85 * (lv + 0.5) / levels;
        _grainPaint
          ..strokeWidth = DustField.sizes[sb]
          ..color = color.withValues(alpha: color.a * alpha);
        canvas.drawRawPoints(ui.PointMode.points, Float32List.sublistView(pts, 0, k), _grainPaint);
      }
    }
  }

  @override
  bool shouldRepaint(DustPainter old) =>
      old.progress != progress ||
      old.image != image ||
      old.field != field ||
      old.color != color ||
      old.solid != solid;
}
