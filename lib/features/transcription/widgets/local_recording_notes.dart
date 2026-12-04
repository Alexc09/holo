// What a recording shows about phone AI going wrong (1.1.8, from holo v2):
// - under its tags, "Tags skipped: the tags model isn't downloaded" with
//   Download (LocalNote.tagsSkipped, set by auto-tag on the phone);
// - over the transcript, "The phone couldn't understand this recording"
//   (LocalNote.littleSpeech: X-ASR knows Mandarin and English only), with
//   Re-transcribe in the cloud and Get SenseVoice (HANDOFF 6.13).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../local_ai/providers/local_models_provider.dart';
import '../../local_ai/providers/local_notes.dart';
import '../../local_ai/services/local_ai.dart' show localTagModelFor, localTextPackFor;
import '../../settings/providers/settings_provider.dart' show settingsProvider;
import '../../settings/screens/phone/local_model_lines.dart' show downloadLocalModels, openLocalInference;
import 'transcript_states.dart';

/// The wording, shared with the Help page.
const tagsSkippedNote = 'Tags skipped: the tags model isn’t downloaded.';
const tagsDownloadingNote = 'Tags skipped: the tags model is still downloading.';

/// The note under a recording's tags while auto-tag on the phone was
/// skipped and the tags model still isn't on the phone. Nothing otherwise
/// (and nothing ever in the cloud: the note is only set by a phone job).
class LocalRecordingNotes extends ConsumerWidget {
  const LocalRecordingNotes({super.key, required this.recordingId});

  final String recordingId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
  }) : assert(onCloud != null || onChangePlace != null, 'Offer the cloud or Change where AI runs');

  /// "Gemini 3.5 Transcribe · less than $0.01".
  final String cloudLine;
  final bool needsKey;
  final ValueChanged<BuildContext>? onCloud;
  final VoidCallback? onGetSenseVoice;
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
    if (cloud == null) {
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
            onTap: () => cloud(button),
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
            Text(cloud == null ? phoneOnlyNote : cloudLine,
                style: cloud == null ? caption : HoloType.tabular(caption), textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}
