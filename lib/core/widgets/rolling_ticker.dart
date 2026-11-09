import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../motion/motion.dart';

/// Rolling digits for live numbers: the recorder timer, a cost, a progress %.
/// Tabular figures; each changed digit rolls
/// vertically in its own masked column (odometer direction: up when the value
/// grows), staggered 20 ms from the right; other characters fade in.
///
/// The FIRST build is instant — numbers roll only when the value
/// actually changes on screen, never count up on page open. Reduced motion:
/// digits swap instantly. A change mid-roll continues from where each column
/// is on screen.
///
/// ```dart
/// RollingTicker(formatDuration(elapsed), style: holo.textStyles.timer)
/// RollingTicker('\$${cost.toStringAsFixed(2)}', semanticsLabel: 'Cost ${…}')
/// ```
///
/// One render object paints the whole string (no widget per digit), and it
/// reports a baseline, so it lines up with `Text` in a baseline `Row`.
class RollingTicker extends StatefulWidget {
  const RollingTicker(
    this.text, {
    super.key,
    this.style,
    this.duration = const Duration(milliseconds: 260),
    this.semanticsLabel,
  });

  final String text;

  /// Merged over `DefaultTextStyle`; tabular figures are always added.
  final TextStyle? style;

  /// Roll time per digit (260 ms, never above 300).
  final Duration duration;

  /// Read by TalkBack instead of [text].
  final String? semanticsLabel;

  @override
  State<RollingTicker> createState() => _RollingTickerState();
}

const _digits = '0123456789';
const _stagger = 20.0;
const _fadeInMs = 200.0;

bool _isDigit(String c) => c.length == 1 && _digits.contains(c);

@immutable
class _Col {
  const _Col(this.char, {this.from, this.to, this.fadeIn = false, required this.fromRight});

  final String char;

  /// Digit strip positions (may run past 9 / below 0: wraps like an odometer).
  final double? from;
  final double? to;
  final bool fadeIn;
  final int fromRight;

  bool get isDigit => _isDigit(char);
}

class _RollingTickerState extends State<RollingTicker> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, value: 1);
  late List<_Col> _cols = _static(widget.text);

  static List<_Col> _static(String text) {
    final n = text.length;
    return [
      for (var i = 0; i < n; i++)
        _isDigit(text[i])
            ? _Col(text[i], from: double.parse(text[i]), to: double.parse(text[i]), fromRight: n - 1 - i)
            : _Col(text[i], fromRight: n - 1 - i),
    ];
  }

  double get _durMs => math.min(widget.duration.inMilliseconds.toDouble(), 300);

  @override
  void didUpdateWidget(RollingTicker old) {
    super.didUpdateWidget(old);
    if (old.text == widget.text) return;
    if (context.reduceMotion) {
      _c.value = 1;
      setState(() => _cols = _static(widget.text));
      return;
    }
    final up = _grows(old.text, widget.text);
    final t = _c.value;
    final prevByRight = {for (final c in _cols) c.fromRight: c};
    final text = widget.text;
    final n = text.length;
    final next = <_Col>[];
    var longest = 0;
    for (var i = 0; i < n; i++) {
      final ch = text[i];
      final r = n - 1 - i;
      final prev = prevByRight[r];
      if (_isDigit(ch) && prev != null && prev.isDigit) {
        final from = _position(prev, t) % 10;
        final target = double.parse(ch);
        final dist = up ? (target - from) % 10 : -((from - target) % 10);
        next.add(_Col(ch, from: from, to: from + dist, fromRight: r));
        if (dist.abs() > 1e-6) longest = math.max(longest, r);
      } else if (_isDigit(ch)) {
        final d = double.parse(ch);
        next.add(_Col(ch, from: d, to: d, fadeIn: true, fromRight: r));
        longest = math.max(longest, r);
      } else {
        next.add(_Col(ch, fadeIn: prev?.char != ch, fromRight: r));
        if (prev?.char != ch) longest = math.max(longest, r);
      }
    }
    _cols = next;
    final total = math.max(_durMs, _fadeInMs) + _stagger * longest;
    _c
      ..duration = Duration(milliseconds: total.round())
      ..forward(from: 0);
    setState(() {});
  }

  /// The on-screen strip position of [c] at controller value [t].
  double _position(_Col c, double t) {
    final from = c.from ?? 0, to = c.to ?? from;
    if (from == to) return to;
    final ms = t * (_c.duration?.inMilliseconds ?? 0) - _stagger * c.fromRight;
    final p = HoloMotion.out.transform((ms / _durMs).clamp(0.0, 1.0));
    return from + (to - from) * p;
  }

  static bool _grows(String a, String b) {
    final da = a.replaceAll(RegExp(r'\D'), ''), db = b.replaceAll(RegExp(r'\D'), '');
    final ia = BigInt.tryParse(da.isEmpty ? '0' : da) ?? BigInt.zero;
    final ib = BigInt.tryParse(db.isEmpty ? '0' : db) ?? BigInt.zero;
    return ib >= ia;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style.merge(widget.style);
    final style = base.copyWith(fontFeatures: [...?base.fontFeatures, const ui.FontFeature.tabularFigures()]);
    return Semantics(
      label: widget.semanticsLabel ?? widget.text,
      container: true,
      child: _TickerPaint(
        cols: _cols,
        style: style,
        scaler: MediaQuery.textScalerOf(context),
        direction: Directionality.maybeOf(context) ?? TextDirection.ltr,
        animation: _c,
        position: _position,
        fadeMs: _fadeInMs,
      ),
    );
  }
}

class _TickerPaint extends LeafRenderObjectWidget {
  const _TickerPaint({
    required this.cols,
    required this.style,
    required this.scaler,
    required this.direction,
    required this.animation,
    required this.position,
    required this.fadeMs,
  });

  final List<_Col> cols;
  final TextStyle style;
  final TextScaler scaler;
  final TextDirection direction;
  final AnimationController animation;
  final double Function(_Col, double) position;
  final double fadeMs;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderTicker(cols, style, scaler, direction, animation, position, fadeMs);

  @override
  void updateRenderObject(BuildContext context, _RenderTicker r) {
    r
      ..cols = cols
      ..style = style
      ..scaler = scaler
      ..direction = direction
      ..position = position;
  }
}

class _RenderTicker extends RenderBox {
  _RenderTicker(this._cols, this._style, this._scaler, this._direction, this.animation, this.position, this.fadeMs);

  final AnimationController animation;
  double Function(_Col, double) position;
  final double fadeMs;

  List<_Col> _cols;
  set cols(List<_Col> v) {
    if (identical(v, _cols)) return;
    _cols = v;
    markNeedsLayout();
  }

  TextStyle _style;
  set style(TextStyle v) {
    if (v == _style) return;
    _style = v;
    _glyphs.clear();
    markNeedsLayout();
  }

  TextScaler _scaler;
  set scaler(TextScaler v) {
    if (v == _scaler) return;
    _scaler = v;
    _glyphs.clear();
    markNeedsLayout();
  }

  TextDirection _direction;
  set direction(TextDirection v) {
    if (v == _direction) return;
    _direction = v;
    _glyphs.clear();
    markNeedsLayout();
  }

  final Map<String, TextPainter> _glyphs = {};
  double _digitW = 0, _cellH = 0;
  final List<double> _widths = [];

  TextPainter _glyph(String c) => _glyphs.putIfAbsent(
        c,
        () => TextPainter(
          text: TextSpan(text: c, style: _style),
          textDirection: _direction,
          textScaler: _scaler,
          maxLines: 1,
        )..layout(),
      );

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    animation.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    animation.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void dispose() {
    for (final g in _glyphs.values) {
      g.dispose();
    }
    super.dispose();
  }

  void _measure() {
    _digitW = 0;
    for (final d in _digits.split('')) {
      _digitW = math.max(_digitW, _glyph(d).width);
    }
    _cellH = _glyph('0').height;
    _widths
      ..clear()
      ..addAll(_cols.map((c) => c.isDigit ? _digitW : _glyph(c.char).width));
  }

  @override
  double computeMinIntrinsicWidth(double height) {
    _measure();
    return _widths.fold(0.0, (a, b) => a + b);
  }

  @override
  double computeMaxIntrinsicWidth(double height) => computeMinIntrinsicWidth(height);

  @override
  double computeMinIntrinsicHeight(double width) {
    _measure();
    return _cellH;
  }

  @override
  double computeMaxIntrinsicHeight(double width) => computeMinIntrinsicHeight(width);

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    _measure();
    return constraints.constrain(Size(_widths.fold(0.0, (a, b) => a + b), _cellH));
  }

  @override
  void performLayout() {
    _measure();
    size = constraints.constrain(Size(_widths.fold(0.0, (a, b) => a + b), _cellH));
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) {
    _measure();
    return _glyph('0').computeDistanceToActualBaseline(baseline);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final canvas = context.canvas;
    final t = animation.value;
    final totalMs = t * (animation.duration?.inMilliseconds ?? 0);
    final rolling = animation.isAnimating;
    // Columns read left → right; in RTL the string still renders as numerals LTR.
    var x = offset.dx;
    canvas.save();
    canvas.clipRect(offset & size);
    for (var i = 0; i < _cols.length; i++) {
      final c = _cols[i];
      final w = _widths[i];
      final cell = Rect.fromLTWH(x, offset.dy, w, _cellH);
      if (c.isDigit && !c.fadeIn) {
        final p = position(c, t);
        final base = p.floor();
        final frac = p - base;
        final moving = rolling && frac > 1e-4;
        if (moving) {
          // Mask: transparent → opaque 18 % → opaque 82 % → transparent.
          canvas.saveLayer(cell, Paint());
        }
        _paintDigit(canvas, base % 10, cell, -frac * _cellH);
        if (moving) {
          _paintDigit(canvas, (base + 1) % 10, cell, (1 - frac) * _cellH);
          canvas.drawRect(
            cell,
            Paint()
              ..blendMode = BlendMode.dstIn
              ..shader = ui.Gradient.linear(
                cell.topCenter,
                cell.bottomCenter,
                const [Color(0x00000000), Color(0xFF000000), Color(0xFF000000), Color(0x00000000)],
                const [0, 0.18, 0.82, 1],
              ),
          );
          canvas.restore();
        }
      } else {
        final g = _glyph(c.char);
        var k = 1.0;
        if (c.fadeIn && rolling) {
          k = HoloMotion.out.transform(((totalMs - _stagger * c.fromRight) / fadeMs).clamp(0.0, 1.0));
        }
        final dx = x + (w - g.width) / 2;
        final dy = offset.dy + (_cellH - g.height) / 2 + 0.3 * _cellH * (1 - k);
        if (k >= 1) {
          g.paint(canvas, Offset(dx, dy));
        } else if (k > 0) {
          canvas.saveLayer(cell.inflate(2), Paint()..color = Color.fromRGBO(0, 0, 0, k));
          g.paint(canvas, Offset(dx, dy));
          canvas.restore();
        }
      }
      x += w;
    }
    canvas.restore();
  }

  void _paintDigit(Canvas canvas, int d, Rect cell, double dy) {
    final g = _glyph(_digits[d]);
    g.paint(canvas, Offset(cell.left + (cell.width - g.width) / 2, cell.top + dy));
  }
}
