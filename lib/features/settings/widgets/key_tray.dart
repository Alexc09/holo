// API key tray: paste →
// Verify key (a real, cheap check through D2's KeyVerifier) → the body
// morphs to "Key works" → Done. A failed check keeps the tray, shakes the
// field (translateX −4, 4, −3, 2 over 360 ms, ease-out) and says why.
// Bedrock keeps its region picker here (ApiConfig.bedrockRegions, D-S2).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/api_config.dart';
import '../../../core/config/pref_keys.dart';
import '../../../core/motion/motion.dart';
import '../../../core/services/key_health.dart';
import '../../../core/services/key_verifier.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/morphing_tray.dart';
import '../../../core/widgets/rich_select.dart';
import '../../onboarding/widgets/onboarding_key_page.dart' show hiddenKeyStyle;
import '../providers/settings_provider.dart';
import 'settings_kit.dart';

/// Provider names as the key rows and trays show them ("Google Gemini").
String keyProviderName(ApiProvider p) => p.longLabel;

/// The saved key for [p] ('' when none).
String savedKey(SettingsState s, ApiProvider p) => s.apiKeyFor(p);

/// Opens the key tray for [provider], growing out of [origin].
Future<void> openKeyTray(BuildContext context, ApiProvider provider, {BuildContext? origin}) =>
    MorphingTray.show<void>(context, origin: origin, step: keyTrayStep(provider));

/// The key tray's first step. [returns]: a side trip inside another tray (the
/// Summarize tray's Add key, QA2 N3): Done, Save without checking, Remove
/// and ✕ go back to the step it came from instead of closing the tray.
TrayStep keyTrayStep(ApiProvider provider, {bool returns = false}) => TrayStep(
      title: provider.keyLabel,
      closeGoesBack: returns,
      builder: (_) => KeyTrayStep(provider: provider, returns: returns),
    );

/// Ends the key tray: back to the step it was opened from ([returns]) or
/// closed.
void _finishKeyTray(BuildContext context, {required bool returns}) {
  final tray = MorphingTray.of(context);
  returns && tray.canGoBack ? tray.back() : tray.close();
}

/// Step 1: the field (its own StatefulWidget: it owns the controller).
class KeyTrayStep extends ConsumerStatefulWidget {
  const KeyTrayStep({super.key, required this.provider, this.returns = false});
  final ApiProvider provider;

  /// See [keyTrayStep].
  final bool returns;

  @override
  ConsumerState<KeyTrayStep> createState() => _KeyTrayStepState();
}

class _KeyTrayStepState extends ConsumerState<KeyTrayStep> with SingleTickerProviderStateMixin {
  late final TextEditingController _field;
  final _focus = FocusNode(debugLabel: 'KeyTrayField');
  late final AnimationController _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 360),
  );
  static final _shakeX = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 0, end: -4), weight: 1),
    TweenSequenceItem(tween: Tween(begin: -4, end: 4), weight: 1),
    TweenSequenceItem(tween: Tween(begin: 4, end: -3), weight: 1),
    TweenSequenceItem(tween: Tween(begin: -3, end: 2), weight: 1),
    TweenSequenceItem(tween: Tween(begin: 2, end: 0), weight: 1),
  ]).chain(CurveTween(curve: Curves.easeOut));

  bool _shown = false;
  bool _busy = false;
  KeyCheckResult? _failure;

  ApiProvider get _p => widget.provider;

  @override
  void initState() {
    super.initState();
    final s = ref.read(settingsProvider).valueOrNull;
    final saved = s == null ? '' : savedKey(s, _p);
    // A valid caret up front: otherwise autofocus places it and, with a
    // saved key in the field, Flutter shows a selection handle under it.
    _field = TextEditingController.fromValue(
      TextEditingValue(text: saved, selection: TextSelection.collapsed(offset: saved.length)),
    );
    _field.addListener(_onEdit);
  }

  // Rebuilds the Verify button's enabled state and clears an old error.
  void _onEdit() => setState(() => _failure = null);

  @override
  void dispose() {
    _field.removeListener(_onEdit);
    _field.dispose();
    _focus.dispose();
    _shake.dispose();
    super.dispose();
  }

  String get _region =>
      ref.read(settingsProvider).valueOrNull?.bedrockRegion ?? ApiConfig.defaultBedrockRegion;

  Future<void> _verify() async {
    final key = _field.text.trim();
    if (key.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    final region = _region;
    final result = await ref.read(keyVerifierProvider).verify(_p, key, region: _p == ApiProvider.bedrock ? region : null);
    if (!mounted) return;
    if (result.isOk) {
      await _save(key);
      if (!mounted) return;
      unawaited(HoloHaptics.success());
      MorphingTray.of(context).go(
        TrayStep(
          title: _p.keyLabel,
          closeGoesBack: widget.returns,
          builder: (_) =>
              KeyWorksStep(provider: _p, tail: keyTail(key), region: region, note: result.note, returns: widget.returns),
        ),
        replace: true,
      );
      return;
    }
    setState(() {
      _busy = false;
      _failure = result;
    });
    unawaited(HoloHaptics.medium());
    _focus.requestFocus();
    if (!context.reduceMotion) _shake.forward(from: 0);
  }

  Future<void> _save(String key) =>
      ref.read(settingsProvider.notifier).saveApiKey(_p.secureStorageKey, key);

  /// Offline or the service is down: the key may well be fine.
  Future<void> _saveUnchecked() async {
    final key = _field.text.trim();
    if (key.isEmpty) return;
    await _save(key);
    if (!mounted) return;
    showHoloToast(context, 'Saved the ${keyProviderName(_p)} key', sub: 'Not checked yet · holo checks it on first use');
    _finishKeyTray(context, returns: widget.returns);
  }

  Future<void> _remove() async {
    final s = ref.read(settingsProvider).valueOrNull;
    if (s == null) return;
    final was = savedKey(s, _p);
    final notifier = ref.read(settingsProvider.notifier);
    await notifier.saveApiKey(_p.secureStorageKey, '');
    await KeyHealth.clear(_p);
    if (!mounted) return;
    final name = keyProviderName(_p);
    final storageKey = _p.secureStorageKey;
    showHoloToast(
      context,
      'Removed the $name key',
      kind: ToastKind.delete,
      sub: 'API keys',
      undo: () => notifier.saveApiKey(storageKey, was),
    );
    _finishKeyTray(context, returns: widget.returns);
  }

  Future<void> _setRegion(String region) async {
    if (region == _region) return;
    await ref.read(settingsProvider.notifier).saveApiKey(PrefKeys.bedrockRegion, region);
    if (!mounted) return;
    setState(() => _failure = null);
    showHoloToast(context, 'Region set to $region', kind: ToastKind.success, sub: 'Check your Bedrock key again');
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final settings = ref.watch(settingsProvider).valueOrNull;
    final hasSaved = settings != null && savedKey(settings, _p).trim().isNotEmpty;
    final region = settings?.bedrockRegion ?? ApiConfig.defaultBedrockRegion;
    final invalid = _failure != null;
    final canRetryLater = _failure != null &&
        (_failure!.status == KeyCheckStatus.network || _failure!.status == KeyCheckStatus.unavailable);
    final label = _p.keyLabel;
    final mono = h.textStyles.body.copyWith(fontFamily: 'monospace', letterSpacing: 0.3);

    final field = TextField(
      controller: _field,
      cursorColor: h.accentInk,
      focusNode: _focus,
      autofocus: true,
      obscureText: !_shown,
      enableSuggestions: false,
      autocorrect: false,
      keyboardType: TextInputType.visiblePassword,
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => _verify(),
      // Hidden: light ~5 px dots at the mono pitch, as onboarding.
      style: _shown ? mono : hiddenKeyStyle(h.textStyles.body.copyWith(color: h.text)),
      decoration: holoInputDecoration(
        context,
        hint: _p.keyPlaceholder,
        style: mono,
        invalid: invalid,
        suffix: HoloIconButton(
          icon: _shown ? HoloIcons.eyeOff : HoloIcons.eye,
          semanticLabel: _shown ? 'Hide key' : 'Show key',
          size: 44,
          iconSize: 20,
          onTap: () => setState(() => _shown = !_shown),
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The design's step content starts 4 below the tray title.
        const SizedBox(height: HoloSpace.s1),
        FieldLabel(label),
        Semantics(
          label: label,
          hint: invalid ? _failure!.message : null,
          textField: true,
          child: AnimatedBuilder(
            animation: _shake,
            builder: (context, child) => Transform.translate(
              offset: Offset(_shake.isAnimating ? _shakeX.evaluate(_shake) : 0, 0),
              child: child,
            ),
            child: field,
          ),
        ),
        FieldNote('${_p.keyHelp} Stored encrypted on this phone.'),
        if (invalid)
          Semantics(
            liveRegion: true,
            child: FieldNote(_failure!.message, error: true),
          ),
        if (_p == ApiProvider.bedrock) ...[
          const SizedBox(height: HoloSpace.s5),
          const FieldLabel('AWS Bedrock region'),
          RichSelect<String>(
            title: 'AWS Bedrock region',
            semanticLabel: 'AWS Bedrock region',
            style: RichSelectStyle.input,
            value: ApiConfig.bedrockRegions.contains(region) ? region : null,
            items: [for (final r in ApiConfig.bedrockRegions) RichSelectItem(value: r, label: r)],
            onChanged: _busy ? null : _setRegion,
          ),
        ],
        TrayActions(
          // A helper note above gets the design's 32 px; a select gets 16.
          top: _p == ApiProvider.bedrock ? HoloSpace.s4 : HoloSpace.s6,
          children: [
            if (canRetryLater)
              HoloButton(label: 'Save without checking', kind: HoloButtonKind.text, onTap: _busy ? null : _saveUnchecked),
            if (hasSaved)
              HoloButton(label: 'Remove', kind: HoloButtonKind.outline, onTap: _busy ? null : _remove),
            HoloButton(
              label: _busy ? 'Checking…' : 'Verify key',
              semanticLabel: _busy ? 'Checking key' : 'Verify key',
              onTap: _busy || _field.text.trim().isEmpty ? null : _verify,
            ),
          ],
        ),
      ],
    );
  }
}

/// Step 2: "Key works" (52 px gradient ✓, Figtree 18/600, detail, Done).
class KeyWorksStep extends StatelessWidget {
  const KeyWorksStep(
      {super.key, required this.provider, required this.tail, required this.region, this.note, this.returns = false});
  final ApiProvider provider;

  /// See [keyTrayStep].
  final bool returns;
  final String tail;
  final String region;

  /// [KeyCheckResult.note]: e.g. Bedrock works but Claude isn't turned on.
  final String? note;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final detail = [
      keyProviderName(provider),
      'ends ••$tail',
      if (provider == ApiProvider.bedrock) region,
    ].join(' · ');
    return Semantics(
      liveRegion: true,
      child: Column(
        children: [
          const SizedBox(height: HoloSpace.s4),
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(gradient: h.accentGradient, shape: BoxShape.circle, boxShadow: h.glowAccent),
            alignment: Alignment.center,
            child: HoloIcon(HoloIcons.check, size: 26, color: h.onGradient),
          ),
          const SizedBox(height: HoloSpace.s3),
          Text('Key works', style: h.textStyles.barTitle, textAlign: TextAlign.center),
          const SizedBox(height: HoloSpace.s1),
          Text(
            detail,
            textAlign: TextAlign.center,
            style: h.textStyles.secondary.copyWith(fontFeatures: HoloFonts.tabular),
          ),
          if (note != null) ...[
            const SizedBox(height: HoloSpace.s3),
            Text(note!, textAlign: TextAlign.center, style: h.textStyles.secondary.copyWith(color: h.textSubtle)),
          ],
          const SizedBox(height: HoloSpace.s5),
          HoloButton(
            label: 'Done',
            expand: true,
            autofocus: true,
            onTap: () => _finishKeyTray(context, returns: returns),
          ),
        ],
      ),
    );
  }
}
