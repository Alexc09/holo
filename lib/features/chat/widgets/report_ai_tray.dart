// "Report this AI reply": a chat answer's or a summary's Report opens this
// tray (reason, optional note, Cancel / Send). Send opens the user's email
// app with a draft to [aiReportEmail] (lib/core/services/ai_report.dart);
// with no email app, the report is copied and a toast gives the address.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/config/api_provider.dart';
import '../../../core/config/custom_models.dart';
import '../../../core/services/ai_report.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/morphing_tray.dart';
import '../../transcription/widgets/transcript_states.dart';
import '../services/chat_service.dart';

const reportAiTrayTitle = 'Report this AI reply';

/// Opens the tray for [text] written by [modelId] ([modelName] as shown).
/// Returns once the email app opened, the report was copied, or it was
/// cancelled.
Future<void> showReportAiTray(
  BuildContext context, {
  required String text,
  required String modelId,
  required String modelName,
  BuildContext? origin,
}) async {
  final picked = await MorphingTray.show<(AiReportReason, String)>(
    context,
    origin: origin,
    step: TrayStep(
      title: reportAiTrayTitle,
      builder: (ctx) => ReportAiForm(onSend: (reason, note) => MorphingTray.of(ctx).close((reason, note))),
    ),
  );
  if (picked == null) return;
  final report = AiReport(
    reason: picked.$1,
    note: picked.$2,
    provider: reportProviderLabel(modelId),
    model: reportModelLabel(modelId, modelName),
    text: text,
    appVersion: await AiReportSender.appVersion(),
    androidVersion: await AiReportSender.androidVersion(),
  );
  if (await AiReportSender.openEmail(report)) return;
  await Clipboard.setData(ClipboardData(text: report.clipboardText));
  if (!context.mounted) return;
  showHoloToast(
    context,
    'No email app found. Email $aiReportEmail',
    kind: ToastKind.info,
    sub: 'The report is copied, ready to paste.',
  );
}

/// The model line of a report: "Mine on Groq (gpt-5.6-mini)". The ID is the
/// one sent to the server, never a custom model's `<base URL>#<ID>` id; the
/// provider line already names the address's host.
String reportModelLabel(String modelId, String modelName) {
  final sent = CustomModelStore.byId(modelId)?.modelId ?? CustomModel.shownModelId(modelId);
  final name = CustomModel.shownModelId(modelName);
  return name.isEmpty || name == sent ? sent : '$name ($sent)';
}

/// The provider line of a report: the model's real provider, or "Unknown
/// provider" for a model holo no longer knows (a deleted custom model).
/// Never a guess. An OpenAI-compatible model adds its address's host:
/// "OpenAI-compatible (api.groq.com)".
String reportProviderLabel(String modelId) {
  final provider = ChatService.providerOf(modelId);
  if (provider == null) return 'Unknown provider';
  final host = provider == ApiProvider.openaiCompatible ? CustomModelStore.byId(modelId)?.host : null;
  return host == null ? provider.longLabel : '${provider.longLabel} ($host)';
}

/// The tray's body: the three reasons, the note, Cancel / Send.
class ReportAiForm extends StatefulWidget {
  const ReportAiForm({super.key, required this.onSend});
  final void Function(AiReportReason reason, String note) onSend;

  @override
  State<ReportAiForm> createState() => _ReportAiFormState();
}

class _ReportAiFormState extends State<ReportAiForm> {
  final _note = TextEditingController();
  AiReportReason? _reason;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    final tray = MorphingTray.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(HoloSpace.s3, 0, HoloSpace.s3, HoloSpace.s5),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s2),
            child: Text(
              'Your email app opens with a draft to $aiReportEmail. You can check it before you send it.',
              style: t.secondary.copyWith(color: holo.textMuted),
            ),
          ),
          const SizedBox(height: HoloSpace.s2),
          for (final r in AiReportReason.values)
            HoloPressable(
              onTap: () => setState(() => _reason = r),
              semanticLabel: r.label,
              selected: _reason == r,
              focusRadius: HoloRadius.control,
              child: Container(
                constraints: const BoxConstraints(minHeight: 52),
                padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3, vertical: HoloSpace.s2),
                decoration: BoxDecoration(
                  color: _reason == r ? holo.accentSoft : null,
                  borderRadius: BorderRadius.circular(HoloRadius.control),
                ),
                child: Row(
                  children: [
                    HoloIcon(_reason == r ? HoloIcons.circleOn : HoloIcons.circle,
                        size: 22, color: _reason == r ? holo.accentInk : holo.textMuted),
                    const SizedBox(width: HoloSpace.s3),
                    Expanded(child: Text(r.label, style: t.rowTitle.copyWith(color: holo.text))),
                  ],
                ),
              ),
            ),
          const SizedBox(height: HoloSpace.s2),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s2),
            child: TextField(
              controller: _note,
              style: t.body,
              minLines: 1,
              maxLines: 4,
              maxLength: 1000,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(hintText: 'Add a note (optional)', counterText: ''),
            ),
          ),
          const SizedBox(height: HoloSpace.s4),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s2),
            child: Row(
              children: [
                Expanded(
                  child: HoloTonalButton(
                    label: 'Cancel',
                    expand: true,
                    onTap: () => tray.canGoBack ? tray.back() : tray.close(),
                  ),
                ),
                const SizedBox(width: HoloSpace.s2),
                Expanded(
                  child: HoloPrimaryButton(
                    label: 'Send',
                    expand: true,
                    enabled: _reason != null,
                    onTap: () => widget.onSend(_reason!, _note.text.trim()),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
