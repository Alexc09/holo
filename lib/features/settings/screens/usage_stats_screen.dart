// API usage: leads with time. A card for the
// chosen period ("This week" / "Last 30 days" / "All time") shows time
// recorded, then API cost and recordings, then labelled bars of recorded
// time; quiet period tabs (7 days / 30 days / All time) under it, a By
// provider / By task bar chart and the recent requests, each linked to its
// recording ("Deleted recording" once it's gone: costs stay, D-S6).
//
// Motion: the bars grow in (300 ms ease-out, none with reduced motion); the
// period tab indicator moves and the panel fades in over 120 ms.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/config/api_provider.dart';
import '../../../core/database/app_database.dart';
import '../../../core/motion/motion.dart';
import '../../../core/router/holo_routes.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/constants.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/holo_logo.dart';
import '../../../core/widgets/quiet_tabs.dart';
import '../../../core/widgets/segmented_control.dart';
import '../../../core/widgets/skeleton.dart';
import '../../home/providers/recordings_provider.dart';
import '../providers/custom_models_provider.dart';
import '../widgets/settings_kit.dart';
import '../widgets/usage_charts.dart';

const _periods = [UsagePeriod.days7, UsagePeriod.days30, UsagePeriod.all];
const _periodLabels = ['7 days', '30 days', 'All time'];

/// How many requests the period has (the dashboard's `recent` list stops
/// at 50) and when the oldest was; zero means the page shows its "No API
/// usage yet" state.
final _requestsProvider = FutureProvider.autoDispose.family<({int count, DateTime? oldest}), UsagePeriod>((
  ref,
  period,
) async {
  final w = usageWindow(period, ref.watch(clockProvider)());
  final logs = await ref.watch(databaseProvider).getUsageLogsBetween(w.from, w.to);
  DateTime? oldest;
  for (final l in logs) {
    if (oldest == null || l.createdAt.isBefore(oldest)) oldest = l.createdAt;
  }
  return (count: logs.length, oldest: oldest);
});

/// The design's request line under the card: "Last 7 days · 12 requests",
/// "All time, since Sep 30 · 51 requests". Empty with no requests (the
/// panel's empty state says it).
String requestsCaption(UsagePeriod period, int count, DateTime? oldest) {
  if (count == 0) return '';
  final head = switch (period) {
    UsagePeriod.days7 => 'Last 7 days',
    UsagePeriod.days30 => 'Last 30 days',
    UsagePeriod.all => oldest == null ? 'All time' : 'All time, since ${holoDay(oldest)}',
  };
  return '$head · ${plural(count, 'request')}';
}

/// "Transcription" / "Summary" / "Chat" / "Tagging" / "Speaker matching".
String operationLabel(String op) => switch (op) {
  'transcription' => 'Transcription',
  'summary' => 'Summary',
  'chat' => 'Chat',
  'tagging' => 'Tagging',
  'speaker_link' => 'Speaker matching',
  _ => op.isEmpty ? 'Request' : '${op[0].toUpperCase()}${op.substring(1)}',
};

/// "OpenAI" / "Google Gemini" / "OpenRouter" / "AWS Bedrock" / "Meta".
String providerLabel(String provider) => ApiProvider.fromId(provider)?.longLabel ?? provider;

/// "Nov 1 – 7" / "Oct 30 – Nov 5" for the 7 days [from] … [lastDay].
String weekRange(DateTime from, DateTime lastDay) {
  final m = DateFormat('MMM', 'en_US');
  return from.month == lastDay.month
      ? '${m.format(from)} ${from.day} – ${lastDay.day}'
      : '${m.format(from)} ${from.day} – ${m.format(lastDay)} ${lastDay.day}';
}

enum _Breakdown { provider, task }

class UsageStatsScreen extends ConsumerStatefulWidget {
  const UsageStatsScreen({super.key});

  @override
  ConsumerState<UsageStatsScreen> createState() => _UsageStatsScreenState();
}

class _UsageStatsScreenState extends ConsumerState<UsageStatsScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: _periods.length, vsync: this);
  _Breakdown _breakdown = _Breakdown.provider;
  UsageDashboard? _last;
  RecordedTime? _lastRecorded;

  UsagePeriod get _period => _periods[_tabs.index];

  @override
  void initState() {
    super.initState();
    _tabs.addListener(_onTab);
    // Not a stream: fetch fresh numbers on every visit (old ones stay up
    // while the new ones load).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.invalidate(usageDashboardProvider);
    });
  }

  void _onTab() {
    if (_tabs.indexIsChanging) return;
    HoloHaptics.selection();
    setState(() {});
  }

  @override
  void dispose() {
    _tabs.removeListener(_onTab);
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(usageDashboardProvider(_period));
    final d = async.valueOrNull ?? _last;
    if (async.hasValue) _last = async.value;
    final requests = ref.watch(_requestsProvider(_period)).valueOrNull;
    final recordedAsync = ref.watch(recordedTimeProvider(_period));
    final recorded = recordedAsync.valueOrNull ?? _lastRecorded;
    if (recordedAsync.hasValue) _lastRecorded = recordedAsync.value;

    if (d == null || recorded == null) {
      return SettingsScaffold(
        barTitle: '',
        title: 'API usage',
        children: [
          SkeletonGroup(
            semanticLabel: 'Loading usage',
            children: const [SkeletonBox(height: 220), SkeletonLine.heading(), SkeletonBox(height: 160)],
          ),
        ],
      );
    }

    final count = requests?.count ?? d.recent.length;
    final caption = requests == null ? '' : requestsCaption(_period, requests.count, requests.oldest);
    // Free requests are rare, so a zero all-time cost means "never used".
    final everUsed = d.allTimeCost > 0 || (_period == UsagePeriod.all && count > 0);

    return SettingsScaffold(
      barTitle: '',
      title: 'API usage',
      padded: false,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(HoloSpace.s5, 0, HoloSpace.s5, HoloSpace.s2),
          child: RecordedTimeCard(data: recorded),
        ),
        if (caption.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(HoloSpace.s5, 0, HoloSpace.s5, HoloSpace.s3),
            child: Semantics(
              liveRegion: true,
              child: Text(
                caption,
                style: context.holo.textStyles.caption.copyWith(
                  fontWeight: FontWeight.w400,
                  fontFeatures: HoloFonts.tabular,
                ),
              ),
            ),
          ),
        QuietTabs.compact(controller: _tabs, labels: _periodLabels, semanticLabel: 'Time period'),
        Padding(
          padding: const EdgeInsets.fromLTRB(HoloSpace.s5, 0, HoloSpace.s5, HoloSpace.s8),
          child: AnimatedSwitcher(
            duration: HoloMotion.tabFade,
            switchInCurve: HoloMotion.out,
            switchOutCurve: HoloMotion.out,
            transitionBuilder: (child, a) => FadeTransition(opacity: a, child: child),
            layoutBuilder: (current, previous) =>
                Stack(alignment: Alignment.topCenter, children: [current ?? const SizedBox.shrink()]),
            child: KeyedSubtree(
              key: ValueKey(_period),
              child: count == 0 && d.recent.isEmpty
                  ? _UsageZero(none: !everUsed, periodLabel: _periodLabels[_tabs.index])
                  : _UsagePanel(
                      dashboard: d,
                      breakdown: _breakdown,
                      onBreakdown: (b) => setState(() => _breakdown = b),
                    ),
            ),
          ),
        ),
      ],
    );
  }
}

class _UsagePanel extends ConsumerWidget {
  const _UsagePanel({required this.dashboard, required this.breakdown, required this.onBreakdown});
  final UsageDashboard dashboard;
  final _Breakdown breakdown;
  final ValueChanged<_Breakdown> onBreakdown;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = dashboard;
    // Transcription models too, so a Muse row reads "Muse Voice Transcribe",
    // and Claude fallback models, so a rescued request reads "Claude Opus 4.8".
    final models = [
      ...ref.watch(allModelsProvider),
      ...AppConstants.transcriptionModels,
      ...AppConstants.anthropicFallbackModels,
    ];
    final rows = breakdown == _Breakdown.provider
        ? [for (final p in ApiProvider.values) (label: p.longLabel, value: d.byProvider[p.id] ?? 0)]
        : [
            for (final k in const ['transcription', 'summary', 'chat', 'tagging', 'speaker_link'])
              (label: operationLabel(k), value: d.byOperation[k] ?? 0),
          ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsPanel(
          bottom: HoloSpace.s6,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: SegmentedControl<_Breakdown>(
                  semanticLabel: 'Break down by',
                  value: breakdown,
                  onChanged: onBreakdown,
                  segments: const [
                    Segment(value: _Breakdown.provider, label: 'By provider'),
                    Segment(value: _Breakdown.task, label: 'By task'),
                  ],
                ),
              ),
              const SizedBox(height: HoloSpace.s4),
              UsageBars(
                rows: rows,
                semanticLabel: breakdown == _Breakdown.provider ? 'Spend by provider' : 'Spend by task',
              ),
            ],
          ),
        ),
        const GroupLabel('Recent activity'),
        for (final a in d.recent) ActivityRow(activity: a, models: models),
      ],
    );
  }
}

/// `.act-row`: 40 px round icon · "Summary · model" · recording link (or
/// "Deleted recording") · "when · provider" · cost.
class ActivityRow extends StatelessWidget {
  const ActivityRow({super.key, required this.activity, required this.models});
  final UsageActivity activity;
  final List<AIModel> models;

  /// Makes [body] one link to the recording (title, id), or leaves it.
  static Widget _linkTo(BuildContext context, (String, String)? link, Widget body) {
    if (link == null) return body;
    final (title, id) = link;
    return Stack(
      children: [
        body,
        Positioned.fill(
          child: Semantics(
            link: true,
            label: title,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => context.push(HoloRoutes.transcript(id)),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final log = activity.log;
    final model = models.where((m) => m.id == log.model).firstOrNull?.displayName ?? log.model;
    final small = h.textStyles.caption.copyWith(fontWeight: FontWeight.w400);
    final icon = switch (log.operationType) {
      'transcription' => HoloIcon(HoloIcons.waveform, size: 20, color: h.textMuted),
      'summary' => const HoloLogo(size: 20, gradient: true),
      'chat' => HoloIcon(HoloIcons.chat, size: 20, color: h.textMuted),
      'tagging' => HoloIcon(HoloIcons.tag, size: 20, color: h.textMuted),
      'speaker_link' => HoloIcon(HoloIcons.users, size: 20, color: h.textMuted),
      _ => HoloIcon(HoloIcons.info, size: 20, color: h.textMuted),
    };
    final title = activity.recordingTitle;
    final recId = log.recordingId;
    final stacked = largeText(context);
    final amount = Text(
      holoMoney(log.costUsd),
      style: h.textStyles.secondary.copyWith(
        color: h.text,
        fontWeight: FontWeight.w600,
        fontFeatures: HoloFonts.tabular,
      ),
    );

    return Padding(
      padding: const EdgeInsets.all(HoloSpace.s3),
      child: Row(
        children: [
          ExcludeSemantics(
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: h.surface, shape: BoxShape.circle),
              alignment: Alignment.center,
              child: icon,
            ),
          ),
          const SizedBox(width: HoloSpace.s3),
          Expanded(
            child: _linkTo(
              context,
              title != null && recId != null ? (title, recId) : null,
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${operationLabel(log.operationType)} · $model',
                    style: h.textStyles.secondary.copyWith(color: h.text, fontWeight: FontWeight.w500),
                  ),
                  if (title != null && recId != null)
                    // `.act-rec`: a 24 px line in the flow (min-height 44 with
                    // −10 margins); the tap target is the whole text column.
                    ExcludeSemantics(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: small.copyWith(
                            color: h.accentText,
                            height: 1.5,
                            decoration: TextDecoration.underline,
                            decorationColor: h.accentText,
                          ),
                        ),
                      ),
                    )
                  else if (activity.recordingDeleted)
                    Text('Deleted recording', style: small),
                  Text('${holoWhen(log.createdAt)} · ${providerLabel(log.provider)}', style: small),
                  if (stacked) amount,
                ],
              ),
            ),
          ),
          if (!stacked) ...[const SizedBox(width: HoloSpace.s3), amount],
        ],
      ),
    );
  }
}

/// CSS `ch`: the advance of "0" in [style], at the reader's text scale.
double _chWidth(BuildContext context, TextStyle style) {
  final tp = TextPainter(
    text: TextSpan(text: '0', style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  final w = tp.width;
  tp.dispose();
  return w;
}

class _UsageZero extends StatelessWidget {
  const _UsageZero({required this.none, required this.periodLabel});
  final bool none;
  final String periodLabel;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return Padding(
      padding: const EdgeInsets.only(top: HoloSpace.s2, bottom: HoloSpace.s6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _FaintTiles.zero(),
          const SizedBox(height: HoloSpace.s3 + HoloSpace.s2),
          Text(none ? 'No API usage yet' : 'Nothing in the last $periodLabel', style: h.textStyles.barTitle),
          const SizedBox(height: HoloSpace.s2),
          ConstrainedBox(
            // max-width: 34ch, measured with this text style's "0".
            constraints: BoxConstraints(maxWidth: 34 * _chWidth(context, h.textStyles.secondary)),
            child: Text(
              none
                  ? 'Costs appear here after your first transcription, summary or chat. '
                        'Each request shows its model and price.'
                  : 'Pick a longer period to see earlier requests.',
              style: h.textStyles.secondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _FaintTiles extends StatelessWidget {
  const _FaintTiles({required this.aspectRatio, required this.radius});

  /// `.recap.is-empty .gh-tile` (2, r12) / `.usage-zero .gh-tile` (1.3, r16).
  const _FaintTiles.recap() : this(aspectRatio: 2, radius: HoloRadius.control);
  const _FaintTiles.zero() : this(aspectRatio: 1.3, radius: HoloRadius.panel);

  final double aspectRatio;
  final double radius;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Row(
      children: [
        for (var i = 0; i < 3; i++) ...[
          if (i > 0) const SizedBox(width: HoloSpace.s2),
          Expanded(
            child: AspectRatio(
              aspectRatio: aspectRatio,
              child: SkeletonBox(tone: SkeletonTone.faint, borderRadius: BorderRadius.all(Radius.circular(radius))),
            ),
          ),
        ],
      ],
    ),
  );
}

/// Recorded time for one period: the card's numbers and bars all come from
/// the same calendar window (today and the 6 / 29 days before, or all time).
typedef RecordedTime = ({
  UsagePeriod period,
  Duration total,
  int recordings,
  double cost,
  DateTime from,
  DateTime today,
  TimeBucketSize size,
  List<TimeBucket> buckets,
  /// Up to 3 (tag, recordings) pairs for the period, most used first.
  List<(String, int)> topTags,
});

final recordedTimeProvider = FutureProvider.autoDispose.family<RecordedTime, UsagePeriod>((ref, period) async {
  final db = ref.watch(databaseProvider);
  // Same calendar window as usageDashboardProvider (D1's usageWindow).
  final w = usageWindow(period, ref.watch(clockProvider)());
  final today = w.today;
  final from = w.from;
  final end = w.to ?? DateTime(today.year, today.month, today.day + 1);
  final days = switch (period) {
    UsagePeriod.days7 => 7,
    UsagePeriod.days30 => 30,
    UsagePeriod.all => null,
  };
  final recs = await db.getRecordingsBetween(from ?? DateTime(1970), end);
  final cost = await db.getTotalCost(from: from, to: from == null ? null : end);
  final pairs = [for (final r in recs) (r.createdAt, Duration(milliseconds: r.durationMs))];
  final b = bucketRecorded(pairs, days: days, today: today);
  final tagCounts = recs.isEmpty
      ? const <String, int>{}
      : await db.getTagCountsForRecordings({for (final r in recs) r.id});
  final tags = tagCounts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  return (
    period: period,
    total: pairs.fold(Duration.zero, (s, p) => s + p.$2),
    recordings: recs.length,
    cost: cost,
    // All time: the first recording's day (the bars may start on that
    // week's Monday or that month's 1st).
    from:
        from ??
        (recs.isEmpty ? today : DateTime(recs.last.createdAt.year, recs.last.createdAt.month, recs.last.createdAt.day)),
    today: today,
    size: b.size,
    buckets: b.buckets,
    topTags: [for (final e in tags.take(3)) (e.key, e.value)],
  );
});

/// Leads with time: "This week · Nov 1 – 7", "4 h 12 min recorded", "$3.20
/// API cost · 12 recordings", then the labelled bars. Follows the period tabs.
class RecordedTimeCard extends StatelessWidget {
  const RecordedTimeCard({super.key, required this.data});
  final RecordedTime data;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final g = h.palette.gradientAccent;
    final a1 = g.first, a2 = g.length > 1 ? g[1] : g.first;
    final d = data;
    final period = d.period;
    final title = switch (period) {
      UsagePeriod.days7 => 'This week',
      UsagePeriod.days30 => 'Last 30 days',
      UsagePeriod.all => 'All time',
    };
    final range = period == UsagePeriod.all
        ? (d.recordings == 0 ? '' : 'since ${holoDay(d.from)}')
        : weekRange(d.from, d.today);

    // Title left, range right; the range drops under the title when both
    // don't fit (large text, "Oct 9 – Nov 7").
    final head = Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.end,
      spacing: HoloSpace.s3,
      runSpacing: 2,
      children: [
        Semantics(header: true, child: Text(title, style: h.textStyles.barTitle.copyWith(letterSpacing: -0.18))),
        if (range.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text(
              range,
              style: h.textStyles.caption.copyWith(fontWeight: FontWeight.w600, fontFeatures: HoloFonts.tabular),
            ),
          ),
      ],
    );

    final List<Widget> body;
    if (d.recordings == 0 && d.cost <= 0) {
      body = [
        const _FaintTiles.recap(),
        Semantics(
          liveRegion: true,
          child: Text(switch (period) {
            UsagePeriod.days7 => 'Nothing recorded this week. Time recorded and API cost will show up here.',
            UsagePeriod.days30 => 'Nothing recorded in the last 30 days.',
            UsagePeriod.all => 'Nothing recorded yet. Time recorded and API cost will show up here.',
          }, style: h.textStyles.secondary),
        ),
      ];
    } else {
      final width = MediaQuery.sizeOf(context).width;
      final heroSize = (width * 0.12).clamp(40.0, 52.0);
      body = [
        MergeSemantics(
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.end,
            spacing: HoloSpace.s2,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  formatRecorded(d.total),
                  maxLines: 1,
                  style: TextStyle(
                    fontFamily: HoloFonts.display,
                    fontSize: heroSize,
                    fontWeight: FontWeight.w600,
                    height: 1.1,
                    letterSpacing: -0.02 * heroSize,
                    color: h.text,
                    fontFeatures: HoloFonts.tabular,
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.only(bottom: heroSize * .14),
                child: Text('recorded', style: h.textStyles.secondary),
              ),
            ],
          ),
        ),
        Transform.translate(
          offset: const Offset(0, -HoloSpace.s2),
          child: Semantics(
            liveRegion: true,
            child: Text(
              '${holoMoney(d.cost)} API cost · ${plural(d.recordings, 'recording')}',
              style: h.textStyles.secondary.copyWith(fontFeatures: HoloFonts.tabular),
            ),
          ),
        ),
        Text(
          recordedChartLabel(d.size),
          style: h.textStyles.caption.copyWith(fontWeight: FontWeight.w600, color: h.textMuted),
        ),
        RecordedChart(key: ValueKey(period), size: d.size, buckets: d.buckets, today: d.today),
        if (d.topTags.isNotEmpty) _TopTags(tags: d.topTags),
      ];
    }

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: h.surface, borderRadius: BorderRadius.circular(HoloRadius.panel)),
      child: Stack(
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment.topRight,
                  radius: 1.2,
                  colors: [a2.withValues(alpha: .16), a2.withValues(alpha: 0)],
                  stops: const [0, .6],
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment.bottomLeft,
                  radius: .9,
                  colors: [a1.withValues(alpha: .12), a1.withValues(alpha: 0)],
                  stops: const [0, .6],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(HoloSpace.s4, HoloSpace.s4, HoloSpace.s4, HoloSpace.s3),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                head,
                for (final w in body) ...[const SizedBox(height: HoloSpace.s3), w],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// `.rc-tags`: a hairline, "Top tags", then up to 3 quiet chips with counts.
class _TopTags extends StatelessWidget {
  const _TopTags({required this.tags});
  final List<(String, int)> tags;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final small = h.textStyles.caption;
    return Container(
      padding: const EdgeInsets.only(top: HoloSpace.s3),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: h.line))),
      // The label, then the chips in their own Wrap: a wrapped chip lines up
      // under the first chip, not under "Top tags" (Q2 #18).
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            // Centred on the first row of chips (18 px line in a 24 px chip).
            padding: const EdgeInsetsDirectional.only(top: 3, end: HoloSpace.s2 + 2),
            child: Text('Top tags', style: small.copyWith(fontWeight: FontWeight.w600, color: h.textSubtle)),
          ),
          Expanded(
            child: Wrap(
              spacing: HoloSpace.s2,
              runSpacing: HoloSpace.s2,
              children: [
                for (final (tag, n) in tags)
                  Semantics(
                    container: true,
                    label: '$tag, ${plural(n, 'recording')}',
                    child: ExcludeSemantics(
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 22),
                        padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3, vertical: 2),
                        // The card is `surface` too: a raised fill and a
                        // hairline keep the pill visible in every theme.
                        decoration: BoxDecoration(
                          color: h.raised,
                          border: Border.all(color: h.line),
                          borderRadius: BorderRadius.circular(HoloRadius.pill),
                        ),
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(text: tag),
                              const TextSpan(text: '  '),
                              TextSpan(
                                text: '$n',
                                style: TextStyle(
                                  color: h.textSubtle,
                                  fontWeight: FontWeight.w600,
                                  fontFeatures: HoloFonts.tabular,
                                ),
                              ),
                            ],
                          ),
                          style: small.copyWith(fontWeight: FontWeight.w500, color: h.textMuted),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
