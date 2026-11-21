// Download the phone models (HANDOFF 6.1; phone and Both only). Every phone
// model is its own tick row, in three lists (Speech to text · Speaker
// detection · Tags and gist), read from assets/config/phone_models.json.
// Needed models are ticked and locked; optional ones (SenseVoice) start
// unticked. Nothing downloads without a tap on Download; then it runs on
// Wi-Fi only unless Use mobile data is on, and keeps going in the
// background, so setup can finish. "Not now" skips it (Settings › Local
// inference has the same downloads). The step checks the GPU once per setup
// and shows one line for it. A replay never deletes anything: models
// already on the phone show as Ready.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/phone_model_facts.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/creature.dart';
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/hairline_progress.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../settings/widgets/settings_kit.dart' show GroupLabel, HoloButton, HoloButtonKind, SettingsGroup, SwitchRow;
import '../providers/onboarding_provider.dart';
import '../providers/phone_setup.dart';
import 'onboarding_kit.dart';

part 'onboarding_download_rows.dart';

/// The three lists, in order, with their group labels.
const phoneModelGroups = [
  (PhoneModelGroup.speech, 'Speech to text'),
  (PhoneModelGroup.speakers, 'Speaker detection'),
  (PhoneModelGroup.tags, 'Tags and gist'),
];

/// (lower case, sentence case) names of a list's models, for status lines.
const _groupWhat = {
  PhoneModelGroup.speech: ('speech models', 'Speech models'),
  PhoneModelGroup.speakers: ('speaker models', 'Speaker models'),
  PhoneModelGroup.tags: ('tags model', 'Tags model'),
};

/// The quiet line under Speaker detection while one of its models is
/// unticked.
const phoneSpeakerLine = 'Without both speaker models, every recording has one speaker.';

bool _fetching(LocalModelStatus s) => s.phase == LocalModelPhase.downloading || s.phase == LocalModelPhase.checking;

/// % of several models together, over their download bytes.
int _percent(List<PhoneModelPack> packs, LocalModelStatus Function(PhoneModelPack) status) {
  final total = packs.fold<int>(0, (sum, p) => sum + status(p).totalBytes);
  if (total == 0) return 0;
  final done = packs.fold<int>(0, (sum, p) => sum + status(p).doneBytes.clamp(0, status(p).totalBytes));
  return done * 100 ~/ total;
}

/// One line over [packs] once the download started. They download all at
/// once: "Downloading phone models · 42%" over every one downloading or
/// done (or "Downloading speech models · 42%" when the ones downloading are
/// all of one list); else, speech first (Silero VAD counts with the speech
/// models), then the speaker models, then the tags model ("Speech models:
/// waiting for Wi-Fi"), or "Phone models are ready".
String phoneModelsOverall(List<PhoneModelPack> packs, LocalModelStatus Function(PhoneModelPack) status) {
  final fetching = [
    for (final p in packs)
      if (_fetching(status(p))) p,
  ];
  if (fetching.isNotEmpty) {
    final groups = {for (final p in fetching) p.group};
    final oneGroup = groups.length == 1 ? groups.single : null;
    final what = oneGroup == null ? 'phone models' : _groupWhat[oneGroup]!.$1;
    // Done ones count too, so the % only goes up.
    final counted = [
      for (final p in packs)
        if ((oneGroup == null || p.group == oneGroup) && (_fetching(status(p)) || status(p).ready)) p,
    ];
    return 'Downloading $what · ${_percent(counted, status)}%';
  }
  for (final (group, _) in phoneModelGroups) {
    final inGroup = [
      for (final p in packs)
        if (p.group == group) p,
    ];
    final upper = _groupWhat[group]!.$2;
    if (inGroup.any((p) => status(p).phase == LocalModelPhase.waitingForWifi)) return '$upper: waiting for Wi-Fi';
    if (inGroup.any((p) => status(p).phase == LocalModelPhase.paused)) return '$upper: paused';
    if (inGroup.any((p) => status(p).phase == LocalModelPhase.failed)) return '$upper: couldn’t download';
  }
  return packs.every((p) => status(p).ready) ? 'Phone models are ready' : 'Not downloaded yet';
}

/// The line under a model once the download started: "175 MB · Ready",
/// "… · Downloading 42%" (+ " on mobile data"), "… · Waiting for Wi-Fi",
/// "… · Paused at 86 MB", "… · Not downloaded".
String phoneModelLine(PhoneModelPack p, LocalModelStatus s) {
  final size = formatModelSize(p.installedBytes);
  return switch (s.phase) {
    LocalModelPhase.ready => '$size · Ready',
    LocalModelPhase.downloading || LocalModelPhase.checking =>
      '$size · Downloading ${(s.fraction * 100).floor()}%${s.onMobileData ? ' on mobile data' : ''}',
    LocalModelPhase.waitingForWifi => '$size · Waiting for Wi-Fi',
    LocalModelPhase.paused => '$size · Paused at ${formatModelSize((p.installedBytes * s.fraction).round())}',
    LocalModelPhase.failed => '$size · ${s.error ?? 'Couldn’t download'}',
    LocalModelPhase.notDownloaded => '$size · Not downloaded',
  };
}

/// The GPU line under the total, or null while the GPU isn't checked.
String? phoneGpuLine(SetupGpu g, {required bool tagsOnGpu}) => switch (g.phase) {
      GpuCheckPhase.unknown => null,
      GpuCheckPhase.checking => 'Checking this phone’s GPU…',
      GpuCheckPhase.ok => 'GPU: ${g.renderer ?? 'found'} · Tags run on the ${tagsOnGpu ? 'GPU' : 'CPU'}',
      GpuCheckPhase.failed => '${g.noGpu ? 'No GPU found' : 'No usable GPU found'} · Tags will run on the CPU',
    };

/// What TalkBack reads when the GPU check changes.
String? phoneGpuSay(SetupGpu g) => switch (g.phase) {
      GpuCheckPhase.unknown => null,
      GpuCheckPhase.checking => 'Checking this phone’s GPU',
      GpuCheckPhase.ok =>
        'GPU found: ${[g.renderer ?? 'this phone’s GPU', ?g.openClVersion].join(' · ')}. Tags can run on the GPU',
      GpuCheckPhase.failed => g.noGpu
          ? 'No GPU found on this phone. Tags run on the CPU'
          : 'This phone’s GPU can’t run ${phoneModelFacts.tagsPack?.name ?? 'the tags model'}. Tags run on the CPU instead',
    };

/// What TalkBack reads when a model's download changes state (not every %).
const _phaseSaid = {
  LocalModelPhase.ready: 'downloaded',
  LocalModelPhase.waitingForWifi: 'is waiting for Wi-Fi',
  LocalModelPhase.paused: 'paused',
  LocalModelPhase.downloading: 'downloading',
  LocalModelPhase.failed: 'couldn’t download',
};

class OnboardingDownloadPage extends ConsumerStatefulWidget {
  const OnboardingDownloadPage({super.key});

  @override
  ConsumerState<OnboardingDownloadPage> createState() => _OnboardingDownloadPageState();
}

class _OnboardingDownloadPageState extends ConsumerState<OnboardingDownloadPage> {
  @override
  void initState() {
    super.initState();
    // Once per setup: going back, re-rendering or downloading never starts
    // it again (the check runs once per app run).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(ref.read(phoneSetupProvider).checkGpuForSetup());
    });
  }

  void _say(String text) {
    final view = View.maybeOf(context);
    if (view == null) return;
    SemanticsService.sendAnnouncement(view, text, Directionality.maybeOf(context) ?? TextDirection.ltr);
  }

  @override
  Widget build(BuildContext context) {
    final setup = ref.watch(phoneSetupViewProvider);
    final picks = ref.watch(onboardingProvider.select((s) => s.phonePicks));
    final tapped = ref.watch(onboardingProvider.select((s) => s.downloadStarted));
    final actions = ref.read(phoneSetupProvider);
    final ob = ref.read(onboardingProvider.notifier);

    ref.listen(phoneSetupViewProvider, (prev, next) {
      if (prev == null) return;
      if (prev.gpu.phase != next.gpu.phase) {
        final say = phoneGpuSay(next.gpu);
        if (say != null) _say(say);
      }
      final changed = [
        for (final p in phoneModelFacts.packs)
          if (prev.status(p).phase != next.status(p).phase && _phaseSaid[next.status(p).phase] != null)
            '${p.name} ${_phaseSaid[next.status(p).phase]}',
      ].join('. ');
      if (changed.isNotEmpty) _say(changed);
    });

    final started = tapped || phoneModelFacts.packs.any((p) => setup.status(p).started);
    return PhoneModelsView(
      status: setup.status,
      picks: picks,
      started: started,
      useMobileData: setup.useMobileData,
      gpuPhase: setup.gpu.phase,
      gpuLine: phoneGpuLine(setup.gpu, tagsOnGpu: setup.tagsOnGpu),
      loaded: setup.loaded,
      onToggle: ob.togglePhoneModel,
      onTickAll: ob.pickAllPhoneModels,
      onDownload: (packs) {
        HoloHaptics.success();
        ob.markDownloadStarted();
        unawaited(actions.download(packs));
      },
      onDownloadOne: (p) => unawaited(actions.download([p])),
      onPause: actions.pause,
      onResume: actions.resume,
      onUseMobileData: (on) => unawaited(actions.setUseMobileData(on)),
      onNotNow: () {
        showHoloToast(
          context,
          'Phone models not downloaded',
          kind: ToastKind.info,
          sub: 'You can also download later in Settings › Local inference.',
        );
        ob.next(from: OnboardingStep.download);
      },
      onNext: () => ob.next(from: OnboardingStep.download),
    );
  }
}

/// The Download page itself. Before the tap: tick rows, the total, the GPU
/// line, Use mobile data, Download / Download all / Not now. After: one
/// status line, a row per model with its own bar, and Continue.
class PhoneModelsView extends StatelessWidget {
  const PhoneModelsView({
    super.key,
    required this.status,
    required this.picks,
    required this.started,
    required this.useMobileData,
    required this.onToggle,
    required this.onTickAll,
    required this.onDownload,
    required this.onDownloadOne,
    required this.onPause,
    required this.onResume,
    required this.onUseMobileData,
    required this.onNotNow,
    required this.onNext,
    this.gpuPhase = GpuCheckPhase.unknown,
    this.gpuLine,
    this.loaded = true,
  });

  final LocalModelStatus Function(PhoneModelPack) status;

  /// Ids of the optional models ticked.
  final Set<String> picks;
  final bool started;
  final bool useMobileData;

  /// The GPU check and its line ([phoneGpuLine]); no line while unchecked.
  final GpuCheckPhase gpuPhase;
  final String? gpuLine;

  /// False until the model folder is read (the buttons wait for it).
  final bool loaded;
  final ValueChanged<PhoneModelPack> onToggle;
  final VoidCallback onTickAll;

  /// Download (the ticked ones) or Download all (everything), after the beat.
  final ValueChanged<List<PhoneModelPack>> onDownload;
  final ValueChanged<PhoneModelPack> onDownloadOne;
  final ValueChanged<PhoneModelPack> onPause;
  final ValueChanged<PhoneModelPack> onResume;
  final ValueChanged<bool> onUseMobileData;
  final VoidCallback onNotNow;
  final VoidCallback onNext;

  /// A model on the phone counts as ticked (and can't be unticked).
  bool ticked(PhoneModelPack p) => p.needed || picks.contains(p.id) || status(p).ready;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final packs = phoneModelFacts.packs;
    final chosen = [
      for (final p in packs)
        if (ticked(p)) p,
    ];
    List<PhoneModelPack> notReady(Iterable<PhoneModelPack> ps) => [
          for (final p in ps)
            if (!status(p).ready) p,
        ];
    final getChosen = notReady(chosen);
    final getAll = notReady(packs);
    final chosenLeft = installedBytesOf(getChosen);
    final allLeft = installedBytesOf(getAll);
    final speakersAllTicked = phoneModelFacts.packsIn(PhoneModelGroup.speakers).every(ticked);

    final lists = <Widget>[
      for (final (group, label) in phoneModelGroups) ...[
        GroupLabel(label),
        SettingsGroup(
          bottom: HoloSpace.s3,
          children: [
            for (final p in phoneModelFacts.packsIn(group))
              started
                  ? _ModelRow(
                      pack: p,
                      status: status(p),
                      onDownload: () => onDownloadOne(p),
                      onPause: () => onPause(p),
                      onResume: () => onResume(p),
                      onUseMobileData: () => onUseMobileData(true),
                    )
                  : _TickRow(
                      pack: p,
                      on: ticked(p),
                      locked: p.needed || status(p).ready,
                      ready: status(p).ready,
                      onTap: () => onToggle(p),
                    ),
          ],
        ),
        if (group == PhoneModelGroup.speakers && !started)
          Semantics(
            liveRegion: true,
            child: speakersAllTicked
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.fromLTRB(HoloSpace.s1, 0, HoloSpace.s1, HoloSpace.s3),
                    child: Text(
                      phoneSpeakerLine,
                      key: const ValueKey('ob-speaker-line'),
                      style: h.textStyles.secondary.copyWith(color: h.textMuted, height: 1.35),
                    ),
                  ),
          ),
      ],
    ];

    final line = gpuLine;
    final small = h.textStyles.secondary.copyWith(
      color: h.textMuted,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final models = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (started)
          Padding(
            padding: const EdgeInsets.fromLTRB(HoloSpace.s1, 0, HoloSpace.s1, HoloSpace.s3),
            child: Text(
              phoneModelsOverall(chosen, status),
              key: const ValueKey('ob-download-status'),
              style: h.textStyles.body.copyWith(
                fontWeight: FontWeight.w600,
                color: h.text,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ...lists,
        const SizedBox(height: HoloSpace.s1),
        if (!started)
          Semantics(
            liveRegion: true,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(HoloSpace.s1, 0, HoloSpace.s1, HoloSpace.s4),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: 'Total ${formatModelSize(chosenLeft)}',
                      style: TextStyle(color: h.text, fontWeight: FontWeight.w600),
                    ),
                    TextSpan(text: ' · ${useMobileData ? 'Wi-Fi or mobile data' : 'Wi-Fi only'}'),
                  ],
                ),
                key: const ValueKey('ob-download-total'),
                style: small,
              ),
            ),
          ),
        if (line != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(HoloSpace.s1, 0, HoloSpace.s1, HoloSpace.s4),
            child: _GpuLine(phase: gpuPhase, text: line, style: small),
          ),
        SettingsGroup(
          bottom: 0,
          children: [
            SwitchRow(
              label: 'Use mobile data',
              help: 'Download on mobile data too. Off: Wi-Fi only.',
              value: useMobileData,
              onChanged: loaded ? onUseMobileData : null,
            ),
          ],
        ),
      ],
    );

    final Widget footer;
    if (started) {
      footer = ObPrimaryButton(label: 'Continue', onPressed: onNext);
    } else {
      footer = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Everything ticked is on the phone already (a replay): nothing to get.
          if (getChosen.isEmpty)
            ObPrimaryButton(label: 'Continue', onPressed: onNext)
          else
            ObPrimaryButton(
              label: 'Download ${formatModelSize(chosenLeft)}',
              onPressed: loaded ? () => onDownload(getChosen) : null,
            ),
          if (getAll.isNotEmpty) ...[
            const SizedBox(height: HoloSpace.s2),
            ObOutlineButton(
              label: 'Download all · ${formatModelSize(allLeft)}',
              minHeight: HoloSpace.touchTarget,
              beat: true,
              onTapStart: loaded ? onTickAll : null,
              onPressed: loaded ? () => onDownload(getAll) : null,
            ),
          ],
          if (getChosen.isNotEmpty) ...[
            const SizedBox(height: HoloSpace.s1),
            ObTextButton(label: 'Not now', onPressed: onNotNow),
          ],
        ],
      );
    }

    return ObPage(
      body: [
        const ObTitle('Download the phone models'),
        const ObLead('Speech to text, speaker detection, tags and the one-line gist, downloaded once.'),
        models,
        ObNote(
          icon: HoloIcons.info,
          child: Text(
            started
                ? 'It keeps going in the background on Wi-Fi, so you can finish setup now. '
                    'Settings › Local inference shows how far it is.'
                : 'It uses Wi-Fi only and keeps going in the background, so you can finish setup. '
                    'You can also download later in Settings › Local inference.',
          ),
        ),
      ],
      footer: footer,
    );
  }
}
