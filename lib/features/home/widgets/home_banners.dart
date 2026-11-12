import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/holo_routes.dart';
import '../../../core/services/device_storage.dart';
import '../../../core/services/key_health.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/glass_surface.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../transcription/services/background_transcription_manager.dart';

enum _Tone { danger, warn, accent, neutral }

/// The notices between the greeting and the chips: a rejected
/// key (Fix key), low storage (Free up space), no key yet (Add key).
class HomeBanners extends ConsumerWidget {
  const HomeBanners({super.key, required this.hasRecordings});
  final bool hasRecordings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final issues = ref.watch(keyIssuesProvider);
    // D19: only a key that can turn speech into text ends the no-key notice;
    // a summaries-only key (Anthropic, OpenRouter, Bedrock) still can't
    // transcribe. Watched, so saving or removing a key rebuilds this.
    final hasSpeechKey = ApiProvider.speechProviders.any((p) => ref.watch(hasKeyProvider(p)));
    final storage = ref.watch(deviceStorageProvider).valueOrNull;
    final low = ref.watch(lowStorageProvider);
    final offline = ref.watch(offlineNoticeProvider);

    final notes = <Widget>[];
    if (issues.isNotEmpty) {
      final issue = issues.values.first;
      notes.add(
        _Banner(
          tone: _Tone.danger,
          icon: HoloIcons.key,
          title: issue.headline,
          sub: issue.detail,
          action: 'Fix key',
          alert: true,
          onAction: () => context.push(HoloRoutes.settingsPage(SettingsPage.keys)),
        ),
      );
    }
    // Design (home-errors): "Offline / N recordings waiting to upload" right
    // under the key notice: globe, neutral, no button. With nothing waiting,
    // going offline is not worth a card.
    if (offline != null && offline.waitingCount > 0) {
      notes.add(_Banner(
        tone: _Tone.neutral,
        icon: HoloIcons.globe,
        title: 'Offline',
        sub: '${offline.waitingCount} recording${offline.waitingCount == 1 ? '' : 's'} waiting to upload',
      ));
    }
    if (low && storage != null) {
      final gb = storage.freeBytes / 1e9;
      notes.add(
        _Banner(
          tone: _Tone.warn,
          icon: HoloIcons.storage,
          title: 'Storage almost full',
          sub: '${gb.toStringAsFixed(1)} GB left on this phone',
          action: 'Free up space',
          onAction: () => context.push(HoloRoutes.settingsPage(SettingsPage.storage)),
        ),
      );
    }
    if (!hasSpeechKey && issues.isEmpty && hasRecordings) {
      notes.add(
        _Banner(
          tone: _Tone.accent,
          icon: HoloIcons.key,
          title: 'Add a key to transcribe',
          sub: 'No keys yet. Recording works without one. Add a provider to get transcripts.',
          action: 'Add key',
          onAction: () => context.push(HoloRoutes.settingsPage(SettingsPage.keys)),
        ),
      );
    }
    if (notes.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(HoloSpace.s4, 0, HoloSpace.s4, HoloSpace.s4),
      child: Column(
        children: [
          for (var i = 0; i < notes.length; i++) ...[if (i > 0) const SizedBox(height: HoloSpace.s2), notes[i]],
        ],
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.tone,
    required this.icon,
    required this.title,
    required this.sub,
    this.action,
    this.onAction,
    this.alert = false,
  });

  final _Tone tone;
  final HoloIcons icon;
  final String title;
  final String sub;

  /// No action: a plain notice (offline card).
  final String? action;
  final VoidCallback? onAction;
  final bool alert;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    final toneColor = switch (tone) {
      _Tone.danger => h.danger,
      _Tone.warn => h.warning,
      _Tone.accent => h.accentText,
      _Tone.neutral => h.textMuted,
    };
    final fill = Color.alphaBlend(toneColor.withValues(alpha: .07), h.glass.fill);
    final iconBadge = Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(color: toneColor.withValues(alpha: .13), shape: BoxShape.circle),
      child: Center(child: HoloIcon(icon, size: 18, color: toneColor)),
    );
    final texts = Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: HoloSpace.s1),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: type.secondary.copyWith(color: h.text, fontWeight: FontWeight.w600, height: 1.35),
            ),
            const SizedBox(height: 1),
            Text(
              sub,
              style: type.caption.copyWith(fontWeight: FontWeight.w400, color: h.textMuted, height: 1.4),
            ),
          ],
        ),
      ),
    );
    final button = action == null
        ? null
        : HoloPressable(
            semanticLabel: action,
            onTap: onAction,
            scale: .96,
            focusRadius: HoloRadius.pill,
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              padding: const EdgeInsets.symmetric(horizontal: 2),
              alignment: Alignment.center,
              child: Container(
                constraints: const BoxConstraints(minHeight: 36),
                padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: tone == _Tone.accent ? null : toneColor.withValues(alpha: .12),
                  gradient: tone == _Tone.accent ? h.accentGradient : null,
                  borderRadius: BorderRadius.circular(HoloRadius.pill),
                ),
                child: Text(
                  action!,
                  style: type.caption.copyWith(
                    fontWeight: FontWeight.w600,
                    color: switch (tone) {
                      _Tone.accent => h.onGradient,
                      _Tone.danger => h.dangerInk,
                      _ => toneColor,
                    },
                  ),
                ),
              ),
            ),
          );
    // Large text (QA, font scale 2.0): beside the text, the button squeezed
    // it into a narrow column. Stack the button under the text instead.
    final stacked = button != null && MediaQuery.textScalerOf(context).scale(1) >= 1.5;
    return Semantics(
      container: true,
      liveRegion: alert,
      label: '$title. $sub',
      child: GlassSurface(
        borderRadius: BorderRadius.circular(HoloRadius.panel),
        fill: fill,
        ringColor: Color.alphaBlend(toneColor.withValues(alpha: .18), h.glass.line),
        shadow: const [],
        // `.h-note` padding is s3 top and bottom, and its 36 dp button takes
        // its 44 dp hit area without growing the card. Here the button keeps a
        // real 44 dp box, so the card pads 8 and the text 4 more: same height.
        padding: const EdgeInsets.fromLTRB(HoloSpace.s4, HoloSpace.s2, HoloSpace.s3, HoloSpace.s2),
        child: stacked
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [iconBadge, const SizedBox(width: HoloSpace.s3), texts]),
                  Align(alignment: AlignmentDirectional.centerEnd, child: button),
                ],
              )
            : Row(
                children: [
                  iconBadge,
                  const SizedBox(width: HoloSpace.s3),
                  texts,
                  if (button != null) ...[const SizedBox(width: HoloSpace.s2), button],
                ],
              ),
      ),
    );
  }
}
