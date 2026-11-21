// The recording's cost sheet, "Cost for this recording" (D1): moved out of
// recording_trays.dart, which re-exports it.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/holo_routes.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/morphing_tray.dart';
import '../providers/recording_page_providers.dart';
import 'transcript_states.dart';

/// "Details and cost" from anywhere that only has a recording id (Home row
/// overlay, ⋮ on other screens). Reads the per-operation totals, then opens
/// [showCostTray]. Close the overlay first; `origin` is the row's context.
Future<void> showRecordingDetailsTray(
  BuildContext context,
  WidgetRef ref, {
  required String recordingId,
  BuildContext? origin,
}) async {
  final byOperation = await ref.read(recordingCostProvider(recordingId).future);
  final unknown = await ref.read(recordingUnknownCostProvider(recordingId).future);
  if (!context.mounted) return;
  return showCostTray(
    context,
    byOperation: byOperation,
    unknown: unknown,
    origin: origin != null && origin.mounted ? origin : null,
  );
}

/// "$0.39 spent" chip → cost by operation (D1 `getCostTotalsByOperation`).
/// All four rows always show (zero reads "$0.00").
Future<void> showCostTray(
  BuildContext context, {
  required Map<String, double> byOperation,
  Set<String> unknown = const {},
  BuildContext? origin,
}) {
  return MorphingTray.show<void>(
    context,
    origin: origin,
    step: TrayStep(
      title: 'Cost for this recording',
      builder: (ctx) => CostBreakdown(
        byOperation: byOperation,
        unknown: unknown,
        onSeeAll: () {
          MorphingTray.of(ctx).close();
          context.push(HoloRoutes.usage);
        },
      ),
    ),
  );
}

/// The cost tray's body: the four jobs (zero reads "$0.00"), the Total,
/// the footnote and "See all API usage". Public for the Help demo (D26).
class CostBreakdown extends StatelessWidget {
  const CostBreakdown({super.key, required this.byOperation, required this.onSeeAll, this.unknown = const {}});

  final Map<String, double> byOperation;
  final VoidCallback onSeeAll;

  /// Jobs that ran on a model without a price: "Cost unknown" / "+ unknown".
  final Set<String> unknown;

  static String _amount(double v, bool unknown) =>
      !unknown ? ApiPricing.formatCost(v) : v > 0 ? '${ApiPricing.formatCost(v)} + unknown' : ApiPricing.costUnknownLabel;

  static const _order = [
    ('transcription', 'Transcription'),
    ('summary', 'Summary'),
    ('chat', 'Chat'),
    ('tagging', 'Tagging'),
  ];

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    final total = byOperation.values.fold(0.0, (a, b) => a + b);
    Widget row(String label, double v, {bool strong = false, bool unknown = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: HoloSpace.s2),
          child: Row(
            children: [
              Expanded(child: Text(label, style: strong ? t.rowTitle : t.body)),
              Text(
                _amount(v, unknown),
                style: HoloType.tabular(strong ? t.rowTitle : t.body.copyWith(color: holo.textMuted)),
              ),
            ],
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(HoloSpace.s5, 0, HoloSpace.s5, HoloSpace.s4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (key, label) in _order) row(label, byOperation[key] ?? 0, unknown: unknown.contains(key)),
          Divider(color: holo.line, height: HoloSpace.s4),
          row('Total', total, strong: true, unknown: unknown.isNotEmpty),
          const SizedBox(height: HoloSpace.s2),
          Text('Charged by each provider to your own key.', style: t.caption),
          const SizedBox(height: HoloSpace.s3),
          Align(
            alignment: Alignment.centerLeft,
            // Shrinks a little at the largest text on a narrow phone
            // instead of overflowing.
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: HoloTextButton(label: 'See all API usage', icon: HoloIcons.chart, onTap: onSeeAll),
            ),
          ),
        ],
      ),
    );
  }
}

