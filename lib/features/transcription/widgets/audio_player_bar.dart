import 'package:flutter/gestures.dart' show LongPressGestureRecognizer;
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show ValueListenable, debugPrint, kDebugMode;

import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/theme/holo_tokens.dart' show HoloShared;
import '../../../core/utils/duration_formatter.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/utils/transcript_context.dart';
import '../../../core/widgets/content_column.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/holo_icon.dart';
import 'recording_player.dart';
import 'speed_slider.dart';
import 'waveform_scrubber.dart';

/// The toast when Play can't open the audio (a missing or unreadable file:
/// just_audio's "(0) Source error").
const cantOpenAudioTitle = 'Can’t open this recording’s audio';
const cantOpenAudioSub = 'The audio file is missing or can’t be read.';

/// Play/pause for the player card and the mini-player: a file that can't be
/// opened says so instead of the button doing nothing.
Future<void> togglePlayback(BuildContext context, Future<void> Function() toggle) async {
  try {
    await toggle();
  } catch (e) {
    if (kDebugMode) debugPrint('[Player] $e');
    if (context.mounted) showHoloToast(context, cantOpenAudioTitle, kind: ToastKind.error, sub: cantOpenAudioSub);
  }
}

/// The full player card: waveform
/// scrubber, times, speed chip, −10 / +10, 56 dp gradient play button, and
/// the recording's "$0.23 spent ›" link at
/// the right of the controls row, so it no longer reads like a tag.
class PlayerCard extends StatelessWidget {
  const PlayerCard({super.key, required this.player, required this.bars, this.cost, this.costUnknown = false, this.onCost});

  final RecordingPlayer player;
  final List<double> bars;

  /// Total AI spend on this recording; null hides the link.
  final double? cost;

  /// Some of it couldn't be priced ([CostLink.unknown]).
  final bool costUnknown;

  /// Opens the cost breakdown; gets the link's context as the origin.
  final void Function(BuildContext origin)? onCost;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: player,
        builder: (context, _) => PlayerCardView(
          bars: bars,
          playing: player.playing,
          position: player.position,
          duration: player.duration,
          speed: player.speed,
          onToggle: () => togglePlayback(context, player.toggle),
          onSeek: (d) => player.seekTo(d),
          onSkip: player.skip,
          onSpeed: player.cycleSpeed,
          onSpeedSet: player.setSpeed,
          cost: cost,
          costUnknown: costUnknown,
          onCost: onCost,
        ),
      );
}

/// What [PlayerCard] draws, from plain values (the Help demos, D26, drive it
/// from their clock).
class PlayerCardView extends StatelessWidget {
  const PlayerCardView({
    super.key,
    required this.bars,
    required this.playing,
    required this.position,
    required this.duration,
    required this.speed,
    required this.onToggle,
    required this.onSeek,
    required this.onSkip,
    required this.onSpeed,
    this.onSpeedSet,
    this.cost,
    this.costUnknown = false,
    this.onCost,
  });

  final List<double> bars;
  final bool playing;
  final ValueListenable<Duration> position;
  final Duration duration;
  final double speed;
  final VoidCallback onToggle;
  final ValueChanged<Duration> onSeek;

  /// Seconds to move by (−10 / +10).
  final ValueChanged<int> onSkip;
  final VoidCallback onSpeed;

  /// The speed slider's pick (hold the speed chip); null: no slider.
  final ValueChanged<double>? onSpeedSet;
  final double? cost;
  final bool costUnknown;
  final void Function(BuildContext origin)? onCost;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    return Container(
      padding: const EdgeInsets.all(HoloSpace.s4),
      decoration: BoxDecoration(
        color: holo.surface,
        borderRadius: BorderRadius.circular(HoloRadius.panel),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          WaveformScrubber(
            bars: bars,
            position: position,
            duration: duration,
            onSeek: onSeek,
          ),
          const SizedBox(height: HoloSpace.s1), // `.times` margin-top
          ValueListenableBuilder<Duration>(
            valueListenable: position,
            builder: (context, pos, _) => Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(TranscriptContext.timestamp(pos.inMilliseconds), style: HoloType.tabular(t.caption)),
                Text(DurationFormat.length(duration), style: HoloType.tabular(t.caption)),
              ],
            ),
          ),
          const SizedBox(height: HoloSpace.s2), // `.controls` margin-top
          // `.controls`: minmax(0,1fr) auto minmax(0,1fr), so play stays
          // centred. On a narrow card the gaps shrink, and the speed chip
          // scales down rather than wrap or push the controls. The cost
          // link (D36) is always "$X spent ›" on ONE line, right of +10, in
          // caption type (12, tabular): the skip buttons move in toward play
          // to make room, and where even that isn't enough (narrow phones,
          // large text) the link scales down to fit (D32) — never wraps,
          // stacks, drops "spent" or ellipsizes.
          LayoutBuilder(
            builder: (context, c) {
              const center = HoloSpace.touchTarget * 2 + 56;
              double side(double gap) => (c.maxWidth - center - 2 * gap) / 2;
              final roomy = side(HoloSpace.s4) >= 56;
              var gap = roomy ? HoloSpace.s4 : HoloSpace.s1;
              final showCost = cost != null && onCost != null;
              if (showCost) {
                final need = CostLink.widthOf(context, cost!, unknown: costUnknown);
                gap = 0;
                for (final g in const [HoloSpace.s4, HoloSpace.s2, HoloSpace.s1]) {
                  if (side(g) >= need) {
                    gap = g;
                    break;
                  }
                }
              }
              return Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: _SpeedChip(speed: speed, onTap: onSpeed, onSet: onSpeedSet),
                      ),
                    ),
                  ),
                  _SkipButton(
                    icon: HoloIcons.rewind10,
                    label: 'Back ${RecordingPlayer.skipSeconds} seconds',
                    onTap: () => onSkip(-RecordingPlayer.skipSeconds),
                  ),
                  SizedBox(width: gap),
                  PlayButton(playing: playing, onTap: onToggle, size: 56, iconSize: 26),
                  SizedBox(width: gap),
                  _SkipButton(
                    icon: HoloIcons.forward10,
                    label: 'Forward ${RecordingPlayer.skipSeconds} seconds',
                    onTap: () => onSkip(RecordingPlayer.skipSeconds),
                  ),
                  Expanded(
                    child: showCost
                        ? Align(alignment: Alignment.centerRight, child: CostLink(total: cost!, unknown: costUnknown, onTap: onCost!))
                        : const SizedBox.shrink(),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

/// Round accent-gradient play / pause button.
class PlayButton extends StatelessWidget {
  const PlayButton({
    super.key,
    required this.playing,
    required this.onTap,
    this.size = 56,
    this.iconSize = 26,
    this.glow = true,
  });

  final bool playing;
  final VoidCallback onTap;
  final double size;
  final double iconSize;
  final bool glow;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    return HoloPressable(
      onTap: onTap,
      semanticLabel: playing ? 'Pause' : 'Play',
      focusRadius: size / 2,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          gradient: holo.accentGradient,
          shape: BoxShape.circle,
          boxShadow: glow ? holo.glowAccent : null,
        ),
        alignment: Alignment.center,
        child: HoloIcon(playing ? HoloIcons.pause : HoloIcons.playFill, size: iconSize, color: holo.onGradient),
      ),
    );
  }
}

class _SkipButton extends StatelessWidget {
  const _SkipButton({required this.icon, required this.label, required this.onTap});
  final HoloIcons icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return HoloPressable(
      onTap: onTap,
      semanticLabel: label,
      focusRadius: 24,
      child: SizedBox(
        width: HoloSpace.touchTarget,
        height: HoloSpace.touchTarget,
        child: Center(child: HoloIcon(icon, size: 28, color: context.holo.textMuted)),
      ),
    );
  }
}

/// "$0.23 spent ›": the recording's AI spend as a quiet link (caption, 12,
/// tabular figures, textSubtle, small chevron), not a chip. 44 dp tall hit
/// target. Always one line (D36): where the room is too narrow even for
/// caption type, the line scales down to fit ([FittedBox], D32) rather than
/// wrap. Tapping opens the cost breakdown with this link as the origin.
class CostLink extends StatelessWidget {
  const CostLink({super.key, required this.total, this.unknown = false, required this.onTap});
  final double total;

  /// Some job on this recording ran on a model without a price (an
  /// OpenAI-compatible model saved without one): "Cost unknown" or "$0.12 +
  /// unknown spent", never "$0.00 spent".
  final bool unknown;
  final void Function(BuildContext origin) onTap;

  /// The link's words: "$0.23 spent", "$0.23 + unknown spent", "Cost unknown".
  static String label(double total, {bool unknown = false}) {
    if (!unknown) return '${ApiPricing.formatCost(total)} spent';
    return total > 0 ? '${ApiPricing.formatCost(total)} + unknown spent' : ApiPricing.costUnknownLabel;
  }

  static const double _chevron = 14;
  static const double _gap = 2;

  static TextStyle _style(BuildContext context) =>
      HoloType.tabular(context.holo.textStyles.caption.copyWith(color: context.holo.textSubtle));

  /// The link's unscaled width at the current text scale.
  static double widthOf(BuildContext context, double total, {bool unknown = false}) {
    final p = TextPainter(
      text: TextSpan(text: label(total, unknown: unknown), style: _style(context)),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final w = p.width.ceilToDouble() + 1;
    p.dispose();
    return w + _gap + _chevron;
  }

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final words = label(total, unknown: unknown);
    return Builder(
      builder: (ctx) => HoloPressable(
        onTap: () => onTap(ctx),
        semanticLabel: '$words. Details and cost',
        focusRadius: HoloRadius.control,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: HoloSpace.touchTargetMin),
          child: Align(
            widthFactor: 1,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(words, style: _style(context), maxLines: 1, softWrap: false),
                  const SizedBox(width: _gap),
                  HoloIcon(HoloIcons.chevRight, size: _chevron, color: holo.textSubtle),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Tap: the next speed of the cycle. Hold: the speed slider ([SpeedSlider]);
/// still holding, slide up or down to set it.
class _SpeedChip extends StatefulWidget {
  const _SpeedChip({required this.speed, required this.onTap, this.onSet});
  final double speed;
  final VoidCallback onTap;
  final ValueChanged<double>? onSet;

  @override
  State<_SpeedChip> createState() => _SpeedChipState();
}

class _SpeedChipState extends State<_SpeedChip> {
  SpeedSlider? _slider;

  String get _label => SpeedScale.label(widget.speed);

  void _open([Offset? finger]) {
    final set = widget.onSet;
    final box = context.findRenderObject() as RenderBox?;
    if (set == null || box == null || !box.hasSize) return;
    _slider = SpeedSlider.show(
      context,
      anchor: MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size),
      speed: widget.speed,
      onChanged: set,
      finger: finger,
    );
  }

  @override
  void dispose() {
    // The page went (Back): the slider goes with it.
    if (_slider?.isOpen ?? false) _slider!.dismiss();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final slider = widget.onSet != null;
    Widget chip = HoloPressable(
      onTap: widget.onTap,
      semanticLabel: 'Playback speed $_label. Tap to change',
      focusRadius: HoloRadius.pill,
      child: Container(
        constraints: const BoxConstraints(minWidth: 56, minHeight: HoloSpace.touchTargetMin),
        padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3),
        decoration: BoxDecoration(
          color: holo.background,
          borderRadius: BorderRadius.circular(HoloRadius.pill),
        ),
        alignment: Alignment.center,
        child: Text(_label, style: HoloType.tabular(holo.textStyles.chip.copyWith(fontWeight: FontWeight.w600))),
      ),
    );
    if (!slider) return chip;
    chip = RawGestureDetector(
      gestures: <Type, GestureRecognizerFactory>{
        LongPressGestureRecognizer: GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
          () => LongPressGestureRecognizer(duration: SpeedSliderSpec.holdDelay, debugOwner: this),
          (r) {
            r.onLongPressStart = (d) => _open(d.globalPosition);
            r.onLongPressMoveUpdate = (d) => _slider?.slideBy(d.offsetFromOrigin.dy);
            r.onLongPressEnd = (_) => _slider?.release();
          },
        ),
      },
      child: chip,
    );
    // A screen reader's long press opens it to stay (no idle close): the
    // slider inside steps to the next speed.
    return Semantics(
      container: true,
      button: true,
      label: 'Playback speed $_label',
      hint: 'Tap to change. Press and hold for a speed slider',
      onTap: widget.onTap,
      onLongPress: _open,
      excludeSemantics: true,
      child: chip,
    );
  }
}

/// Flat full-width mini-player bar under the top bar once the card has
/// scrolled away: play 44 · "0:00 / 47:12" · ⌄ "Show
/// full player", a 1 px line and a 2 px gradient progress along the bottom.
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key, required this.player, required this.onExpand});

  final RecordingPlayer player;
  final VoidCallback onExpand;

  static const double height = 52;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: player,
        builder: (context, _) => MiniPlayerBar(
          playing: player.playing,
          position: player.position,
          duration: player.duration,
          onToggle: () => togglePlayback(context, player.toggle),
          onExpand: onExpand,
        ),
      );
}

/// What [MiniPlayer] draws, from plain values (the Help demos, D26, drive it
/// from their clock).
class MiniPlayerBar extends StatelessWidget {
  const MiniPlayerBar({
    super.key,
    required this.playing,
    required this.position,
    required this.duration,
    required this.onToggle,
    required this.onExpand,
  });

  final bool playing;
  final ValueListenable<Duration> position;
  final Duration duration;
  final VoidCallback onToggle;
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    // Wide screens: the bar's ground runs to the screen edges.
    return HoloBleed(
      background: DecoratedBox(
        decoration: BoxDecoration(
          color: holo.background,
          border: Border(bottom: BorderSide(color: holo.line)),
          boxShadow: [
            BoxShadow(
              color: HoloShared.black.withValues(alpha: .35),
              offset: const Offset(0, 6),
              blurRadius: 12,
              spreadRadius: -10,
            ),
          ],
        ),
      ),
      child: SizedBox(
        height: MiniPlayer.height,
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(HoloSpace.s2, 0, HoloSpace.s3, 4),
              child: Row(
                children: [
                  PlayButton(playing: playing, onTap: onToggle, size: 44, iconSize: 20, glow: false),
                  const SizedBox(width: HoloSpace.s2),
                  Expanded(
                    child: ValueListenableBuilder<Duration>(
                      valueListenable: position,
                      // Times are never cut off (Q3 #17): at a large
                      // text size "0:00 / 10:24:37" scales to fit instead.
                      builder: (context, pos, _) => FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '${TranscriptContext.timestamp(pos.inMilliseconds)} / ${DurationFormat.length(duration)}',
                          style: HoloType.tabular(t.secondary.copyWith(color: holo.textMuted)),
                          maxLines: 1,
                          softWrap: false,
                        ),
                      ),
                    ),
                  ),
                  HoloPressable(
                    onTap: onExpand,
                    semanticLabel: 'Show full player',
                    focusRadius: 22,
                    child: SizedBox(
                      width: HoloSpace.touchTargetMin,
                      height: HoloSpace.touchTargetMin,
                      child: Center(child: HoloIcon(HoloIcons.chevDown, size: 20, color: holo.textSubtle)),
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 2,
              child: ValueListenableBuilder<Duration>(
                valueListenable: position,
                builder: (context, pos, _) {
                  final total = duration.inMilliseconds;
                  final f = total > 0 ? (pos.inMilliseconds / total).clamp(0.0, 1.0) : 0.0;
                  return Align(
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: f,
                      child: DecoratedBox(decoration: BoxDecoration(gradient: holo.accentGradient)),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
