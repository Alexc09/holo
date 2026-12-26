// Settings › Storage & backup: space used (holo's audio + database against
// the phone's free space, D2), the recordings folder, recording quality (E9),
// FULL BACKUP (.zip with recordings, transcripts, summaries, voice profiles
// and settings, D-S5, D1) and SETTINGS ONLY (.json, never API keys). Backup
// logic is D1's (read-only here).

import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart' show openAppSettings;
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/app_text.dart';
import '../../../core/database/app_database.dart';
import '../../../core/local_ai/local_model_store.dart' show formatModelSize;
import '../../../core/router/holo_routes.dart';
import '../../../core/services/app_restart.dart';
import '../../../core/services/device_storage.dart';
import '../../../core/services/document_picker.dart';
import '../../../core/services/recordings_folder.dart';
import '../../../core/services/share_sheet.dart';
import '../../../core/services/storage_access.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/theme/theme_provider.dart';
import '../../../core/widgets/confirm_dialog.dart';
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/hairline_progress.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/segmented_control.dart';
import '../../backup/providers/backup_provider.dart';
import '../../backup/services/backup_service.dart';
import '../../backup/services/save_folder.dart';
import '../../backup/widgets/backup_progress_dialog.dart';
import '../../backup/widgets/pick_copy_dialog.dart';
import '../../home/providers/recordings_provider.dart';
import '../../home/providers/sort_order_provider.dart';
import '../../recording/services/audio_recorder_service.dart' show RecordingQuality;
import '../../library/services/folder_service.dart';
import '../../local_ai/providers/local_models_provider.dart';
import '../providers/custom_models_provider.dart';
import '../providers/settings_provider.dart';
import '../widgets/holo_dialog.dart';
import '../widgets/settings_kit.dart';
import 'settings_screen.dart';

/// A size holo takes, on this page: "under 1 MB" below a megabyte (holoBytes
/// says "1 MB" there, so two small parts read as more than their total).
String storageBytes(int bytes) => bytes > 0 && bytes < 1000 * 1000 ? AppText.underOneMb : holoBytes(bytes);

/// "N recordings · audio X · transcripts and summaries Y · AI models W · Z
/// free" ([modelBytes]: the phone's AI models, left out at 0). A size keeps
/// its number and unit on one line ("1 MB" never splits).
String storageHelper(StorageStats stats, StorageSpace? space, {int modelBytes = 0}) {
  String size(int bytes) => storageBytes(bytes).replaceAll(' ', '\u00A0');
  return [
    plural(stats.recordingCount, 'recording'),
    'audio ${size(stats.audioBytes)}',
    'transcripts and summaries ${size(stats.databaseBytes)}',
    if (modelBytes > 0) AppText.storageModels(formatModelSize(modelBytes).replaceAll(' ', '\u00A0')),
    if (space != null) '${holoBytes(space.freeBytes).replaceAll(' ', '\u00A0')} free',
  ].join(' · ');
}

/// Whether holo can save recordings in a folder ([canSaveRecordingsIn]),
/// asked each time the page shows it.
final _folderUsableProvider = FutureProvider.autoDispose.family<bool, String>((ref, path) => canSaveRecordingsIn(path));

/// Android 10 and older: storage access as it stands (granted on 11+), so a
/// refused folder can say the permission is the reason.
final _storageAccessProvider = FutureProvider.autoDispose<StorageAccessResult>((ref) => StorageAccess.current());

/// The note under a picked folder holo can't save in. [access] is why on
/// Android 10 and older (Storage off), else null.
String folderFallbackNote(String folder, StorageAccessResult? access) => access == null ||
        access == StorageAccessResult.granted
    ? 'holo can’t save in $folder, so recordings go to its own storage. Pick another folder.'
    : 'holo needs Storage permission to save in $folder. Until it’s allowed, recordings go to its own storage.';

/// The toast when a picked folder can't take recordings (QA: Music/… under
/// scoped storage refused holo's old test file and recordings silently went
/// to holo's own storage).
const folderUnusableTitle = 'holo can’t save recordings in that folder';
const folderUnusableSub = 'Android didn’t let holo save audio there. Pick another folder, such as one in Download.';

/// Android 10 and older, storage access refused ([storageDeniedTitle]).
const folderStorageDeniedSub = 'Allow it when Android asks. Until then, recordings stay in holo’s own storage.';
const backupStorageDeniedSub = 'Allow it when Android asks, or use Share instead.';

/// Under "Recording quality" (E9). 64 kbps × 3600 s ÷ 8 = 28.8 MB of audio
/// plus ~0.6 MB of MP4 frame tables an hour = 29.4 MB; 128 kbps: 58.2 MB.
const recordingQualityHelp =
    'Standard saves mono audio, about 29 MB per hour. High saves stereo, about 58 MB per hour. Only new recordings '
    'change.';

String recordingQualityLabel(RecordingQuality q) => switch (q) {
      RecordingQuality.standard => 'Standard',
      RecordingQuality.high => 'High',
    };

String _recordingQualitySpoken(RecordingQuality q) => switch (q) {
      RecordingQuality.standard => 'Standard, mono, about 29 MB per hour',
      RecordingQuality.high => 'High, stereo, about 58 MB per hour',
    };

class StoragePage extends ConsumerStatefulWidget {
  const StoragePage({super.key});

  @override
  ConsumerState<StoragePage> createState() => _StoragePageState();
}

class _StoragePageState extends ConsumerState<StoragePage> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Both are plain FutureProviders: re-measure on every visit.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.invalidate(storageStatsProvider);
      ref.invalidate(deviceStorageProvider);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from Android settings (Storage turned on there): check again.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _recheckFolder();
  }

  void _recheckFolder() {
    ref.invalidate(_storageAccessProvider);
    ref.invalidate(_folderUsableProvider);
  }

  /// The fallback note's button: Android's prompt, or its settings once it
  /// won't ask again.
  Future<void> _fixStorageAccess(StorageAccessResult access) async {
    if (access == StorageAccessResult.permanentlyDenied) {
      await openAppSettings();
      return;
    }
    await StorageAccess.ensure();
    if (mounted) _recheckFolder();
  }

  // -------------------------------------------------------------------------
  // Folder

  /// Android 10 and older: storage access before a folder pick
  /// ([StorageAccess]); a refusal says so (with Open settings once Android
  /// won't ask again) instead of the folder later failing. [deniedSub]: what
  /// happens without it.
  Future<bool> _storageAllowed(String deniedSub) async {
    final access = await StorageAccess.ensure();
    if (access == StorageAccessResult.granted) return true;
    if (!mounted) return false;
    final blocked = access == StorageAccessResult.permanentlyDenied;
    showHoloToast(
      context,
      storageDeniedTitle,
      kind: ToastKind.error,
      sub: blocked ? storageBlockedSub : deniedSub,
      action: blocked ? ToastAction('Open settings', () => openAppSettings()) : null,
    );
    return false;
  }

  Future<void> _changeFolder() async {
    if (!await _storageAllowed(folderStorageDeniedSub) || !mounted) return;
    final dir = await FilePicker.platform.getDirectoryPath();
    if (dir == null || !mounted) return;
    // Tested the way recordings are saved; a folder that refuses is never
    // shown as the folder in use.
    if (!await canSaveRecordingsIn(dir)) {
      if (mounted) showHoloToast(context, folderUnusableTitle, kind: ToastKind.error, sub: folderUnusableSub);
      return;
    }
    await ref.read(settingsProvider.notifier).setStorageFolder(dir);
    if (mounted) showHoloToast(context, 'Recordings folder changed', kind: ToastKind.success, sub: dir);
  }

  // -------------------------------------------------------------------------
  // Full backup

  /// Android 10 and older: audio kept outside holo's own storage (a picked
  /// folder in Download) can only be read with Storage allowed, so it is
  /// asked for first. Refused, the backup is made anyway and says which
  /// audio it had to leave out.
  Future<void> _askStorageForSharedAudio() async {
    if (!await StorageAccess.applies()) return;
    final own = p.dirname(await internalRecordingsPath());
    final recordings = await ref.read(databaseProvider).getAllRecordings();
    if (recordings.any((r) => !p.isWithin(own, r.audioFilePath))) await StorageAccess.ensure();
  }

  Future<void> _exportBackup() async {
    await _askStorageForSharedAudio();
    if (!mounted) return;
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
          saveFolder: _saveFolderName(ref),
          onPickAnother: () => _saveBackup(ctx, pickAnother: true),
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
    final result = await openShareSheet(dialog, (origin) => Share.shareXFiles([XFile(path)], sharePositionOrigin: origin));
    if (result == null || result.status == ShareResultStatus.dismissed) return;
    await ref.read(backupProvider.notifier).discard();
    if (dialog.mounted) Navigator.of(dialog).pop();
  }

  /// The name of the folder Save to phone used last, for "Save to … again".
  static String? _saveFolderName(WidgetRef ref) {
    final dir = ref.watch(saveFolderProvider).valueOrNull;
    return dir == null ? null : SaveFolderMemory.displayName(dir);
  }

  /// The last folder used ([SaveFolderMemory]), else (or with [pickAnother])
  /// the folder picker; then a copy with progress in the dialog. The toast
  /// shows only after the copy is flushed and closed, with the name actually
  /// used ("… (1).zip" when the name was taken). When the last folder
  /// refuses, a toast says why and the picker opens. On a failure in a
  /// picked folder the dialog goes back to "Backup ready" and says why, so
  /// the user can pick another folder or share.
  Future<void> _saveBackup(BuildContext dialog, {bool pickAnother = false}) async {
    if (!await _storageAllowed(backupStorageDeniedSub) || !mounted) return;
    final notifier = ref.read(backupProvider.notifier);
    final memory = SaveFolderMemory(await SharedPreferences.getInstance());
    try {
      final saved = await memory.save(
        save: notifier.saveBackup,
        pickFolder: FilePicker.platform.getDirectoryPath,
        pickAnother: pickAnother,
        onRememberedFailed: (folder, reason) {
          if (mounted) showHoloToast(context, AppText.saveFolderFailed(folder), kind: ToastKind.error, sub: reason);
        },
      );
      if (saved == null) return;
      if (dialog.mounted) Navigator.of(dialog).pop();
      if (mounted) {
        showHoloToast(context, 'Saved ${saved.path.split('/').last}', kind: ToastKind.success,
            sub: AppText.savedInFolder(SaveFolderMemory.displayName(saved.folder)));
      }
    } catch (_) {
      // The reason is on the dialog (BackupState.saveError).
    } finally {
      if (mounted) ref.invalidate(saveFolderProvider);
    }
  }

  /// Restore waits for a recording, an import or a transcription: a toast
  /// says why. Asked again right before the database is replaced.
  Future<bool> _restoreBlocked() async {
    final blocked = await ref.read(backupProvider.notifier).restoreBlocker();
    if (blocked != null && mounted) showHoloToast(context, blocked.title, sub: blocked.sub);
    return blocked != null;
  }

  /// True while the backup this page picked is still being copied into the
  /// cache (DocumentPicker answers only once the copy is complete).
  bool _restoreCopying = false;

  /// Restore or Import settings tapped while a file picked a moment ago is
  /// still being copied (a big backup takes a while, with nothing on screen
  /// yet): a toast says so and nothing else starts, so two restores never
  /// run at once and no picker opens over the copy.
  bool _stillCopying() {
    if (!DocumentPicker.busy) return false;
    showHoloToast(context, AppText.stillCopyingPicked,
        sub: _restoreCopying ? AppText.restoreStartsWhenCopied : AppText.tryAgainWhenDone);
    return true;
  }

  Future<void> _restoreBackup() async {
    if (_stillCopying()) return;
    if (await _restoreBlocked() || !mounted) return;
    final ok = await showConfirmDialog(
      context,
      title: 'Restore from a backup?',
      message: AppRestart.reloadsInPlace()
          ? AppText.restoreConfirmIphone
          : 'Everything on this phone, every voice profile included, will be replaced with the backup. holo '
              'restarts afterwards so it can load it.',
      confirmLabel: 'Choose backup file',
      destructive: true,
      icon: HoloIcons.upload,
    );
    if (!ok || !mounted) return;
    // Never bytes: a 440 MB backup in memory crashed the app. The picker
    // copies the zip into holo's cache (DocumentPicker), and the restore
    // streams that copy from disk.
    if (_stillCopying()) return; // picked meanwhile from a second tap's dialog
    // A big file takes a while to copy: from the moment it is picked, a
    // dialog shows the copy with Cancel (Android; the iPhone copies before
    // holo hears of the pick).
    final String? path;
    final copyNav = Navigator.of(context);
    var isCopyShown = false;
    var copyCancelled = false;
    _restoreCopying = true;
    try {
      path = (await DocumentPicker.pickOne(
        mimeTypes: ['application/zip'],
        onCopying: () {
          if (!mounted) return;
          isCopyShown = true;
          unawaited(showHoloDialog<void>(
            context,
            dismissible: false,
            builder: (ctx) => PickCopyDialog(onCancel: () {
              copyCancelled = true;
              DocumentPicker.cancelCopy();
            }),
          ));
        },
      ))
          ?.path;
    } finally {
      _restoreCopying = false;
    }
    // Also when a small file was copied before the dialog's first frame.
    if (isCopyShown && copyNav.mounted) copyNav.pop();
    if (path == null) {
      if (copyCancelled && mounted) {
        showHoloToast(context, 'Restore cancelled', kind: ToastKind.info, sub: 'Nothing was changed');
      }
      return;
    }
    // Never reset (and so start over) a restore that is running.
    if (!mounted || ref.read(backupProvider).isRunning) {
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
          saveFolder: _saveFolderName(ref),
          onPickAnother: () => _saveBackup(ctx, pickAnother: true),
        ),
      ),
    );
    notifier.reset();
  }

  Future<void> _importSettings() async {
    if (_stillCopying()) return;
    final ok = await showConfirmDialog(
      context,
      title: 'Import settings?',
      message: AppText.importSettingsMessage,
      confirmLabel: 'Choose file',
      icon: HoloIcons.upload,
    );
    if (!ok || _stillCopying()) return;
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
    final models = ref.watch(localModelsProvider).usedBytes;
    final used = (stats?.totalBytes ?? 0) + models;
    final frac = space == null || used + space.freeBytes <= 0 ? null : used / (used + space.freeBytes);
    final strong = h.textStyles.body.copyWith(fontWeight: FontWeight.w600);
    // iPhone: no folder choice, recordings stay in holo's own storage.
    final folderFixed = recordingsFolderFixed();
    final folder = folderFixed ? '' : s?.storageFolder ?? '';
    // Assumed usable until checked, so the path doesn't flicker.
    final folderUsable = folder.isEmpty || (ref.watch(_folderUsableProvider(folder)).valueOrNull ?? true);
    // Only asked about when the folder is refused (Android 10 and older: why).
    final storageAccess = folderUsable ? null : ref.watch(_storageAccessProvider).valueOrNull;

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
                  Text(stats == null ? '…' : storageBytes(used), style: strong.copyWith(fontFeatures: HoloFonts.tabular)),
                ],
              ),
              if (frac != null) ...[
                const SizedBox(height: 6),
                HairlineProgress(
                  value: frac,
                  height: 6,
                  color: space!.isLow ? h.danger : h.accentInk,
                  trackColor: h.raisedHigh,
                  semanticsLabel: '${storageBytes(used)} used by holo, ${holoBytes(space.freeBytes)} free on this phone',
                ),
              ],
              if (stats != null) FieldNote(storageHelper(stats, space, modelBytes: models)),
              if (space != null && space.isLow)
                Semantics(
                  liveRegion: true,
                  child: FieldNote(
                    'Only ${holoBytes(space.freeBytes)} left on this phone. New recordings may stop early. '
                    'Export a backup, then delete old audio.${models > 0 ? ' ${AppText.storageRemoveModels}' : ''}',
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
                        folderFixed
                            ? AppText.recordingsFolderIphone
                            : folder.isEmpty || !folderUsable
                                ? 'Default · inside holo’s own storage'
                                : folder,
                        style: h.textStyles.caption.copyWith(fontWeight: FontWeight.w400),
                      ),
                      // A folder picked earlier that holo can no longer
                      // save in: recordings go to holo's own storage.
                      if (folder.isNotEmpty && !folderUsable)
                        FieldNote(folderFallbackNote(folder, storageAccess), error: true),
                      if (folder.isNotEmpty && !folderUsable && storageAccess != null && storageAccess != StorageAccessResult.granted)
                        Padding(
                          padding: const EdgeInsets.only(top: HoloSpace.s2),
                          child: HoloButton(
                            label: storageAccess == StorageAccessResult.permanentlyDenied ? 'Open settings' : 'Allow storage',
                            kind: HoloButtonKind.tonal,
                            onTap: () => _fixStorageAccess(storageAccess),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (!folderFixed) ...[
                const SizedBox(width: HoloSpace.s3),
                HoloButton(
                  label: 'Change',
                  kind: HoloButtonKind.tonal,
                  semanticLabel: 'Change recordings folder',
                  onTap: _changeFolder,
                ),
              ],
            ],
          ),
        ),
        SettingsPanel(
          bottom: HoloSpace.s5,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Recording quality', style: strong),
              const SizedBox(height: 2),
              Text(recordingQualityHelp, style: h.textStyles.caption.copyWith(fontWeight: FontWeight.w400)),
              const SizedBox(height: HoloSpace.s3),
              SegmentedControl<RecordingQuality>(
                key: const ValueKey('recording-quality'),
                semanticLabel: 'Recording quality',
                expand: true,
                value: s?.recordingQuality ?? RecordingQuality.fallback,
                onChanged: s == null ? null : (q) => ref.read(settingsProvider.notifier).setRecordingQuality(q),
                segments: [
                  for (final q in RecordingQuality.values)
                    Segment(value: q, label: recordingQualityLabel(q), semanticLabel: _recordingQualitySpoken(q)),
                ],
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
              const SheetSub(
                'A backup is a single .zip with your recordings, transcripts, summaries, every voice profile and your '
                'settings.',
              ),
              const SheetSub(
                'Voice clips stay on this phone and in your backups. They’re sent only to your speech-to-text provider, '
                'when a transcription uses them. To share only some people, use Export in Voice profiles.',
              ),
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
