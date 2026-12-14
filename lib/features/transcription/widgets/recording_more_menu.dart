import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/config/app_text.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/glass_surface.dart';
import '../../../core/widgets/grow_from.dart';
import '../../../core/widgets/holo_icon.dart';

/// What the recording page's ⋮ menu can offer right now; rows that don't
/// apply are left out.
class RecordingMenuState {
  const RecordingMenuState({
    required this.hasTranscript,
    required this.hasSummary,
    required this.isTranscribing,
    required this.isSummarizing,
    required this.isTagging,
    required this.hasSpeakers,
    required this.totalCost,
    required this.chatMessages,
    this.costUnknown = false,
  });

  final bool hasTranscript;
  final bool hasSummary;

  /// Transcribing or importing.
  final bool isTranscribing;
  final bool isSummarizing;

  /// Suggest tags is running.
  final bool isTagging;
  final bool hasSpeakers;
  final double totalCost;

  /// Some job ran on a model without a price: the trail says so.
  final bool costUnknown;

  /// Messages in this recording's chat (questions and answers).
  final int chatMessages;

  /// Design "busy": transcribing, importing or summarizing.
  bool get busy => isTranscribing || isSummarizing;
}

/// The ⋮ rows' actions. Each gets the ⋮ button's context, so the tray it
/// opens grows from the button.
class RecordingMenuActions {
  const RecordingMenuActions({
    required this.rename,
    required this.moveToFolder,
    required this.addTags,
    required this.renameSpeakers,
    required this.summarize,
    required this.transcribe,
    required this.suggestTags,
    required this.detailsAndCost,
    required this.clearChat,
    required this.delete,
    this.transcribeWith,
  });

  final void Function(BuildContext origin) rename;
  final void Function(BuildContext origin) moveToFolder;
  final void Function(BuildContext origin) addTags;
  final void Function(BuildContext origin) renameSpeakers;
  final void Function(BuildContext origin) summarize;
  final void Function(BuildContext origin) transcribe;
  final void Function(BuildContext origin) suggestTags;
  final void Function(BuildContext origin) detailsAndCost;
  final void Function(BuildContext origin) clearChat;
  final void Function(BuildContext origin) delete;

  /// A long-press on Transcribe / Transcribe again: "Transcribe with…".
  final void Function(BuildContext origin)? transcribeWith;
}

enum _Group { edit, ai, delete }

class _Item {
  const _Item(this.group, this.icon, this.label, this.run,
      {this.trail, this.danger = false, this.handOver = true, this.hold});
  final _Group group;
  final HoloIcons icon;
  final String label;
  final void Function(BuildContext origin) run;
  final String? trail;
  final bool danger;

  /// A long-press on the row, run like a pick (after the menu has gone).
  final void Function(BuildContext origin)? hold;

  /// The row as its long-press: runs [hold], from the ⋮ button too.
  _Item get held => _Item(group, icon, label, hold!, trail: trail, danger: danger);

  /// Waits for the menu to go before running (it opens a tray or a confirm).
  /// False = runs at once (design: Transcribe, Suggest tags).
  final bool handOver;
}

/// The recording page's ⋮ menu, "Menu at ⋮" (D37):
/// a compact glass popup whose
/// top-right corner sits on the ⋮ button's top-right corner. One list in
/// three groups split by hairlines: Rename · Move to folder · Add tags ·
/// Rename speakers | Regenerate summary · Transcribe again · Suggest tags ·
/// Details and cost ($) · Clear chat | Delete (red).
///
/// Motion: opens 150 ms (HoloMotion.out, scale .96 → 1 + fade, from the top
/// right corner), closes 100 ms (fade + scale to .98). No dim, no blur, the
/// page doesn't move; a clear barrier closes it. Reduced motion: fades only,
/// 120 ms in / 80 ms out. A picked row closes the menu and its tray opens
/// from the ⋮ button once the menu has gone ([handOverDelay]; at once with
/// reduced motion).
abstract final class RecordingMoreMenu {
  static const openDuration = Duration(milliseconds: 150);
  static const closeDuration = Duration(milliseconds: 100);
  static const reducedOpenDuration = Duration(milliseconds: 120);
  static const reducedCloseDuration = Duration(milliseconds: 80);

  /// Wait between the menu closing and the picked row's tray opening.
  static const handOverDelay = Duration(milliseconds: 100);

  static const double radius = 22;
  static const double padding = 6;
  static const double minWidth = 208;
  static const double rowHeight = 44;
  static const double iconSize = 20;

  /// Opens the menu at [origin] (the ⋮ button).
  static Future<void> show(
    BuildContext context, {
    required BuildContext origin,
    required String title,
    required RecordingMenuState state,
    required RecordingMenuActions actions,
  }) {
    final anchor = GrowFrom.rectOf(origin);
    if (anchor == null) return Future.value();
    final reduced = context.reduceMotion;
    final items = _items(state, actions);
    HoloHaptics.light();
    return Navigator.of(context).push(_MenuRoute(
      anchor: anchor,
      origin: origin,
      reduced: reduced,
      title: title,
      items: items,
      onPick: (item) {
        if (!item.handOver || reduced) {
          if (origin.mounted) item.run(origin);
          return;
        }
        Timer(handOverDelay, () {
          if (origin.mounted) item.run(origin);
        });
      },
    ));
  }

  static List<_Item> _items(RecordingMenuState s, RecordingMenuActions a) => [
        _Item(_Group.edit, HoloIcons.rename, 'Rename', a.rename),
        _Item(_Group.edit, HoloIcons.folderMove, 'Move to folder', a.moveToFolder),
        _Item(_Group.edit, HoloIcons.tag, 'Add tags', a.addTags),
        if (s.hasSpeakers) _Item(_Group.edit, HoloIcons.users, 'Rename speakers', a.renameSpeakers),
        if (s.hasTranscript && !s.busy)
          _Item(_Group.ai, HoloIcons.refresh, s.hasSummary ? 'Regenerate summary' : 'Generate summary', a.summarize),
        if (!s.busy)
          _Item(
            _Group.ai,
            HoloIcons.waveform,
            s.hasTranscript ? 'Transcribe again' : 'Transcribe',
            a.transcribe,
            // "Transcribe again" asks first; a first "Transcribe" starts at once.
            handOver: s.hasTranscript,
            hold: a.transcribeWith,
          ),
        if (s.hasTranscript && !s.isTagging)
          _Item(_Group.ai, HoloIcons.tag, 'Suggest tags', a.suggestTags, handOver: false),
        _Item(_Group.ai, HoloIcons.chart, 'Details and cost', a.detailsAndCost,
            trail: s.costUnknown
                ? (s.totalCost > 0 ? '${ApiPricing.formatCost(s.totalCost)} + unknown' : ApiPricing.costUnknownLabel)
                : ApiPricing.formatCost(s.totalCost)),
        if (s.chatMessages > 0 && !s.busy)
          _Item(
            _Group.ai,
            HoloIcons.chat,
            'Clear chat (${s.chatMessages} message${s.chatMessages == 1 ? '' : 's'})',
            a.clearChat,
          ),
        _Item(_Group.delete, HoloIcons.trash, 'Delete', a.delete, danger: true),
      ];
}

class _MenuRoute extends PopupRoute<void> {
  _MenuRoute({
    required Rect anchor,
    required this.origin,
    required this.reduced,
    required this.title,
    required this.items,
    required this.onPick,
  }) : _anchor = ValueNotifier(anchor);

  /// The ⋮ button. Measured again when the screen changes size (a turn to
  /// landscape), so the menu stays on it rather than where it was.
  final BuildContext origin;
  final ValueNotifier<Rect> _anchor;
  Size? _screen;
  final bool reduced;
  final String title;
  final List<_Item> items;
  final ValueChanged<_Item> onPick;

  /// After the frame that laid the page out at its new size: the menu moves
  /// to where the ⋮ button is now, or closes if the button has gone.
  void _followOrigin() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!isActive) return;
      final rect = origin.mounted ? GrowFrom.rectOf(origin) : null;
      if (rect != null) {
        _anchor.value = rect;
      } else {
        navigator?.removeRoute(this);
      }
    });
  }

  @override
  void dispose() {
    _anchor.dispose();
    super.dispose();
  }

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => 'Close menu';

  @override
  Duration get transitionDuration => reduced ? RecordingMoreMenu.reducedOpenDuration : RecordingMoreMenu.openDuration;

  @override
  Duration get reverseTransitionDuration =>
      reduced ? RecordingMoreMenu.reducedCloseDuration : RecordingMoreMenu.closeDuration;

  // Android "Remove animations" shortens normal controllers to 5 %; keep the
  // design's fade (reduced_motion.dart).
  @override
  AnimationController createAnimationController() => AnimationController(
        duration: transitionDuration,
        reverseDuration: reverseTransitionDuration,
        debugLabel: 'RecordingMoreMenu',
        vsync: navigator!,
        animationBehavior: AnimationBehavior.preserve,
      );

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    final media = MediaQuery.of(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final curved = CurvedAnimation(parent: animation, curve: HoloMotion.out, reverseCurve: HoloMotion.out.flipped);
    if (_screen != null && _screen != media.size) _followOrigin();
    _screen = media.size;
    return ValueListenableBuilder<Rect>(
      valueListenable: _anchor,
      builder: (context, anchor, child) => CustomSingleChildLayout(
        delegate: _MenuLayout(anchor: anchor, padding: media.padding, rtl: rtl),
        child: child,
      ),
      child: AnimatedBuilder(
        animation: curved,
        builder: (context, child) {
          final t = curved.value;
          final closing = animation.status == AnimationStatus.reverse;
          final scale = reduced ? 1.0 : (closing ? .98 + .02 * t : .96 + .04 * t);
          return IgnorePointer(
            ignoring: closing,
            child: Transform.scale(
              scale: scale,
              alignment: rtl ? Alignment.topLeft : Alignment.topRight,
              child: _MenuCard(opacity: t, title: title, child: child!),
            ),
          );
        },
        child: _MenuList(
          items: items,
          onPick: (item) {
            Navigator.of(context).pop();
            onPick(item);
          },
        ),
      ),
    );
  }
}

/// Top-right corner on the ⋮ button's top-right corner (top-left in RTL),
/// inside the safe area; as tall as the room below allows, then it scrolls.
class _MenuLayout extends SingleChildLayoutDelegate {
  _MenuLayout({required this.anchor, required this.padding, required this.rtl});

  final Rect anchor;
  final EdgeInsets padding;
  final bool rtl;

  double _top(Size size) => math.max(padding.top + 4, anchor.top);

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final size = constraints.biggest;
    final maxW = math.max(0.0, size.width - 16);
    final maxH = math.max(0.0, size.height - _top(size) - (padding.bottom + 8));
    return BoxConstraints(minWidth: math.min(RecordingMoreMenu.minWidth, maxW), maxWidth: maxW, maxHeight: maxH);
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final top = _top(size);
    if (rtl) return Offset(math.min(math.max(8, anchor.left), size.width - 8 - childSize.width), top);
    final right = math.max(8.0, size.width - anchor.right);
    return Offset(math.max(8, size.width - right - childSize.width), top);
  }

  @override
  bool shouldRelayout(_MenuLayout old) => old.anchor != anchor || old.padding != padding || old.rtl != rtl;
}

/// `.hm-qm`: glass strong, radius 22, 6 dp padding, shadow 0 18 40 −14
/// shadow-ink 40 %.
class _MenuCard extends StatelessWidget {
  const _MenuCard({required this.opacity, required this.title, required this.child});
  final double opacity;
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: 'More options for “$title”',
      child: GlassSurface(
        strong: true,
        opacity: opacity,
        borderRadius: const BorderRadius.all(Radius.circular(RecordingMoreMenu.radius)),
        shadow: [
          BoxShadow(
            color: holo.palette.shadowInk.withValues(alpha: .4),
            offset: const Offset(0, 18),
            blurRadius: 40,
            spreadRadius: -14,
          ),
        ],
        // A route of its own has no Material above it: without one, Text
        // draws the debug yellow underline.
        child: Material(type: MaterialType.transparency, child: child),
      ),
    );
  }
}

class _MenuList extends StatelessWidget {
  const _MenuList({required this.items, required this.onPick});
  final List<_Item> items;
  final ValueChanged<_Item> onPick;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    _Group? group;
    for (var i = 0; i < items.length; i++) {
      final it = items[i];
      if (group != null && it.group != group) rows.add(const _MenuDivider());
      group = it.group;
      // `.hm-qm { gap: 2px }`
      if (i > 0) rows.add(const SizedBox(height: 2));
      rows.add(_MenuRow(
        item: it,
        autofocus: i == 0,
        onTap: () => onPick(it),
        onLongPress: it.hold == null ? null : () => onPick(it.held),
      ));
    }
    return IntrinsicWidth(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(RecordingMoreMenu.padding),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: rows),
      ),
    );
  }
}

/// `.hm-qm-sep`: 1 px `line`, 4 dp above and below, 12 dp in from the sides.
class _MenuDivider extends StatelessWidget {
  const _MenuDivider();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(HoloSpace.s3, 2 + 4, HoloSpace.s3, 4),
        child: SizedBox(height: 1, child: ColoredBox(color: context.holo.line)),
      );
}

/// `.hm-qm-i`: 44 dp, 12 dp sides, radius 16, 20 dp icon (textMuted) · 12 ·
/// label 16/500 (text) · the trail 14/400 textSubtle, tabular, 12 dp in.
/// Danger: icon and label in `danger`. Pressed: text 10 %.
class _MenuRow extends StatefulWidget {
  const _MenuRow({required this.item, required this.autofocus, required this.onTap, this.onLongPress});
  final _Item item;
  final bool autofocus;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  State<_MenuRow> createState() => _MenuRowState();
}

class _MenuRowState extends State<_MenuRow> {
  bool _pressed = false;

  void _press(bool v) {
    if (_pressed != v) setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    final it = widget.item;
    final ink = it.danger ? holo.danger : holo.text;
    return HoloPressable(
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      semanticHint: widget.onLongPress == null ? null : AppText.transcribeWithHint,
      scale: 1,
      autofocus: widget.autofocus,
      focusRadius: 16,
      semanticLabel: it.trail == null ? it.label : '${it.label}, ${it.trail}',
      child: Listener(
        onPointerDown: (_) => _press(true),
        onPointerUp: (_) => _press(false),
        onPointerCancel: (_) => _press(false),
        child: AnimatedContainer(
          duration: HoloMotion.press,
          curve: HoloMotion.out,
          constraints: const BoxConstraints(minHeight: RecordingMoreMenu.rowHeight),
          padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3),
          decoration: BoxDecoration(
            color: _pressed ? holo.text.withValues(alpha: .10) : holo.text.withValues(alpha: 0),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            children: [
              HoloIcon(it.icon, size: RecordingMoreMenu.iconSize, color: it.danger ? holo.danger : holo.textMuted),
              const SizedBox(width: HoloSpace.s3),
              // Label left, the amount right; when both don't fit on one
              // line (large text) the amount drops under the label instead
              // of squeezing it into broken words. The 12 dp gap is the
              // label's end padding, not Wrap.spacing: Wrap's intrinsic width
              // leaves spacing out, so the menu (IntrinsicWidth, design
              // `.det-pm` width: auto) came out 12 dp short and the amount
              // wrapped even at 1.0×.
              Expanded(
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Padding(
                      padding: EdgeInsetsDirectional.only(end: it.trail == null ? 0 : HoloSpace.s3),
                      child: Text(it.label, style: t.body.copyWith(fontWeight: FontWeight.w500, color: ink)),
                    ),
                    if (it.trail != null)
                      Text(
                        it.trail!,
                        maxLines: 1,
                        softWrap: false,
                        style: HoloType.tabular(t.secondary.copyWith(color: holo.textSubtle)),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
