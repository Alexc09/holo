part of 'rich_select.dart';

// ---------------------------------------------------------------------------
// Hold for price.

/// A row's price: USD per 1M tokens ([RichSelectPrice.tokens]) or per audio
/// minute ([RichSelectPrice.perMinute]), the provider (line 1 after the name),
/// an optional ready sentence ([estimate], e.g. "About $0.04 for this
/// recording"; see [aboutCostSentence]) and an optional quiet last line
/// ([note], "Price set by OpenRouter").
@immutable
class RichSelectPrice {
  const RichSelectPrice.tokens({required double this.input, required double this.output, this.provider, this.estimate, this.note})
    : perMinute = null;

  const RichSelectPrice.perMinute(double this.perMinute, {this.provider, this.estimate, this.note}) : input = null, output = null;

  /// USD per 1M input tokens.
  final double? input;

  /// USD per 1M output tokens.
  final double? output;

  /// USD per minute of audio (speech-to-text).
  final double? perMinute;
  final String? provider;
  final String? estimate;
  final String? note;

  RichSelectPrice _withProvider(String? p) => provider != null || p == null
      ? this
      : perMinute != null
      ? RichSelectPrice.perMinute(perMinute!, provider: p, estimate: estimate, note: note)
      : RichSelectPrice.tokens(input: input!, output: output!, provider: p, estimate: estimate, note: note);
}

/// The bubble's lines: [head] ("GPT-6 Luna · OpenAI"), the rate parts
/// (joined by " · ", each kept on one line), an accent estimate line
/// ('' when none; for per-minute prices the estimate is a rate part) and a
/// quiet [note] line ('' when none).
typedef RichSelectPriceLines = ({String head, List<String> rate, String estimate, String note});

/// "$3", "$0.10", "$0.006": whole dollars bare, exact cents with 2
/// decimals, anything finer to 3 significant digits.
String formatUsdRate(num v) {
  final n = v.toDouble();
  if (!n.isFinite) return '';
  String plain(double d) => d == d.roundToDouble() ? d.toInt().toString() : d.toString();
  if (n == n.roundToDouble()) return '\$${plain(n)}';
  if ((n * 100 - (n * 100).round()).abs() < 1e-9) return '\$${n.toStringAsFixed(2)}';
  return '\$${plain(double.parse(n.toStringAsPrecision(3)))}';
}

/// "name · provider", then the rates. Null without a price.
RichSelectPriceLines? richSelectPriceLines(String name, RichSelectPrice? p) {
  if (p == null) return null;
  final provider = p.provider;
  final hasProvider = provider != null && provider.isNotEmpty;
  // "Claude Sonnet 5.5 (Bedrock)" + "Bedrock" → "Claude Sonnet 5.5 · Bedrock", not the provider twice.
  var shown = name;
  final tail = hasProvider ? RegExp(r'\s*\(([^()]*)\)$').firstMatch(name) : null;
  final inBrackets = tail?[1]?.trim().toLowerCase() ?? '';
  if (tail != null && inBrackets.isNotEmpty && provider!.toLowerCase().contains(inBrackets)) shown = name.substring(0, tail.start);
  final head = [shown, if (hasProvider) provider].join(' · ');
  final est = p.estimate != null && p.estimate!.isNotEmpty ? p.estimate! : null;
  final note = p.note ?? '';
  if (p.perMinute != null) {
    return (head: head, rate: ['${formatUsdRate(p.perMinute!)} per minute of audio', ?est], estimate: '', note: note);
  }
  if (p.input == null && p.output == null) return null;
  return (
    head: head,
    rate: ['${formatUsdRate(p.input ?? 0)} per 1M input tokens', '${formatUsdRate(p.output ?? 0)} per 1M output tokens'],
    estimate: est ?? '',
    note: note,
  );
}

/// The same words for screen readers: "$2 per 1M
/// input tokens, $10 per 1M output tokens. About $0.04 for this recording".
String richSelectPriceText(String name, RichSelectPrice? p) {
  final l = richSelectPriceLines(name, p);
  if (l == null) return '';
  return [l.rate.join(', '), if (l.estimate.isNotEmpty) l.estimate, if (l.note.isNotEmpty) l.note].join('. ');
}

/// "About $0.04 for this recording" / "Less than $0.01 per question on this
/// recording", for [RichSelectPrice.estimate].
String aboutCostSentence(double usd, String tail) {
  if (usd < 0.01) return 'Less than \$0.01 $tail';
  final parts = usd.toStringAsFixed(2).split('.');
  final whole = parts.first.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
  return 'About \$$whole.${parts.last} $tail';
}

// ---------------------------------------------------------------------------
// The price bubble (shared by the menu rows and [HoldForPrice]).

/// One price bubble per host, drawn in the nearest [Overlay] above the host's
/// route. In 160 ms ease-out (fade + rise 4 dp), out 120 ms; reduced motion
/// fades only.
mixin _PriceBubbleHost<W extends StatefulWidget> on State<W>, TickerProvider {
  final OverlayPortalController _bubblePortal = OverlayPortalController(debugLabel: 'Price bubble');
  late final AnimationController _bubbleCtl;
  late final CurvedAnimation _bubbleAnim;
  Rect? _bubbleRect;
  RichSelectPriceLines? _bubbleLines;
  bool _bubbleOn = false;

  bool get bubbleShowing => _bubbleOn;

  @override
  void initState() {
    super.initState();
    _bubbleCtl =
        AnimationController(vsync: this, duration: const Duration(milliseconds: 160), reverseDuration: const Duration(milliseconds: 120))
          ..addStatusListener((s) {
            if (s == AnimationStatus.dismissed && !_bubbleOn && _bubblePortal.isShowing) _bubblePortal.hide();
          });
    _bubbleAnim = CurvedAnimation(parent: _bubbleCtl, curve: HoloMotion.out, reverseCurve: HoloMotion.out.flipped);
  }

  @override
  void dispose() {
    _bubbleAnim.dispose();
    _bubbleCtl.dispose();
    super.dispose();
  }

  /// Shows [lines] over [row] (a laid-out box). False when nothing to show.
  bool _showBubble(RenderObject? row, RichSelectPriceLines? lines) {
    final overlay = Overlay.maybeOf(context)?.context.findRenderObject();
    if (lines == null || row is! RenderBox || !row.attached || !row.hasSize || overlay is! RenderBox) return false;
    final rect = MatrixUtils.transformRect(row.getTransformTo(overlay), Offset.zero & row.size);
    setState(() {
      _bubbleOn = true;
      _bubbleRect = rect;
      _bubbleLines = lines;
    });
    _bubblePortal.show();
    _bubbleCtl.forward(from: 0); // a previous bubble goes at once
    return true;
  }

  void _hideBubble() {
    if (!_bubbleOn) return;
    setState(() => _bubbleOn = false);
    _bubbleCtl.reverse(); // reduced motion still fades
  }

  Widget _bubbleHost(Widget child) => OverlayPortal(
    controller: _bubblePortal,
    overlayChildBuilder: (context) {
      final rect = _bubbleRect;
      final lines = _bubbleLines;
      if (rect == null || lines == null) return const SizedBox.shrink();
      return IgnorePointer(
        child: ExcludeSemantics(
          // The row's semantics hint already says this.
          child: CustomSingleChildLayout(
            delegate: HoldBubbleLayout(
              row: rect,
              top: MediaQuery.paddingOf(context).top + 4,
              t: _bubbleAnim,
              rise: context.reduceMotion ? 0 : 4,
            ),
            child: FadeTransition(
              opacity: _bubbleAnim,
              child: RichPriceBubble(lines: lines),
            ),
          ),
        ),
      );
    },
    child: child,
  );
}

const Duration _kHoldDelay = Duration(milliseconds: 450);
const double _kHoldSlop = 10;

/// Wins the gesture arena after a 450 ms still hold (moving > 10 dp first
/// rejects it), so the child's tap — and a scroll — never sees that press.
/// Public for the prompt chips' hold preview.
class HoldRecognizer extends PrimaryPointerGestureRecognizer {
  HoldRecognizer({super.debugOwner}) : super(deadline: _kHoldDelay, preAcceptSlopTolerance: _kHoldSlop, postAcceptSlopTolerance: null);

  VoidCallback? onHold;
  VoidCallback? onRelease;
  bool _held = false;

  // Winning by default (no competitor, e.g. a row without its own tap) must
  // not stop the hold timer; acceptance only counts once the hold fires
  // (as LongPressGestureRecognizer does).
  @override
  void acceptGesture(int pointer) {}

  @override
  void didExceedDeadline() {
    resolve(GestureDisposition.accepted);
    super.acceptGesture(primaryPointer!);
    _held = true;
    onHold?.call();
  }

  @override
  void handlePrimaryPointer(PointerEvent event) {
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      if (_held) {
        _held = false;
        onRelease?.call();
      } else {
        resolve(GestureDisposition.rejected);
      }
    }
  }

  @override
  void rejectGesture(int pointer) {
    super.rejectGesture(pointer);
    if (_held) {
      _held = false;
      onRelease?.call();
    }
  }

  @override
  String get debugDescription => 'hold for price';
}

/// Joins every pointer's arena without ever winning it on its own; [claim]
/// wins it (the menu calls it when a row's hold shows the bubble), so the
/// scroll drag and the row's tap lose that press. Unclaimed, it changes
/// nothing: a drag still wins by moving, and a tap still wins on release
/// (the row's tap recognizer is deeper, so it is first in the arena sweep).
class _HoldClaimRecognizer extends OneSequenceGestureRecognizer {
  _HoldClaimRecognizer({super.debugOwner});

  void claim(int pointer) => resolvePointer(pointer, GestureDisposition.accepted);

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerUpEvent || event is PointerCancelEvent) stopTrackingPointer(event.pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  String get debugDescription => 'hold claim';
}

/// Builds a [HoldForPrice.builder] row; [held] is true while its bubble shows.
typedef HoldForPriceBuilder = Widget Function(BuildContext context, bool held);

/// The tint a held row gets in a [RichSelect] menu (`text` at 7 %), for
/// [HoldForPrice.builder] rows to match. Transparent when not [held].
Color holdForPriceTint(BuildContext context, bool held) => context.holo.text.withValues(alpha: held ? 0.07 : 0);

/// Hold-for-price for a model row that is NOT inside a [RichSelect] menu
/// (e.g. the Summarize tray's plain model list). Wrap the whole tappable row:
/// a 450 ms hold (moving > 10 dp cancels) shows the glass price bubble right
/// above it (below when there is no room); releasing hides it, and the hold
/// never reaches the row's own tap (this wins the gesture arena). A normal
/// tap still goes to the row. The price text is added as the row's semantics
/// hint, and "i" / Shift+F10 / the menu key toggle the bubble while the row
/// (or something inside it) has focus; Esc hides it. With a null [price], or
/// one without rates, [child] is returned unchanged.
///
/// [HoldForPrice.builder] also hands the row a `held` flag (true while the
/// bubble shows), so it can tint itself the way held menu rows do; see
/// [holdForPriceTint].
class HoldForPrice extends StatefulWidget {
  const HoldForPrice({super.key, required Widget this.child, required this.name, required this.price}) : builder = null;

  /// [builder] gets `held` = true while the bubble shows (hold or keys).
  const HoldForPrice.builder({super.key, required HoldForPriceBuilder this.builder, required this.name, required this.price})
    : child = null;

  final Widget? child;
  final HoldForPriceBuilder? builder;

  /// Bubble line 1 before the provider ("Claude Sonnet 5.5").
  final String name;
  final RichSelectPrice? price;

  @override
  State<HoldForPrice> createState() => _HoldForPriceState();
}

class _HoldForPriceState extends State<HoldForPrice> with SingleTickerProviderStateMixin, _PriceBubbleHost<HoldForPrice> {
  RichSelectPriceLines? get _lines => richSelectPriceLines(widget.name, widget.price);

  void _show() {
    if (_showBubble(context.findRenderObject(), _lines)) HoloHaptics.light();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (bubbleShowing && k == LogicalKeyboardKey.escape) {
      _hideBubble();
      return KeyEventResult.handled;
    }
    final keys = HardwareKeyboard.instance;
    final want =
        (k == LogicalKeyboardKey.keyI && !keys.isMetaPressed && !keys.isControlPressed && !keys.isAltPressed) ||
        (k == LogicalKeyboardKey.f10 && keys.isShiftPressed) ||
        k == LogicalKeyboardKey.contextMenu;
    if (want) {
      if (bubbleShowing) {
        _hideBubble();
      } else {
        _showBubble(context.findRenderObject(), _lines);
      }
      return KeyEventResult.handled;
    }
    if (bubbleShowing && !_RichMenuState._modifiers.contains(k)) _hideBubble();
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final lines = _lines;
    final row = widget.builder?.call(context, bubbleShowing) ?? widget.child!;
    if (lines == null) return row;
    return Semantics(
      hint: richSelectPriceText(widget.name, widget.price),
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onKey,
        // While held, the recognizer owns the pointer, so an ancestor list
        // cannot scroll the row away from its bubble.
        child: RawGestureDetector(
          gestures: {
            HoldRecognizer: GestureRecognizerFactoryWithHandlers<HoldRecognizer>(
              () => HoldRecognizer(debugOwner: this),
              (r) => r
                ..onHold = _show
                ..onRelease = _hideBubble,
            ),
          },
          child: _bubbleHost(row),
        ),
      ),
    );
  }
}

/// Puts the price bubble 8 dp above the held row, centred on it and kept
/// 12 dp inside the screen; below the row when there is no room above. While
/// it fades in it rises 4 dp into place (drops 4 dp when below).
class HoldBubbleLayout extends SingleChildLayoutDelegate {
  HoldBubbleLayout({required this.row, required this.top, required this.t, required this.rise}) : super(relayout: t);

  final Rect row;
  final double top;
  final Animation<double> t;
  final double rise;

  static const double _pad = 12;
  static const double _gap = 8;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(maxWidth: math.max(0, constraints.maxWidth - _pad * 2), maxHeight: constraints.maxHeight);

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final below = row.top - _gap - childSize.height < top;
    final double x = (row.center.dx - childSize.width / 2).clamp(_pad, math.max(_pad, size.width - _pad - childSize.width)).toDouble();
    final y = below ? row.bottom + _gap : row.top - _gap - childSize.height;
    final shift = rise * (1 - t.value) * (below ? -1 : 1);
    return Offset(x, y + shift);
  }

  @override
  bool shouldRelayout(HoldBubbleLayout old) => old.row != row || old.top != top || old.t != t || old.rise != rise;
}

/// The small glass bubble: bold "name · provider", the
/// rates joined by " · " (each part kept on one line), the estimate in accent.
/// Reduced transparency: solid surface, no blur. Public for the Help demo (D26).
class RichPriceBubble extends StatelessWidget {
  const RichPriceBubble({super.key, required this.lines});

  final RichSelectPriceLines lines;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    final base = HoloType.tabular(type.caption.copyWith(fontWeight: FontWeight.w400, color: h.textMuted, height: 1.4));
    final sep = Text(' · ', style: base.copyWith(color: h.textSubtle));
    final rate = <Widget>[
      for (var i = 0; i < lines.rate.length; i++) ...[
        if (i > 0) sep,
        Text(lines.rate[i], style: base, softWrap: false, overflow: TextOverflow.ellipsis),
      ],
    ];
    Widget body = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            lines.head,
            style: HoloType.tabular(type.secondary.copyWith(fontWeight: FontWeight.w600, color: h.text, height: 1.4)),
          ),
          const SizedBox(height: 2),
          Wrap(children: rate),
          if (lines.estimate.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              lines.estimate,
              style: base.copyWith(color: h.accentText, fontWeight: FontWeight.w600),
            ),
          ],
          if (lines.note.isNotEmpty) ...[const SizedBox(height: 2), Text(lines.note, style: base.copyWith(color: h.textSubtle))],
        ],
      ),
    );
    return GlassBubble(child: body);
  }
}

/// The price bubble's glass shell (16 dp corners, top edge light, strong
/// blur, soft drop shadow) around [child]. Reduced transparency: solid
/// surface, no blur. Also the prompt chips' hold preview.
class GlassBubble extends StatelessWidget {
  const GlassBubble({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final g = h.glass;
    Widget body = DecoratedBox(
      decoration: BoxDecoration(
        color: g.solid ? h.surface : g.fillStrong,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: g.line),
      ),
      child: Stack(
        children: [
          child,
          if (!g.solid) Positioned(top: 0, left: 12, right: 12, height: 1, child: ColoredBox(color: g.edge)),
        ],
      ),
    );
    body = ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: g.solid
          ? body
          : BackdropFilter(
              filter: ImageFilter.blur(sigmaX: g.blurStrong, sigmaY: g.blurStrong),
              child: body,
            ),
    );
    return OutsetShadow(
      radius: 16,
      shadows: [HoloTheme.cssShadow(0, 12, 28, -10, h.palette.shadowInk.withValues(alpha: 0.40))],
      child: body,
    );
  }
}

/// CSS `box-shadow` (outer): painted only outside the rounded rect, so a
/// translucent glass card is never darkened from below. Public for the Help demo.
class OutsetShadow extends StatelessWidget {
  const OutsetShadow({super.key, required this.radius, required this.shadows, required this.child});

  final double radius;
  final List<BoxShadow> shadows;
  final Widget child;

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _OutsetShadowPainter(radius, shadows), child: child);
}

class _OutsetShadowPainter extends CustomPainter {
  _OutsetShadowPainter(this.radius, this.shadows);

  final double radius;
  final List<BoxShadow> shadows;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius));
    var reach = 0.0;
    for (final s in shadows) {
      reach = math.max(reach, s.blurRadius * 2 + s.spreadRadius.abs() + s.offset.distance);
    }
    canvas.save();
    canvas.clipPath(Path.combine(PathOperation.difference, Path()..addRect(rrect.outerRect.inflate(reach + 2)), Path()..addRRect(rrect)));
    for (final s in shadows) {
      // Not `s.toPaint()`: flutter_test's `debugDisableShadows` strips that
      // blur, which made the screen renders show a hard band. Devices always
      // blur, so paint the blur explicitly and renders match the phone.
      final paint = Paint()
        ..color = s.color
        ..maskFilter = s.blurSigma > 0 ? MaskFilter.blur(BlurStyle.normal, s.blurSigma) : null;
      canvas.drawRRect(rrect.shift(s.offset).inflate(s.spreadRadius), paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OutsetShadowPainter old) => old.radius != radius || !listEquals(old.shadows, shadows);
}
