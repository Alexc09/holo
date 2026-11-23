// Settings › Local inference (1.1.8, route id `phone`; HANDOFF 6.12). Three
// lists, each with its models next to their settings: Speech to text
// (Silero VAD, X-ASR, SenseVoice + Speech model), Speaker detection
// (pyannote segmentation, CAM++ + Detect speakers), Tags and gist (LFM2.5
// 1.2B + Tags run on and Detect GPU); then Downloads (Use mobile data), Speed
// (CPU cores) and Advanced. Every change saves at once. With Where AI runs =
// In the cloud a "Phone AI is off" banner comes first. Only where
// PhoneAiSupport says this phone can run phone AI: the route sends other
// phones to the Settings index (settingsPageRedirect).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/config/app_text.dart';
import '../../../../core/config/phone_model_facts.dart';
import '../../../../core/router/holo_routes.dart';
import '../../../../core/theme/holo_theme_ext.dart';
import '../../../../core/utils/constants.dart' show ModelCreature;
import '../../../../core/widgets/creature.dart';
import '../../../../core/widgets/glass_toasts.dart';
import '../../../../core/widgets/holo_icon.dart';
import '../../../../core/widgets/phone_glyph.dart';
import '../../../../core/widgets/rich_select.dart';
import '../../../local_ai/providers/ai_place.dart';
import '../../../local_ai/providers/local_ai_settings_provider.dart';
import '../../../local_ai/providers/local_gpu.dart';
import '../../../local_ai/providers/local_models_provider.dart';
import '../../widgets/settings_kit.dart';
import '../settings_screen.dart';
import 'gpu_check_card.dart';
import 'local_model_lines.dart';
import 'local_model_row.dart';
import 'local_speed_section.dart';

class LocalInferencePage extends ConsumerStatefulWidget {
  const LocalInferencePage({super.key, this.advancedOpen = false});

  /// Opens with Advanced expanded (tests, screenshots).
  final bool advancedOpen;

  @override
  ConsumerState<LocalInferencePage> createState() => _LocalInferencePageState();
}

class _LocalInferencePageState extends ConsumerState<LocalInferencePage> {
  void _announce(String text) {
    final view = View.maybeOf(context);
    if (view == null) return;
    SemanticsService.sendAnnouncement(view, text, Directionality.maybeOf(context) ?? TextDirection.ltr);
  }

  @override
  Widget build(BuildContext context) {
    // A model that finishes: "X-ASR downloaded" for screen readers.
    ref.listen(localModelsProvider, (before, now) {
      if (before == null || !before.loaded) return;
      for (final p in now.catalog) {
        if (!before.isReady(p) && now.isReady(p)) _announce('${p.name} downloaded');
      }
    });
    // A GPU check that moved tags off the GPU says so once.
    ref.listen(localGpuCheckProvider.select((g) => g.tagsMovedToCpu), (before, now) {
      if (before == null || now <= before) return;
      final none = ref.read(localGpuCheckProvider).info?.noGpu ?? false;
      showHoloToast(
        context,
        'Tags moved to the CPU',
        kind: ToastKind.info,
        sub: none ? 'This phone has no GPU holo can use.' : 'This phone’s GPU can’t run LFM2.5 1.2B.',
      );
    });

    // Only what changes the layout; download % moves inside the rows.
    final m = ref.watch(localModelsProvider.select((s) => (
          loaded: s.loaded,
          used: s.usedBytes,
          usedSize: s.usedSize,
          mobileData: s.useMobileData,
          speakers: s.speakersReady,
          // The Speech model menu's lines: null when on the phone.
          xasrMissing: _speechMissing(s, LocalAsrModel.xasr),
          senseMissing: _speechMissing(s, LocalAsrModel.senseVoice),
        )));
    final place = ref.watch(aiPlaceProvider);
    final settings = ref.watch(localAiSettingsProvider);
    final h = context.holo;
    final facts = phoneModelFacts;

    Widget list(PhoneModelGroup g) => SettingsGroup(
          bottom: HoloSpace.s3,
          children: [for (final p in facts.packsIn(g)) LocalModelRow(p)],
        );

    return SettingsSubPageScaffold(
      page: SettingsPage.phone,
      children: [
        if (place == AiPlace.cloud) _PhoneAiOffBanner(onTurnOn: _turnOn),
        if (m.loaded)
          Padding(
            padding: const EdgeInsets.only(bottom: HoloSpace.s1),
            child: Text(
              m.used == 0 ? 'Nothing downloaded yet.' : 'Using ${m.usedSize} on this phone.',
              style: HoloType.tabular(h.textStyles.body.copyWith(fontWeight: FontWeight.w600)),
            ),
          ),
        const SheetSub(
          'Turn speech into text and write tags on this phone: nothing is uploaded and it works offline.',
          bottom: HoloSpace.s5,
        ),
        const GroupLabel('Speech to text'),
        list(PhoneModelGroup.speech),
        if (settings != null) _speechModel(settings, {LocalAsrModel.xasr: m.xasrMissing, LocalAsrModel.senseVoice: m.senseMissing}),
        const GroupLabel('Speaker detection'),
        list(PhoneModelGroup.speakers),
        if (settings != null)
          SettingsGroup(
            children: [
              m.speakers
                  ? SwitchRow(
                      key: const ValueKey('local-detect-speakers'),
                      label: 'Detect speakers',
                      help: 'Tells the voices apart. holo works out how many people talk. '
                          'Off: the whole recording is one speaker.',
                      value: settings.speakersOn,
                      onChanged: (v) => unawaited(
                          ref.read(localAiSettingsProvider.notifier).update((x) => x.copyWith(speakersOn: v))),
                    )
                  : SwitchRow(
                      key: const ValueKey('local-detect-speakers'),
                      label: 'Detect speakers',
                      help: AppText.phoneSpeakersNeededHelp,
                      value: false,
                      onChanged: null,
                    ),
            ],
          ),
        const GroupLabel('Tags and gist'),
        list(PhoneModelGroup.tags),
        if (settings != null) _TagsPanel(settings: settings),
        const GroupLabel('Downloads'),
        SettingsGroup(
          children: [
            SwitchRow(
              key: const ValueKey('local-mobile-data'),
              label: 'Use mobile data',
              help: 'Downloads use Wi-Fi. Turn this on to download on mobile data too.',
              value: m.mobileData,
              onChanged:
                  m.loaded ? (v) => unawaited(ref.read(localModelsProvider.notifier).setUseMobileData(v)) : null,
            ),
          ],
        ),
        if (settings != null) LocalSpeedSection(settings: settings, advancedOpen: widget.advancedOpen),
      ],
    );
  }

  /// The banner's "Use Both". The page only opens where phone AI
  /// can run, so [AiPlaceNotifier.set] can't refuse here.
  void _turnOn() {
    unawaited(ref.read(aiPlaceProvider.notifier).set(AiPlace.both));
    showHoloToast(context, 'Saved', kind: ToastKind.success, sub: 'Where AI runs · ${AiPlace.both.label}');
  }

  /// A model that isn't on the phone (deleted, inside Delete's Undo window
  /// too) is greyed out and can't be picked: "Not downloaded · download it
  /// above". The pick stays as it is; the field then says so.
  Widget _speechModel(LocalAiSettings s, Map<LocalAsrModel, String?> missing) {
    String? missingLine(String? line) => line == 'Not downloaded' ? '$line · download it above' : line;
    final n = ref.read(localAiSettingsProvider.notifier);
    final models = [
      for (final sm in phoneModelFacts.speechModels)
        for (final a in LocalAsrModel.values)
          if (a.name == sm.id) (asr: a, model: sm),
    ];
    String nameOf(LocalAsrModel a) => models.where((x) => x.asr == a).firstOrNull?.model.name ?? a.name;
    return SettingsPanel(
      bottom: HoloSpace.s5,
      child: _Field<LocalAsrModel>(
        selectKey: const ValueKey('local-asr-model'),
        label: 'Speech model',
        value: s.asrModel,
        items: [
          for (final (:asr, :model) in models)
            RichSelectItem(
              value: asr,
              label: model.name,
              sub: missingLine(missing[asr]) ?? model.description,
              enabled: missing[asr] == null,
              leading: (_, slot) => _creature(phoneModelFacts.pack(model.packId)?.creature, slot),
            ),
        ],
        onChanged: (v) {
          unawaited(n.update((x) => x.copyWith(asrModel: v)));
          showHoloToast(context, 'Speech model saved', kind: ToastKind.success, sub: '${nameOf(v)} · Local inference');
        },
        note: 'For other languages, use a cloud model such as Gemini.',
      ),
    );
  }
}

/// Why the phone speech model [a] can't be picked, or null when it can.
String? _speechMissing(LocalModelsState s, LocalAsrModel a) =>
    localPickMissing(s, [?phoneModelFacts.pack(speechPackIdOf(a) ?? '')]);

Widget _creature(ModelCreature? kind, RichSelectSlot slot) => Creature(
      kind: kind ?? ModelCreature.parrot,
      size: slot == RichSelectSlot.menu ? 36 : 32,
      motion: switch (slot) {
        RichSelectSlot.menu => CreatureMotion.idle,
        RichSelectSlot.picked => CreatureMotion.hop,
        RichSelectSlot.field => CreatureMotion.still,
      },
    );

/// With Where AI runs = In the cloud: "Phone AI is off" · [Use phone and
/// cloud].
class _PhoneAiOffBanner extends StatelessWidget {
  const _PhoneAiOffBanner({required this.onTurnOn});
  final VoidCallback onTurnOn;

  @override
  Widget build(BuildContext context) => SettingsBanner(
        key: const ValueKey('phone-ai-off'),
        leading: PhoneGlyph(size: 22, color: context.holo.accentInk),
        icon: HoloIcons.info,
        title: 'Phone AI is off',
        body: 'Where AI runs is In the cloud, so nothing here is used. '
            'Turn it on to transcribe and tag on this phone, free and offline.',
        action: HoloButton(
          key: const ValueKey('phone-ai-turn-on'),
          label: 'Use Both',
          kind: HoloButtonKind.tonal,
          minHeight: HoloSpace.touchTargetMin,
          onTap: onTurnOn,
        ),
      );
}

/// Tags run on (CPU / GPU with the chip names) and Detect GPU under it.
class _TagsPanel extends ConsumerWidget {
  const _TagsPanel({required this.settings});
  final LocalAiSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = context.holo;
    final gpu = ref.watch(localGpuCheckProvider);
    final info = gpu.info;
    final none = info?.noGpu ?? false;
    final cpuName = info?.socName;
    final gpuName = none ? 'None found' : info?.renderer;
    final gpuSub = switch (gpu.phase) {
      GpuCheckPhase.failed => none ? 'This phone has no GPU holo can use.' : 'This phone’s GPU can’t run LFM2.5 1.2B.',
      GpuCheckPhase.checking => 'Checking this phone’s GPU…',
      GpuCheckPhase.unknown => 'Not checked yet · tap Detect GPU below',
      GpuCheckPhase.ok => 'About twice the memory · faster on long texts',
    };
    final onGpu = settings.tagsOnGpu && gpu.phase != GpuCheckPhase.failed;
    return SettingsPanel(
      bottom: HoloSpace.s5,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Field<bool>(
            selectKey: const ValueKey('local-tags-backend'),
            label: 'Tags run on',
            value: onGpu,
            items: [
              RichSelectItem(
                value: false,
                label: cpuName == null ? 'CPU' : 'CPU · $cpuName',
                sub: 'The default · about 2 GB of memory',
                icon: HoloIcons.cpu,
              ),
              RichSelectItem(
                value: true,
                label: gpuName == null ? 'GPU' : 'GPU · $gpuName',
                sub: gpuSub,
                icon: HoloIcons.cpu,
                // A GPU that can't run it is never pickable; one not checked
                // yet (or being checked) only while it is already the pick.
                enabled: gpu.phase == GpuCheckPhase.ok || (gpu.phase != GpuCheckPhase.failed && onGpu),
              ),
            ],
            onChanged: (v) =>
                unawaited(ref.read(localAiSettingsProvider.notifier).update((x) => x.copyWith(tagsOnGpu: v))),
            note: gpu.phase == GpuCheckPhase.checking
                ? 'Checking this phone’s GPU…'
                : 'For the Tagging model “On this phone”.',
          ),
          const SizedBox(height: HoloSpace.s4),
          DecoratedBox(
            decoration: BoxDecoration(border: Border(top: BorderSide(color: h.line))),
            child: Padding(
              padding: const EdgeInsets.only(top: HoloSpace.s4),
              child: GpuCheckCard(
                state: gpu,
                onDetect: () => unawaited(ref.read(localGpuCheckProvider.notifier).detect()),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A labelled menu with an optional note under it; a pick of the current
/// value does nothing.
class _Field<T> extends StatelessWidget {
  const _Field({
    required this.selectKey,
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
    this.note,
  });

  /// On the menu field (tests tap it).
  final Key selectKey;
  final String label;
  final T value;
  final List<RichSelectItem<T>> items;
  final ValueChanged<T> onChanged;
  final String? note;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          FieldLabel(label),
          RichSelect<T>(
            key: selectKey,
            title: label,
            semanticLabel: label,
            value: value,
            items: items,
            onChanged: (v) {
              if (v != value) onChanged(v);
            },
          ),
          if (note != null) FieldNote(note!),
        ],
      );
}
