part of 'summary_tab.dart';

// The Summary tab's state cards, moved out of summary_tab.dart as they
// were: the gist card with Generate summary, the summary being written
// (Writing your summary · 0:12), the failed summary and the shared AI card.

class _GistCard extends StatelessWidget {
  const _GistCard({super.key, required this.onGenerate});
  final VoidCallback onGenerate;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _AiCard(
          icon: const HoloLogo(gradient: true, size: 24),
          title: 'The gist of this recording',
          body: 'An overview, key points, decisions and action items, using each speaker’s name. '
              'You choose the model and see the estimated cost first.',
          action: HoloPrimaryButton(
            label: 'Generate summary',
            leading: HoloLogoLeading(color: holo.onGradient),
            onTap: onGenerate,
          ),
        ),
        // Under the card: a short heading, then
        // dot-marked lines (widths are % of the whole row), 24 below the card.
        const SizedBox(height: HoloSpace.s6),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4),
          child: LayoutBuilder(
            builder: (context, c) => SkeletonGroup(
              fadeOut: true,
              semanticLabel: null,
              gap: HoloSpace.s3,
              children: [
                const Padding(
                  padding: EdgeInsets.only(bottom: HoloSpace.s1),
                  child: SkeletonLine.heading(widthFactor: .38),
                ),
                for (final w in const [.66, .90, .74, .58, .86, .82, .66])
                  Row(
                    children: [
                      const SkeletonCircle(size: 6, tone: SkeletonTone.base),
                      const SizedBox(width: HoloSpace.s3),
                      Flexible(child: SkeletonLine(width: c.maxWidth * w)),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// "Writing your summary · 0:12": the Generate button has become the progress.
class _WorkingCard extends StatefulWidget {
  const _WorkingCard({
    super.key,
    required this.rewriting,
    required this.modelLabel,
    required this.presetLabel,
    required this.stopwatch,
  });
  final bool rewriting;
  final String modelLabel;
  final String presetLabel;
  final Stopwatch? stopwatch;

  @override
  State<_WorkingCard> createState() => _WorkingCardState();
}

class _WorkingCardState extends State<_WorkingCard> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final elapsed = widget.stopwatch?.elapsed;
    final label = elapsed == null
        ? 'Writing your summary…'
        : 'Writing your summary · ${DurationFormat.timer(elapsed)}';
    return Semantics(
      liveRegion: true,
      child: _AiCard(
        icon: const HoloLogo(gradient: true, size: 24),
        title: widget.rewriting ? 'Rewriting your summary' : 'The gist of this recording',
        body: '${widget.modelLabel} · ${widget.presetLabel}. It keeps going if you leave this page.',
        action: HoloPrimaryButton(
          label: label,
          leading: HoloLogoLeading(color: holo.onGradient, thinking: true),
          onTap: null,
          enabled: true,
        ),
      ),
    );
  }
}

class _FailedCard extends StatelessWidget {
  const _FailedCard({super.key, required this.reason, required this.model, required this.at, required this.onRetry});
  final String reason;
  final String model;
  final DateTime? at;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    // Design: the reason in bold, then the date; the model is not repeated.
    final base = failureReasonBase(summaryFailureText(reason));
    final line = failureReasonLine(base, at == null ? null : formatDay(at!, withTime: false));
    return _AiCard(
      danger: true,
      icon: HoloIcon(HoloIcons.alert, size: 22, color: holo.danger),
      title: 'The summary didn’t finish',
      bodySpan: TextSpan(
        style: t.secondary,
        children: [
          TextSpan(text: base, style: t.secondary.copyWith(color: holo.text, fontWeight: FontWeight.w600)),
          // " · date." or "." (none after a reason ending in ? or !).
          TextSpan(text: '${line.substring(base.length)} Your transcript is safe. Try again, or pick another model.'),
        ],
      ),
      action: HoloPrimaryButton(label: 'Retry', icon: HoloIcons.refresh, onTap: onRetry),
    );
  }
}

/// Left-aligned card (pad 20, r16, surface + soft
/// shadow), bare 28 px gradient mark, 18/27 title, 14/21 body, button left.
class _AiCard extends StatelessWidget {
  const _AiCard({
    required this.icon,
    required this.title,
    this.body,
    this.bodySpan,
    required this.action,
    this.danger = false,
  });
  final Widget icon;
  final String title;
  final String? body;
  final TextSpan? bodySpan;
  final Widget action;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(HoloSpace.s5),
      decoration: BoxDecoration(
        color: danger ? Color.alphaBlend(holo.danger.withValues(alpha: .07), holo.surface) : holo.surface,
        borderRadius: BorderRadius.circular(HoloRadius.panel),
        boxShadow: danger
            ? null
            : [
                BoxShadow(color: holo.line, offset: const Offset(0, 1)),
                BoxShadow(
                  color: holo.text.withValues(alpha: .28),
                  offset: const Offset(0, 18),
                  blurRadius: 36,
                  spreadRadius: -24,
                ),
              ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (danger)
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: holo.danger.withValues(alpha: .12), shape: BoxShape.circle),
              alignment: Alignment.center,
              child: icon,
            )
          else
            icon,
          const SizedBox(height: HoloSpace.s3),
          Text(title, style: t.barTitle.copyWith(fontSize: 18, height: 27 / 18)),
          const SizedBox(height: HoloSpace.s2),
          if (bodySpan != null) Text.rich(bodySpan!) else Text(body ?? '', style: t.secondary),
          const SizedBox(height: HoloSpace.s4),
          Align(alignment: Alignment.centerLeft, child: action),
        ],
      ),
    );
  }
}
