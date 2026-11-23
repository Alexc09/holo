// Help demo: name the speakers from voice profiles while transcribing (D1).
// One 11.5 s loop on the recording page, the phone's lower 470 dp, a little
// smaller (DemoPhone view). The page starts scrolled to its end: an
// untranscribed recording scrolls only ~43 dp on the 683 dp phone, and
// that's what brings the card's Transcribe above the fold.
// - "Design review" isn't transcribed yet: the Transcript tab shows "Not
//   transcribed yet" (Gemini 3.5 Transcribe, about its cost) and Transcribe.
//   The finger holds Transcribe (1.1.8): "Transcribe with…" grows out of it
//   (the speech models, today's Gemini 3.5 Transcribe ticked, the note
//   "Also becomes the default in Settings › Models & defaults."), and it
//   taps Gemini 3.5 Transcribe; the menu closes back into the button and the
//   recording transcribes as a tap would.
// - "Any known speakers?" rises from below (trayOpen spring, over the
//   strong scrim; Transcribe on the card has no origin to grow from), with
//   the saved people Sarah, Mike and Emily as chips and Gemini's cost line
//   ("Asks Gemini Flash who's speaking in each piece", then "· about $X
//   more" once someone is ticked, and Why?). The finger ticks Sarah, then
//   Mike, then taps Transcribe.
// - The tray sinks (trayClose) and the card turns into the progress card
//   ("Transcribing", the percent running up, and Stop transcribing where
//   Transcribe was; the page, now shorter than the phone, springs back to
//   its top), then the transcript: the
//   chips Mike and Sarah with the voice mark, "Matched from voice profiles ·
//   wrong? Rename or merge" under them, and their lines. The meta line gains
//   "2 speakers" and the tags row "Suggest tags". A pause, then the page
//   fades and it starts over.
// Reduced motion: the tray with Sarah and Mike ticked and the cost line,
// the touch mark on the tray's Transcribe.
//
// Real widgets: RecordingTopBar + RecordingBarIcon, PlayerCardView, TagChips
// (its tags provider overridden with no tags), RecordingTabsBar,
// TranscribeCta, TranscriptionProgressIndicator (with its
// StopTranscribingButton), the menu's rows (RichMenuRow from
// modelSelectItems, kSpeechModelGroups) in DemoModelMenu (rich_menu_route's
// card, demo_model_menu.dart), the tray's own chrome
// (DemoTray), WhoIsInBody (who_is_in.dart: the step's real body, given fixed
// people and picks), HoloPrimaryButton / HoloTonalButton / HoloLogoLeading,
// TranscriptToolsRow, SpeakerChipRow, SpeakerChip (matchedFrom: the voice
// mark), EditableSegmentTile (demoLine). Drawn to match (private): the
// header's Column (transcript_viewer_screen `_Header`, as
// recording_top_demo.dart), the step footer's two halves (who_is_in.dart
// `_Actions`) and the note under the chips (transcript_tab.dart
// `_VoiceMatchNote`).

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/api_provider.dart';
import '../../../core/config/app_text.dart';
import '../../../core/database/app_database.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/duration_formatter.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/rich_select.dart' show aboutCostSentence;
import '../../../core/widgets/scroll_blur_header.dart' show ScrollBlurHeader;
import '../../home/widgets/home_formatting.dart' as home_fmt;
import '../../settings/widgets/model_select.dart' show kSpeechModelGroups, modelSelectItems;
import '../../transcription/providers/tag_provider.dart';
import '../../transcription/screens/transcript_viewer_screen.dart' show RecordingBarIcon, RecordingTabsBar, RecordingTopBar;
import '../../transcription/widgets/audio_player_bar.dart' show PlayerCardView;
import '../../transcription/widgets/tag_chips.dart';
import '../../transcription/widgets/transcript_states.dart'
    show HoloLogoLeading, HoloPrimaryButton, HoloTonalButton, TranscribeCta, orderedSpeakerColors;
import '../../transcription/widgets/transcript_tab.dart' show SpeakerChip, SpeakerChipRow, TranscriptToolsRow;
import '../../transcription/widgets/transcription_progress_indicator.dart';
import '../../transcription/widgets/waveform_scrubber.dart' show waveformBars;
import '../../voices/models/voice_models.dart';
import '../../voices/widgets/who_is_in.dart' show WhoIsInBody;
import 'chat_demo.dart' show DemoFind;
import 'demo_kit.dart';
import 'demo_model_menu.dart';
import 'recording_page_demo.dart' show demoLine;
import 'recording_top_demo.dart' show DemoGrow;

class NameSpeakersDemo extends StatelessWidget {
  const NameSpeakersDemo({super.key, this.active = true});
  final bool active;

  static const semantics =
      'Animation: on a recording that isn’t transcribed yet, a finger holds Transcribe. Transcribe with… lists the '
      'speech models; it taps Gemini 3.5 Transcribe. Any known speakers? asks '
      'to tick anyone you’ve saved who speaks in this recording, and shows the saved people Sarah, Mike and '
      'Emily. It ticks Sarah and Mike, the cost line says how much more Gemini Flash adds, and it taps '
      'Transcribe. While it transcribes, Stop transcribing takes Transcribe’s place. The transcript comes back with '
      'Sarah and Mike named, and a '
      'line says Matched from voice profiles.';

  @override
  Widget build(BuildContext context) => DemoLoop(
        period: const Duration(milliseconds: _StageState._period),
        keyFrame: _StageState._still,
        active: active,
        semanticsLabel: semantics,
        builder: (context, clock) => _Stage(clock: clock),
      );
}

/// The fixture: "Design review", 18:40, Mike and Sarah; three saved people.
abstract final class _Fixture {
  static const id = 'demo-design-review';
  static const title = 'Design review';
  static const duration = Duration(minutes: 18, seconds: 40);
  static const model = AppConstants.transcriptionModelGemini;
  static const provider = ApiProvider.gemini;

  static final lines = [
    demoSegment(1, 'A', 'Mike', 4, 9, 'Let’s go over the new home screen.'),
    demoSegment(2, 'B', 'Sarah', 9, 16, 'Search is at the top now, one tap away.'),
    demoSegment(3, 'A', 'Mike', 16, 20, 'Nice. Does it work with one hand?'),
    demoSegment(4, 'B', 'Sarah', 20, 24, 'Yes, pull down anywhere to search.'),
  ];

  // Colours as the Voice profiles demo: Mike 0, Sarah 1 (and here, in the
  // transcript, Mike speaks first).
  static final people = [
    _person('sarah', 'Sarah', 1, const [12000, 10000]),
    _person('mike', 'Mike', 0, const [18000]),
    _person('emily', 'Emily', 2, const [9000]),
  ];

  static VoicePerson _person(String id, String name, int color, List<int> clips) => VoicePerson(
        profile: VoiceProfile(id: id, name: name, colorIndex: color, sortOrder: color, createdAt: DateTime(2026)),
        clips: [
          for (final (i, ms) in clips.indexed)
            ProfileClip(
              id: '$id-$i',
              profileId: id,
              fileName: '$id-$i.m4a',
              durationMs: ms,
              source: VoiceClipSource.recording,
              orderIndex: i,
              createdAt: DateTime(2026),
            ),
        ],
      );

  /// `_Header._meta`: "Today, 9:05 AM · 18:40 · Default", with
  /// "2 speakers" once transcribed.
  static String meta({required bool transcribed}) {
    final now = DateTime.now();
    final at = DateTime(now.year, now.month, now.day, 9, 5);
    return [
      '${home_fmt.formatDay(at)}, ${home_fmt.formatTime(at)}',
      DurationFormat.length(duration),
      if (transcribed) '2 speakers',
      'Default',
    ].join(' · ');
  }

  static final bars = waveformBars(id);
}

class _Stage extends StatefulWidget {
  const _Stage({required this.clock});
  final DemoClock clock;

  @override
  State<_Stage> createState() => _StageState();
}

class _StageState extends State<_Stage> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 3, vsync: this, initialIndex: 1);
  final _position = ValueNotifier(Duration.zero);
  final _card = GlobalKey();
  final _tray = GlobalKey();
  final _stack = GlobalKey();
  final _pickRow = GlobalKey();

  /// "Transcribe with…"'s rows, made once rather than every frame.
  late final _menuItems = modelSelectItems(AppConstants.transcriptionModels, groups: kSpeechModelGroups);

  /// Where the card's Transcribe sits on the phone (its top), read after
  /// layout: the menu ends 8 dp above it.
  double? _buttonTop;

  // Timeline (ms).
  static const _period = 11500;
  // The hold on Transcribe: "Transcribe with…" opens once it counts as a
  // long-press (500 ms), the finger taps today's model and it closes.
  static const _holdDown = 800.0, _menuUp = _holdDown + 500;
  static const _pickTap = 2300.0, _menuClose = _pickTap + 120;
  // Then the taps as the design's helpNsLoop (D3: 1.2, 0.7 and 0.8 s apart).
  static const _trayUp = _menuClose + 250;
  static const _sarahTap = 3500.0, _mikeTap = 4200.0; // ticked on release
  static const _goTap = 5000.0;
  static const _closed = _goTap + 150; // the tray sinks
  static const _working = _closed + 100, _done = 7300.0; // the progress card
  static const _resetA = 11000.0, _resetB = 11250.0;

  /// Reduced motion: both ticked, the cost line, before Transcribe.
  static const _still = 4800.0;

  /// The stage shows the phone's lower 470 dp, a little smaller than the
  /// usual 435 dp window: the title down to the card's Transcribe.
  static const double _view = 470;

  static final _trayIn = SpringCurve(HoloMotion.trayOpen, const Duration(milliseconds: 520));
  static final _trayOut = SpringCurve(HoloMotion.trayClose, const Duration(milliseconds: 400));

  static bool _isButton(Widget w) => w is HoloPrimaryButton;

  RenderBox? _button() => DemoFind(_card, _isButton).box();

  void _measure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final b = _button(), stack = _stack.currentContext?.findRenderObject();
      if (!mounted || b == null || stack is! RenderBox || !stack.attached) return;
      final top = b.localToGlobal(Offset.zero, ancestor: stack).dy;
      if (_buttonTop == null || (top - _buttonTop!).abs() > .5) setState(() => _buttonTop = top);
    });
  }
  static bool _isText(Widget w, String s) => w is Text && w.data == s;

  @override
  void dispose() {
    _tabs.dispose();
    _position.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.clock;
    final h = context.holo;
    final menuOpen = t.ms < _menuClose;
    final menuT = menuOpen ? t.span(_menuUp, _menuUp + 220, Curves.linear) : 1 - t.span(_menuClose, _menuClose + 160, Curves.linear);
    final menuGrow = menuOpen ? HoloMotion.out.transform(menuT) : const FlippedCurve(HoloMotion.out).transform(menuT);
    final menuOpacity = menuOpen ? 1.0 : (menuT / .45).clamp(0.0, 1.0);
    if (t.ms < _menuClose + 200) _measure();
    final page = t.ms < _resetA ? 1.0 : (t.ms < _resetB ? 1 - t.span(_resetA, _resetB) : t.span(_resetB, _resetB + 250));

    final picked = {
      if (t.after(_sarahTap + 120)) 'sarah',
      if (t.after(_mikeTap + 120)) 'mike',
    };
    final trayY = t.ms < _closed ? 1 - t.span(_trayUp, _trayUp + 520, _trayIn) : t.span(_closed, _closed + 400, _trayOut);
    final scrim = t.ms < _closed
        ? t.span(_trayUp, _trayUp + HoloMotion.s.inMilliseconds)
        : 1 - t.span(_closed, _closed + HoloMotion.xs.inMilliseconds);
    // The tab swaps its card at once (no fade): the progress card, then the
    // transcript. The progress card is shorter than the page, so the list
    // springs back from its end to the top (BouncingScrollPhysics).
    final working = t.after(_working);
    final done = t.after(_done);
    final scroll = _Page.endScroll * (1 - t.span(_working, _working + 450));

    return Stack(
      children: [
        DemoPhone(
          top: DemoPhone.screen.height - _view,
          view: _view,
          child: Stack(
            key: _stack,
            children: [
              Opacity(
                opacity: page,
                child: _Page(
                  tabs: _tabs,
                  position: _position,
                  cardKey: _card,
                  working: working,
                  done: done,
                  scroll: scroll,
                  percent: (100 * t.span(_working + 150, _done - 100, Curves.easeInOut)).round(),
                ),
              ),
              // "Transcribe with…": full width less 12 a side, ending 8 dp
              // above the held button, over the menu's own scrim.
              if (menuGrow > 0 && t.within(_menuUp, _menuClose + 160) && _buttonTop != null) ...[
                Positioned.fill(
                  child: ColoredBox(color: Colors.black.withValues(alpha: (h.isDark ? .48 : .28) * menuGrow)),
                ),
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: DemoPhone.screen.height - _buttonTop! + 8,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: _buttonTop! - (DemoPhone.screen.height - _view) - 16),
                    child: Opacity(
                      opacity: menuOpacity,
                      child: DemoGrow(
                        origin: _button,
                        t: menuGrow,
                        radius: 26,
                        child: DemoModelMenu(
                          items: _menuItems,
                          title: AppText.transcribeWith,
                          note: AppText.transcribeWithNote,
                          selectedId: _Fixture.model,
                          selectedKey: _pickRow,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
              _Scrim(color: h.scrimStrong, t: scrim),
              // Stays mounted (invisible at rest) so the finger's anchors
              // read their keys while it fades out.
              Positioned(
                left: HoloSpace.s4,
                right: HoloSpace.s4,
                bottom: HoloSpace.s4,
                child: Visibility.maintain(
                  visible: trayY < 1,
                  child: FractionalTranslation(
                    // Its own height plus 48 below the stage, as MorphingTray.
                    translation: Offset(0, trayY * 1.25),
                    child: KeyedSubtree(
                      key: _tray,
                      child: DemoTray(
                        title: 'Any known speakers?',
                        body: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            WhoIsInBody(
                              people: _Fixture.people,
                              picked: picked,
                              model: _Fixture.model,
                              provider: _Fixture.provider,
                              recordingSec: _Fixture.duration.inSeconds,
                            ),
                            // The step's pinned footer (16 above it, the
                            // body's padding below), who_is_in.dart `_Actions`.
                            const SizedBox(height: HoloSpace.s4),
                            Row(
                              children: [
                                Expanded(child: HoloTonalButton(label: 'Nobody I’ve saved', expand: true, onTap: () {})),
                                const SizedBox(width: HoloSpace.s2),
                                Expanded(
                                  child: HoloPrimaryButton(
                                    label: 'Transcribe',
                                    expand: true,
                                    leading: HoloLogoLeading(color: h.onGradient),
                                    onTap: () {},
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Positioned.fill(
          child: DemoFingerLayer(
            clock: t,
            moves: [
              if (t.still)
                // The still frame marks the tray's Transcribe.
                FingerMove(from: DemoFind(_tray, _isButton), inA: 0, moveA: 0, moveB: 0, downA: 0, outA: _period.toDouble())
              else ...[
                // Hold Transcribe until the menu opens.
                FingerMove(
                  from: DemoFind(_card, _isButton, nudge: const Offset(30, 60)),
                  to: DemoFind(_card, _isButton),
                  inA: 300,
                  moveA: 350,
                  moveB: 700,
                  downA: _holdDown,
                  holdB: _menuUp,
                  outA: _menuUp + 100,
                ),
                // Today's model in the menu.
                FingerMove(
                  from: DemoAnchor.key(_pickRow, nudge: const Offset(40, 80)),
                  to: DemoAnchor.key(_pickRow, nudge: const Offset(40, 0)),
                  inA: _pickTap - 700,
                  moveA: _pickTap - 650,
                  moveB: _pickTap - 150,
                  downA: _pickTap,
                  outA: _pickTap + 200,
                ),
                FingerMove(
                  from: DemoFind(_tray, (w) => _isText(w, 'Sarah'), nudge: const Offset(20, 60)),
                  to: DemoFind(_tray, (w) => _isText(w, 'Sarah')),
                  inA: _sarahTap - 450,
                  moveA: _sarahTap - 400,
                  moveB: _sarahTap - 100,
                  downA: _sarahTap,
                  outA: _sarahTap + 200,
                ),
                FingerMove(
                  from: DemoFind(_tray, (w) => _isText(w, 'Mike'), nudge: const Offset(20, 60)),
                  to: DemoFind(_tray, (w) => _isText(w, 'Mike')),
                  inA: _mikeTap - 450,
                  moveA: _mikeTap - 400,
                  moveB: _mikeTap - 100,
                  downA: _mikeTap,
                  outA: _mikeTap + 200,
                ),
                FingerMove(
                  from: DemoFind(_tray, _isButton, nudge: const Offset(20, 50)),
                  to: DemoFind(_tray, _isButton),
                  inA: _goTap - 450,
                  moveA: _goTap - 400,
                  moveB: _goTap - 100,
                  downA: _goTap,
                  outA: _goTap + 200,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// A route's barrier: [color] at [t].
class _Scrim extends StatelessWidget {
  const _Scrim({required this.color, required this.t});
  final Color color;
  final double t;

  @override
  Widget build(BuildContext context) {
    if (t <= 0) return const SizedBox.shrink();
    return Positioned.fill(child: ColoredBox(color: color.withValues(alpha: color.a * t.clamp(0.0, 1.0))));
  }
}

/// The recording page at its top on a [DemoPhone.screen]-sized box: the top
/// bar, the header (player card, title, meta, tags), the tabs on Transcript,
/// and the tab's panel: the "Not transcribed yet" card, cross-fading to the
/// progress card at [working] and to the named transcript at [done].
class _Page extends StatelessWidget {
  const _Page({
    required this.tabs,
    required this.position,
    required this.cardKey,
    required this.working,
    required this.done,
    required this.scroll,
    required this.percent,
  });

  final TabController tabs;
  final ValueNotifier<Duration> position;
  final GlobalKey cardKey;
  final bool working, done;
  final double scroll;
  final int percent;

  /// The page scrolled to its end: on this 683 dp phone the card's
  /// Transcribe sits below the fold at scroll 0 (the list ends 16 below the
  /// card, so it scrolls about 43 dp).
  static const double endScroll = 40;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final t = h.textStyles;
    final transcribed = done;
    final model = AppConstants.transcriptionModels.where((m) => m.id == _Fixture.model).first;
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(HoloSpace.screenSide, 0, HoloSpace.screenSide, HoloSpace.s4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PlayerCardView(
            bars: _Fixture.bars,
            playing: false,
            position: position,
            duration: _Fixture.duration,
            speed: 1,
            onToggle: () {},
            onSeek: (_) {},
            onSkip: (_) {},
            onSpeed: () {},
            cost: 0,
            onCost: (_) {},
          ),
          const SizedBox(height: HoloSpace.s5),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s1),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: double.infinity,
                  child: Text(_Fixture.title, style: t.dialogTitle, maxLines: 3, overflow: TextOverflow.ellipsis),
                ),
                const SizedBox(height: HoloSpace.s2),
                Text.rich(HoloType.tabularDigits(_Fixture.meta(transcribed: transcribed), t.meta)),
                const SizedBox(height: HoloSpace.s3),
                ProviderScope(
                  overrides: [
                    tagsForRecordingProvider.overrideWith((ref, id) => Stream.value(const <RecordingTag>[])),
                  ],
                  child: TagChips(recordingId: _Fixture.id, hasTranscript: transcribed),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    final cta = KeyedSubtree(
      key: cardKey,
      child: TranscribeCta(
        providerLabel: model.providerLabel,
        modelLabel: model.displayName,
        estimate: aboutCostSentence(
          ApiPricing.calculateTranscriptionCost(_Fixture.duration.inSeconds, model: _Fixture.model),
          'for this recording',
        ),
        onTranscribe: () {},
        onPickModel: (_) {},
      ),
    );
    final progress = TranscriptionProgressIndicator(
      percent: percent,
      elapsed: Duration(milliseconds: percent * 400),
      onStop: () {},
    );

    final colors = orderedSpeakerColors(context, _Fixture.lines);
    Color color(TranscriptSegment s) => colors[s.speakerId] ?? h.speakerColorAt(0);
    final transcript = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TranscriptToolsRow(onSearch: () {}, onSelect: () {}, onEdit: () {}),
        SpeakerChipRow(
          children: [
            for (final s in _Fixture.lines.take(2))
              SpeakerChip(
                name: s.speakerLabel,
                label: s.speakerLabel,
                color: color(s),
                matchedFrom: s.speakerLabel,
                onTap: () {},
                speakerId: s.speakerId,
              ),
          ],
        ),
        const _VoiceMatchNote(),
        const SizedBox(height: HoloSpace.s3),
        for (final s in _Fixture.lines) demoLine(s, color(s)),
      ],
    );

    final panel = done ? transcript : (working ? progress : cta);

    return Stack(
      children: [
        DemoOverflow(
          child: Transform.translate(
            offset: Offset(0, -scroll),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: HoloSpace.topBar),
                header,
                // 48 dp of tabs plus their 16 dp fade: the panel's own 16
                // (`.tabpanel`) starts under the tabs, where the fade ends.
                RecordingTabsBar(controller: tabs, height: 48),
                Padding(padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s5), child: panel),
              ],
            ),
          ),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: RecordingTopBar(
            title: _Fixture.title,
            showTitle: false,
            veilProgress: ScrollBlurHeader.progressFor(scroll),
            onBack: () {},
            trailing: [
              RecordingBarIcon(icon: HoloIcons.share, label: 'Export or share', onTap: () {}),
              RecordingBarIcon(icon: HoloIcons.more, label: 'More', onTap: () {}),
            ],
          ),
        ),
      ],
    );
  }
}

/// transcript_tab.dart `_VoiceMatchNote`: the voice mark and the plain line
/// under the chips while a speaker is named from a profile.
class _VoiceMatchNote extends StatelessWidget {
  const _VoiceMatchNote();

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    return Padding(
      padding: const EdgeInsets.fromLTRB(HoloSpace.s1, HoloSpace.s2, HoloSpace.s1, 0),
      child: Row(
        children: [
          HoloIcon(HoloIcons.voiceMark, size: 16, color: holo.accentInk),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              'Matched from voice profiles · wrong? Rename or merge',
              style: holo.textStyles.caption.copyWith(color: holo.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}
