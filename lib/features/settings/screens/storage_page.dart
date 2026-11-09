// Settings › Storage & backup: space used (holo's audio + database against
// the phone's free space, D2), the recordings folder, FULL BACKUP (.zip with
// recordings, transcripts, summaries and settings, D-S5) and SETTINGS ONLY
// (.json, never API keys). Backup logic is D1's (read-only here).

import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/router/holo_routes.dart';
import '../../../core/services/device_storage.dart';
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
  // Getting a finished file off the phone (v1: save to a folder or share)

  Future<void> _deliver(String path, BackupFileAction action) async {
    final name = path.split('/').last;
    if (action == BackupFileAction.share) {
      await Share.shareXFiles([XFile(path)]);
      return;
    }
    final dir = await FilePicker.platform.getDirectoryPath();
    if (dir == null || !mounted) return;
    try {
      await File(path).copy('$dir/$name');
      if (mounted) showHoloToast(context, 'Saved $name', kind: ToastKind.success, sub: dir);
    } catch (_) {
      if (mounted) {
        showHoloToast(context, 'Couldn’t save there', kind: ToastKind.error, sub: 'Pick another folder, or use Share');
      }
    }
  }

  // -------------------------------------------------------------------------
  // Full backup

  Future<void> _exportBackup() async {
    final notifier = ref.read(backupProvider.notifier)..reset();
    final nav = Navigator.of(context);
    final picked = showHoloDialog<BackupFileAction>(
      context,
      dismissible: false,
      builder: (ctx) => Consumer(
        builder: (context, ref, _) => BackupProgressDialog(
          state: ref.watch(backupProvider),
          restoring: false,
          onCancel: notifier.cancel,
          onDismiss: () => Navigator.of(ctx).pop(),
          onShare: () => Navigator.of(ctx).pop(BackupFileAction.share),
          onSave: () => Navigator.of(ctx).pop(BackupFileAction.save),
        ),
      ),
    );
    await notifier.exportBackup();
    if (!mounted) return;
    final done = ref.read(backupProvider);
    if (done.cancelled) {
      nav.pop();
      notifier.reset();
      showHoloToast(context, 'Export cancelled', kind: ToastKind.info, sub: 'Nothing was saved');
      return;
    }
    final action = await picked;
    final path = done.resultPath;
    notifier.reset();
    if (action != null && path != null && mounted) await _deliver(path, action);
  }

  Future<void> _restoreBackup() async {
    final ok = await showConfirmDialog(
      context,
      title: 'Restore from a backup?',
      message: 'Everything on this phone will be replaced with the backup. holo closes afterwards so it can load it.',
      confirmLabel: 'Choose backup file',
      destructive: true,
      icon: HoloIcons.upload,
    );
    if (!ok) return;
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['zip'],
      withData: true,
    );
    final bytes = result?.files.single.bytes;
    if (bytes == null || !mounted) return;
    // Copy to cache first: avoids content-URI permission errors on Android 13+.
    final tmp = await getTemporaryDirectory();
    final file = File('${tmp.path}/import_backup.zip');
    await file.writeAsBytes(bytes);
    if (!mounted) return;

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
    await notifier.importBackup(file.path);
    if (!mounted) return;
    if (ref.read(backupProvider).cancelled) {
      nav.pop();
      notifier.reset();
      showHoloToast(context, 'Restore cancelled', kind: ToastKind.info, sub: 'Nothing was changed');
    }
  }

  // -------------------------------------------------------------------------
  // Settings only

  Future<BackupFileAction?> _fileReady(String path) => showHoloDialog<BackupFileAction>(
        context,
        builder: (ctx) => HoloDialogPanel(
          title: 'Settings file ready',
          icon: HoloIcons.checkCircle,
          message: '${path.split('/').last} is ready. API keys are never included.',
          actions: [
            HoloButton(label: 'Done', kind: HoloButtonKind.text, onTap: () => Navigator.of(ctx).pop()),
            HoloButton(
              label: 'Share',
              icon: HoloIcons.share,
              kind: HoloButtonKind.tonal,
              onTap: () => Navigator.of(ctx).pop(BackupFileAction.share),
            ),
            HoloButton(
              label: 'Save to phone',
              icon: HoloIcons.download,
              autofocus: true,
              onTap: () => Navigator.of(ctx).pop(BackupFileAction.save),
            ),
          ],
        ),
      );

  Future<void> _exportSettings() async {
    try {
      final path = await BackupService().exportSettings();
      if (!mounted) return;
      final action = await _fileReady(path);
      if (action != null && mounted) await _deliver(path, action);
    } catch (e) {
      if (mounted) showHoloToast(context, 'Couldn’t export settings', kind: ToastKind.error, sub: '$e');
    }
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
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
      withData: true,
    );
    final bytes = result?.files.single.bytes;
    if (bytes == null || !mounted) return;
    try {
      final tmp = await getTemporaryDirectory();
      final file = File('${tmp.path}/import_settings.json');
      await file.writeAsBytes(bytes);
      await BackupService().importSettings(file.path);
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
      if (mounted) showHoloToast(context, 'Couldn’t import settings', kind: ToastKind.error, sub: '$e');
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
