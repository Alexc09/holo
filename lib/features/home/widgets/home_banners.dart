import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/config/phone_model_facts.dart' show PhoneModelPack;
import '../../../core/local_ai/local_model_store.dart' show formatModelSize;
import '../../../core/local_ai/phone_ai_support.dart';
import '../../../core/router/holo_routes.dart';
import '../../../core/services/device_storage.dart';
import '../../../core/services/key_health.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/glass_surface.dart';
import '../../../core/widgets/hairline_progress.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/rolling_ticker.dart';
import '../../local_ai/providers/local_models_provider.dart';
import '../../transcription/providers/phone_ai_view.dart' show JobPlace, speechPlaceProvider;
import '../../transcription/services/background_transcription_manager.dart';

/// [_Tone.phone]: accent with a tonal button (the phone models notice).
enum _Tone { danger, warn, accent, neutral, phone }

/// The notices between the greeting and the chips: a rejected
/// key (Fix key), low storage (Free up space), no key yet (Add key), and
/// phone models still coming (1.1.8, HANDOFF 6.13).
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
    // 1.1.8: a key only helps when speech runs in the cloud (always so for
    // a 1.1.7 user). The phone models notice shows while a model asked for
    // isn't on the phone yet; only on a phone that can run phone AI, where
    // app.dart has started the download notifier anyway.
    final speechInCloud = ref.watch(speechPlaceProvider) == JobPlace.cloud;
    final phoneNotice = (ref.watch(phoneAiSupportProvider).valueOrNull ?? false) &&
        ref.watch(localModelsProvider.select((m) => m.requested.isNotEmpty));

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
    if (!hasSpeechKey && speechInCloud && issues.isEmpty && hasRecordings) {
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
    if (phoneNotice) notes.add(const _PhoneModelsNotice());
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
    super.key,
    required this.tone,
    required this.icon,
    required this.title,
    required this.sub,
    this.action,
    this.onAction,
    this.alert = false,
    this.titleWidget,
    this.bottomLine,
  });

  final _Tone tone;
  final HoloIcons icon;
  final String title;
  final String sub;

  /// Shown in place of [title], which stays the spoken label (the phone
  /// notice's rolling percent).
  final Widget? titleWidget;

  /// A hairline along the card's bottom edge (the phone notice's progress).
  final Widget? bottomLine;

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
      _Tone.accent || _Tone.phone => h.accentText,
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
            titleWidget ??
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
                      // Accent text on its own tint leans 30 % toward the
                      // text, for contrast (as in holo v2).
                      _Tone.phone => Color.lerp(h.accentText, h.text, .3),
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
    final card = GlassSurface(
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
    );
    return Semantics(
      container: true,
      liveRegion: alert,
      label: '$title. $sub',
      child: bottomLine == null
          ? card
          : Stack(
              children: [
                card,
                Positioned(left: HoloSpace.s4, right: HoloSpace.s4, bottom: 0, child: bottomLine!),
              ],
            ),
    );
  }
}

/// Phone models asked for that aren't on the phone yet (1.1.8, HANDOFF
/// 6.13). Its own widget, so a download ticking several times a second
/// rebuilds only this card:
/// - Downloading (all at once): "Downloading phone models · 42%" · "X-ASR ·
///   86 MB of 205 MB", or "3 models · 103 MB of 233 MB" over this round's
///   models (done ones included, so it only goes up), + " · LFM2.5 1.2B
///   waits for Wi-Fi" + a hairline · View (Settings › Local inference).
/// - Waiting: "Phone models · waiting for Wi-Fi" · "971 MB left to
///   download" · Use mobile data.
/// - Failed (after the quiet retries): "Phone models didn’t download" · the
///   reason · Download again (not in the design, which has no failed
///   notice: FOR_DESIGN_AGENT.md "1.1.8 build notes").
/// - Paused: "Phone models paused" · "86 MB of 971 MB downloaded" · Resume.
class _PhoneModelsNotice extends ConsumerWidget {
  const _PhoneModelsNotice();

  /// 100 % only ever shows as "ready": the notice goes then.
  static const _maxShownPercent = 99;

  static String _names(List<PhoneModelPack> packs) => packs.map((p) => p.name).join(' and ');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = context.holo;
    final m = ref.watch(localModelsProvider);
    if (m.requested.isEmpty) return const SizedBox.shrink();
    final asked = m.requestedProgress;
    final notifier = ref.read(localModelsProvider.notifier);
    final titleStyle = HoloType.tabular(
      h.textStyles.secondary.copyWith(color: h.text, fontWeight: FontWeight.w600, height: 1.35),
    );
    HairlineProgress line(double fraction, {bool still = false}) => HairlineProgress(
          value: fraction,
          color: still ? h.accent.withValues(alpha: .55) : null,
          trackColor: h.accent.withValues(alpha: .16),
        );

    if (asked.downloading.isNotEmpty) {
      final round = m.downloadProgress;
      final roundModels = [
        ...round.downloading,
        for (final p in m.catalog)
          if (m.batch.contains(p.id) && m.isReady(p)) p,
      ];
      final percent = (round.fraction * 100).floor().clamp(0, _maxShownPercent);
      final waits = asked.waitingForWifi;
      final sub = '${roundModels.length == 1 ? roundModels.single.name : '${roundModels.length} models'} · '
          '${formatModelSize(round.doneBytes)} of ${formatModelSize(round.totalBytes)}'
          '${waits.isEmpty ? '' : ' · ${_names(waits)} ${waits.length == 1 ? 'waits' : 'wait'} for Wi-Fi'}';
      return _Banner(
        key: const ValueKey('phone-notice-downloading'),
        tone: _Tone.phone,
        icon: HoloIcons.download,
        title: 'Downloading phone models, $percent%',
        titleWidget: Row(
          children: [
            Flexible(child: Text('Downloading phone models · ', style: titleStyle)),
            RollingTicker('$percent%', style: titleStyle),
          ],
        ),
        sub: sub,
        action: 'View',
        onAction: () => context.push(HoloRoutes.settingsPage(SettingsPage.phone)),
        bottomLine: line(round.fraction),
      );
    }
    if (asked.waitingForWifi.isNotEmpty) {
      return _Banner(
        key: const ValueKey('phone-notice-waiting'),
        tone: _Tone.phone,
        icon: HoloIcons.clock,
        title: 'Phone models · waiting for Wi-Fi',
        sub: '${formatModelSize(asked.leftBytes)} left to download',
        action: 'Use mobile data',
        onAction: () => notifier.setUseMobileData(true),
        bottomLine: line(asked.fraction, still: true),
      );
    }
    if (asked.failed.isNotEmpty) {
      return _Banner(
        key: const ValueKey('phone-notice-failed'),
        tone: _Tone.phone,
        icon: HoloIcons.alert,
        title: 'Phone models didn’t download',
        sub: m.status(asked.failed.first).error ?? 'Try again.',
        action: 'Download again',
        onAction: () => notifier.download(asked.failed),
      );
    }
    return _Banner(
      key: const ValueKey('phone-notice-paused'),
      tone: _Tone.phone,
      icon: HoloIcons.pause,
      title: 'Phone models paused',
      sub: '${formatModelSize(asked.doneBytes)} of ${formatModelSize(asked.totalBytes)} downloaded',
      action: 'Resume',
      onAction: () => notifier.resumeAll(asked.paused),
      bottomLine: line(asked.fraction, still: true),
    );
  }
}
