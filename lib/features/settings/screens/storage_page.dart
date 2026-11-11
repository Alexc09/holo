// Settings › Storage & backup: space used (holo's audio + database against
// the phone's free space, D2), the recordings folder, FULL BACKUP (.zip with
// recordings, transcripts, summaries and settings, D-S5) and SETTINGS ONLY
// (.json, never API keys). Backup logic is D1's (read-only here).

import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/router/holo_routes.dart';
import '../../../core/services/device_storage.dart';
import '../../../core/services/document_picker.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/theme/theme_provider.dart';
import '../../../core/widgets/confirm_dialog.dart';
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/hairline_progress.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../backup/providers/backup_provider.dart';
import '../../backup/services/backup_service.dart';
import '../../backup/widgets/backup_progress_dialog.dart';
import '../../home/providers/recordings_provider.dart';
import '../../home/providers/sort_order_provider.dart';
import '../../library/services/folder_service.dart';
import '../providers/custom_models_provider.dart';
import '../providers/settings_provider.dart';
import '../widgets/holo_dialog.dart';
import '../widgets/settings_kit.dart';
import 'settings_screen.dart';

/// "N recordings · audio X · transcripts and summaries Y · Z free".
String storageHelper(StorageStats stats, StorageSpace? space) => [
      plural(stats.recordingCount, 'recording'),
      'audio ${holoBytes(stats.audioBytes)}',
      'transcripts and summaries ${holoBytes(stats.databaseBytes)}',
      if (space != null) '${holoBytes(space.freeBytes)} free',
    ].join(' · ');

class StoragePage extends ConsumerStatefulWidget {
  const StoragePage({super.key});

  @override
  ConsumerState<StoragePage> createState() => _StoragePageState();
}

class _StoragePageState extends ConsumerState<StoragePage> {
  @override
  void initState() {
    super.initState();
    // Both are plain FutureProviders: re-measure on every visit.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.invalidate(storageStatsProvider);
      ref.invalidate(deviceStorageProvider);
    });
  }

  // -------------------------------------------------------------------------
  // Folder

  Future<void> _changeFolder() async {
    final dir = await FilePicker.platform.getDirectoryPath();
    if (dir == null || !mounted) return;
    await ref.read(settingsProvider.notifier).setStorageFolder(dir);
    if (mounted) showHoloToast(context, 'Recordings folder changed', kind: ToastKind.success, sub: dir);
  }

  // -------------------------------------------------------------------------
  // Full backup

  Future<void> _exportBackup() async {
    final notifier = ref.read(backupProvider.notifier)..reset();
    final nav = Navigator.of(context);
    // Back / the scrim close it once the backup is ready (never while it is
    // being made or saved: BackupProgressDialog's PopScope). Closing keeps
    // the zip in the cache; deleteStaleBackups sweeps it at the next export
    // or app start.
    final closed = showHoloDialog<void>(
      context,
      builder: (ctx) => Consumer(
        builder: (context, ref, _) => BackupProgressDialog(
          state: ref.watch(backupProvider),
          restoring: false,
          onCancel: notifier.cancel,
          onDismiss: () => Navigator.of(ctx).pop(),
          onShare: () => _shareBackup(ctx),
          onSave: () => _saveBackup(ctx),
        ),
      ),
    );
    await notifier.exportBackup();
    if (!mounted) return;
    if (ref.read(backupProvider).cancelled) {
      nav.pop();
      notifier.reset();
      showHoloToast(context, 'Export cancelled', kind: ToastKind.info, sub: 'Nothing was saved');
      return;
    }
    await closed;
    notifier.reset();
  }

  /// Share sheet. Dismissed → stay on "Backup ready". Shared → close and
  /// delete holo's copy: share_plus gives the other app its own copy (in
  /// cache/share_plus), so ours is no longer needed.
  Future<void> _shareBackup(BuildContext dialog) async {
    final path = ref.read(backupProvider).resultPath;
    if (path == null) return;
    final result = await Share.shareXFiles([XFile(path)]);
    if (result.status == ShareResultStatus.dismissed) return;
    await ref.read(backupProvider.notifier).discard();
    if (dialog.mounted) Navigator.of(dialog).pop();
  }

  /// Folder picker, then a copy with progress in the dialog. The toast shows
  /// only after the copy is flushed and closed, with the name actually used
  /// ("… (1).zip" when the name was taken). On failure the dialog goes back
  /// to "Backup ready" and says why, so the user can pick another folder or
  /// share.
  Future<void> _saveBackup(BuildContext dialog) async {
    final dir = await FilePicker.platform.getDirectoryPath();
    if (dir == null || !mounted) return;
    try {
      final saved = await ref.read(backupProvider.notifier).saveBackup(dir);
      if (dialog.mounted) Navigator.of(dialog).pop();
      if (mounted) showHoloToast(context, 'Saved ${saved.split('/').last}', kind: ToastKind.success, sub: dir);
    } catch (_) {
      // The reason is on the dialog (BackupState.saveError).
    }
  }

  /// Restore waits for a recording, an import or a transcription: a toast
  /// says why. Asked again right before the database is replaced.
  Future<bool> _restoreBlocked() async {
    final blocked = await ref.read(backupProvider.notifier).restoreBlocker();
    if (blocked != null && mounted) showHoloToast(context, blocked.title, sub: blocked.sub);
    return blocked != null;
  }

  Future<void> _restoreBackup() async {
    if (await _restoreBlocked() || !mounted) return;
    final ok = await showConfirmDialog(
      context,
      title: 'Restore from a backup?',
      message: 'Everything on this phone will be replaced with the backup. holo closes afterwards so it can load it.',
      confirmLabel: 'Choose backup file',
      destructive: true,
      icon: HoloIcons.upload,
    );
    if (!ok) return;
    // Never bytes: a 440 MB backup in memory crashed the app. The picker
    // copies the zip into holo's cache (DocumentPicker), and the restore
    // streams that copy from disk.
    final path = (await DocumentPicker.pickOne(mimeTypes: ['application/zip']))?.path;
    if (path == null) return;
    if (!mounted) {
      await DocumentPicker.discard(path);
      return;
    }

    final notifier = ref.read(backupProvider.notifier)..reset();
    final nav = Navigator.of(context);
    unawaited(
      showHoloDialog<void>(
        context,
        dismissible: false,
        builder: (ctx) => Consumer(
          builder: (context, ref, _) => BackupProgressDialog(
            state: ref.watch(backupProvider),
            restoring: true,
            onCancel: notifier.cancel,
            onDismiss: () {
              Navigator.of(ctx).pop();
              notifier.reset();
            },
          ),
        ),
      ),
    );
    try {
      await notifier.importBackup(path);
    } finally {
      await DocumentPicker.discard(path); // the picker's cached copy
    }
    if (!mounted) return;
    if (ref.read(backupProvider).cancelled) {
      nav.pop();
      notifier.reset();
      showHoloToast(context, 'Restore cancelled', kind: ToastKind.info, sub: 'Nothing was changed');
    }
    final blocked = ref.read(backupProvider).blocked;
    if (blocked != null) {
      nav.pop();
      notifier.reset();
      showHoloToast(context, blocked.title, sub: '${blocked.sub}. Nothing was changed');
    }
  }

  // -------------------------------------------------------------------------
  // Settings only

  /// Same flow as a full backup: "Settings file ready" with only Share and
  /// Save to phone (never-overwrite save, reasons on failure). Back / the
  /// scrim close it; the JSON stays in the cache for the stale sweep.
  Future<void> _exportSettings() async {
    final notifier = ref.read(backupProvider.notifier)..reset();
    await notifier.exportSettings();
    if (!mounted) return;
    final error = ref.read(backupProvider).error;
    if (error != null) {
      notifier.reset();
      showHoloToast(context, 'Couldn’t export settings', kind: ToastKind.error, sub: error);
      return;
    }
    await showHoloDialog<void>(
      context,
      builder: (ctx) => Consumer(
        builder: (context, ref, _) => BackupProgressDialog(
          state: ref.watch(backupProvider),
          restoring: false,
          onShare: () => _shareBackup(ctx),
          onSave: () => _saveBackup(ctx),
        ),
      ),
    );
    notifier.reset();
  }

  Future<void> _importSettings() async {
    final ok = await showConfirmDialog(
      context,
      title: 'Import settings?',
      message: 'Your models, tags, prompts, theme and folders are replaced with the ones in the file. '
          'API keys are not changed.',
      confirmLabel: 'Choose file',
      icon: HoloIcons.upload,
    );
    if (!ok) return;
    final path = (await DocumentPicker.pickOne(mimeTypes: ['application/json']))?.path;
    if (path == null) return;
    if (!mounted) {
      await DocumentPicker.discard(path);
      return;
    }
    try {
      await BackupService().importSettings(path);
      if (!mounted) return;
      // Everything the settings file can change that is held in memory.
      ref.invalidate(settingsProvider);
      ref.invalidate(themeProvider);
      ref.invalidate(reduceTransparencyProvider);
      ref.invalidate(customModelsProvider);
      ref.invalidate(folderProvider);
      ref.invalidate(foldersProvider);
      ref.invalidate(homeSortOrderProvider);
      showHoloToast(context, 'Settings imported', kind: ToastKind.success, sub: 'Your API keys were not changed');
    } catch (e) {
      if (mounted) {
        showHoloToast(context, 'Couldn’t import settings', kind: ToastKind.error, sub: BackupService.settingsImportFailureReason(e));
      }
    } finally {
      await DocumentPicker.discard(path);
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final s = ref.watch(settingsProvider).valueOrNull;
    final stats = ref.watch(storageStatsProvider).valueOrNull;
    final space = ref.watch(deviceStorageProvider).valueOrNull;
    final used = stats?.totalBytes ?? 0;
    final frac = space == null || used + space.freeBytes <= 0 ? null : used / (used + space.freeBytes);
    final strong = h.textStyles.body.copyWith(fontWeight: FontWeight.w600);

    return SettingsSubPageScaffold(
      page: SettingsPage.storage,
      children: [
        SettingsPanel(
          bottom: HoloSpace.s4,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Expanded(child: Text('Space used', style: strong)),
                  const SizedBox(width: HoloSpace.s4),
                  Text(stats == null ? '…' : holoBytes(used), style: strong.copyWith(fontFeatures: HoloFonts.tabular)),
                ],
              ),
              if (frac != null) ...[
                const SizedBox(height: 6),
                HairlineProgress(
                  value: frac,
                  height: 6,
                  color: space!.isLow ? h.danger : h.accentInk,
                  trackColor: h.raisedHigh,
                  semanticsLabel: '${holoBytes(used)} used by holo, ${holoBytes(space.freeBytes)} free on this phone',
                ),
              ],
              if (stats != null) FieldNote(storageHelper(stats, space)),
              if (space != null && space.isLow)
                Semantics(
                  liveRegion: true,
                  child: FieldNote(
                    'Only ${holoBytes(space.freeBytes)} left on this phone. New recordings may stop early. '
                    'Export a backup, then delete old audio.',
                    error: true,
                  ),
                ),
            ],
          ),
        ),
        SettingsPanel(
          bottom: HoloSpace.s5,
          child: Row(
            children: [
              Expanded(
                child: MergeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Recordings folder', style: strong),
                      const SizedBox(height: 2),
                      Text(
                        (s?.storageFolder ?? '').isEmpty ? 'Default · inside holo’s own storage' : s!.storageFolder,
                        style: h.textStyles.caption.copyWith(fontWeight: FontWeight.w400),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: HoloSpace.s3),
              HoloButton(
                label: 'Change',
                kind: HoloButtonKind.tonal,
                semanticLabel: 'Change recordings folder',
                onTap: _changeFolder,
              ),
            ],
          ),
        ),
        const GroupLabel('Full backup'),
        SettingsPanel(
          bottom: HoloSpace.s4,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetSub('A backup is a single .zip with your recordings, transcripts, summaries and settings.'),
              ButtonCluster(
                children: [
                  HoloButton(
                    label: 'Export backup',
                    icon: HoloIcons.download,
                    kind: HoloButtonKind.tonal,
                    onTap: _exportBackup,
                  ),
                  HoloButton(
                    label: 'Restore from backup',
                    icon: HoloIcons.upload,
                    kind: HoloButtonKind.outline,
                    onTap: _restoreBackup,
                  ),
                ],
              ),
            ],
          ),
        ),
        const GroupLabel('Settings only'),
        SettingsPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetSub('Move your models, tags and prompts to another phone. API keys are never included.'),
              ButtonCluster(
                children: [
                  HoloButton(
                    label: 'Export settings',
                    icon: HoloIcons.download,
                    kind: HoloButtonKind.tonal,
                    onTap: _exportSettings,
                  ),
                  HoloButton(
                    label: 'Import settings',
                    icon: HoloIcons.upload,
                    kind: HoloButtonKind.outline,
                    onTap: _importSettings,
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
