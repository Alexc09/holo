// The backup / restore dialog: "Creating
// backup…" with a bar, % and Cancel → "Backup ready" with Share / Save to
// phone → "Saving backup…" with bytes copied; restore → "Restore complete" → Close
// holo (it has to start again to load the restored database).
//
// The bar arrives at its value and springs only as the value changes
// (HairlineProgress); nothing else moves.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/hairline_progress.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../settings/widgets/holo_dialog.dart';
import '../../settings/widgets/settings_kit.dart';
import '../providers/backup_provider.dart';

class BackupProgressDialog extends StatelessWidget {
  const BackupProgressDialog({
    super.key,
    required this.state,
    required this.restoring,
    this.onCancel,
    this.onDismiss,
    this.onShare,
    this.onSave,
  });

  final BackupState state;

  /// Restore (import) rather than export; picks the words when idle.
  final bool restoring;
  final VoidCallback? onCancel;
  final VoidCallback? onDismiss;
  final VoidCallback? onShare;
  final VoidCallback? onSave;

  static String _cleanError(String e) => e.replaceFirst(RegExp(r'^(Exception|FileSystemException|StateError):\s*'), '');

  /// Back and the scrim (in a dismissible route) can't close the dialog while
  /// a backup is being made, restored or saved, or while a cancel is
  /// finishing; once it is ready (or failed) they can.
  @override
  Widget build(BuildContext context) =>
      PopScope(canPop: !(state.isRunning || state.cancelled), child: _panel(context));

  Widget _panel(BuildContext context) {
    final h = context.holo;

    // A cancelled run stays on the progress panel until the caller closes it.
    final file = state.resultPath?.split('/').last;
    // No size for a settings file: a few KB would read as "1 MB" (holoBytes).
    final size = state.resultBytes == null || state.settingsOnly ? null : holoBytes(state.resultBytes!);

    if (state.isRunning || state.cancelled) {
      final pct = (state.progress.clamp(0.0, 1.0) * 100).round();
      final importing = state.isRunning ? state.operation == BackupOperation.importing : restoring;
      final saving = state.operation == BackupOperation.saving;
      return HoloDialogPanel(
        title: importing
            ? 'Restoring backup…'
            : saving
                ? (state.settingsOnly ? 'Saving settings file…' : 'Saving backup…')
                : 'Creating backup…',
        icon: importing ? HoloIcons.upload : HoloIcons.download,
        message: importing
            ? 'Keep holo open. A big backup can take a few minutes.'
            : saving
                ? 'Copying $file to the folder you picked. Keep holo open.'
                : 'Packing your recordings, transcripts and settings into one file. Keep holo open.',
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            HairlineProgress(
              value: state.progress,
              height: 6,
              color: h.accentInk,
              trackColor: h.raisedHigh,
              semanticsLabel: importing
                  ? 'Restore progress'
                  : saving
                      ? 'Save progress'
                      : 'Export progress',
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    state.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: h.textStyles.caption.copyWith(fontWeight: FontWeight.w400),
                  ),
                ),
                const SizedBox(width: HoloSpace.s2),
                Text('$pct%', style: h.textStyles.caption.copyWith(fontFeatures: HoloFonts.tabular)),
              ],
            ),
          ],
        ),
        actions: [
          // A save can't be stopped half-way; it finishes or fails cleanly.
          if (onCancel != null && !saving)
            HoloButton(label: 'Cancel', kind: HoloButtonKind.text, onTap: state.cancelled ? null : onCancel),
        ],
      );
    }

    if (state.error != null) {
      return HoloDialogPanel(
        alert: true,
        title: restoring ? 'Couldn’t restore' : 'Backup failed',
        icon: HoloIcons.alert,
        iconColor: h.danger,
        message: restoring
            ? 'Nothing was changed. ${_cleanError(state.error!)}'
            : 'Nothing was saved. ${_cleanError(state.error!)}',
        actions: [HoloButton(label: 'OK', autofocus: true, onTap: onDismiss)],
      );
    }

    if (state.requiresRestart) {
      return HoloDialogPanel(
        title: 'Restore complete',
        icon: HoloIcons.checkCircle,
        message: 'holo closes to load your backup. Open it again from your home screen.',
        actions: [
          HoloButton(label: 'Close holo', autofocus: true, onTap: () => SystemNavigator.pop()),
        ],
      );
    }

    // Only Share and Save to phone (no "Done": it did nothing and left the
    // zip in holo's cache). Back / the scrim close it and keep the zip; the
    // stale-backup sweep removes it at the next export or app start. A real
    // share deletes it at once (the other app gets share_plus's own copy).
    // Export settings uses the same panel ("Settings file ready").
    return HoloDialogPanel(
      title: state.settingsOnly ? 'Settings file ready' : 'Backup ready',
      icon: HoloIcons.checkCircle,
      message: 'Keep ${file ?? 'your backup'}${size == null ? '' : ' ($size)'} by saving or sharing it.',
      // Why the last "Save to phone" failed, in plain words.
      body: state.saveError == null
          ? null
          : Text(state.saveError!, style: h.textStyles.caption.copyWith(color: h.danger)),
      actions: [
        HoloButton(label: 'Share', icon: HoloIcons.share, kind: HoloButtonKind.tonal, onTap: onShare),
        HoloButton(label: 'Save to phone', icon: HoloIcons.download, autofocus: true, onTap: onSave),
      ],
    );
  }
}
