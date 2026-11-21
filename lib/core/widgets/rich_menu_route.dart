part of 'rich_select.dart';

// ---------------------------------------------------------------------------
// The menu route.

class _RichMenuRoute<T> extends PopupRoute<_Picked<T>> {
  _RichMenuRoute({
    required this.field,
    required this.items,
    required this.selected,
    required this.title,
    required this.label,
    required this.reduceMotion,
    required this.dark,
    required this.onPick,
    required this.capturedThemes,
    this.fullWidth = false,
    this.searchHint,
    this.place,
    this.canAddKey = false,
    this.footer,
    this.note,
  });

  final Rect field;

  /// Where the menu is placed against, when not [field] (the menu still
  /// grows from [field]): see `showRichSelectMenu` `bar`.
  final Rect? place;
  final List<RichSelectItem<T>> items;
  final int selected;
  final String? title;
  final String? label;
  final bool reduceMotion;
  final bool dark;
  final ValueChanged<int> onPick;
  final CapturedThemes capturedThemes;
  final bool fullWidth;
  final String? searchHint;

  /// The caller handles "Add key" ([RichSelect.onAddKey]).
  final bool canAddKey;

  /// Pinned under the list (`showRichSelectMenu` `footer`).
  final Widget? footer;

  /// Under the title (`showRichSelectMenu` `note`).
  final String? note;

  @override
  Color? get barrierColor => null; // the scrim below fades with its own curve

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => 'Close menu';

  @override
  Duration get transitionDuration => reduceMotion ? HoloMotion.tabFade : HoloMotion.menuOpen;

  @override
  Duration get reverseTransitionDuration => reduceMotion ? HoloMotion.tabFade : HoloMotionFixes.menuClose;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    final mq = MediaQuery.of(context);
    final menu = _RichMenu<T>(
      items: items,
      selected: selected,
      title: title,
      label: label,
      searchHint: searchHint,
      onPick: (i) {
        onPick(i);
        Navigator.of(context).pop(_Picked(items[i].value));
      },
      onAddKey: canAddKey ? (i) => Navigator.of(context).pop(_Picked(items[i].value, addKey: true)) : null,
      pickDelay: reduceMotion ? Duration.zero : const Duration(milliseconds: 190),
      footer: footer,
      note: note,
    );
    return capturedThemes.wrap(
      _MenuPlacement(
        field: place ?? field,
        padding: mq.padding + EdgeInsets.only(bottom: mq.viewInsets.bottom),
        fullWidth: fullWidth,
        child: _GrowFrom(animation: animation, field: field, enabled: !reduceMotion, child: menu),
      ),
    );
  }

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) {
    final scrim = CurvedAnimation(parent: animation, curve: HoloMotion.out, reverseCurve: const FlippedCurve(HoloMotion.out));
    // Closing: the menu stays opaque for the first 55 % of the exit, then fades.
    // Opening: no fade unless reduced motion.
    final menuOpacity = _MenuOpacity(animation, fadeIn: reduceMotion);
    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: FadeTransition(
              opacity: scrim,
              child: ColoredBox(color: const Color(0xFF000000).withValues(alpha: dark ? 0.48 : 0.28)),
            ),
          ),
        ),
        FadeTransition(opacity: menuOpacity, child: child),
      ],
    );
  }
}

/// Menu opacity: during the exit 1 until the raw value drops below .45, then
/// linear to 0; during the enter 1 (or the curve, for the reduced-motion fade).
class _MenuOpacity extends Animation<double> with AnimationWithParentMixin<double> {
  _MenuOpacity(this.parent, {required this.fadeIn});

  @override
  final Animation<double> parent;
  final bool fadeIn;

  @override
  double get value {
    final v = parent.value;
    if (parent.status == AnimationStatus.reverse || parent.status == AnimationStatus.dismissed) {
      return fadeIn ? v : (v / 0.45).clamp(0.0, 1.0);
    }
    return fadeIn ? HoloMotion.out.transform(v) : 1.0;
  }
}

/// Places the menu (laid out once, at its final height):
/// - under the field when it fits there, else above it when it fits there;
/// - else, when the roomier side still holds at least half the safe area,
///   on that side, ending 8 dp from the field and scrolling inside (the
///   chat composer chip's long menu stays above the chip);
/// - else pinned 8 dp under the safe top at full height (it then covers a
///   mid-screen field rather than being squeezed into a short list).
/// Safe area = 8 dp under the top inset to 16 dp above the bottom inset.
/// At least 300 dp wide (chips: full width), centred on the field, 12 dp
/// inside the screen edges.
class _MenuPlacement extends SingleChildRenderObjectWidget {
  const _MenuPlacement({required this.field, required this.padding, required this.fullWidth, required super.child});

  final Rect field;
  final EdgeInsets padding;
  final bool fullWidth;

  @override
  _RenderMenuPlacement createRenderObject(BuildContext context) =>
      _RenderMenuPlacement(field: field, padding: padding, fullWidth: fullWidth);

  @override
  void updateRenderObject(BuildContext context, _RenderMenuPlacement r) => r
    ..field = field
    ..padding = padding
    ..fullWidth = fullWidth;
}

class _RenderMenuPlacement extends RenderShiftedBox {
  _RenderMenuPlacement({required this._field, required this._padding, required this._fullWidth}) : super(null);

  static const double _pad = 12;
  static const double _gap = 8;

  Rect _field;
  set field(Rect v) {
    if (v == _field) return;
    _field = v;
    markNeedsLayout();
  }

  EdgeInsets _padding;
  set padding(EdgeInsets v) {
    if (v == _padding) return;
    _padding = v;
    markNeedsLayout();
  }

  bool _fullWidth;
  set fullWidth(bool v) {
    if (v == _fullWidth) return;
    _fullWidth = v;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    size = constraints.biggest;
    final c = child;
    if (c == null) return;
    final top0 = _padding.top + _gap;
    final bot0 = size.height - _padding.bottom - 16; // 16 dp clear of the bottom edge
    final full = math.max(160.0, bot0 - top0);
    final w = _fullWidth ? size.width - _pad * 2 : math.min(size.width - _pad * 2, math.max(_field.width, 300.0));
    BoxConstraints within(double maxH) => BoxConstraints(minWidth: w, maxWidth: w, maxHeight: maxH);

    final below = bot0 - (_field.bottom + _gap);
    final above = _field.top - _gap - top0;
    final roomier = math.max(above, below);
    final double top;
    if (roomier >= full / 2) {
      // One layout, capped at the roomier side: a short menu comes out at its
      // own height (then under the field when it fits there, else above),
      // a long one at the cap. Never a full-height pass first: that briefly
      // makes the list taller, its scroll range shorter, and a list scrolled
      // near its end gets clamped up for good (the hold-for-price jump).
      c.layout(within(roomier), parentUsesSize: true);
      final h = c.size.height;
      final under = h < roomier ? h <= below : below > above;
      top = under ? _field.bottom + _gap : _field.top - _gap - h;
    } else {
      c.layout(within(full), parentUsesSize: true);
      if (c.size.height <= below) {
        top = _field.bottom + _gap;
      } else if (c.size.height <= above) {
        top = _field.top - _gap - c.size.height;
      } else {
        top = top0;
      }
    }
    final left = (_field.left + (_field.width - c.size.width) / 2).clamp(_pad, math.max(_pad, size.width - _pad - c.size.width)).toDouble();
    (c.parentData! as BoxParentData).offset = Offset(left, top.clamp(top0, math.max(top0, bot0 - c.size.height)).toDouble());
  }
}

/// Grows its child out of [field]: a translate from
/// the field's centre plus a rounded clip that opens from the field's size to
/// the full menu, both on the route animation (ease-out; flipped on exit).
class _GrowFrom extends SingleChildRenderObjectWidget {
  const _GrowFrom({required this.animation, required this.field, required this.enabled, required super.child});

  final Animation<double> animation;
  final Rect field;
  final bool enabled;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderGrowFrom(
    CurvedAnimation(parent: animation, curve: HoloMotion.out, reverseCurve: const FlippedCurve(HoloMotion.out)),
    field,
    enabled,
  );

  @override
  void updateRenderObject(BuildContext context, _RenderGrowFrom r) {
    r
      ..field = field
      ..enabled = enabled;
  }
}

class _RenderGrowFrom extends RenderProxyBox {
  _RenderGrowFrom(this._t, this.field, this.enabled);

  final Animation<double> _t;
  Rect field;
  bool enabled;
  static const double _radius = 26;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _t.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _t.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final v = _t.value;
    if (!enabled || v >= 1 || child == null) {
      layer = null;
      super.paint(context, offset);
      return;
    }
    final me = localToGlobal(Offset.zero) & size;
    final d = (field.center - me.center) * (1 - v);
    final ix = math.max(0.0, (size.width - field.width) / 2) * (1 - v);
    final iy = math.max(0.0, (size.height - field.height) / 2) * (1 - v);
    final r0 = math.min(field.height, field.width) / 2;
    final r = r0 + (_radius - r0) * v;
    final clip = RRect.fromRectAndRadius(Rect.fromLTRB(ix, iy, size.width - ix, size.height - iy), Radius.circular(r));
    layer = context.pushTransform(needsCompositing, offset, Matrix4.translationValues(d.dx, d.dy, 0), (context, offset) {
      context.pushClipRRect(needsCompositing, offset, Offset.zero & size, clip, super.paint);
    }, oldLayer: layer is TransformLayer ? layer as TransformLayer : null);
  }
}

// ---------------------------------------------------------------------------
// The menu itself.

class _RichMenu<T> extends StatefulWidget {
  const _RichMenu({
    required this.items,
    required this.selected,
    required this.title,
    required this.label,
    required this.onPick,
    required this.pickDelay,
    this.searchHint,
    this.onAddKey,
    this.footer,
    this.note,
  });

  final List<RichSelectItem<T>> items;
  final int selected;
  final String? title;
  final String? label;
  final ValueChanged<int> onPick;
  final Duration pickDelay;

  /// "Add key" on a needs-key row (closes the menu). Null: no pill.
  final ValueChanged<int>? onAddKey;

  /// Non-null: the filter field ([RichSelect.searchHint]).
  final String? searchHint;

  /// Under the list, outside its scroll (the Chat model menu's "Save on
  /// follow-up questions"). It draws its own top line.
  final Widget? footer;

  /// A line under the title (`.vp-rs-note`), e.g. that the pick is app-wide.
  final String? note;

  @override
  State<_RichMenu<T>> createState() => _RichMenuState<T>();
}

class _RichMenuState<T> extends State<_RichMenu<T>> with SingleTickerProviderStateMixin, _PriceBubbleHost<_RichMenu<T>> {
  late int _selected = widget.selected;
  late int _active = _selected >= 0 ? _selected : _next(-1, 1);
  late final List<GlobalKey> _keys = List.generate(widget.items.length, (_) => GlobalKey());
  final FocusNode _focus = FocusNode(debugLabel: 'RichSelect menu');
  bool _picking = false;
  bool _keyboard = false;
  final _scroll = ScrollController();
  final _column = GlobalKey();
  static const double _listPadTop = 4;

  /// The list has scrolled: the 1 dp `lineStrong` hairline under the title.
  final _scrolled = ValueNotifier(false);

  // Search: the query, the field's focus (arrows / Enter / Esc still drive
  // the list from it), and the card height before filtering, kept so the
  // card doesn't shrink and jump while results narrow down.
  final _query = TextEditingController();
  late final FocusNode _searchFocus = FocusNode(debugLabel: 'RichSelect search', onKeyEvent: _onSearchKey);
  final _card = GlobalKey();
  double? _cardHeight;

  bool _visible(int i) {
    final q = _query.text.trim().toLowerCase();
    return q.isEmpty || widget.items[i].label.toLowerCase().contains(q);
  }

  void _onQuery() {
    setState(() {
      _keyboard = false;
      final first = _next(-1, 1);
      _active = _visible(_active) && widget.items[_active].enabled ? _active : first;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  KeyEventResult _onSearchKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.arrowDown ||
        k == LogicalKeyboardKey.arrowUp ||
        k == LogicalKeyboardKey.escape ||
        k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.numpadEnter) {
      return _onKey(node, e);
    }
    return KeyEventResult.ignored;
  }

  String _typed = '';
  DateTime _typedAt = DateTime.fromMillisecondsSinceEpoch(0);

  // Hold for price: one bubble at a time, over the held (or keyboard-active) row.
  static const Duration _holdDelay = Duration(milliseconds: 450);
  static const double _holdSlop = 10;
  Timer? _holdTimer;
  int? _holdPointer;
  Offset? _holdStart;
  int? _priceRow;

  /// Wins the held pointer once the bubble shows, so the list's scroll drag
  /// (and the row's tap) lose it: a held finger that drifts never scrolls.
  _HoldClaimRecognizer? _holdClaim;

  @override
  void initState() {
    super.initState();
    if (widget.searchHint != null) _query.addListener(_onQuery);
    // `.vi-rs-menu.is-scrolled`: scrollTop > 0.
    _scroll.addListener(() => _scrolled.value = _scroll.offset > 0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.searchHint != null) _cardHeight = _card.currentContext?.size?.height;
      _focus.requestFocus();
      final i = _selected >= 0 ? _selected : -1;
      final ctx = i >= 0 ? _keys[i].currentContext : null;
      // Only a menu that still overflows scrolls: centre the selected row,
      // then snap so no row or group label is cut under the title.
      if (ctx == null || !_scroll.hasClients || _scroll.position.maxScrollExtent <= 0) return;
      // Only the menu's own list, never a page it sits in.
      _scroll.position.ensureVisible(ctx.findRenderObject()!, alignment: 0.5);
      final snapped = _snapToRow(_scroll.offset);
      if (snapped != _scroll.offset) _scroll.jumpTo(snapped);
    });
  }

  /// [offset] moved to the nearest row / group-label edge (scroll padding
  /// included), so the list's top edge never cuts one in half.
  double _snapToRow(double offset) {
    final flex = _column.currentContext?.findRenderObject();
    if (flex is! RenderFlex) return offset;
    final max = _scroll.position.maxScrollExtent;
    var child = flex.firstChild;
    while (child != null) {
      final pd = child.parentData! as FlexParentData;
      final top = _listPadTop + pd.offset.dy, bottom = top + child.size.height;
      if (offset > top && offset < bottom) {
        final down = bottom - offset < offset - top && bottom <= max;
        return down ? bottom : top;
      }
      child = pd.nextSibling;
    }
    return offset;
  }

  @override
  void dispose() {
    _query.dispose();
    _searchFocus.dispose();
    _scrolled.dispose();
    _scroll.dispose();
    _holdTimer?.cancel();
    _focus.dispose();
    super.dispose();
  }

  RichSelectPriceLines? _linesFor(int i) {
    if (i < 0 || i >= widget.items.length) return null;
    final it = widget.items[i];
    return richSelectPriceLines(it.label, it.price?._withProvider(it.group));
  }

  bool _showPrice(int i) {
    if (!_showBubble(_keys[i].currentContext?.findRenderObject(), _linesFor(i))) return false;
    setState(() => _priceRow = i);
    return true;
  }

  void _hidePrice() {
    if (_priceRow == null) return;
    setState(() => _priceRow = null);
    _hideBubble();
  }

  void _cancelHold() {
    _holdTimer?.cancel();
    _holdTimer = null;
    _holdStart = null;
  }

  /// Raw pointer events of a row that has a price. A hold of 450 ms (moving
  /// less than 10 dp) shows the bubble and claims the pointer, so neither the
  /// list's scroll nor the row's tap gets that press; releasing hides it.
  void _onHoldPointer(int i, PointerEvent e) {
    if (e is PointerDownEvent) {
      if (_holdPointer != null && _holdPointer != e.pointer) {
        // A second finger: drop the hold.
        _cancelHold();
        _hidePrice();
        return;
      }
      if (e.kind == PointerDeviceKind.mouse && e.buttons != kPrimaryMouseButton) return;
      _hidePrice();
      if (_linesFor(i) == null) return;
      _holdPointer = e.pointer;
      _holdStart = e.position;
      _holdTimer?.cancel();
      _holdTimer = Timer(_holdDelay, () {
        _holdTimer = null;
        if (mounted && !_picking && _showPrice(i)) {
          _holdClaim?.claim(e.pointer);
          HoloHaptics.light();
        }
      });
    } else if (e.pointer != _holdPointer) {
      return;
    } else if (e is PointerMoveEvent) {
      if (_holdTimer != null && _holdStart != null && (e.position - _holdStart!).distance > _holdSlop) _cancelHold();
    } else if (e is PointerUpEvent || e is PointerCancelEvent) {
      _holdPointer = null;
      _cancelHold();
      _hidePrice();
    }
  }

  static final Set<LogicalKeyboardKey> _modifiers = {
    LogicalKeyboardKey.shift, LogicalKeyboardKey.shiftLeft, LogicalKeyboardKey.shiftRight, //
    LogicalKeyboardKey.control, LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.controlRight,
    LogicalKeyboardKey.alt, LogicalKeyboardKey.altLeft, LogicalKeyboardKey.altRight,
    LogicalKeyboardKey.meta, LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.metaRight,
  };

  int _next(int from, int dir) {
    for (var i = from + dir; i >= 0 && i < widget.items.length; i += dir) {
      if (widget.items[i].enabled && _visible(i)) return i;
    }
    return from;
  }

  void _setActive(int i) {
    if (i < 0 || i >= widget.items.length) return;
    setState(() {
      _active = i;
      _keyboard = true;
    });
    final ctx = _keys[i].currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(ctx, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      Scrollable.ensureVisible(ctx, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
    }
  }

  /// Taps on each needs-key row so far: a change nudges its Add key pill.
  final Map<int, int> _nudges = {};

  /// [byKey]: Enter / Space / a screen reader's activate, which on a
  /// needs-key row opens Add key; a tap there picks nothing and nudges the
  /// pill (light haptic; the pill skips the bounce under reduced motion).
  void _choose(int i, {bool byKey = false}) {
    if (_picking || i < 0 || i >= widget.items.length || !widget.items[i].enabled || !_visible(i)) return;
    if (widget.items[i].needsKey) {
      if (byKey && widget.onAddKey != null) {
        _addKey(i);
      } else {
        HoloHaptics.light();
        setState(() => _nudges[i] = (_nudges[i] ?? 0) + 1);
      }
      return;
    }
    _picking = true;
    _cancelHold();
    _hidePrice();
    HoloHaptics.selection();
    setState(() => _selected = i);
    if (widget.pickDelay == Duration.zero) {
      widget.onPick(i);
    } else {
      Timer(widget.pickDelay, () {
        if (mounted) widget.onPick(i);
      });
    }
  }

  void _addKey(int i) {
    final add = widget.onAddKey;
    if (_picking || add == null) return;
    _picking = true;
    _cancelHold();
    _hidePrice();
    add(i);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    final n = widget.items.length;
    // Price bubble: "i", Shift+F10 or the menu key toggles it on the active
    // row; Esc hides it (a second Esc closes the menu); other keys hide it.
    if (_priceRow != null && k == LogicalKeyboardKey.escape) {
      _hidePrice();
      return KeyEventResult.handled;
    }
    final keys = HardwareKeyboard.instance;
    final wantPrice =
        (k == LogicalKeyboardKey.keyI && !keys.isMetaPressed && !keys.isControlPressed && !keys.isAltPressed) ||
        (k == LogicalKeyboardKey.f10 && keys.isShiftPressed) ||
        k == LogicalKeyboardKey.contextMenu;
    if (wantPrice && _linesFor(_active) != null) {
      if (e is KeyDownEvent) {
        if (_priceRow == _active) {
          _hidePrice();
        } else {
          _showPrice(_active);
        }
      }
      return KeyEventResult.handled;
    }
    if (_priceRow != null && !_modifiers.contains(k)) _hidePrice();
    if (k == LogicalKeyboardKey.arrowDown) {
      _setActive(_next(_active, 1));
    } else if (k == LogicalKeyboardKey.arrowUp) {
      _setActive(_next(_active, -1));
    } else if (k == LogicalKeyboardKey.home) {
      _setActive(_next(-1, 1));
    } else if (k == LogicalKeyboardKey.end) {
      _setActive(_next(n, -1));
    } else if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.space || k == LogicalKeyboardKey.numpadEnter) {
      _choose(_active, byKey: true);
    } else if (k == LogicalKeyboardKey.escape) {
      Navigator.of(context).maybePop();
    } else if (!_searchFocus.hasFocus && e.character != null && e.character!.trim().isNotEmpty && e.character!.length == 1) {
      // Typeahead: letters within 600 ms build a prefix.
      final now = DateTime.now();
      final ch = e.character!.toLowerCase();
      _typed = now.difference(_typedAt) > const Duration(milliseconds: 600) ? ch : _typed + ch;
      _typedAt = now;
      final start = _typed.length == 1 ? _active + 1 : math.max(0, _active);
      for (var j = 0; j < n; j++) {
        final i = (start + j) % n;
        final it = widget.items[i];
        if (it.enabled && _visible(i) && it.label.toLowerCase().startsWith(_typed)) {
          _setActive(i);
          break;
        }
      }
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final g = h.glass;
    final type = h.textStyles;
    final n = widget.items.length;

    // With large text, a row whose name and price don't fit side by side
    // stacks the price under the name. Decided for the whole menu (the
    // widest name + price) so the prices line up; at normal text the price
    // stays on the right.
    double? stackAbove;
    if (MediaQuery.textScalerOf(context).scale(16) > 16) {
      for (final it in widget.items) {
        // A needs-key row shows its Add key pill instead.
        if (it.meta == null || (it.needsKey && widget.onAddKey != null)) continue;
        final w =
            _textWidth(context, it.label, RichMenuRow.titleStyle(type)) +
            HoloSpace.s3 +
            _textWidth(context, it.meta!, RichMenuRow.metaStyle(type));
        if (stackAbove == null || w > stackAbove) stackAbove = w;
      }
    }

    final rows = <Widget>[];
    String? group;
    for (var i = 0; i < n; i++) {
      final it = widget.items[i];
      if (!_visible(i)) continue;
      if (it.group != null && it.group != group) {
        rows.add(RichSelectGroupHeading(it.group!, first: rows.isEmpty));
      }
      group = it.group;
      rows.add(
        KeyedSubtree(
          key: _keys[i],
          child: RichMenuRow<T>(
            item: it,
            index: i,
            count: n,
            stackAbove: stackAbove,
            selected: i == _selected,
            // The held row (price bubble) is tinted like the active row.
            active: (_keyboard && i == _active) || i == _priceRow,
            onTap: () => _choose(i),
            onActivate: () => _choose(i, byKey: true),
            onAddKey: widget.onAddKey == null ? null : () => _addKey(i),
            nudge: _nudges[i] ?? 0,
            priceHint: switch (richSelectPriceText(it.label, it.price?._withProvider(it.group))) {
              '' => null,
              final s => s,
            },
            onHoldPointer: it.price == null ? null : (e) => _onHoldPointer(i, e),
          ),
        ),
      );
    }

    final list = Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      child: Semantics(
        label: widget.label,
        explicitChildNodes: true,
        child: NotificationListener<ScrollUpdateNotification>(
          // The bubble is placed once; a scrolling list takes it (and a pending hold) away.
          onNotification: (_) {
            _cancelHold();
            _hidePrice();
            return false;
          },
          child: SingleChildScrollView(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(8, _listPadTop, 8, 8),
            physics: const ClampingScrollPhysics(),
            child: RawGestureDetector(
              gestures: {
                _HoldClaimRecognizer: GestureRecognizerFactoryWithHandlers<_HoldClaimRecognizer>(
                  () => _HoldClaimRecognizer(debugOwner: this),
                  (r) => _holdClaim = r,
                ),
              },
              child: Column(key: _column, crossAxisAlignment: CrossAxisAlignment.stretch, children: rows),
            ),
          ),
        ),
      ),
    );

    final hint = widget.searchHint;
    final empty = hint != null && rows.isEmpty;
    Widget card = DecoratedBox(
      key: _card,
      decoration: BoxDecoration(
        color: g.solid ? h.surface : g.fillStrong,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: g.line),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!g.solid) Container(height: 1, margin: const EdgeInsets.symmetric(horizontal: 18), color: g.edge),
          if (widget.title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
              child: Text(widget.title!, style: type.barTitle.copyWith(fontSize: 16), maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          // `.vp-rs-note`: 12/400/1.5 text-2, s5 sides, s2 below.
          if (widget.note != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(HoloSpace.s5, 0, HoloSpace.s5, HoloSpace.s2),
              child: Text(
                widget.note!,
                style: type.caption.copyWith(fontWeight: FontWeight.w400, height: 1.5, color: h.textMuted),
              ),
            ),
          if (hint != null)
            _SearchField(controller: _query, focusNode: _searchFocus, hint: hint, onSubmitted: () => _choose(_active, byKey: true)),
          if (empty)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
              child: Text(_noMatches(hint), style: type.secondary.copyWith(color: h.textSubtle)),
            )
          else if (widget.title != null || hint != null)
            // `.vi-rs-menu.is-scrolled .vi-rs-head`: once rows scroll beneath
            // the title, a 1 dp `lineStrong` line right under it, over the
            // list, faded in over 160 ms ease-out.
            Flexible(
              child: Stack(
                children: [
                  list,
                  Positioned(
                    left: 0,
                    top: 0,
                    right: 0,
                    height: 1,
                    child: IgnorePointer(
                      child: ValueListenableBuilder<bool>(
                        valueListenable: _scrolled,
                        builder: (context, on, _) => AnimatedOpacity(
                          opacity: on ? 1 : 0,
                          duration: context.reduceMotion ? Duration.zero : HoloMotion.xs,
                          curve: HoloMotion.out,
                          child: ColoredBox(color: h.lineStrong),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            Flexible(child: list),
          ?widget.footer,
        ],
      ),
    );
    // Searching: keep the card at its unfiltered height (within the room the
    // placement gives it, which shrinks when the keyboard opens), so the
    // card doesn't jump or flip sides while the results narrow down.
    final lockH = _cardHeight;
    if (hint != null && lockH != null) {
      final inner = card;
      card = LayoutBuilder(
        builder: (context, c) => ConstrainedBox(
          constraints: BoxConstraints(minHeight: math.min(lockH, c.maxHeight)),
          child: inner,
        ),
      );
    }
    card = ClipRRect(
      borderRadius: BorderRadius.circular(26),
      child: g.solid
          ? card
          : BackdropFilter(
              filter: ImageFilter.blur(sigmaX: g.blurStrong, sigmaY: g.blurStrong),
              child: card,
            ),
    );
    return _bubbleHost(
      Material(
        type: MaterialType.transparency,
        // CSS-style outer shadow only: a BoxShadow would also paint under the
        // translucent glass and show through as a dark band at the bottom.
        child: OutsetShadow(
          radius: 26,
          shadows: [HoloTheme.cssShadow(0, 24, 48, -16, h.palette.shadowInk.withValues(alpha: 0.40)), ...g.shadow],
          child: card,
        ),
      ),
    );
  }
}

/// "Search folders" → "No folders match"; anything else → "No matches".
String _noMatches(String hint) {
  final m = RegExp(r'^Search (.+)$').firstMatch(hint.trim());
  return m == null ? 'No matches' : 'No ${m.group(1)} match';
}

/// The menu's 44 dp filter field (the Home tags popover's search look).
class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller, required this.focusNode, required this.hint, required this.onSubmitted});

  final TextEditingController controller;
  final FocusNode focusNode;
  final String hint;

  /// The keyboard's search key: picks the first match (or the active row).
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    return Container(
      height: 44,
      margin: const EdgeInsets.fromLTRB(8, 8, 8, 4), // edges line up with the rows' fill
      padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3),
      decoration: BoxDecoration(
        color: h.surface,
        borderRadius: BorderRadius.circular(HoloRadius.panel),
        border: Border.all(color: h.line),
      ),
      child: Row(
        children: [
          HoloIcon(HoloIcons.search, size: 18, color: h.textSubtle),
          const SizedBox(width: HoloSpace.s2),
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => onSubmitted(),
              style: type.secondary.copyWith(color: h.text),
              decoration: InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                hintText: hint,
                hintStyle: type.secondary.copyWith(color: h.textSubtle),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
