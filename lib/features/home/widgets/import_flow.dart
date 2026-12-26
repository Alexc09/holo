import 'dart:async';

import 'package:file_picker/file_picker.dart' show PlatformFile;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/holo_routes.dart';
import '../../../core/services/background_work_keeper.dart';
import '../../../core/services/document_picker.dart';
import '../../../core/services/folder_moves.dart';
import '../../../core/services/job_notifications.dart';
import '../../../core/widgets/glass_toasts.dart';
import '../../library/providers/library_filter_provider.dart';
import '../../settings/providers/settings_provider.dart';
import '../../transcription/services/background_transcription_manager.dart';
import '../providers/recordings_provider.dart';
import '../../../core/services/device_storage.dart';
import '../services/audio_import_service.dart';
import 'home_formatting.dart';

/// Pick audio files and import them into the folder open now (or Default).
/// Each row appears at once as "Importing · N%"; a toast per file offers Open;
/// auto-transcribe starts when the setting is on. Shared by Home and Library.
/// The picker's cache copies are deleted as each file is done.
///
/// The page may close any time after the tap, also behind the open picker:
/// the files the user picked are imported all the same, so only what is
/// taken from [context] before the first await is used.
Future<void> runAudioImport(BuildContext context, WidgetRef ref) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final toasts = GlassToasts.of(context);
  final router = GoRouter.maybeOf(context);
  var folder = container.read(libraryFilterProvider).folder ?? defaultFolder;
  // Renamed or deleted meanwhile: the files still to come follow.
  final folderMoves = container.listen(folderMoveProvider, (_, move) {
    if (move != null && move.from == folder) folder = move.to;
  });
  try {
    final files = await AudioImportService().pickAudioFiles();
    if (files == null || files.isEmpty) return;
    await _importFiles(files, container, toasts, router, folder: () => folder);
  } finally {
    folderMoves.close();
  }
}

Future<void> _importFiles(
  List<PlatformFile> files,
  ProviderContainer container,
  GlassToasts toasts,
  GoRouter? router, {
  required String Function() folder,
}) async {
  final service = AudioImportService();
  final db = container.read(databaseProvider);
  final imported = <String>[];
  for (final file in files) {
    if (!AudioImportService.isSupported(file.name)) {
      toasts.show('Can’t import “${file.name}”',
          kind: ToastKind.error, sub: 'holo imports ${AudioImportService.supportedList} files.');
      await DocumentPicker.discard(file.path);
      continue;
    }
    // Keeps the copy going if the user leaves holo (foreground service).
    final jobId = 'import:${file.name}:${file.size}';
    final name = JobNotifications.quote(file.name);
    await BackgroundWorkKeeper.begin(jobId, 'Importing $name…');
    try {
      final id = await service.importFile(
        file,
        db,
        folder: folder,
        onProgress: (f) => BackgroundWorkKeeper.update(jobId, 'Importing $name · ${(f * 100).round()}%'),
      );
      imported.add(id);
      toasts.show(
        'Imported “${file.name}”',
        kind: ToastKind.success,
        action: ToastAction('Open', () => router?.push(HoloRoutes.transcript(id))),
      );
    } on ImportDeletedException {
      // The user deleted the row while its file was copied: nothing to say.
    } catch (e) {
      final why = AudioImportService.failureText(e, file.name);
      toasts.show(why.title, kind: ToastKind.error, sub: why.sub);
    } finally {
      await DocumentPicker.discard(file.path);
      unawaited(BackgroundWorkKeeper.end(jobId));
    }
  }
  container.invalidate(recordingsProvider);
  container.invalidate(storageStatsProvider);
  container.invalidate(deviceStorageProvider);
  final settings = container.read(settingsProvider).valueOrNull;
  if (settings != null && settings.autoTranscribe) {
    final deleted = container.read(deletesWaitingForUndoProvider);
    for (final id in imported) {
      // Deleted, its Undo still offered: Undo brings it back not transcribed.
      if (deleted.contains(id)) continue;
      container.read(backgroundTranscriptionProvider.notifier).startTranscription(id);
    }
  }
}
