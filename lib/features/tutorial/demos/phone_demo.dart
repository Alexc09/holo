// Help demo for "On this phone" (1.1.8, from holo v2's phone demo), three
// scenes on a phone that can run phone AI:
// - "Where should holo run AI?" opens on In the cloud (the default). A
//   finger picks Phone and cloud and taps Continue.
// - The Download step slides in and checks the GPU on its own ("Checking
//   this phone’s GPU…", then "GPU: Adreno 740 · Tags run on the CPU"); the
//   page glides down past the model rows to the total, the GPU line and Use
//   mobile data; the finger taps Download and every ticked model gets its
//   own bar.
// - Settings › Local inference: from the top (the models Ready) the page
//   glides down to Tags and gist (Tags run on and the GPU check); the
//   finger taps Detect again, "Checking this phone’s GPU…", then
//   ✓ Adreno 740 and "Checked just now".
// - A recording transcribed on the phone: its Transcript tab says
//   "X-ASR · on this phone · Free" over the lines.
//
// Real widgets: WhereView and PhoneModelsView (the setup pages themselves,
// without their providers) under the setup progress bar, on the whole phone
// zoomed to fit; Local inference's LocalModelRowView rows, RichSelect
// fields, SwitchRow, GpuCheckCard, SheetSub / GroupLabel / SettingsGroup /
// SettingsPanel, PageTitle and BackBar under ScrollBlurHeader, with the
// page's own wording; the recording page chrome (DemoRecordingPage),
// PhoneSourceLine, TranscriptToolsRow, SpeakerChipRow and the lines.
// Stand-ins: the download's progress, the GPU check's
// answer and both pages' scroll follow the clock (the Download page's own
// scroll view picks up a PrimaryScrollController the clock moves); Local
// inference's list is rebuilt here in the page's order down to Downloads
// (LocalInferencePage needs its providers and the model folder), so when
// that page changes (local_inference_page.dart), change this list too.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;

import '../../../core/config/phone_model_facts.dart';
import '../../../core/database/app_database.dart' show TranscriptSegment;
import '../../../core/local_ai/local_model_store.dart' show formatModelSize;
import '../../../core/motion/motion.dart';
import '../../../core/services/local_llm_channel.dart' show GpuInfo;
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/constants.dart' show ModelCreature;
import '../../../core/widgets/creature.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/holo_screen_background.dart';
import '../../../core/widgets/rich_select.dart';
import '../../../core/widgets/scroll_blur_header.dart';
import '../../local_ai/providers/ai_place.dart' show AiPlace;
import '../../local_ai/providers/local_gpu.dart' show GpuCheckPhase, GpuCheckState;
import '../../local_ai/providers/local_models_state.dart' show LocalModelPhase, LocalModelStatus;
import '../../onboarding/providers/onboarding_state.dart' show OnboardingState, defaultPhonePicks;
import '../../onboarding/widgets/onboarding_download_page.dart' show PhoneModelsView, phoneGpuLine;
import '../../onboarding/widgets/onboarding_kit.dart' show kObHeaderHeight;
import '../../onboarding/widgets/onboarding_progress.dart';
import '../../onboarding/widgets/onboarding_where_page.dart' show WhereView;
import '../../settings/screens/phone/gpu_check_card.dart';
import '../../settings/screens/phone/local_model_row.dart' show LocalModelRowView;
import '../../settings/widgets/settings_kit.dart'
    show BackBar, FieldLabel, FieldNote, GroupLabel, PageTitle, SettingsGroup, SettingsPanel, SheetSub, SwitchRow;
import '../../transcription/widgets/transcript_states.dart' show PhoneSourceLine, orderedSpeakerColors;
import '../../transcription/widgets/transcript_tab.dart' show SpeakerChipRow, TranscriptToolsRow;
import 'chat_demo.dart' show DemoFind;
import 'demo_kit.dart';
import 'recording_page_demo.dart';

class PhoneDemo extends StatelessWidget {
  const PhoneDemo({super.key, this.active = true});
  final bool active;

  static const semantics =
      'Animation: in setup, Where should holo run AI? starts on In the cloud. A finger picks Phone '
      'and cloud and taps Continue. The Download step checks this phone’s GPU, the finger taps Download and each phone '
      'model gets its own progress bar. Then, in Settings, Local inference, it taps Detect again and the GPU check '
      'finds Adreno 740. Last, a recording transcribed on the phone says X-ASR, on this phone, Free, over its '
      'transcript.';

  @override
  Widget build(BuildContext context) => DemoLoop(
    period: const Duration(milliseconds: _T.period),
    keyFrame: _T.downloadDown,
    active: active,
    semanticsLabel: semantics,
    builder: (context, clock) => _Stage(clock: clock),
  );
}

/// The timeline (ms).
abstract final class _T {
  static const bothDown = 1100.0, bothUp = bothDown + 120; // Phone and cloud is picked
  static const continueDown = 2000.0, continueUp = continueDown + 120;
  static const swapA = 2250.0, swapB = 2650.0; // Where → Download
  static const gpuOk = 4200.0; // the GPU check answers
  static const scrollA = 3200.0, scrollB = 4300.0; // down to the GPU line
  static const downloadDown = 5500.0, downloadUp = downloadDown + 120;
  static const fillB = 7000.0; // how far the download gets: 35 %
  // The cut to Local inference.
  static const cutA = 7300.0, cutB = 7600.0;
  static const glideA = 8200.0, glideB = 9200.0; // down to Tags and gist
  static const detectDown = 9900.0, detectUp = detectDown + 120;
  static const checked = detectUp + 1200; // the check answers
  // The cut to a recording transcribed on the phone.
  static const cut2A = 11900.0, cut2B = 12200.0;
  static const endA = 14800.0; // fades back to the start
  static const period = 15100;
}

/// How much of the phone shows: below the empty status-bar band.
const double _view = 620;

/// How much of the phone the Local inference scene shows: all of it, so
/// Tags and gist and the GPU check's answer fit once it is scrolled down.
const double _settingsView = 683;

/// What the GPU check finds.
const _gpuName = 'Adreno 740', _openCl = 'OpenCL 3.0';
const _gpu = GpuInfo(available: true, renderer: _gpuName, openClVersion: _openCl, socName: 'Snapdragon 8 Gen 2');

/// The clock "Checked just now" counts from (the card's own clock would
/// say "Checked 3 min ago" on a long-open Help page).
final _checkedAt = DateTime(2026, 11, 20, 9);

/// The recording transcribed on the phone.
const _title = 'Call with Emily';
const _duration = Duration(minutes: 4, seconds: 12);
final _lines = [
  demoSegment(0, 'A', 'Speaker A', 0, 7, 'Hi Jake, did the photos from Saturday come through?'),
  demoSegment(1, 'B', 'Speaker B', 8, 14, 'They did. I’ll pick the best ones tonight.'),
  demoSegment(2, 'A', 'Speaker A', 15, 22, 'Great, send them before Friday so I can print them.'),
];

/// The download stops here in the loop (of each model's bytes).
const _fillTo = .35;

bool _isText(Widget w, bool Function(String) test) => w is Text && test(w.data ?? '');

/// "Download 942 MB" (not "Download all · …").
final _downloadLabel = RegExp(r'^Download \d');

class _Stage extends StatefulWidget {
  const _Stage({required this.clock});
  final DemoClock clock;

  @override
  State<_Stage> createState() => _StageState();
}

class _StageState extends State<_Stage> with SingleTickerProviderStateMixin {
  final _where = GlobalKey();
  final _download = GlobalKey();
  final _detect = GlobalKey();
  final _tagsPanel = GlobalKey();
  final _scroll = ScrollController();
  final _settingsScroll = ScrollController();
  late final TabController _tabs;
  final _position = ValueNotifier(Duration.zero);

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 3, vsync: this, initialIndex: 1);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _settingsScroll.dispose();
    _tabs.dispose();
    _position.dispose();
    super.dispose();
  }

  /// Where the glide ended, kept so the list doesn't jump while the GPU
  /// card is shorter (checking).
  double? _settled;

  /// Moves Local inference's list [f] of the way down to where the Tags
  /// and gist panel (Tags run on and the GPU check) ends at the bottom of
  /// the screen, after layout.
  void _glideTo(double f) {
    if (f == 0) _settled = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_settingsScroll.hasClients) return;
      final panel = _tagsPanel.currentContext?.findRenderObject();
      if (panel == null || !panel.attached) return;
      final p = _settingsScroll.position;
      final end =
          _settled ?? RenderAbstractViewport.of(panel).getOffsetToReveal(panel, 1).offset.clamp(0.0, p.maxScrollExtent);
      if (f >= 1) _settled = end;
      final to = end * f;
      if ((p.pixels - to).abs() > .5) _settingsScroll.jumpTo(to);
    });
  }

  /// Moves the Download page's scroll to [f] of the way down, after layout
  /// (its length is known only then).
  void _scrollTo(double f) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final p = _scroll.position;
      final to = (p.maxScrollExtent * f).clamp(0.0, p.maxScrollExtent);
      if ((p.pixels - to).abs() > .5) _scroll.jumpTo(to);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.clock;
    // Setup starts over, under Local inference's fade-out.
    final setupClock = t.ms >= _T.endA ? const DemoClock(0) : t;
    final cut = t.span(_T.cutA, _T.cutB, HoloMotion.inOut);
    final back = t.span(_T.endA, _T.period.toDouble(), HoloMotion.inOut);
    final cut2 = t.span(_T.cut2A, _T.cut2B, HoloMotion.inOut);
    final setupOpacity = t.ms >= _T.endA ? back : 1 - cut;
    final settingsOpacity = t.ms >= _T.endA ? 0.0 : cut * (1 - cut2);
    final recordingOpacity = t.ms >= _T.endA ? 1 - back : cut2;
    return Stack(
      children: [
        if (setupOpacity > 0) Opacity(opacity: setupOpacity, child: _setup(setupClock)),
        if (settingsOpacity > 0) Opacity(opacity: settingsOpacity, child: _settings(t)),
        if (recordingOpacity > 0) Opacity(opacity: recordingOpacity, child: _recording()),
        Positioned.fill(
          child: DemoFingerLayer(
            clock: t,
            moves: [
              FingerMove(
                from: DemoFind(_where, (w) => w.key == const ValueKey('where-both'), nudge: const Offset(40, 80)),
                to: DemoFind(_where, (w) => w.key == const ValueKey('where-both')),
                inA: _T.bothDown - 700,
                moveA: _T.bothDown - 650,
                moveB: _T.bothDown - 240,
                downA: _T.bothDown,
                outA: _T.bothUp,
              ),
              FingerMove(
                from: DemoFind(_where, (w) => w.key == const ValueKey('where-both')),
                to: DemoFind(_where, (w) => _isText(w, (s) => s == 'Continue')),
                inA: _T.bothUp,
                moveA: _T.bothUp + 100,
                moveB: _T.continueDown - 240,
                downA: _T.continueDown,
                outA: _T.continueUp + 120,
              ),
              FingerMove(
                from: DemoFind(_download, (w) => _isText(w, _downloadLabel.hasMatch), nudge: const Offset(-30, -80)),
                to: DemoFind(_download, (w) => _isText(w, _downloadLabel.hasMatch)),
                inA: _T.downloadDown - 800,
                moveA: _T.downloadDown - 750,
                moveB: _T.downloadDown - 240,
                downA: _T.downloadDown,
                outA: _T.downloadUp + 200,
              ),
              FingerMove(
                from: DemoAnchor.key(_detect, nudge: const Offset(-40, 80)),
                to: DemoAnchor.key(_detect),
                inA: _T.detectDown - 800,
                moveA: _T.detectDown - 700,
                moveB: _T.detectDown - 240,
                downA: _T.detectDown,
                outA: _T.detectUp + 150,
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Where (In the cloud → Phone and cloud) → Download.
  Widget _setup(DemoClock t) {
    final place = t.after(_T.bothUp) ? AiPlace.both : AiPlace.cloud;
    final swap = t.span(_T.swapA, _T.swapB, HoloMotion.inOut);
    final onDownload = t.after(_T.swapB);
    final downloading = t.after(_T.downloadUp);
    final done = _fillTo * t.span(_T.downloadUp + 200, _T.fillB, Curves.linear);
    final picks = defaultPhonePicks();
    LocalModelStatus status(PhoneModelPack p) => downloading && (p.needed || picks.contains(p.id))
        ? LocalModelStatus(
            phase: LocalModelPhase.downloading,
            doneBytes: (p.downloadBytes * done).round(),
            totalBytes: p.downloadBytes,
          )
        : const LocalModelStatus();
    final gpuPhase = t.after(_T.gpuOk) ? GpuCheckPhase.ok : GpuCheckPhase.checking;
    final gpuLine = phoneGpuLine((
      phase: gpuPhase,
      renderer: _gpuName,
      openClVersion: _openCl,
      noGpu: false,
    ), tagsOnGpu: false);
    if (t.after(_T.swapA)) _scrollTo(t.span(_T.scrollA, _T.scrollB, HoloMotion.inOut));
    final flow = OnboardingState(phoneAi: true, place: place);
    final w = DemoPhone.screen.width;

    return ExcludeFocus(
      child: DemoPhone(
        view: _view,
        top: DemoPhone.screen.height - _view,
        child: Stack(
          children: [
            // Where slides out to the start as Download slides in.
            if (!onDownload)
              Transform.translate(
                offset: Offset(-w * .3 * swap, 0),
                child: Opacity(
                  opacity: 1 - swap,
                  child: KeyedSubtree(
                    key: _where,
                    child: WhereView(place: place, onPick: (_) {}, onContinue: () {}),
                  ),
                ),
              ),
            if (t.after(_T.swapA))
              Transform.translate(
                offset: Offset(w * (1 - swap), 0),
                child: PrimaryScrollController(
                  controller: _scroll,
                  child: KeyedSubtree(
                    key: _download,
                    child: PhoneModelsView(
                      status: status,
                      picks: picks,
                      started: downloading,
                      useMobileData: false,
                      gpuPhase: gpuPhase,
                      gpuLine: gpuLine,
                      onToggle: (_) {},
                      onTickAll: () {},
                      onDownload: (_) {},
                      onDownloadOne: (_) {},
                      onPause: (_) {},
                      onResume: (_) {},
                      onUseMobileData: (_) {},
                      onNotNow: () {},
                      onNext: () {},
                    ),
                  ),
                ),
              ),
            Positioned(
              left: HoloSpace.s5,
              right: HoloSpace.s5,
              top: (kObHeaderHeight - 8) / 2,
              child: OnboardingProgress(
                progress: onDownload ? 1 : 0,
                segment: onDownload ? 1 : 0,
                segments: flow.segments,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Settings › Local inference: the models Ready, then Detect again.
  Widget _settings(DemoClock t) {
    _glideTo(t.span(_T.glideA, _T.glideB, HoloMotion.inOut));
    final picks = defaultPhonePicks();
    LocalModelStatus status(PhoneModelPack p) => p.needed || picks.contains(p.id)
        ? LocalModelStatus(phase: LocalModelPhase.ready, doneBytes: p.downloadBytes, totalBytes: p.downloadBytes)
        : const LocalModelStatus();
    Widget rows(PhoneModelGroup g) => SettingsGroup(
      bottom: HoloSpace.s3,
      children: [for (final p in phoneModelFacts.packsIn(g)) LocalModelRowView(pack: p, status: status(p))],
    );
    final checking = t.within(_T.detectUp, _T.checked);
    final found = t.after(_T.checked);
    final gpu = GpuCheckState(
      loaded: true,
      phase: checking ? GpuCheckPhase.checking : GpuCheckPhase.ok,
      info: _gpu,
      checkedAt: _checkedAt,
      checkedThisSession: found,
    );
    final top = ScrollBlurHeader.heightOf(context);
    final h = context.holo;
    final used = phoneModelFacts.packs.where((p) => status(p).ready).fold(0, (sum, p) => sum + p.installedBytes);
    Widget field<T>(String label, T value, List<RichSelectItem<T>> items, String note) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        FieldLabel(label),
        RichSelect<T>(title: label, semanticLabel: label, value: value, items: items, onChanged: (_) {}),
        FieldNote(note),
      ],
    );
    Widget creature(PhoneModelPack? p) =>
        Creature(kind: p?.creature ?? ModelCreature.parrot, size: 32, motion: CreatureMotion.still);
    final speech = phoneModelFacts.speechModels;

    final children = <Widget>[
      Padding(
        padding: const EdgeInsets.only(bottom: HoloSpace.s1),
        child: Text(
          'Using ${formatModelSize(used)} on this phone.',
          style: HoloType.tabular(h.textStyles.body.copyWith(fontWeight: FontWeight.w600)),
        ),
      ),
      const SheetSub(
        'Turn speech into text and write tags on this phone: nothing is uploaded and it works offline.',
        bottom: HoloSpace.s5,
      ),
      const GroupLabel('Speech to text'),
      rows(PhoneModelGroup.speech),
      if (speech.isNotEmpty)
        SettingsPanel(
          bottom: HoloSpace.s5,
          child: field<String>('Speech model', speech.first.id, [
            for (final m in speech)
              RichSelectItem(
                value: m.id,
                label: m.name,
                sub: status(phoneModelFacts.pack(m.packId)!).ready
                    ? m.description
                    : 'Not downloaded · download it above',
                enabled: status(phoneModelFacts.pack(m.packId)!).ready,
                leading: (_, _) => creature(phoneModelFacts.pack(m.packId)),
              ),
          ], 'For other languages, use a cloud model such as Gemini.'),
        ),
      const GroupLabel('Speaker detection'),
      rows(PhoneModelGroup.speakers),
      SettingsGroup(
        children: [
          SwitchRow(
            label: 'Detect speakers',
            help:
                'Tells the voices apart. holo works out how many people talk. Off: the whole recording is one speaker.',
            value: true,
            onChanged: (_) {},
          ),
        ],
      ),
      const GroupLabel('Tags and gist'),
      rows(PhoneModelGroup.tags),
      SettingsPanel(
        key: _tagsPanel,
        bottom: HoloSpace.s5,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            field<bool>('Tags run on', false, [
              RichSelectItem(
                value: false,
                label: 'CPU · ${_gpu.socName}',
                sub: 'The default · about 2 GB of memory',
                icon: HoloIcons.cpu,
              ),
              RichSelectItem(
                value: true,
                label: 'GPU · $_gpuName',
                sub: checking ? 'Checking this phone’s GPU…' : 'About twice the memory · faster on long texts',
                icon: HoloIcons.cpu,
                enabled: !checking,
              ),
            ], checking ? 'Checking this phone’s GPU…' : 'For the Tagging model “On this phone”.'),
            const SizedBox(height: HoloSpace.s4),
            DecoratedBox(
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: h.line)),
              ),
              child: Padding(
                padding: const EdgeInsets.only(top: HoloSpace.s4),
                child: GpuCheckCard(state: gpu, onDetect: () {}, detectKey: _detect, now: () => _checkedAt),
              ),
            ),
          ],
        ),
      ),
      const GroupLabel('Downloads'),
      SettingsGroup(
        children: [
          SwitchRow(
            label: 'Use mobile data',
            help: 'Downloads use Wi-Fi. Turn this on to download on mobile data too.',
            value: false,
            onChanged: (_) {},
          ),
        ],
      ),
    ];

    return ExcludeFocus(
      child: DemoPhone(
        view: _settingsView,
        child: SizedBox.fromSize(
          size: DemoPhone.screen,
          child: HoloScreenBackground(
            child: Material(
              type: MaterialType.transparency,
              child: Stack(
                children: [
                  SingleChildScrollView(
                    controller: _settingsScroll,
                    padding: EdgeInsets.only(top: top),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const PageTitle('Local inference'),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(HoloSpace.s5, 0, HoloSpace.s5, HoloSpace.s8),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
                        ),
                      ],
                    ),
                  ),
                  ScrollBlurHeader(
                    controller: _settingsScroll,
                    style: ScrollHeaderStyle.hairline,
                    child: BackBar(title: 'Settings', onBack: () {}),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// A recording transcribed on the phone: the line over its transcript.
  Widget _recording() {
    final colors = orderedSpeakerColors(context, _lines);
    final h = context.holo;
    Color color(TranscriptSegment l) => colors[l.speakerId] ?? h.speakerColorAt(0);
    final speech = phoneModelFacts.speechModels;
    final panel = Padding(
      padding: const EdgeInsets.fromLTRB(
        HoloSpace.s5,
        DemoRecordingPage.tabsTop + DemoRecordingPage.tabsHeight + HoloSpace.s2,
        HoloSpace.s5,
        0,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(HoloSpace.s1, HoloSpace.s1, HoloSpace.s1, 0),
            child: PhoneSourceLine(text: '${speech.isEmpty ? 'X-ASR' : speech.first.name} · on this phone', free: true),
          ),
          TranscriptToolsRow(onSearch: () {}, onSelect: () {}, onEdit: () {}),
          SpeakerChipRow(children: [demoChip(_lines[0], color(_lines[0])), demoChip(_lines[1], color(_lines[1]))]),
          const SizedBox(height: HoloSpace.s3),
          for (final l in _lines) demoLine(l, color(l)),
        ],
      ),
    );
    return ExcludeFocus(
      child: DemoPhone(
        view: DemoPhone.screen.height,
        child: SizedBox.fromSize(
          size: DemoPhone.screen,
          child: DemoRecordingPage(
            tabs: _tabs,
            playing: false,
            position: _position,
            duration: _duration,
            title: _title,
            body: DemoOverflow(child: panel),
          ),
        ),
      ),
    );
  }
}
