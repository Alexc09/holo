// Settings › Local inference's Speed and Advanced (HANDOFF 6.12): the CPU
// cores slider with this phone's CPU in its help, then Advanced, a row that
// opens in place with the four voice and speaker sliders, Speaker detection
// speed (Fast / Thorough) and Reset to defaults. Every change saves at once.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/config/app_tuning.dart';
import '../../../../core/config/phone_ai_tuning.dart';
import '../../../../core/motion/reduced_motion.dart';
import '../../../../core/theme/holo_motion.dart';
import '../../../../core/theme/holo_theme_ext.dart';
import '../../../../core/widgets/glass_toasts.dart';
import '../../../../core/widgets/holo_icon.dart';
import '../../../../core/widgets/number_slider.dart';
import '../../../../core/widgets/segmented_control.dart';
import '../../../local_ai/providers/local_ai_settings_provider.dart';
import '../../../local_ai/providers/local_gpu.dart';
import '../../widgets/settings_kit.dart';

/// One Advanced slider: what it does, its live captions and its end labels
/// (HANDOFF 6.12 "Advanced options explained"). Its range, step and the
/// value each caption covers up to come from app.json
/// (`phoneAi.advancedSliders`, [range]); the slider counts in the setting
/// times [scale] (tenths, or milliseconds for seconds).
typedef _AdvancedSlider = ({
  String id,
  String label,
  String help,
  PhoneSliderRange Function(PhoneAdvancedSliders s) range,
  int scale,
  String? unit,
  List<String> captions,
  (String, String) ends,
});

const _tenths = 10;
const _millis = 1000;

PhoneSliderRange _vadRange(PhoneAdvancedSliders s) => s.vadThreshold;
PhoneSliderRange _silenceRange(PhoneAdvancedSliders s) => s.minSilenceSeconds;
PhoneSliderRange _speechRange(PhoneAdvancedSliders s) => s.minSpeechSeconds;
PhoneSliderRange _clusterRange(PhoneAdvancedSliders s) => s.clusterThreshold;

const _vadSlider = (
  id: 'local-vad-threshold',
  label: 'Voice detection sensitivity',
  help: 'How sure holo must be that a sound is a voice before it writes it down.',
  range: _vadRange,
  scale: _tenths,
  unit: null,
  captions: [
    'Catches quiet voices and noise',
    'Catches quieter voices',
    'Balanced',
    'Ignores more noise',
    'Mostly clear speech',
    'Only clear speech',
  ],
  ends: ('Catches quiet voices', 'Ignores background noise'),
);

const _silenceSlider = (
  id: 'local-min-silence',
  label: 'Pause that splits speech',
  help: 'How long a silence must last before holo starts a new line.',
  range: _silenceRange,
  scale: _millis,
  unit: 'ms',
  captions: [
    'Splits at short pauses',
    'Balanced',
    'Splits at longer pauses',
    'Splits only at long breaks',
  ],
  ends: ('More, shorter lines', 'Fewer, longer lines'),
);

const _speechSlider = (
  id: 'local-min-speech',
  label: 'Ignore sounds shorter than',
  help: 'Sounds shorter than this are skipped, like clicks and coughs.',
  range: _speechRange,
  scale: _millis,
  unit: 'ms',
  captions: [
    'Keeps even tiny sounds',
    'Balanced',
    'Skips more clicks and coughs',
    'May drop a short “yes”',
  ],
  ends: ('Keeps short words', 'Skips more clicks'),
);

const _clusterSlider = (
  id: 'local-cluster-threshold',
  label: 'Speaker split strictness',
  help: 'Decides when two similar voices are one person or two speakers.',
  range: _clusterRange,
  scale: _tenths,
  unit: null,
  captions: [
    'Splits similar voices apart',
    'More speakers',
    'A few more speakers',
    'Balanced',
    'Puts similar voices together',
  ],
  ends: ('More speakers', 'Fewer speakers'),
);

/// The caption of the first row at or above [value] (the last past them).
String _captionOf(int value, List<(int, String)> rows) =>
    rows.isEmpty ? '' : (rows.where((r) => value <= r.$1).firstOrNull ?? rows.last).$2;

/// "4 · All the fast cores": fewer than the fast ones, all of them, or more.
String cpuCoresCaption(int value, int fast) => value < fast
    ? 'Cooler, a bit slower'
    : value == fast
        ? 'All the fast cores'
        : 'More than the fast cores';

class LocalSpeedSection extends ConsumerStatefulWidget {
  const LocalSpeedSection({super.key, required this.settings, this.advancedOpen = false});
  final LocalAiSettings settings;

  /// Opens with Advanced expanded (tests, screenshots).
  final bool advancedOpen;

  @override
  ConsumerState<LocalSpeedSection> createState() => _LocalSpeedSectionState();
}

class _LocalSpeedSectionState extends ConsumerState<LocalSpeedSection> {
  late bool _advanced = widget.advancedOpen;

  void _save(LocalAiSettings Function(LocalAiSettings x) change) =>
      unawaited(ref.read(localAiSettingsProvider.notifier).update(change));

  Widget _slider(_AdvancedSlider spec, double setting, ValueChanged<double> onChanged) {
    String tenths(int v) => (v / _tenths).toStringAsFixed(1);
    // app.json's range in slider steps; checked there, guarded here so a
    // step finer than the slider counts can't stop it.
    final r = spec.range(appTuning.phoneAi.advancedSliders);
    int steps(double x) => (x * spec.scale).round();
    final min = steps(r.min);
    final step = steps(r.step) < 1 ? 1 : steps(r.step);
    final max = steps(r.max) <= min ? min + step : steps(r.max);
    final captions = [
      for (var i = 0; i < spec.captions.length && i < r.captionsUpTo.length; i++)
        (steps(r.captionsUpTo[i]), spec.captions[i]),
    ];
    return _SliderCard(
      key: ValueKey(spec.id),
      label: spec.label,
      help: spec.help,
      slider: NumberSlider(
        value: steps(setting).clamp(min, max),
        min: min,
        max: max,
        step: step,
        unit: spec.unit,
        format: spec.scale == _tenths ? tenths : null,
        caption: (v) => _captionOf(v, captions),
        ends: spec.ends,
        label: spec.label,
        semanticHint: spec.help,
        onChanged: (v) => onChanged(v / spec.scale),
      ),
    );
  }

  Future<void> _reset() async {
    final n = ref.read(localAiSettingsProvider.notifier);
    final before = await n.resetAdvanced();
    if (!mounted) return;
    if (before == null) {
      showHoloToast(context, 'Already at the defaults', kind: ToastKind.info);
    } else {
      showHoloToast(context, 'Advanced reset to defaults', kind: ToastKind.success, undo: () => unawaited(n.restore(before)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final s = widget.settings;
    final cpu = ref.watch(localCpuProvider).valueOrNull;
    final soc = ref.watch(localGpuCheckProvider.select((g) => g.info?.socName));
    const gap = SizedBox(height: HoloSpace.s5);
    final advanced = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _slider(_vadSlider, s.vadThreshold, (v) => _save((x) => x.copyWith(vadThreshold: v))),
        gap,
        _slider(_silenceSlider, s.minSilence, (v) => _save((x) => x.copyWith(minSilence: v))),
        gap,
        _slider(_speechSlider, s.minSpeech, (v) => _save((x) => x.copyWith(minSpeech: v))),
        gap,
        _slider(_clusterSlider, s.clusterThreshold, (v) => _save((x) => x.copyWith(clusterThreshold: v))),
        gap,
        _SpeakerSpeed(value: s.speakerShift, onChanged: (v) => _save((x) => x.copyWith(speakerShift: v))),
        const SizedBox(height: HoloSpace.s3),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: HoloButton(
            key: const ValueKey('local-advanced-reset'),
            label: 'Reset to defaults',
            kind: HoloButtonKind.text,
            minHeight: HoloSpace.touchTargetMin,
            onTap: () => unawaited(_reset()),
          ),
        ),
      ],
    );

    final cores = cpu?.cores ?? 1;
    final fast = cpu?.fast ?? 1;
    // The slider needs two stops; a one-core phone shows 1–2.
    final maxCores = cores < 2 ? 2 : cores;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const GroupLabel('Speed'),
        SettingsPanel(
          bottom: HoloSpace.s5,
          child: _SliderCard(
            key: const ValueKey('local-threads'),
            label: 'CPU cores',
            help: cpu == null
                ? 'Reading this phone’s CPU…'
                : '${soc == null ? 'This phone' : 'This phone’s $soc'} has $cores cores · $fast fast. '
                    'For everything holo runs on this phone’s CPU. Using more than the fast ones can make it slower and warmer.',
            slider: NumberSlider(
              // Auto shows what it runs with; a move saves that number.
              value: (s.threads == LocalAiSettings.autoThreads ? (cpu?.auto ?? 1) : s.threads).clamp(1, maxCores),
              min: 1,
              max: maxCores,
              showRange: false,
              caption: (v) => cpuCoresCaption(v, fast),
              label: 'CPU cores',
              onChanged: cpu == null ? null : (v) => _save((x) => x.copyWith(threads: v)),
            ),
          ),
        ),
        SettingsGroup(
          bottom: _advanced ? HoloSpace.s3 : 0,
          children: [
            Semantics(
              expanded: _advanced,
              child: SettingsRow(
                key: const ValueKey('local-advanced'),
                icon: HoloIcons.sliders,
                label: 'Advanced',
                help: 'Adjust voice and speaker detection',
                trailing: HoloIcon(_advanced ? HoloIcons.chevUp : HoloIcons.chevDown, size: 20, color: h.textSubtle),
                onTap: () => setState(() => _advanced = !_advanced),
              ),
            ),
          ],
        ),
        AnimatedSize(
          // Never Duration.zero (RenderAnimatedSize asserts on a zero-length run).
          duration: context.reduceMotion ? const Duration(milliseconds: 1) : HoloMotion.s,
          curve: HoloMotion.out,
          alignment: Alignment.topCenter,
          child: _advanced ? _FadeRise(child: SettingsPanel(child: advanced)) : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

/// A slider with its name and what it does above it (the slider reads both).
class _SliderCard extends StatelessWidget {
  const _SliderCard({super.key, required this.label, required this.help, required this.slider});
  final String label;
  final String help;
  final Widget slider;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ExcludeSemantics(
          child: Text(label, style: h.textStyles.secondary.copyWith(color: h.text, fontWeight: FontWeight.w500)),
        ),
        const SizedBox(height: 2),
        ExcludeSemantics(child: Text(help, style: rowHelpStyle(h))),
        const SizedBox(height: HoloSpace.s2),
        slider,
      ],
    );
  }
}

/// Speaker detection speed: Fast / Thorough, with a line that says what the
/// pick means (cross-fades on change, read by screen readers).
class _SpeakerSpeed extends StatelessWidget {
  const _SpeakerSpeed({required this.value, required this.onChanged});
  final double value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final thorough = value < (LocalAiSettings.speakerShiftFast + LocalAiSettings.speakerShiftThorough) / 2;
    final line = thorough
        ? 'Thorough: about 5× slower, more battery. Tells voices apart better, even a quiet second one.'
        : 'Fast: quick and easy on the battery. Right for most recordings.';
    return Column(
      key: const ValueKey('local-speaker-shift'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('Speaker detection speed',
            style: h.textStyles.secondary.copyWith(color: h.text, fontWeight: FontWeight.w500)),
        const SizedBox(height: 2),
        Text('How closely holo listens when it works out who is speaking.', style: rowHelpStyle(h)),
        const SizedBox(height: HoloSpace.s2),
        SegmentedControl<bool>(
          expand: true,
          semanticLabel: 'Speaker detection speed',
          segments: const [Segment(value: false, label: 'Fast'), Segment(value: true, label: 'Thorough')],
          value: thorough,
          onChanged: (t) {
            if (t != thorough) onChanged(t ? LocalAiSettings.speakerShiftThorough : LocalAiSettings.speakerShiftFast);
          },
        ),
        const SizedBox(height: HoloSpace.s2),
        Semantics(
          liveRegion: true,
          child: AnimatedSwitcher(
            duration: context.reduceMotion ? Duration.zero : HoloMotion.xs,
            switchInCurve: HoloMotion.out,
            layoutBuilder: (current, previous) =>
                Stack(alignment: AlignmentDirectional.topStart, children: [...previous, ?current]),
            child: Text(
              line,
              key: ValueKey(thorough),
              style: h.textStyles.caption.copyWith(color: h.textMuted, fontWeight: FontWeight.w400),
            ),
          ),
        ),
      ],
    );
  }
}

/// Advanced opening: fade + 6 dp rise (reduced motion: fade only).
class _FadeRise extends StatefulWidget {
  const _FadeRise({required this.child});
  final Widget child;

  @override
  State<_FadeRise> createState() => _FadeRiseState();
}

class _FadeRiseState extends State<_FadeRise> with SingleTickerProviderStateMixin {
  static const _riseDp = 6.0;
  late final AnimationController _c = AnimationController(vsync: this, duration: HoloMotion.s)..forward();
  late final Animation<double> _t = CurvedAnimation(parent: _c, curve: HoloMotion.out);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rise = context.reduceMotion ? 0.0 : _riseDp;
    return AnimatedBuilder(
      animation: _t,
      builder: (context, child) => Opacity(
        opacity: _t.value,
        child: Transform.translate(offset: Offset(0, -rise * (1 - _t.value)), child: child),
      ),
      child: widget.child,
    );
  }
}
