import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../core/router/holo_routes.dart';
import '../../../core/services/device_storage.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/full_screen_overlay.dart' show BackdropSnapshot;
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/grow_from.dart';
import '../../home/widgets/record_dock.dart' show RecordPillOrigin;
import '../providers/recorder_sheet_provider.dart';
import '../services/headless_recording_controller.dart';
import '../services/stop_recording.dart';
import '../services/widget_toggle_service.dart';
import '../widgets/recorder_format.dart';

/// What the opener hands the `/record` route (go_router `extra`).
class RecorderLaunch {
  const RecorderLaunch({this.origin, this.backdrop, this.folder, this.preflightDone = false, this.fromPill = false});

  /// Global rect of the control that opened the sheet (the Record pill): the
  /// gradient ghost grows out of it and Stop shrinks back into it.
  final Rect? origin;

  /// Blurred snapshot of the page underneath (owned by [openRecorderSheet]).
  final BackdropSnapshot? backdrop;

  /// Folder to record into (Home's current folder), else Default.
  final String? folder;

  /// Permission and storage were already checked.
  final bool preflightDone;

  /// Opened from the Record pill (not the slim bar): the ghost's first
  /// frames carry the pill's dot and label.
  final bool fromPill;
}

/// Opens the recorder sheet over the current page and completes when it has
/// closed. If no recording is running it first checks the microphone
/// permission and free space (toasts and no sheet when either fails); if one
/// is running (home-screen widget, collapsed sheet) the sheet attaches to it.
///
/// [origin]: the Record pill (or the slim "Recording · Open" bar).
/// [folder]: the folder Home is showing, used for a new recording.
Future<void> openRecorderSheet(BuildContext context, {BuildContext? origin, String? folder}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  if (container.read(recorderSheetOpenProvider)) return;
  final rect = GrowFrom.rectOf(origin);
  final fromPill = origin?.findAncestorWidgetOfExactType<RecordPillOrigin>() != null;
  final active = container.read(headlessRecordingProvider).isActive;
  if (!active) {
    if (!await recorderPreflight(context)) return;
    if (!context.mounted) return;
    // Start before the sheet opens. Starting the recorder and its
    // notification blocks Android's main thread for a moment, which would
    // freeze the open morph mid-way; here it happens under the pressed pill.
    // The sheet then opens on a running recording with its final title.
    final starting = container.read(recorderStartingProvider.notifier);
    starting.state = true;
    final bool ok;
    try {
      ok = await startRecorderRecording(container, GlassToasts.of(context), folder: folder);
    } finally {
      // Flip after the sheet flag below, so the slim bar never shows between.
      scheduleMicrotask(() {
        if (starting.mounted) starting.state = false;
      });
    }
    if (!ok || !context.mounted) return;
  }
  // Hide the pill first (Home watches this), so the snapshot is taken without
  // it and the ghost takes its place on the first frame.
  container.read(recorderSheetOpenProvider.notifier).state = true;
  final snapshot = context.holo.solidGlass ? null : await BackdropSnapshot.capture(context, blurSigma: HoloBlur.strong);
  if (!context.mounted) {
    snapshot?.dispose();
    container.read(recorderSheetOpenProvider.notifier).state = false;
    return;
  }
  try {
    await GoRouter.of(context).push<Object?>(
      HoloRoutes.record,
      extra: RecorderLaunch(origin: rect, backdrop: snapshot, folder: folder, preflightDone: true, fromPill: fromPill),
    );
  } finally {
    // Let the route's last frame go before the image is freed.
    WidgetsBinding.instance.addPostFrameCallback((_) => snapshot?.dispose());
    container.read(recorderSheetOpenProvider.notifier).state = false;
  }
}

/// Starts a new recording titled with [recorderDefaultTitle] into [folder]
/// (else Default). On failure shows "Couldn’t start recording" and returns
/// false: the sub-line says the microphone permission is off when it is
/// (checked at the moment of failure), else the busy-microphone hint or the
/// error. Never call it with a recording running.
Future<bool> startRecorderRecording(
  ProviderContainer container,
  GlassToasts toasts, {
  String? folder,
  String? title,
}) async {
  Object? error;
  var ok = false;
  try {
    ok = await container
        .read(headlessRecordingProvider.notifier)
        .startRecording(title: title ?? recorderDefaultTitle(DateTime.now()), folder: folder ?? 'Default');
  } catch (e) {
    error = e;
  }
  if (container.read(headlessRecordingProvider).isActive) return true;
  if (!ok) {
    toasts.show(
      'Couldn’t start recording',
      kind: ToastKind.error,
      sub: await _micPermissionOff()
          ? micPermissionOffHint
          : (error == null ? 'The microphone may be in use by another app.' : '$error'),
    );
  }
  return false;
}

/// A tap on a home-screen widget's Record: starts a recording, or stops the
/// one that runs.
Future<void> toggleRecordingFromWidget(
  ProviderContainer container,
  WidgetToggleService toggle,
  GlassToasts toasts,
) async {
  final controller = container.read(headlessRecordingProvider.notifier);
  final state = container.read(headlessRecordingProvider);
  if (controller.isStarting) {
    // Tapped again before the microphone was on: the start is stopped once it
    // is through. Until then holo stays in front, as the microphone needs, and
    // it stays there when the start failed.
    await controller.handleStopAction();
    final isEnded = !identical(container.read(headlessRecordingProvider).lastEnd, state.lastEnd);
    await toggle.toggleDone(hide: isEnded);
  } else if (state.isActive) {
    // Stopping needs no new foreground service: hide right away. The
    // shared stop also auto-transcribes, handing the service over.
    unawaited(toggle.toggleDone(hide: true));
    await stopRecordingAndTranscribe(container.read);
  } else {
    // Same start (title, error toast) as the record pill; holo stays in
    // front until the microphone service is up, and stays if it failed.
    await toggle.startThenHide(() => startRecorderRecording(container, toasts));
  }
}

/// The start-failure sub-line when RECORD_AUDIO isn't granted.
const micPermissionOffHint = 'Microphone permission is off. Turn it on in Settings › Apps › holo › Permissions.';

/// True when the microphone permission is not granted right now. A failed
/// check counts as granted, so the toast falls back to the usual text.
Future<bool> _micPermissionOff() async {
  try {
    return !(await Permission.microphone.status).isGranted;
  } catch (_) {
    return false;
  }
}

/// Microphone permission + free space, before a new recording. Shows the
/// reason as a toast and returns false when recording can't start.
Future<bool> recorderPreflight(BuildContext context) async {
  final toasts = GlassToasts.of(context);
  final status = await Permission.microphone.request();
  if (!status.isGranted) {
    if (status.isPermanentlyDenied || status.isRestricted) {
      toasts.show(
        'Can’t record without the microphone',
        kind: ToastKind.error,
        sub: 'Allow microphone access for holo in Settings.',
        action: ToastAction('Settings', () => openAppSettings()),
      );
    } else {
      toasts.show(
        'Can’t record without the microphone',
        kind: ToastKind.error,
        sub: 'holo needs microphone access to record.',
      );
    }
    return false;
  }
  final space = await DeviceStorage.query();
  if (recorderStorageVerdict(space?.freeBytes) == RecorderStorage.blocked) {
    toasts.show(
      'Not enough space to record',
      kind: ToastKind.error,
      sub: 'Only ${formatFreeSpace(space!.freeBytes)} left on this phone. Free up space and try again.',
    );
    return false;
  }
  return true;
}
