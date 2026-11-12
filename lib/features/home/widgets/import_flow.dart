import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/holo_routes.dart';
import '../../../core/services/background_work_keeper.dart';
import '../../../core/services/document_picker.dart';
import '../../../core/services/job_notifications.dart';
import '../../../core/widgets/glass_toasts.dart';
import '../../library/providers/library_filter_provider.dart';
import '../../settings/providers/settings_provider.dart';
import '../../transcription/services/background_transcription_manager.dart';
import '../providers/recordings_provider.dart';
import '../../../core/services/device_storage.dart';
import '../services/audio_import_service.dart';
import 'home_formatting.dart';

/// Pick audio files and import them into the open folder (or Default). Each
/// row appears at once as "Importing · N%"; a toast per file offers Open;
/// auto-transcribe starts when the setting is on. Shared by Home and Library.
/// The picker's cache copies are deleted as each file is done.
Future<void> runAudioImport(BuildContext context, WidgetRef ref) async {
  final service = AudioImportService();
  final files = await service.pickAudioFiles();
  if (files == null || files.isEmpty) return;
  if (!context.mounted) {
    for (final f in files) {
      await DocumentPicker.discard(f.path);
    }
    return;
  }
  final folder = ref.read(libraryFilterProvider).folder ?? defaultFolder;
  final db = ref.read(databaseProvider);
  final imported = <String>[];
  for (final file in files) {
    if (!AudioImportService.isSupported(file.name)) {
      if (context.mounted) {
        showHoloToast(context, 'Can’t import “${file.name}”',
            kind: ToastKind.error, sub: 'holo imports ${AudioImportService.supportedList} files.');
      }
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
      if (context.mounted) {
        showHoloToast(
          context,
          'Imported “${file.name}”',
          kind: ToastKind.success,
          action: ToastAction('Open', () => context.push(HoloRoutes.transcript(id))),
        );
      }
    } catch (_) {
      if (context.mounted) {
        showHoloToast(context, 'Couldn’t import “${file.name}”', kind: ToastKind.error, sub: 'Check the file and try again.');
      }
    } finally {
      await DocumentPicker.discard(file.path);
      unawaited(BackgroundWorkKeeper.end(jobId));
    }
  }
  ref.invalidate(recordingsProvider);
  ref.invalidate(storageStatsProvider);
  ref.invalidate(deviceStorageProvider);
  final settings = ref.read(settingsProvider).valueOrNull;
  if (settings != null && settings.autoTranscribe) {
    for (final id in imported) {
      ref.read(backgroundTranscriptionProvider.notifier).startTranscription(id);
    }
  }
}
