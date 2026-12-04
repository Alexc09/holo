part of 'summary_tab.dart';

// Summaries written on the phone (1.1.8, from holo v2; the job is
// services/rough_notes_manager.dart, the method local_ai/services/
// rough_notes.dart). A saved one shows as a normal Summary with one grey
// line, "Written on this phone · <the model that wrote it>" (user decision, 2026-11-22;
// it was "Rough notes"). While no cloud summary can run (the cloud lock),
// the tab offers one from the phone, shows its progress ("Part 3 of 9")
// with Cancel, and a failure with its reason.

/// What the Summary tab needs for a summary on the phone.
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
    this.model = AppConstants.roughNotesModelQwen,
    required this.keyName,
  });

  /// The key the Summaries model needs ("Gemini key"), named while it is
  /// missing ([CloudAiLock.needsKey]).
  final String keyName;

  /// The local summary pick a summary written now runs (the Summaries
  /// pick's local model, else the default one).
  final String model;

  /// The phone may write the summary in place of the cloud: no cloud
  /// summary can run ([lock]) and the phone understood the speech.
  final bool offer;

  /// Why cloud summaries can't run; null when they can.
  final CloudAiLock? lock;

  /// The transcript's lines (for [parts]).
  final List<TranscriptSegment> segments;

  /// How many parts the transcript is read in (the time estimate). Worked
  /// out only when the offer shows: it reads every line.
  late final int parts = segments.isEmpty ? 0 : roughNotesPartCount(segments);

  /// The run in progress, or the last one that failed.
  final RoughNotesTask? task;

  /// The offer shows over a cloud summary (⋮ › Summarize / Regenerate); the
  /// phone's would replace it. [onKeep] takes the offer away.
  final bool replacing;
  final VoidCallback? onKeep;
  final VoidCallback onWrite;
  final VoidCallback onCancel;

  /// Clears a failed run's message.
  final VoidCallback onDismiss;
  final ValueChanged<BuildContext> onAddKey;
  /// AI on this phone only: Switch to Both.
  final VoidCallback onChangePlace;

  /// The tags model the phone's summaries run on isn't on the phone: "Not
  /// downloaded", "Downloading 42%"… ([onDownloadModel] starts it).
  final String? modelMissing;

  /// The tags model is downloading, waiting for Wi-Fi or paused: Show
  /// download ([onShowDownload]) instead of Download.
  final bool modelOnItsWay;
  final VoidCallback? onDownloadModel;
  final VoidCallback? onShowDownload;

  /// The phone can write the summary again now (no lock card in the way,
  /// its model on the phone).
  bool get canWrite => offer && modelMissing == null;

  /// "Written on this phone · Qwen3.5 0.8B (fine-tuned)": the grey line
  /// under a phone summary's heading, naming the model that wrote it
  /// ([writtenBy]: the summary's saved model id).
  static String lineFor(String? writtenBy) => AppText.phoneSummaryLine(localTextModelName(writtenBy));

  /// A run's failure in words for this tab: the phone's own reason, except
  /// a missing model, which names the one the phone's summaries need.
  String? get error => switch (task) {
        final t? when t.isRunning => null,
        final t? => switch (t.error) {
            null => null,
            LocalLlmException.notDownloadedMessage => modelNeededLine,
            final e => e,
          },
        null => null,
      };

  /// A summary on the phone needs its local text model ("Qwen3.5 0.8B
  /// (fine-tuned)").
  String get modelNeededLine => AppText.phoneSummaryModelNeeded(localTextModelName(model));
}

/// [RoughNotesView] for recording [recordingId], from the lock, the run and
/// the phone's models.
RoughNotesView roughNotesViewOf(
  BuildContext context,
  WidgetRef ref, {
  required String recordingId,
  required Transcript transcript,
  required List<TranscriptSegment> segments,
  required bool hasSummary,
}) {
  final l = ref.watch(summaryAiLockProvider);
  final lock = l == CloudAiLock.open ? null : l;
  final missed =
      ref.watch(localNotesProvider.select((m) => m[recordingId]?.contains(LocalNote.littleSpeech))) ?? false;
  // A run's progress is written into its task, so watch the map, not the task.
  final task = ref.watch(roughNotesProvider)[recordingId];
  final offer = lock != null && !missed && segments.isNotEmpty;
  // The model the phone writes with: the Summaries pick's local model, else
  // the default one.
  final model = localSummaryModelFor(ref.watch(settingsProvider.select((s) => s.valueOrNull?.defaultSummaryModel)));
  final tagsPack = localTextPackFor(model);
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
    onChangePlace: () => unawaited(switchToBoth(context)),
    modelMissing: modelMissing,
    modelOnItsWay: modelOnItsWay,
    onDownloadModel: tagsPack == null ? null : () => downloadLocalModels(context, ref, [tagsPack]),
    onShowDownload: () => openLocalInference(context),
    model: model,
    keyName: keyNameFor(ref.watch(cloudKeyModelProvider)),
  );
}

/// "Summarize on this phone": no key for the Summaries model ("No Gemini
/// key yet"; or AI on this phone only), so
/// the phone can write an overview and key points [Generate summary] [Add
/// key]. Without the tags model on the phone it says so, with Download.
class _RoughOfferCard extends StatelessWidget {
  const _RoughOfferCard({super.key, required this.view});
  final RoughNotesView view;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    final minutes = roughNotesMinutes(view.parts, model: view.model);
    final about = '$minutes minute${minutes == 1 ? '' : 's'}';
    final error = view.error;
    final missing = view.modelMissing;
    final Widget write = missing == null
        ? HoloPrimaryButton(
            label: error == null ? 'Generate summary' : 'Try again',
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
      title: AppText.phoneSummaryOfferTitle,
      bodySpan: TextSpan(
        style: t.secondary,
        children: [
          if (error != null) ...[
            TextSpan(
                text: '${SummaryTab._sentence(error)}.',
                style: t.secondary.copyWith(color: holo.text, fontWeight: FontWeight.w600)),
            const TextSpan(text: ' '),
          ],
          TextSpan(
            text: view.lock == CloudAiLock.phoneOnly
                ? AppText.phoneSummaryOfferPhoneOnly(about)
                : AppText.phoneSummaryOfferNoKey(view.keyName, about),
          ),
          if (view.replacing) TextSpan(text: ' ${AppText.phoneSummaryReplaces}'),
          if (missing != null && error == null)
            TextSpan(
                text: view.modelOnItsWay
                    ? ' ${AppText.phoneSummaryModelOnItsWay(localTextModelName(view.model), missing)}'
                    : ' ${view.modelNeededLine}'),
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
                    ? HoloTextButton(label: CloudLockCard.switchToBothLabel, onTap: view.onChangePlace)
                    : Builder(
                        builder: (b) => HoloTextButton(label: CloudLockCard.addKeyLabel, onTap: () => view.onAddKey(b))),
          ),
        ],
      ),
    );
  }
}

/// "Writing your summary · Part 3 of 9 · 1:42. On this phone…" with a bar
/// and Cancel.
class _RoughWorkingCard extends StatefulWidget {
  const _RoughWorkingCard({super.key, required this.task, required this.rewriting, required this.onCancel});
  final RoughNotesTask task;

  /// A summary is already there (the title says Rewriting).
  final bool rewriting;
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
    return Semantics(
      liveRegion: true,
      child: _AiCard(
        icon: PhoneGlyph(size: 24, color: holo.textMuted),
        title: widget.rewriting ? 'Rewriting your summary' : 'Writing your summary',
        body: task.cancelled
            ? 'Stopping…'
            : AppText.phoneSummaryWriting(phoneSummaryStep(task), DurationFormat.timer(task.stopwatch.elapsed)),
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
