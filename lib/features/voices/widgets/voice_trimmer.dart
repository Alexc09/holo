// "Keep the best part": the voice clip trimmer (D1). A waveform with two
// handles; the kept window is 2–30 s. Design: v2-voice.js vpStepTrim /
// vpTrimSet, v2-voice.css `.vp-trim`, `.vp-wave`, `.vp-h`.

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/duration_formatter.dart';
import '../voice_limits.dart';

/// Which end of the window.
enum TrimHandle { start, end }

/// The kept part of a [sourceMs] long piece of audio: pure window maths.
/// Handles land on 0.1 s steps (the source's end is always reachable), the
/// window is never narrower than [minGapMs] (the 2 s rule is shown, not
/// forced: [tooShort]) and never grows past [kVoiceMaxMs].
@immutable
class TrimWindow {
  const TrimWindow._(this.sourceMs, this.startMs, this.endMs);

  /// A window over [sourceMs], clamped to the rules.
  factory TrimWindow({required int sourceMs, int startMs = 0, int? endMs}) {
    final src = math.max(0, sourceMs);
    var a = _snapTo(startMs, src), b = _snapTo(endMs ?? src, src);
    if (b - a < minGapMs) {
      b = math.min(src, a + minGapMs);
      a = math.max(0, b - minGapMs);
    }
    if (b - a > kVoiceMaxMs) b = a + kVoiceMaxMs;
    return TrimWindow._(src, a, b);
  }

  static int _snapTo(int ms, int src) {
    // The source's own end is always reachable, whatever its length.
    if (ms >= src - stepMs ~/ 2) return src;
    return ((ms / stepMs).round() * stepMs).clamp(0, src);
  }

  /// Where a new clip starts: up to [defaultMs] from the start when the
  /// source is over 30 s, else all of it.
  factory TrimWindow.initial(int sourceMs) {
    final src = math.max(0, sourceMs);
    return TrimWindow._(src, 0, src > kVoiceMaxMs ? defaultMs : src);
  }

  /// The starting window for a long source.
  static const defaultMs = 20000;

  /// The handles never get closer than this.
  static const minGapMs = 500;

  /// Handle positions snap to this.
  static const stepMs = 100;

  final int sourceMs;
  final int startMs;
  final int endMs;

  int get lengthMs => endMs - startMs;

  /// Under [kVoiceMinClipMs]: can't be saved.
  bool get tooShort => lengthMs < kVoiceMinClipMs;

  /// The window is as long as one person's voice can be (and the source is
  /// longer, so it is the cap that stops it).
  bool get atMax => sourceMs > kVoiceMaxMs && lengthMs >= kVoiceMaxMs - 50;

  /// The whole source is kept.
  bool get isWhole => startMs == 0 && endMs == sourceMs;

  /// The line under the length readout.
  String get help => tooShort
      ? 'Too short · keep at least ${kVoiceMinClipMs ~/ 1000} s'
      : atMax
          ? '${kVoiceMaxMs ~/ 1000} s at most for one person'
          : 'Keep ${kVoiceMinClipMs ~/ 1000}–${kVoiceMaxMs ~/ 1000} s';

  int valueOf(TrimHandle h) => h == TrimHandle.start ? startMs : endMs;

  int _snap(int ms) => _snapTo(ms, sourceMs);

  /// The start handle dragged to [ms]: stays [minGapMs] before the end and
  /// can't make the window longer than [kVoiceMaxMs].
  TrimWindow moveStart(int ms) {
    var a = math.min(_snap(ms), endMs - minGapMs);
    if (endMs - a > kVoiceMaxMs) a = endMs - kVoiceMaxMs;
    return TrimWindow._(sourceMs, math.max(0, a), endMs);
  }

  /// The end handle dragged to [ms] (mirror of [moveStart]).
  TrimWindow moveEnd(int ms) {
    var b = math.max(_snap(ms), startMs + minGapMs);
    if (b - startMs > kVoiceMaxMs) b = startMs + kVoiceMaxMs;
    return TrimWindow._(sourceMs, startMs, math.min(sourceMs, b));
  }

  TrimWindow move(TrimHandle h, int ms) => h == TrimHandle.start ? moveStart(ms) : moveEnd(ms);

  /// The handle a touch at [ms] grabs: the closer one (the end on a tie).
  TrimHandle nearest(int ms) => (ms - startMs).abs() < (ms - endMs).abs() ? TrimHandle.start : TrimHandle.end;

  /// [ms] as a fraction of the source (0 for an empty source).
  double fraction(int ms) => sourceMs == 0 ? 0 : (ms / sourceMs).clamp(0.0, 1.0);

  @override
  bool operator ==(Object other) =>
      other is TrimWindow && other.sourceMs == sourceMs && other.startMs == startMs && other.endMs == endMs;

  @override
  int get hashCode => Object.hash(sourceMs, startMs, endMs);

  @override
  String toString() => 'TrimWindow($startMs–$endMs of $sourceMs)';
}

/// "8.4 s" with one decimal (the big readout).
String trimSeconds(int ms) => '${(ms / 1000).toStringAsFixed(1)} s';

/// The source's length on the trim step ("0:15"), in whole seconds rounded
/// down: a 1.5 s file read "0:02" while the trimmer called it too short
/// (under 2 s; QA 2026-11-21 V3).
String trimSourceLength(int ms) => DurationFormat.length(Duration(seconds: ms ~/ 1000));

/// The readout, the waveform with its two handles, and the 0:00 … length
/// row. [peaks] null = still loading (drawn flat, handles off).
class VoiceTrimmer extends StatefulWidget {
  const VoiceTrimmer({
    super.key,
    required this.window,
    required this.peaks,
    required this.onChanged,
    this.playheadMs,
    this.held,
    this.endHandleKey,
  });

  final TrimWindow window;
  final List<double>? peaks;
  final ValueChanged<TrimWindow> onChanged;

  /// Where playback is, in source ms (null = not playing).
  final ValueListenable<int?>? playheadMs;

  /// The Help demo's finger: draws this handle as held (as during a drag).
  /// The app leaves it null; a real drag sets it by itself.
  final TrimHandle? held;

  /// Keys the end handle's touch area, so the Help demo's finger can find
  /// it. Null in the app.
  final GlobalKey? endHandleKey;

  /// `.vp-wave { height: 72px; margin: 0 14px }`; handles reach 6 dp past it.
  static const waveHeight = 72.0, margin = 14.0, overhang = 6.0;

  /// Each handle's touch area.
  static const hitWidth = 48.0;

  @override
  State<VoiceTrimmer> createState() => _VoiceTrimmerState();
}

class _VoiceTrimmerState extends State<VoiceTrimmer> {
  final _focus = {TrimHandle.start: FocusNode(), TrimHandle.end: FocusNode()};
  final Set<TrimHandle> _focused = {};
  TrimHandle? _dragging;
  double _waveWidth = 1;

  bool get _enabled => widget.peaks != null && widget.window.sourceMs > 0;

  @override
  void dispose() {
    for (final f in _focus.values) {
      f.dispose();
    }
    super.dispose();
  }

  void _set(TrimWindow next) {
    if (next == widget.window) return;
    if (next.tooShort != widget.window.tooShort || (next.atMax && !widget.window.atMax)) {
      HoloHaptics.selection();
    }
    widget.onChanged(next);
  }

  int _msAt(double localX) {
    final f = ((localX - VoiceTrimmer.margin) / _waveWidth).clamp(0.0, 1.0);
    return (f * widget.window.sourceMs).round();
  }

  double _xOf(int ms) => VoiceTrimmer.margin + widget.window.fraction(ms) * _waveWidth;

  void _down(Offset local) {
    if (!_enabled) return;
    final w = widget.window;
    // A touch inside a handle's 48 dp area grabs it; anywhere else grabs the
    // nearer one, which jumps there (as in the design).
    final da = (local.dx - _xOf(w.startMs)).abs(), db = (local.dx - _xOf(w.endMs)).abs();
    final half = VoiceTrimmer.hitWidth / 2;
    final TrimHandle h;
    if (da <= half || db <= half) {
      h = da < db ? TrimHandle.start : TrimHandle.end;
    } else {
      h = w.nearest(_msAt(local.dx));
    }
    HoloHaptics.light();
    setState(() => _dragging = h);
    _set(w.move(h, _msAt(local.dx)));
  }

  void _move(Offset local) {
    final h = _dragging;
    if (h == null) return;
    _set(widget.window.move(h, _msAt(local.dx)));
  }

  void _up() {
    if (_dragging != null) setState(() => _dragging = null);
  }

  KeyEventResult _key(TrimHandle h, KeyEvent e) {
    if (!_enabled || e is KeyUpEvent) return KeyEventResult.ignored;
    final w = widget.window;
    final step = HardwareKeyboard.instance.isShiftPressed ? 1000 : TrimWindow.stepMs;
    final v = w.valueOf(h);
    final to = switch (e.logicalKey) {
      LogicalKeyboardKey.arrowLeft || LogicalKeyboardKey.arrowDown => v - step,
      LogicalKeyboardKey.arrowRight || LogicalKeyboardKey.arrowUp => v + step,
      LogicalKeyboardKey.home => 0,
      LogicalKeyboardKey.end => w.sourceMs,
      _ => null,
    };
    if (to == null) return KeyEventResult.ignored;
    _set(w.move(h, to));
    return KeyEventResult.handled;
  }

  String _valueText(TrimHandle h, TrimWindow w) =>
      '${DurationFormat.length(Duration(milliseconds: w.valueOf(h)))}, keeps ${trimSeconds(w.lengthMs)}';

  Widget _handle(TrimHandle h) {
    final w = widget.window;
    final label = h == TrimHandle.start ? 'Start' : 'End';
    TrimWindow nudge(int d) => w.move(h, w.valueOf(h) + d);
    return Positioned(
      left: _xOf(w.valueOf(h)) - VoiceTrimmer.hitWidth / 2,
      top: 0,
      bottom: 0,
      width: VoiceTrimmer.hitWidth,
      child: Semantics(
        slider: true,
        enabled: _enabled,
        label: label,
        value: _valueText(h, w),
        increasedValue: _valueText(h, nudge(TrimWindow.stepMs)),
        decreasedValue: _valueText(h, nudge(-TrimWindow.stepMs)),
        onIncrease: _enabled ? () => _set(nudge(TrimWindow.stepMs)) : null,
        onDecrease: _enabled ? () => _set(nudge(-TrimWindow.stepMs)) : null,
        child: Focus(
          focusNode: _focus[h],
          canRequestFocus: _enabled,
          onKeyEvent: (_, e) => _key(h, e),
          onFocusChange: (f) => setState(() => f ? _focused.add(h) : _focused.remove(h)),
          child: SizedBox.expand(key: h == TrimHandle.end ? widget.endHandleKey : null),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final w = widget.window;
    // While loading the readout is an estimate: never red.
    final loading = widget.peaks == null;
    final bad = w.tooShort && !loading;
    final readColor = bad ? h.danger : (loading ? h.textSubtle : h.text);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // `.vp-read`: 28/600 Figtree length, 14 text-3 help; red when too short.
        Semantics(
          liveRegion: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                trimSeconds(w.lengthMs),
                style: HoloType.tabular(h.textStyles.screenTitle).copyWith(color: readColor, height: 1.15),
              ),
              const SizedBox(height: 2),
              Text(
                loading ? 'Keep ${kVoiceMinClipMs ~/ 1000}–${kVoiceMaxMs ~/ 1000} s' : w.help,
                textAlign: TextAlign.center,
                style: h.textStyles.secondary.copyWith(
                  color: bad ? h.danger : h.textSubtle,
                  fontWeight: bad ? FontWeight.w500 : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: HoloSpace.s3),
        LayoutBuilder(builder: (context, c) {
          _waveWidth = math.max(1, c.maxWidth - 2 * VoiceTrimmer.margin);
          return SizedBox(
            height: VoiceTrimmer.waveHeight + 2 * VoiceTrimmer.overhang,
            child: RawGestureDetector(
              behavior: HitTestBehavior.opaque,
              gestures: {
                _GrabRecognizer: GestureRecognizerFactoryWithHandlers<_GrabRecognizer>(
                  () => _GrabRecognizer(),
                  (r) => r
                    ..onDown = _down
                    ..onMove = _move
                    ..onUp = _up,
                ),
              },
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _WavePainter(
                        peaks: widget.peaks,
                        window: w,
                        theme: h,
                        playhead: widget.playheadMs,
                        dragging: context.reduceMotion ? null : (_dragging ?? widget.held),
                        focused: Set.of(_focused),
                      ),
                    ),
                  ),
                  _handle(TrimHandle.start),
                  _handle(TrimHandle.end),
                ],
              ),
            ),
          );
        }),
        // `.vp-times`: 12 text-3 tabular, pulled up 4.
        ExcludeSemantics(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(VoiceTrimmer.margin, 0, VoiceTrimmer.margin, 0),
            child: Transform.translate(
              offset: const Offset(0, -4),
              // The waveform runs left to right in every language, so its
              // 0:00 … length labels do too.
              child: Row(
                textDirection: TextDirection.ltr,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('0:00', style: HoloType.tabular(h.textStyles.caption.copyWith(fontWeight: FontWeight.w400))),
                  Text(
                    trimSourceLength(w.sourceMs),
                    style: HoloType.tabular(h.textStyles.caption.copyWith(fontWeight: FontWeight.w400)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Wins the gesture arena on pointer down (`touch-action: none`), so a
/// handle drag never scrolls the tray or pulls it down.
class _GrabRecognizer extends OneSequenceGestureRecognizer {
  void Function(Offset local)? onDown;
  void Function(Offset local)? onMove;
  VoidCallback? onUp;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
    onDown?.call(event.localPosition);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) {
      onMove?.call(event.localPosition);
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      onUp?.call();
      stopTrackingPointer(event.pointer);
    }
  }

  @override
  void rejectGesture(int pointer) {
    onUp?.call();
    super.rejectGesture(pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  String get debugDescription => 'voice trimmer grab';
}

/// Bars (`.w-bar`, in the window full `text`, else text-3 at 45 %), the
/// window (`.vp-sel`: accent-soft with 2 dp accent-ink edges), the playhead
/// and the two handles (10 dp accent-ink pills with a 2×18 grip).
class _WavePainter extends CustomPainter {
  _WavePainter({
    required this.peaks,
    required this.window,
    required this.theme,
    required this.playhead,
    required this.dragging,
    required this.focused,
  }) : super(repaint: playhead);

  final List<double>? peaks;
  final TrimWindow window;
  final HoloTheme theme;
  final ValueListenable<int?>? playhead;
  final TrimHandle? dragging;
  final Set<TrimHandle> focused;

  static const _placeholderBars = 64;

  @override
  void paint(Canvas canvas, Size size) {
    const m = VoiceTrimmer.margin, top = VoiceTrimmer.overhang, waveH = VoiceTrimmer.waveHeight;
    final w = size.width - 2 * m;
    final pa = window.fraction(window.startMs), pb = window.sourceMs == 0 ? 1.0 : window.fraction(window.endMs);
    final xa = m + pa * w, xb = m + pb * w;

    // Selection.
    canvas.drawRect(Rect.fromLTRB(xa, top, xb, top + waveH), Paint()..color = theme.accentSoft);
    final edge = Paint()..color = theme.accentInk;
    canvas.drawRect(Rect.fromLTRB(xa, top, xb, top + 2), edge);
    canvas.drawRect(Rect.fromLTRB(xa, top + waveH - 2, xb, top + waveH), edge);

    // Bars: the design's 400×64 viewBox scaled to the wave box.
    final list = peaks;
    final n = list == null || list.isEmpty ? _placeholderBars : list.length;
    final slot = w / n;
    final barW = math.max(1.0, slot - 2.4 * w / 400);
    final scale = waveH / 64;
    final inPaint = Paint()..color = theme.text;
    final outPaint = Paint()..color = theme.textSubtle.withValues(alpha: list == null ? .25 : .45);
    for (var i = 0; i < n; i++) {
      final v = list == null || list.isEmpty ? 0.0 : list[i].clamp(0.0, 1.0);
      final bh = math.max(6.0, v * 56) * scale;
      final x = m + i * slot + w / 400;
      final c = (i + 0.5) / n;
      final isIn = list != null && c >= pa && c <= pb;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(x, top + (waveH - bh) / 2, barW, bh), Radius.circular(1.6 * scale)),
        isIn ? inPaint : outPaint,
      );
    }

    // Playhead.
    final ph = playhead?.value;
    if (ph != null && window.sourceMs > 0) {
      final x = m + window.fraction(ph) * w;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTRB(x - 1, top + 2, x + 1, top + waveH - 2), const Radius.circular(1)),
        Paint()..color = theme.text,
      );
    }

    // Handles.
    if (list == null) return;
    for (final h in TrimHandle.values) {
      final x = h == TrimHandle.start ? xa : xb;
      final sx = dragging == null ? 1.0 : 1.2;
      final body = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(x, size.height / 2), width: 10 * sx, height: size.height),
        const Radius.circular(5),
      );
      if (focused.contains(h)) {
        canvas.drawRRect(body.inflate(3), Paint()..color = theme.focus);
      }
      canvas.drawRRect(body.shift(const Offset(0, 1)), Paint()..color = theme.text.withValues(alpha: .2));
      canvas.drawRRect(body, edge);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(x, size.height / 2), width: 2, height: 18),
          const Radius.circular(1),
        ),
        Paint()..color = theme.background,
      );
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) =>
      old.peaks != peaks ||
      old.window != window ||
      old.theme != theme ||
      old.playhead != playhead ||
      old.dragging != dragging ||
      !setEquals(old.focused, focused);
}
