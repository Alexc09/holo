// Help demo, iPhone: the "While you're away" page as an iPhone shows it.
// Help picks it over [BackgroundDemo] when helpOnIphone() is true
// (help_pages.dart); Android's demo is untouched.
//
// The top of the phone (DemoPhone, the top 530 dp, a little smaller), on the
// same home screen and status bar as Android's demo. As the app and iOS
// behave (BackgroundWorkKeeper with IosBackgroundWorkBackend,
// ios/Runner/BackgroundWork.swift, AppDelegate.postJobNotification):
// - The transcription runs inside iOS's own background task
//   (BGContinuedProcessingTask). iOS shows its progress in a system banner:
//   the title "holo" (BackgroundWorkKeeper.title), the job text as the
//   subtitle (transcriptionNotificationText: 'Transcribing “Weekly sync” ·
//   32% · 1/4 parts'), a progress bar from the text's percent
//   (workProgressOf) and iOS's stop button, which stops every job. holo adds
//   no button of its own, so there is no "Stop transcribing" here. Updated at
//   most once a second.
// - When the job ends, "Transcript ready" / "Weekly sync" comes as a normal
//   notification banner at the top (posted while holo is off screen). The
//   progress stays about 3 s more (stopGrace, as on Android), so it is still
//   there, under the banner, when the finger taps.
// - The tap opens the recording, growing out of the banner: a transcript
//   with no summary yet opens on the Transcript tab, at the top of the page.
// Not shown: a swipe from the app switcher ends iOS's task and the jobs; the
// row then says "Stopped when the app closed" with Retry (the tip says so).
//
// Real widgets: the app's texts (transcriptionNotificationText,
// BackgroundWorkKeeper.title, the "Transcript ready" title), HoloLogo for the
// app icon, and the recording page at its top (recording_top_demo.dart).
// Stand-ins: the home screen and status bar (shared with Android's demo),
// iOS's progress banner and the notification banner: plain look-alikes in
// shape and colour, nothing of Apple's own art.

part of 'background_demo.dart';

class BackgroundDemoIphone extends StatelessWidget {
  const BackgroundDemoIphone({super.key, this.active = true});
  final bool active;

  static const semantics =
      'Animation: on the phone’s home screen, iOS shows holo’s progress at the top: Weekly sync being transcribed, '
      'part by part, with a progress bar and a stop button. Transcript ready arrives above it, the finger taps it, '
      'and the recording opens.';

  @override
  Widget build(BuildContext context) => DemoLoop(
        period: const Duration(milliseconds: 10800),
        keyFrame: _IT.tapDown,
        active: active,
        semanticsLabel: semantics,
        builder: (context, clock) => _IphoneStage(clock: clock),
      );
}

/// The timeline (ms).
abstract final class _IT {
  static const live = 500.0; // iOS's progress banner comes down (350 ms)
  static const firstStep = 1000.0; // then a step a second (_steps)
  static const ready = 4800.0; // the job is done: "Transcript ready" comes down
  static const tapDown = 6300.0, open = tapDown + 120;
  static const back = 10200.0; // fade back to the home screen (300 ms)
}

/// The job text at step [i] of [_steps], as the app sends it to iOS.
String _stepText(int i) {
  final step = _steps[i];
  return transcriptionNotificationText(
    DemoWeeklySync.title,
    TranscriptionProgress(phase: step.$1, progress: step.$2, totalChunks: 4, completedChunks: step.$3),
    percent: (step.$2 * 100).round(),
  );
}

/// The bar at step [i]: the text's percent, as workProgressOf reads it;
/// a step whose text has none ("Finishing …") keeps the one before, as iOS
/// keeps the last value.
double _stepBar(int i) {
  final percent = (_steps[i].$2 * 100).round();
  if (_stepText(i).contains('$percent%')) return percent / 100;
  return i == 0 ? 0 : _stepBar(i - 1);
}

/// System banner colours (look-alikes): iOS's dark progress banner, the
/// light notification banner, their inks.
const _liveCard = Color(0xF21C1C1E);
const _liveInk = Color(0xFFFFFFFF);
const _liveInkMuted = Color(0xB3FFFFFF);
const _liveTrack = Color(0x40FFFFFF);
const _liveButton = Color(0x33FFFFFF);
const _bannerCard = Color(0xF2F5F5F7);
const _bannerInk = Color(0xFF1C1C1E);
const _bannerInkMuted = Color(0xFF3C3C43);

class _IphoneStage extends StatefulWidget {
  const _IphoneStage({required this.clock});
  final DemoClock clock;

  @override
  State<_IphoneStage> createState() => _IphoneStageState();
}

class _IphoneStageState extends State<_IphoneStage> with SingleTickerProviderStateMixin {
  final _readyBanner = GlobalKey();
  final _position = ValueNotifier(Duration.zero);
  // A finished transcript with no summary yet opens on the Transcript tab.
  late final TabController _tabs = TabController(length: 3, vsync: this, initialIndex: 1);

  @override
  void dispose() {
    _tabs.dispose();
    _position.dispose();
    super.dispose();
  }

  RenderBox? _bannerBox() {
    final r = _readyBanner.currentContext?.findRenderObject();
    return r is RenderBox && r.attached && r.hasSize ? r : null;
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.clock;
    const screen = DemoPhone.screen;

    final index = ((t.ms - _IT.firstStep) / 1000).floor().clamp(0, _steps.length - 1);
    final running = _stepText(index);
    // The bar eases to each new value (iOS animates it).
    final before = index == 0 ? 0.0 : _stepBar(index - 1);
    final bar = before + (_stepBar(index) - before) * t.span(_IT.firstStep + index * 1000, _IT.firstStep + index * 1000 + 300);

    final live = t.span(_IT.live, _IT.live + 350, Curves.easeOutCubic);
    final ready = t.span(_IT.ready, _IT.ready + 350, Curves.easeOutCubic);
    // The app grows out of the banner (about 450 ms), then holds.
    final open = t.ms >= _IT.open && t.ms < _IT.back + 300;
    final grow = t.span(_IT.open, _IT.open + 450, Curves.easeInOutCubic);
    final home = t.ms >= _IT.back ? t.span(_IT.back, _IT.back + 300) : 0.0;

    final colors = orderedSpeakerColors(context, DemoWeeklySync.lines);
    final page = DemoRecordingTop(
      tabs: _tabs,
      position: _position,
      cost: 0.14,
      panel: DemoTranscriptPanel(
        top: HoloSpace.s4,
        chips: [for (final s in DemoWeeklySync.lines.take(2)) demoChip(s, colors[s.speakerId]!)],
        lines: [for (final s in DemoWeeklySync.lines) demoLine(s, colors[s.speakerId]!)],
      ),
    );

    // Each banner comes down from above the screen as it fades in.
    Widget comeDown(double v, Widget child) => Transform.translate(
          offset: Offset(0, -24 * (1 - v)),
          child: Opacity(opacity: v, child: child),
        );

    final phone = Stack(
      children: [
        const Positioned.fill(child: _HomeScreen()),
        if (live > 0 && !(open && grow >= 1))
          Positioned(
            top: 44,
            left: 10,
            right: 10,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (ready > 0)
                  ClipRect(
                    child: Align(
                      alignment: Alignment.topCenter,
                      heightFactor: ready,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: comeDown(
                          ready,
                          _NotificationBanner(key: _readyBanner, title: 'Transcript ready', text: DemoWeeklySync.title),
                        ),
                      ),
                    ),
                  ),
                comeDown(live, _ProgressBanner(title: BackgroundWorkKeeper.title, text: running, progress: bar)),
              ],
            ),
          ),
        if (open)
          Positioned.fill(
            child: DemoGrow(
              origin: _bannerBox,
              t: grow,
              radius: 0,
              originRadiusMax: 24,
              child: ColoredBox(
                color: context.holo.background,
                child: Opacity(opacity: ((grow - .2) / .5).clamp(0.0, 1.0), child: HoloScreenBackground(child: page)),
              ),
            ),
          ),
        if (home > 0) Positioned.fill(child: Opacity(opacity: home, child: const _HomeScreen())),
      ],
    );

    return ExcludeFocus(
      child: Stack(
        children: [
          DemoPhone(view: _view, child: SizedBox.fromSize(size: screen, child: phone)),
          Positioned.fill(
            child: DemoFingerLayer(
              clock: t,
              moves: [
                // Tap "Transcript ready".
                FingerMove(
                  from: DemoAnchor.key(_readyBanner, nudge: const Offset(30, 120)),
                  to: DemoAnchor.key(_readyBanner, nudge: const Offset(30, 0)),
                  inA: 5700,
                  moveA: 5800,
                  moveB: 6150,
                  downA: _IT.tapDown,
                  outA: _IT.open + 100,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The app icon as iOS draws it beside a banner: a rounded white tile with
/// holo's mark.
class _AppIcon extends StatelessWidget {
  const _AppIcon();

  @override
  Widget build(BuildContext context) => Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(9)),
        alignment: Alignment.center,
        child: const HoloLogo(size: 24, gradient: true),
      );
}

/// iOS's progress for holo's background task (a look-alike): the app icon,
/// [title] and [text] (two lines at most), a progress bar at [progress] and
/// the round stop button.
class _ProgressBanner extends StatelessWidget {
  const _ProgressBanner({required this.title, required this.text, required this.progress});

  final String title;
  final String text;
  final double progress;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
      decoration: BoxDecoration(color: _liveCard, borderRadius: BorderRadius.circular(28)),
      child: Row(
        children: [
          const _AppIcon(),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, maxLines: 1, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: _liveInk, height: 1.3)),
                Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: _liveInkMuted, height: 1.3)),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: SizedBox(
                    height: 4,
                    width: double.infinity,
                    child: Stack(
                      children: [
                        const Positioned.fill(child: ColoredBox(color: _liveTrack)),
                        FractionallySizedBox(
                          widthFactor: progress.clamp(0.0, 1.0),
                          alignment: AlignmentDirectional.centerStart,
                          child: const ColoredBox(color: _liveInk, child: SizedBox.expand()),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Container(
            width: 34,
            height: 34,
            decoration: const BoxDecoration(color: _liveButton, shape: BoxShape.circle),
            alignment: Alignment.center,
            child: const Icon(Icons.stop_rounded, size: 20, color: _liveInk),
          ),
        ],
      ),
    );
  }
}

/// A notification banner at the top of an iPhone (a look-alike): the app
/// icon, then [title] in bold and [text] under it.
class _NotificationBanner extends StatelessWidget {
  const _NotificationBanner({super.key, required this.title, required this.text});

  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(color: _bannerCard, borderRadius: BorderRadius.circular(24)),
      child: Row(
        children: [
          const _AppIcon(),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: _bannerInk, height: 1.3)),
                Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, color: _bannerInkMuted, height: 1.3)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
