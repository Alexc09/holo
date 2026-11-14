// Help demo: hold a model in the chat's model menu to see its price (D9),
// then tap the "spent" link on the player for what the recording has cost.
//
// Laid out on the 384 × 683 DemoPhone, as the real screens are:
// - Scene 1, the recording's Chat tab scrolled to the end (stage: the lower
//   [_view] dp of the phone, a little smaller). A tap on the composer's model
//   chip opens the "Chat model" menu (showRichSelectMenu with the composer as
//   `bar`): full width less 12 a side, ending 8 dp above the composer and
//   capped at the room above it, so the long list scrolls; the selected
//   model (Claude Sonnet 5.5) is centred and snapped to a row edge. It grows
//   out of the chip (220 ms ease-out) over a black 28 % scrim. Holding
//   Claude Haiku 5.5: the row presses to .985 (after the 100 ms in-list
//   delay); after 450 ms the price bubble fades in (160 ms, rising 4 dp)
//   8 dp above the row and the row takes the held tint; letting go fades it
//   out (120 ms). A tap on the scrim closes the menu back into the chip
//   (160 ms; opaque for its first 55 %).
// - Scene 2, the same recording at its top (recording_top_demo.dart; stage:
//   from the player card's controls down, a little smaller). A tap on
//   "$0.23 spent ›" opens the cost tray: the strong scrim fades in (220 ms)
//   and the tray grows out of the link on the HoloSpring(.4, .08) spring,
//   its content fading in between 16 % and 60 % of the way; ✕ shrinks it
//   back into the link (240 ms ease-out, content first).
//
// Real widgets: the page chrome, ChatBar, the chat's messages, ChatComposer
// (with its ChatModelChip), the menu's rows (RichMenuRow, built from
// modelSelectItems with the chip's own per-question estimate),
// RichPriceBubble with richSelectPriceLines, OutsetShadow, PlayerCardView
// with CostLink, TagChips, SummaryTab, CostBreakdown, HoloPanelSurface,
// HoloGrabHandle, HoloRoundButton. Stand-ins: the menu card around the rows
// (rich_select's private `_RichMenu`, which only lives inside its popup
// route: same card, title, group labels, list padding, centring and snap),
// the tray chrome around CostBreakdown (MorphingTray is a route; same panel,
// header and body padding), the grow-from-origin paint (DemoGrow: GrowFrom measures
// in global coordinates, which the scaled phone would skew), and the cut from scene 1 to scene 2 (a cross-fade: in the
// app you'd scroll back up to the player).

import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show FlexParentData, RenderFlex;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloGrabHandle, HoloPanelSurface, HoloRoundButton;
import '../../../core/widgets/grow_from.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/rich_select.dart';
import '../../chat/screens/chat_screen.dart' show ChatBar;
import '../../chat/widgets/chat_composer.dart' show ChatModelChip;
import '../../settings/providers/custom_models_provider.dart';
import '../../transcription/widgets/audio_player_bar.dart' show CostLink;
import '../../transcription/widgets/recording_trays.dart' show CostBreakdown;
import 'chat_demo.dart' show DemoChatComposer, DemoChatMessages, DemoFind;
import 'demo_kit.dart';
import 'recording_page_demo.dart' show DemoRecordingPage;
import 'recording_top_demo.dart';

class PriceDemo extends StatelessWidget {
  const PriceDemo({super.key, this.active = true});
  final bool active;

  static const semantics =
      'Animation: a finger opens the chat’s model menu and holds Claude Haiku 5.5, and its price pops up. '
      'Then it taps \$0.23 spent on the player, and the cost for the recording opens, job by job.';

  @override
  Widget build(BuildContext context) => DemoLoop(
        period: const Duration(milliseconds: 11000),
        keyFrame: 3200,
        active: active,
        semanticsLabel: semantics,
        builder: (context, clock) => _Stage(clock: clock),
      );
}

/// The timeline (ms).
abstract final class _T {
  static const chipDown = 900.0, open = chipDown + 120;
  static const holdDown = 2150.0, bubble = holdDown + 450, release = 4000.0;
  static const closeDown = 4700.0, close = closeDown + 120;
  static const toTop = 5400.0, toChat = 10400.0; // the cross-fades (300 ms)
  static const costDown = 6500.0, costOpen = costDown + 120;
  static const xDown = 8650.0, xClose = xDown + 120;
}

/// Stage windows on the phone: scene 1 from [_topChat] down to the bottom,
/// scene 2 from [_topCost] (the player's controls) down to the bottom.
const double _view = 517;
const double _topChat = 683 - _view;
const double _topCost = 150;

const _selected = AppConstants.anthropicSonnet;
const _held = AppConstants.anthropicHaiku;

/// What this recording cost, job by job ($0.23 in all).
const _byOperation = {'transcription': 0.14, 'summary': 0.05, 'chat': 0.03, 'tagging': 0.01};
final _total = _byOperation.values.fold(0.0, (a, b) => a + b);

/// ChatModelChip `_estimate` for the composer's transcript.
String? _estimate(AIModel m) {
  final input = DemoChatComposer.transcriptChars ~/ 4 + 400;
  final cost = ApiPricing.calculateChatCost(m.id, input, 300);
  if (cost <= 0) return null;
  return aboutCostSentence(cost, 'per question on this recording');
}

class _Stage extends StatefulWidget {
  const _Stage({required this.clock});
  final DemoClock clock;

  @override
  State<_Stage> createState() => _StageState();
}

class _StageState extends State<_Stage> with TickerProviderStateMixin {
  final _composerKey = GlobalKey();
  final _heldRow = GlobalKey();
  final _cardKey = GlobalKey();
  final _trayKey = GlobalKey();
  final _position = ValueNotifier(Duration.zero);
  late final TabController _chatTabs = TabController(length: 3, vsync: this, initialIndex: 2);
  late final TabController _topTabs = TabController(length: 3, vsync: this);
  double _composerH = 112;

  @override
  void dispose() {
    _chatTabs.dispose();
    _topTabs.dispose();
    _position.dispose();
    super.dispose();
  }

  void _measure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final h = _composerKey.currentContext?.size?.height;
      if (!mounted || h == null || (h - _composerH).abs() < .5) return;
      setState(() => _composerH = h);
    });
  }

  RenderBox? _chip() => DemoFind(_composerKey, (w) => w is ChatModelChip).box();
  RenderBox? _costLink() => DemoFind(_cardKey, (w) => w is CostLink).box();

  @override
  Widget build(BuildContext context) {
    _measure();
    final t = widget.clock;
    final h = context.holo;
    const screen = DemoPhone.screen;

    // Scene 2 cross-fades in over scene 1 and back out at the end.
    final top = t.pulse(_T.toTop, _T.toTop + 300, _T.toChat, _T.toChat + 300);

    // The menu: grows out of the chip, closes back into it.
    final menuOpen = t.ms < _T.close;
    final menuT = menuOpen ? t.span(_T.open, _T.open + 220, Curves.linear) : 1 - t.span(_T.close, _T.close + 160, Curves.linear);
    final menuGrow = menuOpen ? HoloMotion.out.transform(menuT) : const FlippedCurve(HoloMotion.out).transform(menuT);
    final menuScrim = menuGrow;
    final menuOpacity = menuOpen ? 1.0 : (menuT / .45).clamp(0.0, 1.0);

    // The hold: pressed after the in-list delay; the bubble after 450 ms.
    final press = t.ms < _T.release
        ? t.span(_T.holdDown + 100, _T.holdDown + 220, HoloMotion.out)
        : 1 - t.span(_T.release, _T.release + 120, HoloMotion.out);
    final showing = t.within(_T.bubble, _T.release);
    final bubble = t.ms < _T.release ? t.span(_T.bubble, _T.bubble + 160, HoloMotion.out) : 1 - t.span(_T.release, _T.release + 120, HoloMotion.out);

    // The tray: the spring out of the link, 240 ms back into it.
    const spring = HoloSpring(0.4, 0.08);
    final springMs = SpringCurve.recommendedDuration(spring).inMilliseconds;
    final trayOpen = t.ms < _T.xClose;
    final double grow;
    if (trayOpen) {
      final lin = t.span(_T.costOpen, _T.costOpen + springMs, Curves.linear);
      grow = lin >= 1 ? 1 : SpringCurve(spring, Duration(milliseconds: springMs)).transform(lin);
    } else {
      grow = 1 - t.span(_T.xClose, _T.xClose + 240, HoloMotion.out);
    }
    final trayScrim = trayOpen ? t.span(_T.costOpen, _T.costOpen + 220) : 1 - t.span(_T.xClose, _T.xClose + 160, const FlippedCurve(HoloMotion.out));
    final trayShown = t.within(_T.costOpen, _T.xClose + 240);

    final composerTop = screen.height - HoloSpace.s3 - _composerH;

    final chat = Stack(
      children: [
        DemoRecordingPage(
          tabs: _chatTabs,
          playing: false,
          position: _position,
          duration: DemoWeeklySync.duration,
          title: DemoWeeklySync.title,
          body: Stack(
            children: [
              Positioned(
                left: HoloSpace.s5,
                right: HoloSpace.s5,
                bottom: _composerH + HoloSpace.s3 + HoloSpace.s4,
                child: const DemoChatMessages(),
              ),
              const Positioned(
                top: DemoRecordingPage.tabsTop + DemoRecordingPage.tabsHeight,
                left: 0,
                right: 0,
                child: ChatBar(count: DemoChatMessages.count, onNewChat: _noop),
              ),
            ],
          ),
        ),
        Positioned(
          left: HoloSpace.s3,
          right: HoloSpace.s3,
          bottom: HoloSpace.s3,
          child: DemoChatComposer(key: _composerKey),
        ),
        if (menuGrow > 0 && t.within(_T.open, _T.toTop)) ...[
          Positioned.fill(
            child: ColoredBox(color: Colors.black.withValues(alpha: (h.isDark ? .48 : .28) * menuScrim)),
          ),
          Positioned(
            left: 12,
            right: 12,
            bottom: screen.height - composerTop + 8,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: math.max(160, composerTop - 8 - 8)),
              child: Opacity(
                opacity: menuOpacity,
                child: DemoGrow(
                  origin: _chip,
                  t: menuGrow,
                  radius: 26,
                  child: Consumer(
                    builder: (context, ref, _) => _ChatModelMenu(
                      items: modelSelectItems(ref.watch(allModelsProvider), estimate: _estimate),
                      heldKey: _heldRow,
                      press: press,
                      showing: showing,
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (bubble > 0)
            Positioned.fill(
              child: Consumer(
                builder: (context, ref, _) {
                  final it = modelSelectItems(ref.watch(allModelsProvider), estimate: _estimate).firstWhere((i) => i.value.id == _held);
                  final lines = richSelectPriceLines(it.label, it.price)!;
                  return DemoAnchored(
                    // 8 dp above the held row, centred on it; rises 4 dp as it fades in.
                    from: DemoAnchor.key(_heldRow, align: Alignment.topCenter, nudge: Offset(0, -8 + 4 * (1 - bubble))),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: screen.width - 24),
                      child: FractionalTranslation(
                        translation: const Offset(0, -.5),
                        child: Opacity(opacity: bubble.clamp(0.0, 1.0), child: RichPriceBubble(lines: lines)),
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ],
    );

    final cost = Stack(
      children: [
        DemoRecordingTop(tabs: _topTabs, position: _position, cost: _total, cardKey: _cardKey),
        if (trayScrim > 0) Positioned.fill(child: ColoredBox(color: h.scrimStrong.withValues(alpha: h.scrimStrong.a * trayScrim))),
        if (trayShown)
          Positioned(
            left: HoloSpace.s4,
            right: HoloSpace.s4,
            bottom: HoloSpace.s4,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: screen.height - 40),
              child: Opacity(
                // Closing: the tray goes once it is nearly in the link.
                opacity: trayOpen ? 1 : (grow / .06).clamp(0.0, 1.0),
                child: DemoGrow(
                  origin: _costLink,
                  t: grow,
                  radius: HoloRadius.tray,
                  originRadiusMax: 20,
                  child: _CostTray(key: _trayKey, content: GrowFrom.contentOpacity(grow)),
                ),
              ),
            ),
          ),
      ],
    );

    return ExcludeFocus(
      child: Stack(
        children: [
          if (top < 1)
            DemoPhone(
              top: _topChat,
              view: _view,
              child: SizedBox.fromSize(size: screen, child: chat),
            ),
          // Kept laid out under scene 1 (its tags load once, not at each cut).
          Opacity(
            opacity: top,
            child: DemoPhone(
              top: _topCost,
              view: _view,
              child: SizedBox.fromSize(size: screen, child: cost),
            ),
          ),
          Positioned.fill(
            child: DemoFingerLayer(
              clock: t,
              moves: [
                // The model chip.
                FingerMove(
                  from: DemoFind(_composerKey, (w) => w is ChatModelChip, nudge: const Offset(40, 70)),
                  to: DemoFind(_composerKey, (w) => w is ChatModelChip),
                  inA: 300,
                  moveA: 400,
                  moveB: 750,
                  downA: _T.chipDown,
                  outA: _T.open + 100,
                ),
                // Hold Claude Haiku 5.5 until the bubble has had its moment.
                FingerMove(
                  from: DemoAnchor.key(_heldRow, nudge: const Offset(40, 80)),
                  to: DemoAnchor.key(_heldRow, nudge: const Offset(40, 0)),
                  inA: 1500,
                  moveA: 1600,
                  moveB: 2000,
                  downA: _T.holdDown,
                  holdB: _T.bubble,
                  dragTo: DemoAnchor.key(_heldRow, nudge: const Offset(40, 0)),
                  dragA: _T.bubble,
                  dragB: _T.release,
                  outA: _T.release + 100,
                ),
                // A tap on the scrim, over the composer.
                FingerMove(
                  from: DemoFind(_composerKey, (w) => w is ChatModelChip, nudge: const Offset(160, 40)),
                  to: DemoFind(_composerKey, (w) => w is ChatModelChip, nudge: const Offset(150, -36)),
                  inA: 4300,
                  moveA: 4350,
                  moveB: 4600,
                  downA: _T.closeDown,
                  outA: _T.close + 100,
                ),
                // "$0.23 spent ›".
                FingerMove(
                  from: DemoFind(_cardKey, (w) => w is CostLink, nudge: const Offset(-20, 90)),
                  to: DemoFind(_cardKey, (w) => w is CostLink),
                  inA: 5900,
                  moveA: 6000,
                  moveB: 6350,
                  downA: _T.costDown,
                  outA: _T.costOpen + 100,
                ),
                // The tray's ✕.
                FingerMove(
                  from: DemoFind(_trayKey, (w) => w is HoloRoundButton, nudge: const Offset(-30, 90)),
                  to: DemoFind(_trayKey, (w) => w is HoloRoundButton),
                  inA: 8000,
                  moveA: 8100,
                  moveB: 8500,
                  downA: _T.xDown,
                  outA: _T.xClose + 100,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

void _noop() {}

/// The open "Chat model" menu: rich_select `_RichMenu`'s card (glass r26,
/// the edge line, the title, group labels, 8/4/8/8 list padding, its outset
/// shadow) around the real [RichMenuRow]s. Opens scrolled as the real one
/// does: the selected row centred, then snapped to a row edge.
class _ChatModelMenu extends StatefulWidget {
  const _ChatModelMenu({required this.items, required this.heldKey, required this.press, required this.showing});

  final List<RichSelectItem<AIModel>> items;
  final GlobalKey heldKey;

  /// The held row's press (0 → 1 = scale 1 → .985).
  final double press;

  /// The held row's bubble is up (its tint).
  final bool showing;

  @override
  State<_ChatModelMenu> createState() => _ChatModelMenuState();
}

class _ChatModelMenuState extends State<_ChatModelMenu> {
  static const double _listPadTop = 4;
  final _scroll = ScrollController();
  final _column = GlobalKey();
  final _selectedKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _selectedKey.currentContext;
      if (!mounted || ctx == null || !_scroll.hasClients || _scroll.position.maxScrollExtent <= 0) return;
      // Only this list: Scrollable.ensureVisible also scrolls every ancestor,
      // which snapped the Help page back to the top on each demo loop.
      _scroll.position.ensureVisible(ctx.findRenderObject()!, alignment: 0.5);
      final snapped = _snapToRow(_scroll.offset);
      if (snapped != _scroll.offset) _scroll.jumpTo(snapped);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// rich_select `_snapToRow`.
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
  Widget build(BuildContext context) {
    final h = context.holo;
    final g = h.glass;
    final type = h.textStyles;
    final items = widget.items;
    final rows = <Widget>[];
    String? group;
    for (var i = 0; i < items.length; i++) {
      final it = items[i];
      if (it.group != null && it.group != group) {
        rows.add(
          Padding(
            padding: EdgeInsets.fromLTRB(12, rows.isEmpty ? 4 : 12, 12, 4),
            child: Text(
              it.group!.toUpperCase(),
              style: type.caption.copyWith(fontSize: 7.5, fontWeight: FontWeight.w600, letterSpacing: 0.88, height: 16.5 / 7.5),
            ),
          ),
        );
      }
      group = it.group;
      final held = it.value.id == _held;
      final selected = it.value.id == _selected;
      Widget row = RichMenuRow<AIModel>(
        item: it,
        index: i,
        count: items.length,
        selected: selected,
        active: held && widget.showing,
        onTap: () {},
      );
      if (held) row = Transform.scale(scale: 1 - (1 - HoloMotionFixes.rowPressScale) * widget.press, child: row);
      rows.add(KeyedSubtree(key: held ? widget.heldKey : (selected ? _selectedKey : null), child: row));
    }

    Widget card = DecoratedBox(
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
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
            child: Text('Chat model', style: type.barTitle.copyWith(fontSize: 16), maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          Flexible(
            child: SingleChildScrollView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(8, _listPadTop, 8, 8),
              physics: const ClampingScrollPhysics(),
              child: Column(key: _column, crossAxisAlignment: CrossAxisAlignment.stretch, children: rows),
            ),
          ),
        ],
      ),
    );
    card = ClipRRect(
      borderRadius: BorderRadius.circular(26),
      child: g.solid ? card : BackdropFilter(filter: ImageFilter.blur(sigmaX: g.blurStrong, sigmaY: g.blurStrong), child: card),
    );
    return OutsetShadow(
      radius: 26,
      shadows: [HoloTheme.cssShadow(0, 24, 48, -16, h.palette.shadowInk.withValues(alpha: 0.40)), ...g.shadow],
      child: card,
    );
  }
}

/// MorphingTray's chrome for one step: the glass panel (r32, its shadow), the
/// grab handle, the header row (hidden back, centred title, ✕) and the
/// scrolling body (20 / 4 / 20 / 20), around the real [CostBreakdown].
class _CostTray extends StatelessWidget {
  const _CostTray({super.key, required this.content});

  /// GrowFrom.contentOpacity of the grow.
  final double content;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return HoloPanelSurface(
      borderRadius: BorderRadius.circular(HoloRadius.tray),
      fill: h.solidGlass ? h.background : h.glass.fillStrong,
      blurSigma: h.solidGlass ? 0 : h.glass.blurStrong,
      shadow: [
        if (h.isDark)
          HoloTheme.cssShadow(0, 28, 56, -16, h.palette.shadowInk.withValues(alpha: .7))
        else
          HoloTheme.cssShadow(0, 24, 48, -16, h.text.withValues(alpha: .3)),
        ...h.glass.shadow,
      ],
      child: Opacity(
        opacity: content,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const HoloGrabHandle(top: 10),
            Padding(
              padding: const EdgeInsets.fromLTRB(HoloSpace.s2, HoloSpace.s1, HoloSpace.s2, HoloSpace.s1),
              child: Row(
                children: [
                  const SizedBox(width: HoloSpace.touchTarget),
                  const SizedBox(width: HoloSpace.s1),
                  Expanded(
                    child: Text(
                      'Cost for this recording',
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: h.textStyles.barTitle.copyWith(height: 1.3),
                    ),
                  ),
                  const SizedBox(width: HoloSpace.s1),
                  HoloRoundButton(icon: HoloIcons.close, semanticLabel: 'Close', iconColor: h.textMuted, onTap: () {}),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                physics: const NeverScrollableScrollPhysics(),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(HoloSpace.s5, HoloSpace.s1, HoloSpace.s5, HoloSpace.s5),
                  child: CostBreakdown(byOperation: _byOperation, onSeeAll: () {}),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
