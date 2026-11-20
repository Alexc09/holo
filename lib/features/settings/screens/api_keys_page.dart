// Settings › API keys: one status row per
// provider (Not added · Connected ends ••3f9a · rejected by the service, from
// D2's key health) with Add key / Change / Fix opening the key tray.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/router/holo_routes.dart';
import '../../../core/services/key_health.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/holo_icon.dart';
import '../providers/settings_provider.dart';
import '../widgets/key_tray.dart';
import '../widgets/settings_kit.dart';
import 'settings_screen.dart';

/// The rows top to bottom: Google Gemini, the recommended key, first (QA:
/// it was third under its "Recommended" badge), then the rest as declared.
final keysPageOrder = [ApiProvider.gemini, ...ApiProvider.keyed.where((p) => p != ApiProvider.gemini)];

class ApiKeysPage extends ConsumerWidget {
  const ApiKeysPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider).valueOrNull;
    final none = s != null && ApiProvider.keyed.every((p) => savedKey(s, p).trim().isEmpty);
    return SettingsSubPageScaffold(
      page: SettingsPage.keys,
      children: [
        const SheetSub(
          'holo has no server. Your keys stay encrypted on this phone and are only sent to the provider they belong to.',
          bottom: HoloSpace.s4,
        ),
        if (none)
          const SettingsBanner(
            icon: HoloIcons.key,
            title: 'Add a key to start',
            body: 'Transcripts, summaries and chat need at least one provider. Google Gemini covers all three.',
            bottom: HoloSpace.s4,
          ),
        SettingsGroup(bottom: 0, children: [for (final p in keysPageOrder) KeyRow(provider: p)]),
      ],
    );
  }
}

enum _KeyRowState { empty, ok, err }

class KeyRow extends ConsumerWidget {
  const KeyRow({super.key, required this.provider});
  final ApiProvider provider;

  // Generic icons, no brand logos.
  static HoloIcons _icon(ApiProvider p) => switch (p) {
    ApiProvider.openai => HoloIcons.globe,
    ApiProvider.anthropic => HoloIcons.prompt,
    ApiProvider.gemini => HoloIcons.sun,
    ApiProvider.openrouter => HoloIcons.share,
    ApiProvider.bedrock => HoloIcons.cpu,
    ApiProvider.meta => HoloIcons.captions,
    ApiProvider.deepgram => HoloIcons.waveform,
    ApiProvider.openaiCompatible => HoloIcons.sliders,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = context.holo;
    final s = ref.watch(settingsProvider).valueOrNull;
    final issue = ref.watch(keyIssueProvider(provider));
    final key = s == null ? '' : savedKey(s, provider).trim();
    final state = key.isEmpty
        ? _KeyRowState.empty
        : issue != null
        ? _KeyRowState.err
        : _KeyRowState.ok;
    final name = keyProviderName(provider);

    final (Color tileBg, Color tileFg) = switch (state) {
      _KeyRowState.ok => (h.accentSoft, h.accentInk),
      _KeyRowState.err => (h.record.withValues(alpha: .12), h.record),
      _KeyRowState.empty => (h.raised, h.textMuted),
    };
    final small = h.textStyles.caption.copyWith(fontWeight: FontWeight.w400, height: 1.35);

    final status = switch (state) {
      _KeyRowState.ok => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: HoloIcon(HoloIcons.check, size: 14, color: h.success),
          ),
          const SizedBox(width: 4),
          // One line, as the design: a long Bedrock region ("ap-southeast-1")
          // truncates instead of wrapping mid-name. At large text it may wrap.
          Flexible(
            child: Text(
              [
                'Connected',
                'ends ••${keyTail(key)}',
                if (provider == ApiProvider.bedrock) s!.bedrockRegion,
              ].join(' · '),
              maxLines: largeText(context) ? null : 1,
              overflow: largeText(context) ? null : TextOverflow.ellipsis,
              style: small.copyWith(color: h.textMuted, fontFeatures: HoloFonts.tabular),
            ),
          ),
        ],
      ),
      _KeyRowState.err => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: HoloIcon(HoloIcons.alert, size: 14, color: h.record),
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text('${issue!.shortLabel} · ${issue.detail}', style: small.copyWith(color: h.record)),
          ),
        ],
      ),
      _KeyRowState.empty => Text(provider.keyNoneHint, style: small.copyWith(color: h.textSubtle)),
    };

    final (String btnLabel, HoloButtonKind kind) = switch (state) {
      _KeyRowState.err => ('Fix', HoloButtonKind.primary),
      _KeyRowState.ok => ('Change', HoloButtonKind.text),
      _KeyRowState.empty => ('Add key', HoloButtonKind.tonal),
    };

    final button = Builder(
      builder: (btnContext) => HoloButton(
        label: btnLabel,
        kind: kind,
        minHeight: HoloSpace.touchTargetMin,
        semanticLabel: '$btnLabel $name key',
        onTap: () => openKeyTray(context, provider, origin: btnContext),
      ),
    );
    // At very large text the button moves under the text, right-aligned.
    final stacked = largeText(context);

    final info = Row(
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(color: tileBg, borderRadius: BorderRadius.circular(HoloRadius.control)),
          alignment: Alignment.center,
          child: HoloIcon(_icon(provider), size: 20, color: tileFg),
        ),
        const SizedBox(width: HoloSpace.s3),
        Expanded(
          child: MergeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: HoloSpace.s2,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(name, style: h.textStyles.rowTitle),
                    if (provider == ApiProvider.gemini)
                      // Sized to its text so it sits inline after the name:
                      // 22 tall at 1× (15.4 line + 2 × 3.3), growing with the
                      // text size instead of clipping (Q3 #7).
                      Container(
                        constraints: const BoxConstraints(minHeight: 22),
                        padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s2, vertical: 3.3),
                        decoration: BoxDecoration(
                          color: h.accentSoft,
                          borderRadius: BorderRadius.circular(HoloRadius.pill),
                        ),
                        child: Text(
                          'Recommended',
                          style: h.textStyles.caption.copyWith(
                            height: 1.4,
                            fontSize: 11,
                            color: h.text,
                            fontWeight: FontWeight.w600,
                            letterSpacing: .22,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                status,
              ],
            ),
          ),
        ),
        if (!stacked) ...[const SizedBox(width: HoloSpace.s3), button],
      ],
    );

    return Container(
      constraints: const BoxConstraints(minHeight: 72),
      color: h.surface,
      padding: const EdgeInsets.fromLTRB(HoloSpace.s4, HoloSpace.s3, HoloSpace.s3, HoloSpace.s3),
      child: stacked
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                info,
                const SizedBox(height: HoloSpace.s2),
                Align(alignment: Alignment.centerRight, child: button),
              ],
            )
          : info,
    );
  }
}
