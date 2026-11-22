part of 'summary_tab.dart';

// Rough notes on the phone (1.1.8, from holo v2; the job is
// services/rough_notes_manager.dart, the method local_ai/services/
// rough_notes.dart): while no cloud summary can run (the cloud lock), the
// Summary tab offers short notes written by the phone's own model, shows
// their progress ("Part 3 of 9") with Cancel, a failure with its reason,
// and the saved notes as "Rough notes · written on this phone".

/// What the Summary tab needs for rough notes on the phone.
class RoughNotesView {
  RoughNotesView({
    required this.offer,
    required this.lock,
    required this.segments,
    required this.onWrite,
    required this.onCancel,
    required this.onDismiss,
    required this.onAddKey,
    required this.onChangePlace,
    this.task,
    this.replacing = false,
    this.onKeep,
    this.modelMissing,
    this.modelOnItsWay = false,
    this.onDownloadModel,
    this.onShowDownload,
  });

  /// Rough notes may be written: no cloud summary can run ([lock]) and the
  /// phone understood the speech.
  final bool offer;

  /// Why cloud summaries can't run; null when they can (then a cloud
  /// summary can replace the notes).
  final CloudAiLock? lock;

  /// The transcript's lines (for [parts]).
  final List<TranscriptSegment> segments;

  /// How many parts the transcript is read in (the time estimate). Worked
  /// out only when the offer shows: it reads every line.
  late final int parts = segments.isEmpty ? 0 : roughNotesPartCount(segments);

  /// The run in progress, or the last one that failed.
  final RoughNotesTask? task;

  /// The offer shows over a summary (⋮ › Summarize / Regenerate); the notes
  /// would replace it. [onKeep] takes the offer away.
  final bool replacing;
  final VoidCallback? onKeep;
  final VoidCallback onWrite;
  final VoidCallback onCancel;

  /// Clears a failed run's message.
  final VoidCallback onDismiss;
  final ValueChanged<BuildContext> onAddKey;
  final VoidCallback onChangePlace;

  /// The tags model rough notes run on isn't on the phone: "Not downloaded",
  /// "Downloading 42%"… ([onDownloadModel] starts it).
  final String? modelMissing;

  /// The tags model is downloading, waiting for Wi-Fi or paused: Show
  /// download ([onShowDownload]) instead of Download.
  final bool modelOnItsWay;
  final VoidCallback? onDownloadModel;
  final VoidCallback? onShowDownload;

  static const title = 'Rough notes on this phone';
  static const label = 'Rough notes · written on this phone';
  static const writeLabel = 'Write rough notes';

  /// "May have mistakes. Add a cloud key for a full summary."
  String get caveat => switch (lock) {
        CloudAiLock.needsKey => 'May have mistakes. Add a cloud key for a full summary.',
        CloudAiLock.phoneOnly => 'May have mistakes. Pick Phone and cloud for a full summary.',
        _ => 'May have mistakes.',
      };

  /// A run's failure in words for this tab: the phone's own reason, except
  /// a missing model, which names the one rough notes need.
  String? get error => switch (task?.error) {
        null => null,
        LocalLlmException.notDownloadedMessage => modelNeededLine,
        final e => e,
      };

  /// Rough notes need the tags model ("LFM2.5 1.2B"), not a summary model.
  static String get modelNeededLine =>
      'Rough notes need $localTagModelName on this phone. Download it once in Settings › Local inference.';
}

/// [RoughNotesView] for recording [recordingId], from the lock, the run and
/// the phone's models; null until there is a transcript.
RoughNotesView roughNotesViewOf(
  BuildContext context,
  WidgetRef ref, {
  required String recordingId,
  required Transcript transcript,
  required List<TranscriptSegment> segments,
  required bool hasSummary,
}) {
  final lock = ref.watch(cloudLockProvider);
  final missed =
      ref.watch(localNotesProvider.select((m) => m[recordingId]?.contains(LocalNote.littleSpeech))) ?? false;
  // A run's progress is written into its task, so watch the map, not the task.
  final task = ref.watch(roughNotesProvider)[recordingId];
  final offer = lock != null && !missed && segments.isNotEmpty;
  final tagsPack = phoneModelFacts.tagsPack;
  final (modelMissing, modelOnItsWay) = !offer || tagsPack == null
      ? (null, false)
      : ref.watch(localModelsProvider.select((m) => (
            localPickMissing(m, [tagsPack]),
            const {
              LocalModelPhase.downloading,
              LocalModelPhase.checking,
              LocalModelPhase.waitingForWifi,
              LocalModelPhase.paused,
            }.contains(m.status(tagsPack).phase),
          )));
  final notes = ref.read(roughNotesProvider.notifier);
  final offerShown = ref.watch(roughNotesOfferProvider(recordingId));
  void hideOffer() => ref.read(roughNotesOfferProvider(recordingId).notifier).state = false;
  return RoughNotesView(
    offer: offer,
    lock: lock,
    segments: segments,
    task: task,
    replacing: offerShown && offer && hasSummary && !isRoughNotesModel(transcript.summaryModel),
    onKeep: hideOffer,
    onWrite: () {
      hideOffer();
      unawaited(notes.start(recordingId));
    },
    onCancel: () => notes.cancel(recordingId),
    onDismiss: () => notes.dismiss(recordingId),
    onAddKey: (button) => addCloudKey(context, ref, origin: button),
    onChangePlace: () => changeWhereAiRuns(context),
    modelMissing: modelMissing,
    modelOnItsWay: modelOnItsWay,
    onDownloadModel: tagsPack == null ? null : () => downloadLocalModels(context, ref, [tagsPack]),
    onShowDownload: () => openLocalInference(context),
  );
}

/// "Rough notes on this phone": no cloud key, so the phone can write an
/// overview and key points [Write rough notes] [Add key]. Without the tags
/// model on the phone it says so, with Download.
class _RoughOfferCard extends StatelessWidget {
  const _RoughOfferCard({super.key, required this.view});
  final RoughNotesView view;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    final minutes = roughNotesMinutes(view.parts);
    final error = view.error;
    final missing = view.modelMissing;
    final Widget write = missing == null
        ? HoloPrimaryButton(
            label: error == null ? RoughNotesView.writeLabel : 'Try again',
            leading: PhoneGlyph(size: 20, color: holo.onGradient),
            onTap: view.onWrite,
          )
        : HoloPrimaryButton(
            key: const ValueKey('rough-download'),
            label: view.modelOnItsWay ? 'Show download' : 'Download',
            icon: HoloIcons.download,
            onTap: view.modelOnItsWay ? view.onShowDownload : view.onDownloadModel,
          );
    return _AiCard(
      icon: PhoneGlyph(size: 24, color: holo.textMuted),
      title: RoughNotesView.title,
      bodySpan: TextSpan(
        style: t.secondary,
        children: [
          if (error != null) ...[
            TextSpan(text: error, style: t.secondary.copyWith(color: holo.text, fontWeight: FontWeight.w600)),
            const TextSpan(text: ' '),
          ],
          TextSpan(
            text: '${view.lock == CloudAiLock.phoneOnly ? 'AI runs on this phone only' : 'No cloud key'}, so the phone '
                'can write short notes: an overview and key points, no decisions or action items. '
                'About $minutes minute${minutes == 1 ? '' : 's'}; they may have mistakes.'
                '${view.replacing ? ' They replace this summary.' : ''}',
          ),
          if (missing != null && error == null)
            TextSpan(
                text: view.modelOnItsWay
                    ? ' $localTagModelName, the model they use, is on its way ($missing).'
                    : ' ${RoughNotesView.modelNeededLine}'),
        ],
      ),
      action: Wrap(
        spacing: HoloSpace.s2,
        runSpacing: HoloSpace.s2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          write,
          // Its own width (HoloTextButton fills the line otherwise).
          IntrinsicWidth(
            child: view.replacing
                ? HoloTextButton(label: 'Keep the summary', onTap: view.onKeep)
                : view.lock == CloudAiLock.phoneOnly
                    ? HoloTextButton(label: CloudLockCard.changePlaceLabel, onTap: view.onChangePlace)
                    : Builder(
                        builder: (b) => HoloTextButton(label: CloudLockCard.addKeyLabel, onTap: () => view.onAddKey(b))),
          ),
        ],
      ),
    );
  }
}

/// "Writing rough notes · Part 3 of 9 · 1:42" with a bar and Cancel.
class _RoughWorkingCard extends StatefulWidget {
  const _RoughWorkingCard({super.key, required this.task, required this.onCancel});
  final RoughNotesTask task;
  final VoidCallback onCancel;

  @override
  State<_RoughWorkingCard> createState() => _RoughWorkingCardState();
}

class _RoughWorkingCardState extends State<_RoughWorkingCard> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    // The clock ticks only while the card is on screen (§7).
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
    final task = widget.task;
    final step = task.parts == 0
        ? 'Waiting for the phone'
        : task.part > task.parts
            ? 'Overview'
            : 'Part ${task.part} of ${task.parts}';
    return Semantics(
      liveRegion: true,
      child: _AiCard(
        icon: PhoneGlyph(size: 24, color: holo.textMuted),
        title: 'Writing rough notes',
        body: task.cancelled
            ? 'Stopping…'
            : '$step · ${DurationFormat.timer(task.stopwatch.elapsed)}. On this phone; it keeps going if you leave this page.',
        action: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(HoloRadius.pill),
              child: SizedBox(
                height: 6,
                width: double.infinity,
                child: Stack(children: [
                  Positioned.fill(child: ColoredBox(color: holo.line)),
                  FractionallySizedBox(
                    widthFactor: task.fraction,
                    heightFactor: 1,
                    alignment: AlignmentDirectional.centerStart,
                    child: DecoratedBox(decoration: BoxDecoration(gradient: holo.accentGradient)),
                  ),
                ]),
              ),
            ),
            const SizedBox(height: HoloSpace.s3),
            HoloTonalButton(label: 'Cancel', icon: HoloIcons.close, onTap: task.cancelled ? null : widget.onCancel),
          ],
        ),
      ),
    );
  }
}

/// Saved rough notes: the label, the caveat, the overview, then the points
/// (no Decisions / Action items). [Copy] [Write again] [Add key], or [Get a
/// cloud summary] once a cloud summary can run.
class _RoughNotesBody extends StatelessWidget {
  const _RoughNotesBody({
    super.key,
    required this.summary,
    required this.transcript,
    required this.view,
    required this.onCloudSummary,
  });
  final StructuredSummary summary;
  final Transcript transcript;
  final RoughNotesView? view;
  final VoidCallback onCloudSummary;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    final v = view;
    final cloudOpen = v == null || v.lock == null;
    final error = v?.error;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            PhoneGlyph(size: 20, color: holo.textMuted),
            const SizedBox(width: HoloSpace.s2),
            Expanded(child: Semantics(header: true, child: Text(RoughNotesView.label, style: t.barTitle))),
            if (transcript.summaryAt != null) Text(formatDay(transcript.summaryAt!, withTime: false), style: t.caption),
          ],
        ),
        const SizedBox(height: HoloSpace.s1),
        Text(v?.caveat ?? 'May have mistakes.', style: t.caption.copyWith(color: holo.textMuted)),
        const SizedBox(height: HoloSpace.s3),
        const SummaryWaveRule(),
        const SizedBox(height: HoloSpace.s3),
        // Kept by Transcribe only: Write again / Get a cloud summary below
        // remake them.
        if (transcript.isSummaryFromEarlier) ...[
          const EarlierTranscriptLine(),
          const SizedBox(height: HoloSpace.s3),
        ],
        if (error != null && v != null) ...[
          Row(
            children: [
              Expanded(child: Text('Writing them again didn’t finish · $error Showing the earlier notes.', style: t.caption)),
              HoloTextButton(label: 'Dismiss', onTap: v.onDismiss, color: holo.textMuted),
            ],
          ),
          const SizedBox(height: HoloSpace.s3),
        ],
        if (summary.overview.trim().isNotEmpty)
          ClearableSelectionArea(
              child: AnswerMarkdown(lines: summary.overview.trim().split('\n'), style: t.body.copyWith(height: 1.65))),
        if (summary.points.isNotEmpty) ...[
          const SizedBox(height: HoloSpace.s4),
          for (final p in summary.points) _Bullet(p),
        ],
        const SizedBox(height: HoloSpace.s5),
        Wrap(
          spacing: HoloSpace.s2,
          runSpacing: HoloSpace.s2,
          children: [
            HoloTonalButton(
              label: 'Copy',
              icon: HoloIcons.copy,
              onTap: () {
                Clipboard.setData(ClipboardData(text: '${RoughNotesView.label}\n\n${summary.toPlainText()}'));
                showHoloToast(context, 'Rough notes copied', kind: ToastKind.success);
              },
            ),
            if (cloudOpen)
              HoloTonalButton(label: 'Get a cloud summary', icon: HoloIcons.refresh, onTap: onCloudSummary)
            else ...[
              if (v.offer && v.modelMissing == null)
                HoloTonalButton(label: 'Write again', icon: HoloIcons.refresh, onTap: v.onWrite),
              IntrinsicWidth(
                child: v.lock == CloudAiLock.phoneOnly
                    ? HoloTextButton(label: CloudLockCard.changePlaceLabel, onTap: v.onChangePlace)
                    : Builder(
                        builder: (b) => HoloTextButton(
                            label: CloudLockCard.addKeyLabel, icon: HoloIcons.key, onTap: () => v.onAddKey(b))),
              ),
            ],
          ],
        ),
      ],
    );
  }
}
