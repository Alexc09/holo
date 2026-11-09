// The backup / restore dialog: "Creating
// backup…" with a bar, % and Cancel → "Backup ready" with Share / Save to
// phone (v1's save-or-share choice); restore → "Restore complete" → Close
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

/// What the user picked when a backup file is ready.
enum BackupFileAction { share, save }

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

  @override
  Widget build(BuildContext context) {
    final h = context.holo;

    // A cancelled run stays on the progress panel until the caller closes it.
    if (state.isRunning || state.cancelled) {
      final pct = (state.progress.clamp(0.0, 1.0) * 100).round();
      final importing = state.isRunning ? state.operation == BackupOperation.importing : restoring;
      return HoloDialogPanel(
        title: importing ? 'Restoring backup…' : 'Creating backup…',
        icon: importing ? HoloIcons.upload : HoloIcons.download,
        message: importing
            ? 'Keep holo open. A big backup can take a few minutes.'
            : 'Packing your recordings, transcripts and settings into one file. Keep holo open.',
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            HairlineProgress(
              value: state.progress,
              height: 6,
              color: h.accentInk,
              trackColor: h.raisedHigh,
              semanticsLabel: importing ? 'Restore progress' : 'Export progress',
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
          if (onCancel != null)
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

    final file = state.resultPath?.split('/').last;
    return HoloDialogPanel(
      title: 'Backup ready',
      icon: HoloIcons.checkCircle,
      message: file == null
          ? 'Your backup is ready.'
          : '$file is ready. Save it to a folder on this phone, or share it to another app.',
      actions: [
        HoloButton(label: 'Done', kind: HoloButtonKind.text, onTap: onDismiss),
        HoloButton(label: 'Share', icon: HoloIcons.share, kind: HoloButtonKind.tonal, onTap: onShare),
        HoloButton(label: 'Save to phone', icon: HoloIcons.download, autofocus: true, onTap: onSave),
      ],
    );
  }
}
