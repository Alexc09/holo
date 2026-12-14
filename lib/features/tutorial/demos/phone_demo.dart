// Help demo for "On this phone" (1.1.8, from holo v2's phone demo), three
// scenes on a phone that can run phone AI:
// - "Where should holo run AI?" opens on In the cloud (the default). A
//   finger picks Both and taps Continue.
// - The Download step slides in and checks the GPU on its own ("Checking
//   this phone’s GPU…", then "GPU: Adreno 740 · Tags, gists and summaries run on the CPU"); the
//   page glides down past the model rows to the total, the GPU line and Use
//   mobile data; the finger taps Download and every ticked model gets its
//   own bar.
// - Settings › Local inference: from the top (the models Ready) the page
//   glides down to Tags and gist (Tags, gists and summaries run on and the GPU check); the
//   finger taps Detect again, "Checking this phone’s GPU…", then
//   ✓ Adreno 740 and "Checked just now".
// - A recording transcribed on the phone: its Transcript tab says
//   "X-ASR · on this phone · Free" over the lines. The finger taps Summary:
//   a summary written on the phone, a Summary like any other with the one
//   line "Written on this phone · <the default local text model>" under its
//   heading (1.1.8; Qwen3.5 0.8B (fine-tuned) from 1.1.9).
// - Settings › Models & defaults with AI In the cloud: the finger taps
//   Summaries, the menu lists the default local text model ("· on this
//   phone") first, it taps
//   that, and holo asks "Switch to Both?" (model_pick.dart pickJobModel:
//   the pick isn't allowed In the cloud). It taps Switch to Both: Where AI
//   runs says Both, Summaries the phone model, and "Model saved" shows.
//
// Real widgets: WhereView and PhoneModelsView (the setup pages themselves,
// without their providers) under the setup progress bar, on the whole phone
// zoomed to fit; Local inference's LocalModelRowView rows, RichSelect
// fields, SwitchRow, GpuCheckCard, SheetSub / GroupLabel / SettingsGroup /
// SettingsPanel, PageTitle and BackBar under ScrollBlurHeader, with the
// page's own wording; the recording page chrome (DemoRecordingPage),
// PhoneSourceLine, TranscriptToolsRow, SpeakerChipRow and the lines;
// SummaryTab with a phone summary fixture (no recording id, so no phone
// providers: it shows as saved); Models & defaults' GroupLabel /
// SettingsPanel / FieldLabel / FieldNote and RichSelect fields with the
// page's items (WhereAiRunsField's, phoneSummaryMenuModel and
// modelSelectItems), the open menu (DemoModelMenu, placed as
// rich_menu_route's _MenuPlacement does), ConfirmDialog with
// pickJobModel's wording, and the toast face (DemoToast). The Models &
// defaults list is rebuilt here down to Summaries (ModelsPage needs its
// providers); when that page changes (models_page.dart), change it too.
// Stand-ins: the download's progress, the GPU check's
// answer and both pages' scroll follow the clock (the Download page's own
// scroll view picks up a PrimaryScrollController the clock moves); Local
// inference's list is rebuilt here in the page's order down to Downloads
// (LocalInferencePage needs its providers and the model folder), so when
// that page changes (local_inference_page.dart), change this list too.
// An iPhone shows PhoneDemoIphone (phone_demo_iphone.dart): this demo with
// no GPU check.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;

import '../../../core/config/app_text.dart';
import '../../../core/config/phone_model_facts.dart';
import '../../../core/database/app_database.dart' show SummaryStatus, Transcript, TranscriptSegment;
import '../../../core/local_ai/local_model_store.dart' show formatModelSize;
import '../../../core/motion/motion.dart';
import '../../../core/services/local_llm_channel.dart' show GpuInfo;
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/constants.dart' show AIModel, AppConstants, ModelCreature;
import '../../../core/widgets/confirm_dialog.dart';
import '../../../core/widgets/creature.dart';
import '../../../core/widgets/glass_toasts.dart' show ToastKind;
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/holo_screen_background.dart';
import '../../../core/widgets/rich_select.dart';
import '../../../core/widgets/scroll_blur_header.dart';
import '../../local_ai/providers/ai_place.dart' show AiPlace;
import '../../local_ai/providers/local_gpu.dart' show GpuCheckPhase, GpuCheckState;
import '../../local_ai/services/local_ai.dart' show defaultLocalSummaryModel;
import '../../local_ai/providers/local_models_state.dart' show LocalModelPhase, LocalModelStatus, LocalModelsState;
import '../../onboarding/providers/onboarding_state.dart' show OnboardingState, defaultPhonePicks;
import '../../onboarding/providers/phone_setup.dart' show PhoneSetupView;
import '../../onboarding/widgets/onboarding_download_page.dart' show PhoneModelsView, phoneGpuLine;
import '../../onboarding/widgets/onboarding_kit.dart' show kObHeaderHeight;
import '../../onboarding/widgets/onboarding_progress.dart';
import '../../onboarding/widgets/onboarding_where_page.dart' show WhereView;
import '../../settings/screens/phone/gpu_check_card.dart';
import '../../settings/screens/phone/local_model_lines.dart' show tagsOnCpuLine, tagsOnGpuLine;
import '../../settings/screens/phone/local_model_row.dart' show LocalModelRowView;
import '../../settings/screens/phone/models_phone_parts.dart' show phoneSummaryMenuModel;
import '../../settings/widgets/model_select.dart' show kSpeechModelGroups, kTagModelGroups, modelSelectItems;
import '../../settings/widgets/settings_kit.dart'
    show BackBar, FieldLabel, FieldNote, GroupLabel, PageTitle, SettingsGroup, SettingsPanel, SheetSub, SwitchRow;
import '../../transcription/widgets/summary_tab.dart';
import '../../transcription/widgets/transcript_states.dart' show PhoneSourceLine, orderedSpeakerColors;
import '../../transcription/widgets/transcript_tab.dart' show SpeakerChipRow, TranscriptToolsRow;
import 'chat_demo.dart' show DemoFind;
import 'demo_kit.dart';
import 'demo_model_menu.dart';
import 'recording_page_demo.dart';
import 'recording_top_demo.dart' show DemoGrow;

part 'phone_demo_iphone.dart';

class PhoneDemo extends StatelessWidget {
  const PhoneDemo({super.key, this.active = true});
  final bool active;

  /// Names the default local text model (phone_models.json textModels).
  static String get semantics =>
      'Animation: in setup, Where should holo run AI? starts on In the cloud. A finger picks Both '
      'and taps Continue. The Download step checks this phone’s GPU, the finger taps Download and each phone '
      'model gets its own progress bar. Then, in Settings, Local inference, it taps Detect again and the GPU check '
      'finds Adreno 740. Last, a recording transcribed on the phone says X-ASR, on this phone, Free, over its '
      'transcript, and its summary, written on the phone, says Written on this phone, $_modelName. Then, in '
      'Settings, Models and defaults, with AI in the cloud, it picks $_modelName on this phone for summaries; '
      'holo asks Switch to Both?, it taps Switch to Both, and Where AI runs becomes Both.';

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
  static const bothDown = 1100.0, bothUp = bothDown + 120; // Both is picked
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
  static const summaryDown = 13600.0, summaryUp = summaryDown + 120; // the Summary tab
  // The cut to Models & defaults: Summaries, the phone model, Switch to Both.
  static const cut3A = 16000.0, cut3B = 16300.0;
  static const fieldDown = 17100.0, fieldUp = fieldDown + 120; // the menu opens
  static const pickDown = 18500.0, pickUp = pickDown + 120; // the menu closes
  static const dialogIn = pickUp + 200;
  static const yesDown = 20200.0, yesUp = yesDown + 120; // saved
  static const endA = 22600.0; // fades back to the start
  static const period = 22900;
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

/// Its summary, written on the phone (the phone's notes: an overview and
/// points, as rough_notes_manager saves them).
final _summary = Transcript(
  id: 't-emily',
  recordingId: 'emily',
  fullText: '',
  createdAt: DateTime(2026),
  summaryStatus: SummaryStatus.idle,
  summaryModel: defaultLocalSummaryModel(),
  summaryAt: DateTime.now(),
  summaryJson: '{"overview": "Emily asked Jake about the photos from Saturday. He’ll pick the best ones tonight '
      'and send them before Friday so she can print them.", '
      '"points": ["Jake picks the best photos tonight.", "He sends them before Friday for printing."]}',
);

/// The default local text model's name ("Qwen3.5 0.8B (fine-tuned)").
String get _modelName => phoneModelFacts.defaultTextModel?.name ?? '';

/// The download stops here in the loop (of each model's bytes).
const _fillTo = .35;

bool _isText(Widget w, bool Function(String) test) => w is Text && test(w.data ?? '');

/// "Download 942 MB" (not "Download all · …").
final _downloadLabel = RegExp(r'^Download \d');

class _Stage extends StatefulWidget {
  const _Stage({required this.clock, this.iphone = false});
  final DemoClock clock;

  /// As an iPhone shows it ([PhoneDemoIphone]): no GPU check anywhere.
  final bool iphone;

  @override
  State<_Stage> createState() => _StageState();
}

class _StageState extends State<_Stage> with SingleTickerProviderStateMixin {
  final _where = GlobalKey();
  final _download = GlobalKey();
  final _detect = GlobalKey();
  final _tagsPanel = GlobalKey();
  final _tabBar = GlobalKey();
  final _modelsStack = GlobalKey();
  final _summaryField = GlobalKey();
  final _phoneRow = GlobalKey();
  final _dialog = GlobalKey();
  final _modelsScroll = ScrollController();

  /// The Summaries field on the phone, read after layout: the menu is
  /// placed against it.
  Rect? _fieldRect;

  // The Models & defaults scene's menus, made once rather than every frame
  // (sorting and pricing every model): every phone model counts as here.
  late final _phoneSummary = phoneSummaryMenuModel(LocalModelsState(
      catalog: phoneModelFacts.packs, loaded: true, readyPacks: {for (final p in phoneModelFacts.packs) p.id}));
  late final _summaries = [?_phoneSummary, ...AppConstants.availableModels];
  late final _summaryItems = modelSelectItems(_summaries, groups: kTagModelGroups);
  late final _speechItems = modelSelectItems(AppConstants.transcriptionModels, groups: kSpeechModelGroups);

  /// The phone summary under the Summary tab. One instance, so the clock's
  /// rebuild every frame skips it (nothing in it moves with the clock).
  late final Widget _summaryView = Padding(
    padding: const EdgeInsets.fromLTRB(
      HoloSpace.s5,
      DemoRecordingPage.tabsTop + DemoRecordingPage.tabsHeight + HoloSpace.s4,
      HoloSpace.s5,
      0,
    ),
    child: SummaryTab(
      transcript: _summary,
      segments: _lines,
      hasTranscript: true,
      isTranscribing: false,
      task: null,
      models: const [],
      onGenerate: () {},
      onAskFollowUp: () {},
    ),
  );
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
    _modelsScroll.dispose();
    _tabs.dispose();
    _position.dispose();
    super.dispose();
  }

  /// Where the glide ended, kept so the list doesn't jump while the GPU
  /// card is shorter (checking).
  double? _settled;

  /// Moves Local inference's list [f] of the way down to where the Tags
  /// and gist panel (Tags, gists and summaries run on and the GPU check) ends at the bottom of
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
    final cut3 = t.span(_T.cut3A, _T.cut3B, HoloMotion.inOut);
    final setupOpacity = t.ms >= _T.endA ? back : 1 - cut;
    final settingsOpacity = t.ms >= _T.endA ? 0.0 : cut * (1 - cut2);
    final recordingOpacity = t.ms >= _T.endA ? 0.0 : cut2 * (1 - cut3);
    final modelsOpacity = t.ms >= _T.endA ? 1 - back : cut3;
    return Stack(
      children: [
        if (setupOpacity > 0) Opacity(opacity: setupOpacity, child: _setup(setupClock)),
        if (settingsOpacity > 0) Opacity(opacity: settingsOpacity, child: _settings(t)),
        if (recordingOpacity > 0) Opacity(opacity: recordingOpacity, child: _recording(t)),
        if (modelsOpacity > 0) Opacity(opacity: modelsOpacity, child: _models(t)),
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
                from: DemoAnchor.key(_summaryField, nudge: const Offset(30, 90)),
                to: DemoAnchor.key(_summaryField),
                inA: _T.fieldDown - 700,
                moveA: _T.fieldDown - 650,
                moveB: _T.fieldDown - 200,
                downA: _T.fieldDown,
                outA: _T.fieldUp + 150,
              ),
              FingerMove(
                from: DemoAnchor.key(_phoneRow, nudge: const Offset(40, 80)),
                to: DemoAnchor.key(_phoneRow, nudge: const Offset(40, 0)),
                inA: _T.pickDown - 700,
                moveA: _T.pickDown - 650,
                moveB: _T.pickDown - 200,
                downA: _T.pickDown,
                outA: _T.pickUp + 150,
              ),
              FingerMove(
                from: DemoFind(_dialog, (w) => _isText(w, (s) => s == AppText.switchToBoth), nudge: const Offset(20, 80)),
                to: DemoFind(_dialog, (w) => _isText(w, (s) => s == AppText.switchToBoth)),
                inA: _T.yesDown - 700,
                moveA: _T.yesDown - 650,
                moveB: _T.yesDown - 200,
                downA: _T.yesDown,
                outA: _T.yesUp + 150,
              ),
              FingerMove(
                from: _summaryTab(context, nudge: const Offset(30, 90)),
                to: _summaryTab(context),
                inA: _T.summaryDown - 700,
                moveA: _T.summaryDown - 650,
                moveB: _T.summaryDown - 200,
                downA: _T.summaryDown,
                outA: _T.summaryUp + 150,
              ),
              if (!widget.iphone)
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

  /// Where (In the cloud → Both) → Download.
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
    // iPhone: setup runs no GPU check (phone_setup.dart), so no line.
    final gpuPhase = widget.iphone
        ? PhoneSetupView.noGpuCheck.phase
        : t.after(_T.gpuOk) ? GpuCheckPhase.ok : GpuCheckPhase.checking;
    final gpuLine = widget.iphone
        ? phoneGpuLine(PhoneSetupView.noGpuCheck, tagsOnGpu: false)
        : phoneGpuLine((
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
        'Transcribe, tag and summarize on this phone: nothing is uploaded and it works offline.',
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
      const GroupLabel('Tags, gists and summaries'),
      rows(PhoneModelGroup.tags),
      SettingsPanel(
        key: _tagsPanel,
        bottom: HoloSpace.s5,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.iphone)
              // local_inference_page.dart's _TagsPanel on an iPhone: the GPU
              // greyed out with the reason, no chip names, no GPU check.
              field<bool>('Tags, gists and summaries run on', false, [
                RichSelectItem(value: false, label: 'CPU', sub: tagsOnCpuLine(phoneModelFacts.defaultTextModel), icon: HoloIcons.cpu),
                RichSelectItem(
                  value: true,
                  label: 'GPU',
                  sub: AppText.gpuNotOnIphone,
                  icon: HoloIcons.cpu,
                  enabled: false,
                ),
              ], 'Speech to text always uses the CPU.')
            else ...[
            field<bool>('Tags, gists and summaries run on', false, [
              RichSelectItem(
                value: false,
                label: 'CPU · ${_gpu.socName}',
                sub: tagsOnCpuLine(phoneModelFacts.defaultTextModel),
                icon: HoloIcons.cpu,
              ),
              RichSelectItem(
                value: true,
                label: 'GPU · $_gpuName',
                sub: checking ? 'Checking this phone’s GPU…' : tagsOnGpuLine(phoneModelFacts.defaultTextModel),
                icon: HoloIcons.cpu,
                enabled: !checking,
              ),
            ], checking ? 'Checking this phone’s GPU…' : 'Speech to text always uses the CPU.'),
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

  void _measureField() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final f = _summaryField.currentContext?.findRenderObject(), stack = _modelsStack.currentContext?.findRenderObject();
      if (!mounted || f is! RenderBox || stack is! RenderBox || !f.attached || !stack.attached) return;
      final r = f.localToGlobal(Offset.zero, ancestor: stack) & f.size;
      if (r != _fieldRect) setState(() => _fieldRect = r);
    });
  }

  /// Settings › Models & defaults, In the cloud, down to Summaries; then the
  /// Summaries menu, "Switch to Both?" and the saved pick.
  Widget _models(DemoClock t) {
    if (t.within(_T.cut3A, _T.pickUp + 200)) _measureField();
    final h = context.holo;
    final saved = t.after(_T.yesUp);
    final place = saved ? AiPlace.both : AiPlace.cloud;
    final phoneSummary = _phoneSummary;
    final summaries = _summaries;
    final items = _summaryItems;
    // Before: the menu's first cloud model, so the phone's row above it is
    // in view when the menu opens centred on the pick.
    final before = items.firstWhere((i) => i.value.id != phoneSummary?.id).value.id;
    final summaryId = saved && phoneSummary != null ? phoneSummary.id : before;
    final speech = AppConstants.transcriptionModels;
    AIModel? byId(List<AIModel> list, String id) => list.where((m) => m.id == id).firstOrNull;

    Widget field<T>(String label, T value, List<RichSelectItem<T>> items,
            {Key? key, String? note, bool labelled = true}) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (labelled) FieldLabel(label),
        KeyedSubtree(
          key: key,
          child: RichSelect<T>(title: label, semanticLabel: label, value: value, items: items, onChanged: (_) {}),
        ),
        if (note != null) FieldNote(note),
      ],
    );

    final children = <Widget>[
      const GroupLabel('Where AI runs'),
      SettingsPanel(
        bottom: HoloSpace.s5,
        child: field<AiPlace>('Where AI runs', place, [
          RichSelectItem(value: AiPlace.phone, label: AiPlace.phone.label, sub: AppText.wherePhoneSub, icon: HoloIcons.lock),
          RichSelectItem(
            value: AiPlace.cloud,
            label: AiPlace.cloud.label,
            sub: 'Everything, including summaries and Ask.',
            icon: HoloIcons.globe,
          ),
          RichSelectItem(value: AiPlace.both, label: AiPlace.both.label, sub: AppText.whereBothSub, icon: HoloIcons.merge),
        ], note: 'Phone models and their settings are in Settings › Local inference.', labelled: false),
      ),
      const GroupLabel('Speech to text'),
      SettingsPanel(
        bottom: HoloSpace.s5,
        child: field<AIModel>(
          'Transcription',
          byId(speech, AppConstants.defaultTranscriptionModel) ?? speech.first,
          _speechItems,
        ),
      ),
      const GroupLabel('Summaries, chat & tags'),
      SettingsPanel(
        bottom: HoloSpace.s5,
        child: field<AIModel>(
          'Summaries',
          byId(summaries, summaryId) ?? summaries.first,
          items,
          key: _summaryField,
        ),
      ),
    ];

    // The menu: grows out of the field, closes back into it.
    final menuOpen = t.ms < _T.pickUp;
    final menuT = menuOpen ? t.span(_T.fieldUp, _T.fieldUp + 220, Curves.linear) : 1 - t.span(_T.pickUp, _T.pickUp + 160, Curves.linear);
    final menuGrow = menuOpen ? HoloMotion.out.transform(menuT) : const FlippedCurve(HoloMotion.out).transform(menuT);
    final menuOpacity = menuOpen ? 1.0 : (menuT / .45).clamp(0.0, 1.0);
    final dialog = t.ms < _T.yesUp ? t.span(_T.dialogIn, _T.dialogIn + 200, HoloMotion.out) : 1 - t.span(_T.yesUp, _T.yesUp + 150);
    final rect = _fieldRect;
    final top = ScrollBlurHeader.heightOf(context);
    final name = _modelName;

    return ExcludeFocus(
      child: DemoPhone(
        view: _settingsView,
        child: SizedBox.fromSize(
          size: DemoPhone.screen,
          child: HoloScreenBackground(
            child: Material(
              type: MaterialType.transparency,
              child: Stack(
                key: _modelsStack,
                children: [
                  SingleChildScrollView(
                    controller: _modelsScroll,
                    padding: EdgeInsets.only(top: top),
                    physics: const NeverScrollableScrollPhysics(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const PageTitle('Models & defaults'),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(HoloSpace.s5, 0, HoloSpace.s5, HoloSpace.s8),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
                        ),
                      ],
                    ),
                  ),
                  ScrollBlurHeader(
                    controller: _modelsScroll,
                    style: ScrollHeaderStyle.hairline,
                    child: BackBar(title: 'Settings', onBack: () {}),
                  ),
                  if (menuGrow > 0 && rect != null && t.within(_T.fieldUp, _T.pickUp + 160)) ...[
                    Positioned.fill(
                      child: ColoredBox(color: Colors.black.withValues(alpha: (h.isDark ? .48 : .28) * menuGrow)),
                    ),
                    Positioned.fill(
                      child: CustomSingleChildLayout(
                        delegate: _MenuPlacement(rect),
                        child: Opacity(
                          opacity: menuOpacity,
                          child: DemoGrow(
                            origin: () => _summaryField.currentContext?.findRenderObject() as RenderBox?,
                            t: menuGrow,
                            radius: 26,
                            child: DemoModelMenu(
                              items: items,
                              title: 'Summaries',
                              selectedId: before,
                              heldId: phoneSummary?.id,
                              heldKey: _phoneRow,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (dialog > 0) ...[
                    Positioned.fill(child: ColoredBox(color: h.scrim.withValues(alpha: h.scrim.a * dialog))),
                    Positioned.fill(
                      child: Center(
                        child: Opacity(
                          opacity: dialog.clamp(0.0, 1.0),
                          child: Transform.scale(
                            scale: .96 + .04 * dialog,
                            child: ConfirmDialog(
                              key: _dialog,
                              title: AppText.switchToBothTitle,
                              message: AppText.switchToBothPhoneModel(name),
                              confirmLabel: AppText.switchToBoth,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                  DemoToastSlot(
                    child: DemoToast(
                      message: 'Model saved',
                      // pickJobModel's line for a phone model.
                      sub: '$name · on this phone · Free',
                      kind: ToastKind.success,
                      clock: t,
                      inAt: _T.yesUp + 100,
                      outAt: _T.endA - 200,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The centre of the "Summary" label, from the tab bar's start edge
  /// (QuietTabs: 12 bar padding, 12 tab padding), as recording_tabs_demo.
  DemoAnchor _summaryTab(BuildContext context, {Offset nudge = Offset.zero}) {
    final style = context.holo.textStyles.rowTitle.copyWith(letterSpacing: -0.16);
    final p = TextPainter(text: TextSpan(text: 'Summary', style: style), textDirection: TextDirection.ltr, maxLines: 1)
      ..layout();
    final x = HoloSpace.s3 + HoloSpace.s3 + p.width / 2;
    p.dispose();
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return DemoAnchor.key(
      _tabBar,
      align: rtl ? Alignment.topRight : Alignment.topLeft,
      nudge: Offset(x, DemoRecordingPage.tabsHeight / 2) * DemoPhone.scale + nudge,
    );
  }

  /// A recording transcribed on the phone: the line over its transcript,
  /// then (a tap on Summary) its summary written on the phone.
  Widget _recording(DemoClock t) {
    final onSummary = t.within(_T.summaryUp, _T.period.toDouble());
    final i = onSummary ? 0 : 1;
    if (_tabs.index != i) _tabs.index = i;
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
    final summary = _summaryView;
    final fade = t.span(_T.summaryUp, _T.summaryUp + HoloMotion.tabFade.inMilliseconds);
    return ExcludeFocus(
      child: DemoPhone(
        view: DemoPhone.screen.height,
        child: SizedBox.fromSize(
          size: DemoPhone.screen,
          child: DemoRecordingPage(
            tabs: _tabs,
            tabBarKey: _tabBar,
            playing: false,
            position: _position,
            duration: _duration,
            title: _title,
            body: DemoOverflow(child: onSummary ? Opacity(opacity: fade, child: summary) : panel),
          ),
        ),
      ),
    );
  }
}

/// rich_menu_route's `_MenuPlacement` for a field's menu (not full width):
/// as wide as the field (300 at least), 12 from the sides, 8 from the field,
/// under it when it fits there, else above, within 8 dp of the top and 16 of
/// the bottom.
class _MenuPlacement extends SingleChildLayoutDelegate {
  const _MenuPlacement(this.field);
  final Rect field;

  static const double _pad = 12, _gap = 8;

  double _below(Size size) => size.height - 16 - (field.bottom + _gap);
  double _above() => field.top - _gap - _gap;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final size = constraints.biggest;
    final w = math.min(size.width - _pad * 2, math.max(field.width, 300.0));
    return BoxConstraints(minWidth: w, maxWidth: w, maxHeight: math.max(_below(size), _above()));
  }

  @override
  Offset getPositionForChild(Size size, Size child) {
    final below = _below(size), above = _above();
    final roomier = math.max(below, above);
    final under = child.height < roomier ? child.height <= below : below > above;
    final top = under ? field.bottom + _gap : field.top - _gap - child.height;
    final left = (field.left + (field.width - child.width) / 2).clamp(_pad, math.max(_pad, size.width - _pad - child.width));
    return Offset(left.toDouble(), top);
  }

  @override
  bool shouldRelayout(_MenuPlacement old) => old.field != field;
}
