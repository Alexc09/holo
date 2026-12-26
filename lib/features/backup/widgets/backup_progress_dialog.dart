// The backup / restore dialog: "Creating
// backup…" with a bar, % and Cancel → "Backup ready" with Share / Save to
// phone → "Saving backup…" with bytes copied; restore → "Restore complete" →
// Restart holo (it has to start again to load the restored database; iPhone:
// Reload holo, in place).
//
// The bar arrives at its value and springs only as the value changes
// (HairlineProgress); nothing else moves.

import 'package:flutter/material.dart';

import '../../../core/config/app_text.dart';
import '../../../core/services/app_restart.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/glass_toasts.dart';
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
    this.saveFolder,
    this.onPickAnother,
  });

  final BackupState state;

  /// Restore (import) rather than export; picks the words when idle.
  final bool restoring;
  final VoidCallback? onCancel;
  final VoidCallback? onDismiss;
  final VoidCallback? onShare;
  final VoidCallback? onSave;

  /// The name of the folder Save to phone used last ("Download"). With
  /// [onPickAnother], Save to phone becomes "Save to Download again" next
  /// to "Pick another folder".
  final String? saveFolder;
  final VoidCallback? onPickAnother;

  /// The error in plain words: a file-system failure (PathAccessException
  /// "Cannot open file, path = '/storage/…' (OS Error: Permission denied,
  /// errno = 13)" and the like) never shows raw.
  static String cleanError(String e) {
    final fs = RegExp(r'^(\w*)(FileSystemException|PathAccessException|PathNotFoundException|PathExistsException)\b').firstMatch(e);
    if (fs != null) {
      if (fs.group(2) == 'PathAccessException' || RegExp(r'errno = (1|13)\b').hasMatch(e)) {
        return 'holo isn’t allowed to read or write one of the files. Check Storage for holo in Android settings, then try again.';
      }
      if (fs.group(2) == 'PathNotFoundException' || RegExp(r'errno = 2\b').hasMatch(e)) {
        return 'A file holo needed isn’t there any more. Try again.';
      }
      if (RegExp(r'errno = (28|122)\b').hasMatch(e)) {
        return 'There isn’t enough free space on this phone. Free up space, then try again.';
      }
      return 'holo couldn’t read or write a file. Try again.';
    }
    return e.replaceFirst(RegExp(r'^(Exception|StateError):\s*'), '');
  }

  /// "2 recordings’ audio couldn’t be read and wasn’t included."
  static String unreadableAudioNote(int n) => n == 1
      ? '1 recording’s audio couldn’t be read and wasn’t included. Everything else about it is in the backup.'
      : '$n recordings’ audio couldn’t be read and wasn’t included. Everything else about them is in the backup.';

  /// Under "Restore complete" when the backup's voice profiles couldn't be
  /// read and the ones saved before were kept.
  static const voicesNotRestoredNote = 'Voice profiles weren’t restored: the backup’s voice file couldn’t be read.';

  /// Back and the scrim (in a dismissible route) can't close the dialog while
  /// a backup is being made, restored or saved, or while a cancel is
  /// finishing; once it is ready (or failed) they can. A finished restore
  /// can't be closed either: holo must restart on the restored database (or,
  /// when the old library couldn't be put back, to try that again).
  @override
  Widget build(BuildContext context) => PopScope(
      canPop: !(state.isRunning || state.cancelled || state.requiresRestart), child: _panel(context));

  /// iPhone reloads in place (it can't restart an app); refused while
  /// recording, which a toast says.
  Widget _restartButton(BuildContext context) => AppRestart.reloadsInPlace()
      ? HoloButton(
          label: AppText.reloadHolo,
          autofocus: true,
          onTap: () async {
            if (!await AppRestart.restart() && context.mounted) {
              showHoloToast(context, AppText.reloadBlockedTitle, sub: AppText.reloadBlockedSub);
            }
          },
        )
      : HoloButton(label: 'Restart holo', autofocus: true, onTap: AppRestart.restart);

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

    // The old library couldn't be put back either: the next start tries again.
    if (state.error != null && restoring && state.requiresRestart) {
      return HoloDialogPanel(
        alert: true,
        title: 'Couldn’t restore',
        icon: HoloIcons.alert,
        iconColor: h.danger,
        message: AppText.restoreNotUndone(AppRestart.reloadsInPlace() ? AppText.reloadHolo : 'Restart holo'),
        actions: [_restartButton(context)],
      );
    }

    if (state.error != null) {
      return HoloDialogPanel(
        alert: true,
        title: restoring ? 'Couldn’t restore' : 'Backup failed',
        icon: HoloIcons.alert,
        iconColor: h.danger,
        message: restoring
            ? 'Nothing was changed. ${cleanError(state.error!)}'
            : 'Nothing was saved. ${cleanError(state.error!)}',
        actions: [HoloButton(label: 'OK', autofocus: true, onTap: onDismiss)],
      );
    }

    if (state.requiresRestart) {
      return HoloDialogPanel(
        title: 'Restore complete',
        icon: HoloIcons.checkCircle,
        message: AppRestart.reloadsInPlace() ? AppText.restoreDoneIphone : 'holo restarts to load your backup.',
        body: state.voicesNotRestored
            ? Text(voicesNotRestoredNote, style: h.textStyles.caption.copyWith(color: h.text))
            : null,
        actions: [_restartButton(context)],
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
      // Audio left out (couldn't be read), then why the last "Save to
      // phone" failed, in plain words.
      body: state.saveError == null && state.unreadableAudio == 0
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (state.unreadableAudio > 0)
                  Text(unreadableAudioNote(state.unreadableAudio), style: h.textStyles.caption.copyWith(color: h.text)),
                if (state.unreadableAudio > 0 && state.saveError != null) const SizedBox(height: HoloSpace.s2),
                if (state.saveError != null)
                  Text(state.saveError!, style: h.textStyles.caption.copyWith(color: h.danger)),
              ],
            ),
      actions: [
        HoloButton(label: 'Share', icon: HoloIcons.share, kind: HoloButtonKind.tonal, onTap: onShare),
        if (saveFolder != null && onPickAnother != null) ...[
          HoloButton(label: AppText.pickAnotherFolder, kind: HoloButtonKind.text, onTap: onPickAnother),
          HoloButton(
            label: AppText.saveToFolderAgain(saveFolder!),
            icon: HoloIcons.download,
            autofocus: true,
            onTap: onSave,
          ),
        ] else
          HoloButton(label: 'Save to phone', icon: HoloIcons.download, autofocus: true, onTap: onSave),
      ],
    );
  }
}
