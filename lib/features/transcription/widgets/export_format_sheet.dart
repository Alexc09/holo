import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/database/app_database.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/morphing_tray.dart';
import '../providers/transcription_provider.dart';
import '../services/export_saver.dart';
import '../services/export_service.dart';
import 'transcript_states.dart';

/// Where an export goes.
enum _Dest { save, changeFolder, share }

/// The share icon's tray, "Share or export": Copy
/// full transcript and Copy summary on top (moved here from ⋮, D37), a
/// hairline, then the formats → destination → done. A Copy row closes the
/// tray and runs its callback (copy + toast); [onCopySummary] null = no
/// summary, no row. With no transcript it explains and offers Transcribe.
/// "Save to device" writes to the remembered folder (ExportSaver) and
/// confirms with a toast.
Future<void> showExportTray(
  BuildContext context, {
  required Recording recording,
  required TranscriptData? data,
  required bool transcribing,
  required VoidCallback onTranscribe,
  VoidCallback? onCopyTranscript,
  VoidCallback? onCopySummary,
  BuildContext? origin,
}) async {
  if (data == null) {
    return MorphingTray.show<void>(
      context,
      origin: origin,
      step: TrayStep(
        title: 'Export transcript',
        builder: (ctx) => Padding(
          padding: const EdgeInsets.fromLTRB(HoloSpace.s5, 0, HoloSpace.s5, HoloSpace.s5),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                transcribing
                    ? 'Still transcribing. You can export as soon as the transcript is ready.'
                    : 'There’s no transcript to export yet. Transcribe this recording first.',
                style: ctx.holo.textStyles.secondary,
              ),
              if (!transcribing) ...[
                const SizedBox(height: HoloSpace.s4),
                HoloPrimaryButton(
                  label: 'Transcribe',
                  icon: HoloIcons.waveform,
                  expand: true,
                  onTap: () {
                    MorphingTray.of(ctx).close();
                    onTranscribe();
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  final saver = ExportSaver(await SharedPreferences.getInstance());
  ExportFolder? folder;
  try {
    folder = await saver.currentFolder();
  } catch (_) {}
  if (!context.mounted) return;

  final result = await MorphingTray.show<({ExportFormat format, _Dest dest})>(
    context,
    origin: origin,
    step: TrayStep(
      title: 'Share or export',
      builder: (ctx) => _FormatStep(
        onCopyTranscript: onCopyTranscript == null
            ? null
            : () {
                MorphingTray.of(ctx).close();
                onCopyTranscript();
              },
        onCopySummary: onCopySummary == null
            ? null
            : () {
                MorphingTray.of(ctx).close();
                onCopySummary();
              },
        onPick: (f) {
          MorphingTray.of(ctx).go(TrayStep(
            title: 'Export as ${_formats[f]!.$1}',
            builder: (c2) => _DestinationStep(
              folder: folder?.name,
              onPick: (dest) => MorphingTray.of(c2).close((format: f, dest: dest)),
            ),
          ));
        },
      ),
    ),
  );
  if (result == null || !context.mounted) return;

  final service = ExportService();
  final title = recording.title.trim().isEmpty ? 'Untitled' : recording.title;
  try {
    if (result.dest == _Dest.share) {
      if (result.format == ExportFormat.txt) {
        final text = service.generateTxt(title: title, segments: data.segments, summary: data.transcript.summary);
        await Share.share(text, subject: title);
      } else {
        final path = await service.exportToFile(
          format: result.format,
          title: title,
          segments: data.segments,
          summary: data.transcript.summary,
          durationMs: recording.durationMs,
          createdAt: recording.createdAt,
        );
        await Share.shareXFiles([XFile(path)]);
      }
      return;
    }
    final bytes = await service.exportBytes(
      format: result.format,
      title: title,
      segments: data.segments,
      summary: data.transcript.summary,
      durationMs: recording.durationMs,
      createdAt: recording.createdAt,
    );
    final saved = await saver.save(
      '${exportFileStem(title)}.${ExportService.extensionFor(result.format)}',
      bytes,
      changeFolder: result.dest == _Dest.changeFolder,
    );
    if (saved == null || !context.mounted) return;
    showHoloToast(context, 'Saved to ${saved.folder}', kind: ToastKind.success, sub: saved.fileName);
  } catch (e) {
    if (context.mounted) showHoloToast(context, 'Couldn’t export', kind: ToastKind.error, sub: '$e');
  }
}

const Map<ExportFormat, (String, String, String, HoloIcons)> _formats = {
  ExportFormat.txt: ('Plain text', 'Speaker, time and text, readable anywhere', '.txt', HoloIcons.file),
  ExportFormat.srt: ('SubRip', 'Numbered captions for video players', '.srt', HoloIcons.captions),
  ExportFormat.vtt: ('WebVTT', 'Web captions with speaker names', '.vtt', HoloIcons.captions),
  ExportFormat.pdf: ('PDF', 'A document with the summary at the end', '.pdf', HoloIcons.download),
};

class _FormatStep extends StatelessWidget {
  const _FormatStep({required this.onPick, this.onCopyTranscript, this.onCopySummary});
  final ValueChanged<ExportFormat> onPick;
  final VoidCallback? onCopyTranscript;
  final VoidCallback? onCopySummary;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final copy = onCopyTranscript != null || onCopySummary != null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(HoloSpace.s5, 0, HoloSpace.s5, HoloSpace.s2),
          child: Text('Copy the text, or pick a file format.', style: holo.textStyles.secondary),
        ),
        if (onCopyTranscript != null)
          _OptionRow(
            icon: HoloIcons.copy,
            label: 'Copy full transcript',
            help: 'With speaker names and times',
            chevron: false,
            onTap: onCopyTranscript!,
          ),
        if (onCopySummary != null)
          _OptionRow(
            icon: HoloIcons.copy,
            label: 'Copy summary',
            help: 'Overview, key points and action items',
            chevron: false,
            onTap: onCopySummary!,
          ),
        // `.exp-sep`: a hairline between Copy and the formats.
        if (copy)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s6, vertical: HoloSpace.s1),
            child: SizedBox(height: 1, child: ColoredBox(color: holo.line)),
          ),
        for (final e in _formats.entries)
          _OptionRow(
            icon: e.value.$4,
            label: e.value.$1,
            help: e.value.$2,
            trailing: e.value.$3,
            onTap: () => onPick(e.key),
          ),
        const SizedBox(height: HoloSpace.s3),
      ],
    );
  }
}

class _DestinationStep extends StatelessWidget {
  const _DestinationStep({required this.folder, required this.onPick});

  /// The remembered export folder's name; null until one is picked.
  final String? folder;
  final ValueChanged<_Dest> onPick;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _OptionRow(
          icon: HoloIcons.download,
          label: 'Save to device',
          help: folder == null ? 'Choose a folder on this phone' : 'Saves to $folder',
          onTap: () => onPick(_Dest.save),
        ),
        if (folder != null)
          _OptionRow(
            icon: HoloIcons.folder,
            label: 'Change folder',
            help: 'Pick another folder and save there',
            onTap: () => onPick(_Dest.changeFolder),
          ),
        _OptionRow(icon: HoloIcons.share, label: 'Share', help: 'Send it to another app', onTap: () => onPick(_Dest.share)),
        const SizedBox(height: HoloSpace.s3),
      ],
    );
  }
}

class _OptionRow extends StatelessWidget {
  const _OptionRow({
    required this.icon,
    required this.label,
    required this.help,
    required this.onTap,
    this.trailing,
    this.chevron = true,
  });
  final HoloIcons icon;
  final String label;
  final String help;
  final String? trailing;
  final VoidCallback onTap;

  /// A ›: the row leads to another step (Copy rows act at once).
  final bool chevron;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3),
      child: HoloPressable(
        onTap: onTap,
        semanticLabel: '$label, $help',
        focusRadius: HoloRadius.control,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3, vertical: HoloSpace.s2),
          child: Row(
            children: [
              HoloIcon(icon, size: 22, color: holo.textMuted),
              const SizedBox(width: HoloSpace.s3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: t.rowTitle),
                    Text(help, style: t.caption, maxLines: 2, overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: HoloSpace.s2),
                Text(trailing!, style: HoloType.tabular(t.caption)),
              ],
              if (chevron) ...[
                const SizedBox(width: HoloSpace.s1),
                HoloIcon(HoloIcons.chevRight, size: 18, color: holo.textSubtle),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
