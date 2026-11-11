// Step 3 · Key, once per provider picked on the AI step.
// Paste → Verify key (D2's KeyVerifier: checking → ok / failed). A working
// key is saved at once and the field morphs into the "Key works" card; a
// refused one shakes the field and shows the verifier's reason. Offline or
// the service down: "Save without checking". "I'll add it later" moves on.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/api_config.dart';
import '../../../core/motion/motion.dart';
import '../../../core/services/key_health.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/theme/holo_tokens.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/rich_select.dart';
import '../providers/onboarding_provider.dart';
import 'onboarding_kit.dart';

/// "Verify key" is enabled once the text could be a key: a plausible shape
/// for providers with a strict format, anything non-empty for OpenRouter
/// (its shape is only a convention; the verifier decides).
bool _canCheck(ApiProvider p, String value) {
  final v = value.trim();
  return v.isNotEmpty && (!p.keyFormatStrict || p.looksLikeKey(v));
}

class OnboardingKeyPage extends ConsumerWidget {
  const OnboardingKeyPage({super.key, required this.provider, required this.index, required this.total});

  /// Which key this page asks for (fixed per page: the stage keeps the old
  /// page on screen while the next key's page slides in).
  final ApiProvider provider;
  final int index;
  final int total;

  Future<void> _verify(WidgetRef ref) async {
    if (!_canCheck(provider, ref.read(onboardingProvider).keyFor(provider).value)) return;
    final r = await ref.read(onboardingProvider.notifier).verify(provider);
    if (r == null) return;
    if (r.isOk) {
      HoloHaptics.success();
    } else {
      HoloHaptics.medium();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = context.holo;
    final p = provider;
    final name = providerName(p);
    final entry = ref.watch(onboardingProvider.select((s) => s.keyFor(p)));
    final jobs = ref.watch(onboardingProvider.select((s) => s.jobsFor(p)));
    final notifier = ref.read(onboardingProvider.notifier);
    final ok = entry.phase == KeyPhase.ok;
    final checking = entry.phase == KeyPhase.checking;
    final canCheck = _canCheck(p, entry.value);
    final rm = context.reduceMotion;

    final Widget footer;
    if (ok) {
      footer = ObPrimaryButton(label: 'Continue', onPressed: () => notifier.next(from: OnboardingStep.key, keyIndex: index));
    } else {
      footer = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ObPrimaryButton(
            label: 'Verify key',
            beat: false,
            busy: checking,
            onPressed: canCheck ? () => _verify(ref) : null,
          ),
          const SizedBox(height: HoloSpace.s2),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: HoloSpace.s3,
            children: [
              if (entry.mayStillWork && !checking)
                ObTextButton(label: 'Save without checking', onPressed: () => notifier.saveUnchecked(p)),
              ObTextButton(label: 'I’ll add it later', onPressed: checking ? null : () => notifier.next(from: OnboardingStep.key, keyIndex: index)),
            ],
          ),
        ],
      );
    }

    return ObPage(
      body: [
        // `.ob-keystep { margin-bottom: s2 }` + the page gap: 28 to the title.
        if (total > 1)
          Padding(
            padding: const EdgeInsets.only(bottom: HoloSpace.s2),
            child: Text(
              'Key ${index + 1} of $total · for $jobs',
              style: h.textStyles.secondary.copyWith(fontWeight: FontWeight.w600, color: h.accentText),
            ),
          ),
        ObTitle(ok ? '$name is connected' : 'Paste your $name key'),
        ObLead(ok ? 'holo can use it for $jobs now.' : 'It’s encrypted on this phone and only ever sent to $name.'),
        AnimatedSwitcher(
          duration: rm ? HoloMotion.reducedMotionFade : HoloMotion.s,
          switchInCurve: HoloMotion.out,
          switchOutCurve: const FlippedCurve(HoloMotion.out),
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.topCenter,
            children: [...previous, ?current],
          ),
          child: ok
              ? _KeyWorks(
                  key: const ValueKey('ok'),
                  name: name,
                  value: entry.value.trim(),
                  onChange: () => notifier.changeKey(p),
                )
              : Column(
                  key: const ValueKey('field'),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _KeyField(provider: p, onSubmit: () => _verify(ref)),
                    if (p == ApiProvider.bedrock) ...[
                      const SizedBox(height: HoloSpace.s4),
                      _Region(enabled: !checking),
                    ],
                  ],
                ),
        ),
      ],
      footer: footer,
    );
  }
}

/// The key input. Owns its controller (so a half-typed key survives
/// rebuilds and the page push); the text goes to the notifier.
class _KeyField extends ConsumerStatefulWidget {
  const _KeyField({required this.provider, required this.onSubmit});
  final ApiProvider provider;
  final VoidCallback onSubmit;

  @override
  ConsumerState<_KeyField> createState() => _KeyFieldState();
}

class _KeyFieldState extends ConsumerState<_KeyField> with SingleTickerProviderStateMixin {
  late final TextEditingController _c =
      TextEditingController(text: ref.read(onboardingProvider).keyFor(widget.provider).value);
  final _focus = FocusNode();
  late final AnimationController _shake = AnimationController(vsync: this, duration: const Duration(milliseconds: 360));

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _c.dispose();
    _focus.dispose();
    _shake.dispose();
    super.dispose();
  }

  /// A failed check: say why (TalkBack hears it even when the field is off
  /// screen) and scroll the label, field and reason into view above the
  /// pinned buttons and the keyboard (the page body ends at both).
  void _revealError() {
    final entry = ref.read(onboardingProvider).keyFor(widget.provider);
    final view = View.maybeOf(context);
    if (view != null) {
      SemanticsService.sendAnnouncement(
        view,
        entry.message ?? widget.provider.keyRejectedMessage,
        Directionality.of(context),
        assertiveness: Assertiveness.assertive,
      );
    }
    final rm = context.reduceMotion;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Scrollable.ensureVisible(
        context,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        duration: rm ? Duration.zero : HoloMotion.s,
        curve: HoloMotion.out,
      );
    });
  }

  /// translateX −4, 4, −3, 2, 0 over 360 ms.
  double _dx(double t) {
    const keys = [0.0, -4.0, 4.0, -3.0, 2.0, 0.0];
    final x = Curves.easeOut.transform(t) * (keys.length - 1);
    final i = x.floor().clamp(0, keys.length - 2);
    return keys[i] + (keys[i + 1] - keys[i]) * (x - i);
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final p = widget.provider;
    final entry = ref.watch(onboardingProvider.select((s) => s.keyFor(p)));
    ref.listen(onboardingProvider.select((s) => s.keyFor(p).phase), (prev, next) {
      if (next != KeyPhase.failed || prev == KeyPhase.failed) return;
      if (!context.reduceMotion) _shake.forward(from: 0);
      _revealError();
    });
    final invalid = entry.phase == KeyPhase.failed;
    // Before a check: the local shape hint. It blocks the check for strict
    // formats (so it reads as an error) and is only advice for OpenRouter.
    final typed = entry.value.trim();
    final shapeHint = !invalid && typed.isNotEmpty ? p.keyFormatError(typed) : null;
    final checking = entry.phase == KeyPhase.checking;
    final label = p.keyLabel;
    final borderColor = _focus.hasFocus ? h.focus : (invalid ? h.danger : h.lineStrong);

    final field = AnimatedContainer(
      duration: HoloMotion.xs,
      curve: HoloMotion.out,
      constraints: const BoxConstraints(minHeight: 50),
      padding: const EdgeInsetsDirectional.only(start: HoloSpace.s4, end: HoloSpace.s1),
      decoration: BoxDecoration(
        color: h.background,
        borderRadius: BorderRadius.circular(HoloRadius.control),
      ),
      // `.input-wrap`: 1 px; focus adds a 1 px ring (2 in all). Painted on
      // top so it takes no layout space and the text never shifts.
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(HoloRadius.control),
        border: Border.all(color: borderColor, width: _focus.hasFocus ? 2 : 1),
      ),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              label: label,
              child: TextField(
                controller: _c,
                focusNode: _focus,
                enabled: !checking,
                obscureText: !entry.shown,
                enableSuggestions: false,
                autocorrect: false,
                keyboardType: TextInputType.visiblePassword,
                textInputAction: TextInputAction.done,
                inputFormatters: [FilteringTextInputFormatter.deny(RegExp(r'\s'))],
                onChanged: (v) => ref.read(onboardingProvider.notifier).setKey(p, v),
                onSubmitted: (_) => widget.onSubmit(),
                style: entry.shown
                    ? h.textStyles.body.copyWith(fontFamily: 'monospace', letterSpacing: .3, color: h.text)
                    : hiddenKeyStyle(h.textStyles.body.copyWith(color: h.text)),
                cursorColor: h.accentText,
                decoration: InputDecoration(
                  // The theme fills inputs; this one sits inside its own box.
                  filled: false,
                  isCollapsed: true,
                  // Every state: the theme's enabled / focused / error
                  // outlines would draw a second box inside this one.
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  errorBorder: InputBorder.none,
                  focusedErrorBorder: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 13),
                  hintText: p.keyPlaceholder,
                  hintStyle: h.textStyles.body.copyWith(fontFamily: 'monospace', color: h.textSubtle),
                ),
              ),
            ),
          ),
          HoloPressable(
            onTap: () => ref.read(onboardingProvider.notifier).toggleShown(p),
            semanticLabel: entry.shown ? 'Hide key' : 'Show key',
            focusRadius: HoloRadius.pill,
            child: SizedBox(
              width: 44,
              height: 44,
              child: Center(
                child: HoloIcon(entry.shown ? HoloIcons.eyeOff : HoloIcons.eye, size: 20, color: h.textMuted),
              ),
            ),
          ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: Text(label, style: h.textStyles.secondary.copyWith(fontWeight: FontWeight.w500, color: h.text)),
        ),
        const SizedBox(height: HoloSpace.s2),
        AnimatedBuilder(
          animation: _shake,
          builder: (context, child) =>
              Transform.translate(offset: Offset(_shake.isAnimating ? _dx(_shake.value) : 0, 0), child: child),
          child: field,
        ),
        const SizedBox(height: HoloSpace.s2),
        Semantics(
          // A failed check is announced outright (`_revealError`).
          liveRegion: !invalid && shapeHint != null,
          child: AnimatedSwitcher(
            duration: HoloMotion.xs,
            layoutBuilder: (current, previous) => Stack(
              alignment: AlignmentDirectional.topStart,
              children: [...previous, ?current],
            ),
            child: Text(
              // The verifier's reason: the provider's rejection line, the
              // local format error, or offline / wrong region / service down.
              invalid ? (entry.message ?? p.keyRejectedMessage) : (shapeHint ?? p.keyWhere),
              key: ValueKey(invalid ? 'e${entry.message}' : (shapeHint != null ? 'shape' : 'help')),
              // `.field .helper` 12 / text-3; `.field .error` 12 / 500 / danger.
              style: h.textStyles.secondary.copyWith(
                fontSize: HoloFontSize.xs,
                fontWeight: invalid ? FontWeight.w500 : null,
                color: invalid || (shapeHint != null && p.keyFormatStrict) ? h.danger : h.textSubtle,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Region extends ConsumerWidget {
  const _Region({required this.enabled});
  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = context.holo;
    final region = ref.watch(onboardingProvider.select((s) => s.bedrockRegion));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: Text(
            'AWS Bedrock region',
            style: h.textStyles.secondary.copyWith(fontWeight: FontWeight.w600, color: h.text),
          ),
        ),
        const SizedBox(height: HoloSpace.s2),
        RichSelect<String>(
          title: 'AWS Bedrock region',
          semanticLabel: 'AWS Bedrock region',
          value: ApiConfig.bedrockRegions.contains(region) ? region : null,
          items: [for (final r in ApiConfig.bedrockRegions) RichSelectItem(value: r, label: r)],
          onChanged: enabled ? ref.read(onboardingProvider.notifier).setRegion : null,
        ),
      ],
    );
  }
}

/// `.ob-keyok`: the field morphs into a green "Key works" card.
class _KeyWorks extends StatelessWidget {
  const _KeyWorks({super.key, required this.name, required this.value, required this.onChange});
  final String name;
  final String value;
  final VoidCallback onChange;

  static const _morph = Cubic(.34, 1.36, .64, 1);

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final rm = context.reduceMotion;
    final tail = value.substring(math.max(0, value.length - 4));
    final card = Container(
      padding: const EdgeInsets.all(HoloSpace.s4),
      decoration: BoxDecoration(
        color: Color.alphaBlend(h.success.withValues(alpha: .12), h.surface),
        borderRadius: BorderRadius.circular(HoloRadius.panel),
        border: Border.all(color: h.success.withValues(alpha: .45), width: 1.5),
      ),
      child: Row(
        children: [
          ExcludeSemantics(
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: h.success, shape: BoxShape.circle),
              alignment: Alignment.center,
              child: DrawnCheck(size: 24, color: HoloShared.white, strokeWidth: 2.6, animate: !rm),
            ),
          ),
          const SizedBox(width: HoloSpace.s3),
          Expanded(
            child: Semantics(
              liveRegion: true,
              container: true,
              label: 'Key works. $name, ends in $tail',
              excludeSemantics: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Key works', style: h.textStyles.body.copyWith(fontWeight: FontWeight.w600, color: h.text)),
                  Text(
                    '$name · ends ••$tail',
                    style: h.textStyles.secondary.copyWith(
                      color: h.textMuted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ),
          ObTextButton(label: 'Change', onPressed: onChange),
        ],
      ),
    );
    if (rm) return card;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 420),
      curve: _morph,
      builder: (context, t, child) => Opacity(
        opacity: (.4 + .6 * t).clamp(0.0, 1.0),
        child: Transform.scale(scale: .96 + .04 * t, child: child),
      ),
      child: card,
    );
  }
}

/// Hidden key: the design's small "•" (about 4 px at 16 px), spaced like the
/// mono text it hides (`.ob-keyfield .input`: mono, letter-spacing .02 em, so
/// 0.62 em a character). The body face draws a deterministic, light dot; the
/// device's 'monospace' bullet varies and is often a heavy 7 px disc.
TextStyle hiddenKeyStyle(TextStyle body) {
  final size = body.fontSize ?? 16;
  final tp = TextPainter(
    text: TextSpan(text: '\u2022', style: body.copyWith(letterSpacing: 0)),
    textDirection: TextDirection.ltr,
  )..layout();
  final spacing = size * .62 - tp.width;
  tp.dispose();
  return body.copyWith(letterSpacing: spacing);
}
