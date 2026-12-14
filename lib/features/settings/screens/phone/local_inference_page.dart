// Settings › Local inference (1.1.8, route id `phone`). Three
// lists, each with its models next to their settings: Speech to text
// (Silero VAD, X-ASR, SenseVoice + Speech model), Speaker detection
// (pyannote segmentation, CAM++ + Detect speakers), Tags and gist (LFM2.5
// 1.2B + Tags, gists and summaries run on, Detect GPU and Long recordings); then Downloads (Use mobile data), Speed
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
import '../../../../core/local_ai/phone_ai_support.dart' show localAiOnIphone;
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
import '../../../local_ai/services/local_ai.dart' show localTextModelFor, localTextPackOrDefault;
import '../../providers/settings_provider.dart';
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
      // iPhone: the GPU isn't offered yet, so nothing moves off it.
      if (before == null || now <= before || localAiOnIphone()) return;
      final none = ref.read(localGpuCheckProvider).info?.noGpu ?? false;
      showHoloToast(
        context,
        'Tags, gists and summaries moved to the CPU',
        kind: ToastKind.info,
        sub: none
            ? 'This phone has no GPU holo can use.'
            : 'This phone’s GPU can’t run ${_textModelName(ref.read(settingsProvider).valueOrNull?.defaultTagModel)}.',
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
          'Transcribe, tag and summarize on this phone: nothing is uploaded and it works offline.',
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
        const GroupLabel('Tags, gists and summaries'),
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

  /// The banner's "Use Both". Every pick stays as it is (Both never changes
  /// them; user, 2026-11-24): the phone models become pickable in each menu.
  /// The page only opens where phone AI can run, so [AiPlaceNotifier.set]
  /// can't refuse here.
  void _turnOn() {
    unawaited(ref.read(aiPlaceProvider.notifier).set(AiPlace.both, movePicks: false));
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

/// The name of the local text model the Tags and gists pick [tagPick] runs
/// (the default one while the pick is a cloud model), for the GPU lines: one
/// GPU setting covers whichever local text model runs.
String _textModelName(String? tagPick) => localTextPackOrDefault(tagPick)?.name ?? 'the local model';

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
            'Use Both to pick phone models for speech to text, tags and summaries, free and offline. Your current picks stay as they are.',
        action: HoloButton(
          key: const ValueKey('phone-ai-turn-on'),
          label: 'Use Both',
          kind: HoloButtonKind.tonal,
          minHeight: HoloSpace.touchTargetMin,
          onTap: onTurnOn,
        ),
      );
}

/// Tags, gists and summaries run on (CPU / GPU with the chip names) and Detect GPU under it, then
/// Long recordings (Whole recording / First 15 minutes only).
class _TagsPanel extends ConsumerWidget {
  const _TagsPanel({required this.settings});
  final LocalAiSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = context.holo;
    final gpu = ref.watch(localGpuCheckProvider);
    final info = gpu.info;
    // iPhone: the GPU waits for a real-iPhone test (CPU only): its choice is
    // greyed out with the reason, and there is no GPU check to run.
    final iphone = localAiOnIphone();
    final none = info?.noGpu ?? false;
    final tagPick = ref.watch(settingsProvider.select((s) => s.valueOrNull?.defaultTagModel));
    final model = _textModelName(tagPick);
    // The memory lines follow the model the tags pick runs (Qwen3.5 0.8B
    // takes less memory on the GPU, LFM2.5 1.2B more; phone_models.json).
    // With tags in the cloud the setting still moves phone summaries, so
    // the lines follow the summary pick's model then.
    final summaryPick = ref.watch(settingsProvider.select((s) => s.valueOrNull?.defaultSummaryModel));
    final textModel =
        localTextModelFor(tagPick) ?? localTextModelFor(summaryPick) ?? phoneModelFacts.defaultTextModel;
    final cpuName = info?.socName;
    final gpuName = iphone ? null : (none ? 'None found' : info?.renderer);
    // This model's own GPU run failed here: it runs on the CPU; the GPU stays
    // for the other local model (and the setting as the user set it).
    final modelFellBack =
        !iphone && gpu.phase == GpuCheckPhase.ok && !gpu.canUseGpuFor(localTextModelFile(textModel));
    final textModelName = textModel?.name ?? model;
    final gpuSub = iphone ? AppText.gpuNotOnIphone : switch (gpu.phase) {
      GpuCheckPhase.failed => none ? 'This phone has no GPU holo can use.' : 'This phone’s GPU can’t run $model.',
      GpuCheckPhase.checking => 'Checking this phone’s GPU…',
      GpuCheckPhase.unknown => 'Not checked yet · tap Detect GPU below',
      GpuCheckPhase.ok => modelFellBack ? AppText.gpuModelFellBackLine(textModelName) : tagsOnGpuLine(textModel),
    };
    final onGpu = !iphone && settings.tagsOnGpu && gpu.phase != GpuCheckPhase.failed;
    // Long recordings (Settings, exported); null until the settings load.
    final firstPartOnly = ref.watch(settingsProvider.select((s) => s.valueOrNull?.localTagsFirstPartOnly));
    return SettingsPanel(
      bottom: HoloSpace.s5,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Field<bool>(
            selectKey: const ValueKey('local-tags-backend'),
            label: 'Tags, gists and summaries run on',
            value: onGpu,
            items: [
              RichSelectItem(
                value: false,
                label: cpuName == null ? 'CPU' : 'CPU · $cpuName',
                sub: tagsOnCpuLine(textModel),
                icon: HoloIcons.cpu,
              ),
              RichSelectItem(
                value: true,
                label: gpuName == null ? 'GPU' : 'GPU · $gpuName',
                sub: gpuSub,
                icon: HoloIcons.cpu,
                // A GPU that can't run it is never pickable; one not checked
                // yet (or being checked) only while it is already the pick.
                enabled: !iphone && (gpu.phase == GpuCheckPhase.ok || (gpu.phase != GpuCheckPhase.failed && onGpu)),
              ),
            ],
            onChanged: (v) =>
                unawaited(ref.read(localAiSettingsProvider.notifier).update((x) => x.copyWith(tagsOnGpu: v))),
            note: gpu.phase == GpuCheckPhase.checking && !iphone
                ? 'Checking this phone’s GPU…'
                : onGpu && modelFellBack
                    ? '${AppText.gpuModelFellBackLine(textModelName)} Speech to text always uses the CPU.'
                    : 'Speech to text always uses the CPU.',
          ),
          if (!iphone) ...[
            const SizedBox(height: HoloSpace.s4),
            DecoratedBox(
              decoration: BoxDecoration(border: Border(top: BorderSide(color: h.line))),
              child: Padding(
                padding: const EdgeInsets.only(top: HoloSpace.s4),
                child: GpuCheckCard(
                  state: gpu,
                  modelName: model,
                  onDetect: () => unawaited(ref.read(localGpuCheckProvider.notifier).detect()),
                ),
              ),
            ),
          ],
          if (firstPartOnly != null) ...[
            const SizedBox(height: HoloSpace.s4),
            DecoratedBox(
              decoration: BoxDecoration(border: Border(top: BorderSide(color: h.line))),
              child: Padding(
                padding: const EdgeInsets.only(top: HoloSpace.s4),
                child: _Field<bool>(
                  selectKey: const ValueKey('local-long-recordings'),
                  label: AppText.localLongRecordingsLabel,
                  value: firstPartOnly,
                  items: [
                    RichSelectItem(value: false, label: AppText.localLongWhole, sub: AppText.localLongWholeSub),
                    RichSelectItem(value: true, label: AppText.localLongFirst, sub: AppText.localLongFirstSub),
                  ],
                  onChanged: (v) => unawaited(ref.read(settingsProvider.notifier).setLocalTagsFirstPartOnly(v)),
                  note: AppText.localLongRecordingsNote,
                ),
              ),
            ),
          ],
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
