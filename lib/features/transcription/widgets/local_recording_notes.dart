// What a recording shows about phone AI going wrong (1.1.8, from holo v2):
// - under its tags, "Tags skipped: the tags model isn't downloaded" with
//   Download (LocalNote.tagsSkipped, set by auto-tag on the phone);
// - under its tags, "Tagging stopped because holo was closed while it
//   worked" with Retag (LocalNote.tagsInterrupted, set at the next start);
// - over the transcript, "The phone couldn't understand this recording"
//   (LocalNote.littleSpeech: X-ASR knows Mandarin and English only), with
//   Re-transcribe in the cloud and Get SenseVoice.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_text.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../local_ai/providers/ai_place.dart' show AiPlace, aiPlaceProvider;
import '../../local_ai/providers/local_ai_settings_provider.dart' show localAiSettingsProvider;
import '../../local_ai/providers/local_gpu.dart' show localGpuCheckProvider;
import '../../local_ai/providers/local_models_provider.dart';
import '../../local_ai/providers/local_notes.dart';
import '../../../core/config/phone_model_facts.dart' show phoneModelFacts;
import '../../local_ai/services/local_ai.dart' show localTagModelFor, localTextModelFor, localTextPackFor;
import '../../settings/providers/settings_provider.dart' show settingsProvider;
import '../../settings/screens/phone/local_model_lines.dart' show downloadLocalModels, localTextModelFile, openLocalInference;
import 'transcript_states.dart';

/// The wording, shared with the Help page.
const tagsSkippedNote = 'Tags skipped: the tags model isn’t downloaded.';
const tagsDownloadingNote = 'Tags skipped: the tags model is still downloading.';

/// The notes under a recording's tags: auto-tag on the phone was skipped
/// and the tags model still isn't on the phone; or holo was closed while a
/// tag run on the phone worked ([onRetag] runs it again). Nothing otherwise
/// (and nothing ever in the cloud: the notes are only set by phone jobs).
class LocalRecordingNotes extends ConsumerWidget {
  const LocalRecordingNotes({super.key, required this.recordingId, this.onRetag});

  final String recordingId;

  /// The page's Suggest tags / Retag.
  final VoidCallback? onRetag;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final interrupted =
        ref.watch(localNotesProvider.select((m) => m[recordingId]?.contains(LocalNote.tagsInterrupted))) ?? false;
    final skipped = _skipped(context, ref);
    if (!interrupted) return skipped;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [_interrupted(ref), skipped],
    );
  }

  /// Tagging stopped because holo was closed. The GPU is suggested only
  /// while tags, gists and summaries run on the CPU, the GPU can run them, and the tags model
  /// takes less memory there (phone_models.json gpuSavesMemory).
  Widget _interrupted(WidgetRef ref) {
    final onCpu = !(ref.watch(localAiSettingsProvider.select((s) => s?.tagsOnGpu)) ?? false);
    final tagPick = ref.watch(settingsProvider.select((s) => s.valueOrNull?.defaultTagModel));
    final tagModel = localTextModelFor(tagPick) ?? phoneModelFacts.defaultTextModel;
    // Not when this model's own GPU run failed here.
    final gpuOk = ref.watch(localGpuCheckProvider.select((g) => g.canUseGpuFor(localTextModelFile(tagModel))));
    final saves = tagModel?.gpuSavesMemory ?? false;
    // On this phone: a cloud model can't run without the switch to Both,
    // so the hint says so instead of offering it plainly.
    final phoneOnly = ref.watch(aiPlaceProvider) == AiPlace.phone;
    final gpuHint = phoneOnly ? AppText.tagsInterruptedHintGpuPhoneOnly : AppText.tagsInterruptedHintGpu;
    final cloudHint = phoneOnly ? AppText.tagsInterruptedHintCloudPhoneOnly : AppText.tagsInterruptedHintCloud;
    final notes = ref.read(localNotesProvider.notifier);
    final retag = onRetag;
    return _Note(
      key: const ValueKey('note-tags-interrupted'),
      text: '${AppText.tagsInterrupted} '
          '${onCpu && gpuOk && saves ? gpuHint : cloudHint}',
      action: Wrap(
        alignment: WrapAlignment.end,
        spacing: HoloSpace.s2,
        children: [
          IntrinsicWidth(
            child: HoloTextButton(
              label: AppText.tagsInterruptedDismiss,
              onTap: () => notes.set(recordingId, LocalNote.tagsInterrupted, false),
            ),
          ),
          if (retag != null)
            IntrinsicWidth(
              child: HoloTextButton(label: AppText.tagsInterruptedRetag, icon: HoloIcons.refresh, onTap: retag),
            ),
        ],
      ),
    );
  }

  Widget _skipped(BuildContext context, WidgetRef ref) {
    final skipped = ref.watch(localNotesProvider.select((m) => m[recordingId]?.contains(LocalNote.tagsSkipped))) ?? false;
    // The Tags and gists pick's local text model (else the default one).
    final pick = ref.watch(settingsProvider.select((s) => s.valueOrNull?.defaultTagModel));
    final tagsPack = localTextPackFor(localTagModelFor(pick));
    if (!skipped || tagsPack == null) return const SizedBox.shrink();
    // Once the tags model is on the phone, Suggest tags does the rest.
    final (ready, active) = ref.watch(localModelsProvider.select((m) {
      final status = m.status(tagsPack);
      return (m.isReady(tagsPack), status.phase != LocalModelPhase.notDownloaded && status.phase != LocalModelPhase.failed);
    }));
    if (ready) return const SizedBox.shrink();
    return _Note(
      key: const ValueKey('note-tags-skipped'),
      text: active ? tagsDownloadingNote : tagsSkippedNote,
      action: active
          ? HoloTextButton(label: 'Show', onTap: () => openLocalInference(context))
          : HoloTextButton(
              label: 'Download',
              icon: HoloIcons.download,
              onTap: () => downloadLocalModels(context, ref, [tagsPack]),
            ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({super.key, required this.text, required this.action});
  final String text;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    return Padding(
      padding: const EdgeInsets.only(top: HoloSpace.s3),
      child: Container(
        padding: const EdgeInsets.fromLTRB(HoloSpace.s3, HoloSpace.s3, HoloSpace.s3, HoloSpace.s1),
        decoration: BoxDecoration(
          color: holo.surface,
          borderRadius: BorderRadius.circular(HoloRadius.control),
          border: Border.all(color: holo.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: HoloIcon(HoloIcons.info, size: 18, color: holo.textMuted),
                ),
                const SizedBox(width: HoloSpace.s2),
                Expanded(child: Text(text, style: holo.textStyles.secondary.copyWith(color: holo.textMuted))),
              ],
            ),
            Align(alignment: AlignmentDirectional.centerEnd, child: action),
          ],
        ),
      ),
    );
  }
}

/// The phone's speech to text knows Mandarin and English, so a recording in
/// another language comes out nearly empty or garbled (one with no words at
/// all shows No speech found instead, transcript_tab.dart). Offers the cloud ([onCloud]:
/// "Re-transcribe in the cloud", or "Add a key to re-transcribe" when
/// [needsKey]) with the cloud model and its estimate ([cloudLine]), and
/// SenseVoice while it isn't on the phone ([onGetSenseVoice]). While AI runs
/// on this phone only the cloud is never offered: Get SenseVoice and Change
/// where AI runs ([onChangePlace]) instead. The lines the phone heard stay
/// below.
class LanguageMissCard extends StatelessWidget {
  const LanguageMissCard({
    super.key,
    this.cloudLine = '',
    this.needsKey = false,
    this.onCloud,
    this.onGetSenseVoice,
    this.onChangePlace,
  });

  /// "Gemini 3.5 Transcribe · less than $0.01".
  final String cloudLine;
  final bool needsKey;

  /// Null without [onChangePlace]: the cloud button is off for now.
  final ValueChanged<BuildContext>? onCloud;
  final VoidCallback? onGetSenseVoice;

  /// AI runs on this phone only: offered instead of the cloud.
  final VoidCallback? onChangePlace;

  static const title = 'The phone couldn’t understand this recording';
  static const body = 'It may be in another language. The phone understands Mandarin and English '
      '(SenseVoice adds Japanese, Korean and Cantonese).';
  static const phoneOnlyNote = 'AI runs on this phone only, so nothing is sent to the cloud.';

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    final caption = t.caption.copyWith(color: holo.textMuted, fontWeight: FontWeight.w400);
    final cloud = onCloud;
    final getSenseVoice = onGetSenseVoice;
    final List<Widget> buttons;
    final phoneOnly = onChangePlace != null;
    if (phoneOnly) {
      buttons = [
        if (getSenseVoice != null)
          HoloPrimaryButton(label: 'Get SenseVoice', icon: HoloIcons.download, onTap: getSenseVoice),
        getSenseVoice != null
            ? HoloTextButton(label: 'Change where AI runs', onTap: onChangePlace)
            : HoloPrimaryButton(label: 'Change where AI runs', onTap: onChangePlace),
      ];
    } else {
      buttons = [
        Builder(
          builder: (button) => HoloPrimaryButton(
            label: needsKey ? 'Add a key to re-transcribe' : 'Re-transcribe in the cloud',
            icon: needsKey ? HoloIcons.key : HoloIcons.refresh,
            onTap: cloud == null ? null : () => cloud(button),
          ),
        ),
        if (getSenseVoice != null) HoloTextButton(label: 'Get SenseVoice', onTap: getSenseVoice),
      ];
    }
    return Padding(
      key: const ValueKey('language-miss'),
      padding: const EdgeInsets.only(bottom: HoloSpace.s4),
      child: StateCard(
        icon: HoloIcon(HoloIcons.globe, size: 22, color: holo.accentInk),
        title: title,
        body: body,
        titleStyle: t.barTitle,
        action: Column(
          children: [
            Wrap(
              spacing: HoloSpace.s2,
              runSpacing: HoloSpace.s2,
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: buttons,
            ),
            const SizedBox(height: HoloSpace.s2),
            Text(phoneOnly ? phoneOnlyNote : cloudLine,
                style: phoneOnly ? caption : HoloType.tabular(caption), textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}
