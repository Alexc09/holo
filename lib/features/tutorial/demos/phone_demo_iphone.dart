// Help demo, iPhone: the "On this phone" page as an iPhone shows it. Help
// picks it over [PhoneDemo] when helpOnIphone() is true (help_pages.dart).
//
// The same scenes and timeline as [PhoneDemo], with the app's iPhone
// behaviour (localAiOnIphone(): the GPU waits for a real-iPhone test):
// - the Download step runs no GPU check, so it shows no GPU line
//   (phone_setup.dart gives PhoneSetupView.noGpuCheck);
// - Settings › Local inference shows Tags, gists and summaries run on as CPU, the GPU item greyed
//   out with AppText.gpuNotOnIphone, and no GPU check card
//   (local_inference_page.dart's _TagsPanel), so the scene ends on the Tags
//   panel: no Detect again.

part of 'phone_demo.dart';

class PhoneDemoIphone extends StatelessWidget {
  const PhoneDemoIphone({super.key, this.active = true});
  final bool active;

  /// [PhoneDemo.semantics] without the GPU check.
  static String get semantics =>
      'Animation: in setup, Where should holo run AI? starts on In the cloud. A finger picks Both '
      'and taps Continue. On the Download step the finger taps Download and each phone '
      'model gets its own progress bar. Then, in Settings, Local inference, tags, gists and summaries run on the CPU. Last, a recording '
      'transcribed on the phone says X-ASR, on this phone, Free, over its '
      'transcript, and its summary, written on the phone, says Written on this phone, $_modelName. Then, in '
      'Settings, Models and defaults, with AI in the cloud, it picks $_modelName on this phone for summaries; '
      'holo asks Switch to Both?, it taps Switch to Both, and Where AI runs becomes Both.';

  @override
  Widget build(BuildContext context) => DemoLoop(
        period: const Duration(milliseconds: _T.period),
        keyFrame: _T.downloadDown,
        active: active,
        semanticsLabel: semantics,
        builder: (context, clock) => _Stage(clock: clock, iphone: true),
      );
}
