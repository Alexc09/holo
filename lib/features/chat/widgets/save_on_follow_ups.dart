// "Save on follow-up questions": the Chat model menu's footer when the chat's
// model is a Claude one (Anthropic or Bedrock prompt caching, E10). One
// app-wide switch for the recording chat and Ask across recordings.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/glass_switch.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../settings/providers/settings_provider.dart';
import '../../settings/widgets/holo_dialog.dart';
import '../../settings/widgets/settings_kit.dart' show HoloButton;

const saveOnFollowUpsLabel = 'Save on follow-up questions';
const saveOnFollowUpsHelp = 'The first question costs a bit more; questions within 5 minutes cost much less.';
const saveOnFollowUpsLink = 'How it works';

/// "5%" for 0.05, "2.5%" for 0.025: a cache read's share of the input price.
String cacheSharePercent(double share) {
  final p = share * 100;
  final whole = p.roundToDouble();
  return (p - whole).abs() < 0.05 ? '${whole.toInt()}%' : '${p.toStringAsFixed(1)}%';
}

/// The "How it works" points for [modelId]; the follow-up price is that
/// model's cache-read share (Fable 5.2 2.5%, Opus 5.5 and Sonnet 5.5 5%,
/// Haiku 5.5 10%).
List<String> saveOnFollowUpsPoints(String modelId) {
  final share = ApiPricing.cacheReadShare(modelId) ?? 0.1;
  return [
    'The first question costs about 25% more for the transcript part, to store it for 5 minutes.',
    'Each question within 5 minutes of the last costs about ${cacheSharePercent(share)} of the normal price for '
        'that part, and starts the 5 minutes again.',
    'Very short transcripts aren’t stored, so they cost the normal price.',
    'Your question and the answer always cost the normal price.',
  ];
}

Future<void> showSaveOnFollowUpsInfo(BuildContext context, String modelId) => showHoloDialog<void>(
      context,
      builder: (ctx) {
        final h = ctx.holo;
        return HoloDialogPanel(
          icon: HoloIcons.clock,
          title: saveOnFollowUpsLabel,
          message: 'Claude keeps the transcript ready, so a follow-up question doesn’t pay full price to send it again.',
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final p in saveOnFollowUpsPoints(modelId))
                Padding(
                  padding: const EdgeInsets.only(top: HoloSpace.s2),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ExcludeSemantics(child: Text('•  ', style: h.textStyles.secondary.copyWith(color: h.textMuted))),
                      Expanded(child: Text(p, style: h.textStyles.secondary.copyWith(color: h.textMuted))),
                    ],
                  ),
                ),
            ],
          ),
          actions: [HoloButton(label: 'Got it', autofocus: true, onTap: () => Navigator.of(ctx).pop())],
        );
      },
    );

/// The footer: a hairline, the switch row (the whole row toggles; 48 dp+),
/// its line, and "How it works". Reads and saves `saveOnFollowUps`.
class SaveOnFollowUpsFooter extends ConsumerWidget {
  const SaveOnFollowUpsFooter({super.key, required this.modelId});

  /// The chat's model (a Claude one), for the "How it works" figures.
  final String modelId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = context.holo;
    final type = h.textStyles;
    final on = ref.watch(settingsProvider).valueOrNull?.saveOnFollowUps ?? true;
    void set(bool v) => ref.read(settingsProvider.notifier).setSaveOnFollowUps(v);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(height: 1, margin: const EdgeInsets.symmetric(horizontal: 20), color: h.line),
        MergeSemantics(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => set(!on),
            child: Padding(
              // Lines up with the rows' text (8 dp list inset + their 8 dp).
              padding: const EdgeInsetsDirectional.fromSTEB(20, 8, 20, 0),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(saveOnFollowUpsLabel,
                              style: type.rowTitle.copyWith(height: 1.3, fontWeight: FontWeight.w500)),
                          const SizedBox(height: 2),
                          Text(saveOnFollowUpsHelp,
                              style: type.caption.copyWith(fontWeight: FontWeight.w400, height: 1.3, color: h.textMuted)),
                        ],
                      ),
                    ),
                    const SizedBox(width: HoloSpace.s3),
                    GlassSwitch(value: on, onChanged: set, semanticLabel: saveOnFollowUpsLabel),
                  ],
                ),
              ),
            ),
          ),
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(8, 0, 8, 8),
            child: HoloPressable(
              onTap: () => showSaveOnFollowUpsInfo(context, modelId),
              semanticLabel: saveOnFollowUpsLink,
              focusRadius: HoloRadius.pill,
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3),
                alignment: AlignmentDirectional.centerStart,
                child: Text(saveOnFollowUpsLink,
                    style: type.secondary.copyWith(fontWeight: FontWeight.w600, height: 1.2, color: h.accentInk)),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
