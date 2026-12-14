import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/config/app_text.dart';
import 'core/config/app_tuning.dart';
import 'core/services/job_notifications.dart';
import 'core/local_ai/phone_ai_support.dart';
import 'core/services/background_work_keeper.dart';
import 'core/services/document_picker.dart';
import 'core/services/local_llm_channel.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/holo_theme_ext.dart';
import 'core/theme/theme_cross_fade.dart';
import 'core/theme/theme_provider.dart';
import 'core/widgets/toast_host.dart';
import 'core/widgets/glass_toasts.dart';
import 'core/router/app_router.dart';
import 'core/motion/holo_scroll_behavior.dart';
import 'features/local_ai/providers/ai_place.dart' show AiPlace, aiPlaceProvider, loadAiPlace;
import 'features/local_ai/providers/local_gpu.dart' show localGpuCheckProvider;
import 'features/local_ai/providers/local_models_provider.dart' show localModelsProvider;
import 'features/home/widgets/home_formatting.dart' show formatDuration;
import 'features/recording/screens/open_recorder.dart';
import 'features/recording/services/headless_recording_controller.dart';
import 'features/recording/services/recording_journal.dart';
import 'features/recording/services/recording_pieces.dart' show piecesKeptLine;
import 'features/recording/services/widget_toggle_service.dart';
import 'features/transcription/services/background_transcription_manager.dart';
import 'features/recording/services/stop_recording.dart';
import 'features/widgets/services/widget_data_service.dart';

class HoloApp extends ConsumerStatefulWidget {
  final bool showOnboarding;

  const HoloApp({super.key, this.showOnboarding = false});

  @override
  ConsumerState<HoloApp> createState() => _HoloAppState();
}

class _HoloAppState extends ConsumerState<HoloApp> {
  final _toggleService = WidgetToggleService();
  StreamSubscription<LocalGpuFallback>? _gpuFallbacks;

  @override
  void initState() {
    super.initState();
    appRouter = createAppRouter(showOnboarding: widget.showOnboarding);
    _toggleService.registerToggleHandler(_onRecordToggle);
    _toggleService.registerOpenRecordingHandler(_onOpenRecording);
    _setupNotificationNavigation();
    // A file picked anywhere (Import, Restore, a voice file) that couldn't be
    // copied in says why, instead of nothing happening.
    DocumentPicker.onCopyFailed = (f) => ref.read(glassToastsProvider).show(f.title, kind: ToastKind.error, sub: f.sub);
    // Once per start: recordings left "transcribing" by a killed app become
    // "failed + Retry" before any screen reads them (D2).
    // Then a foreground service left running by the killed process (its
    // notification frozen at "Transcribing…") is stopped, unless a recording
    // or job of this run holds it by then.
    ref
        .read(interruptedJobsRecoveryProvider.future)
        .then((_) => BackgroundWorkKeeper.stopLeftoverService())
        .ignore();
    // A recording cut off by a dead process: its audio joins the library as
    // "… (recovered)" (RecordingJournal), never an orphan file. One saved in
    // pieces says how much of it was kept.
    ref.read(interruptedRecordingsRecoveryProvider.future).then(_sayRecovered).ignore();
    // The Recent recordings widget otherwise only updates when a recording
    // stops; renames, deletes and imports since then show on the next start.
    ref.read(widgetDataServiceProvider).syncRecentRecordings().ignore();
    unawaited(_startPhoneAi());
  }

  /// Phone AI (1.1.8), only on a phone that can run it: a model download
  /// tapped before the app closed resumes on Wi-Fi without another tap;
  /// Where AI runs is read once; the saved GPU check also hears a GPU that
  /// fails in a tags job. Elsewhere (and for a 1.1.7 user in the cloud)
  /// nothing here starts beyond reading what was saved.
  Future<void> _startPhoneAi() async {
    if (!await PhoneAiSupport.instance.isAvailable() || !mounted) return;
    ref.read(localModelsProvider);
    ref.read(aiPlaceProvider);
    ref.read(localGpuCheckProvider);
    // iPhone: no GPU yet (nothing falls back from it). A local job the last
    // run never finished (crash, memory kill or swipe-away) is said once.
    if (localAiOnIphone()) {
      final model = await takeStoppedLocalJob();
      // On this phone: a cloud model needs the switch to Both, so say so.
      final phoneOnly = model != null && await loadAiPlace() == AiPlace.phone;
      if (model != null && mounted) {
        ref.read(glassToastsProvider).show(AppText.localJobStoppedTitle,
            kind: ToastKind.info,
            sub: phoneOnly ? AppText.localJobStoppedSubPhoneOnly(model) : AppText.localJobStoppedSub(model));
      }
      return;
    }
    // A model's GPU run failed in a tags job, which then ran on the CPU (once:
    // that model isn't offered the GPU again, the other one keeps it;
    // Settings › Local inference keeps saying so).
    _gpuFallbacks = LocalLlm.instance.gpuFallbacks.where((e) => e.jobFinished).listen((e) {
      ref
          .read(glassToastsProvider)
          .show(AppText.gpuModelFellBackTitle(e.model), kind: ToastKind.info, sub: AppText.gpuModelFellBackSub);
    });
  }

  @override
  void dispose() {
    unawaited(_gpuFallbacks?.cancel());
    super.dispose();
  }

  void _sayRecovered(List<RecoveredPieces> results) {
    if (!mounted) return;
    final toasts = ref.read(glassToastsProvider);
    for (final r in results) {
      final title = JobNotifications.quote(r.title);
      final id = r.id;
      if (r.joinFailed || id == null) {
        toasts.show(AppText.recordingJoinFailedTitle(title), kind: ToastKind.error, sub: piecesKeptLine(r.freeUpBytes));
        continue;
      }
      toasts.show(
        AppText.recordingRecoveredTitle(formatDuration(r.keptMs), title),
        kind: r.lostEnd ? ToastKind.info : ToastKind.success,
        sub: r.lostEnd
            ? AppText.recordingRecoveredLostEnd(appTuning.recordingPieceLength.inMinutes)
            : AppText.recordingRecoveredWhole,
        action: ToastAction('Open', () => appRouter.push(HoloRoutes.transcript(id))),
      );
    }
  }

  void _onOpenRecording(String recordingId) {
    openRecordingFromOutside(appRouter, recordingId);
  }

  void _setupNotificationNavigation() {
    final controller = ref.read(headlessRecordingProvider.notifier);
    controller.onNotificationPressed = () {
      if (ref.read(headlessRecordingProvider).isActive) {
        final currentLocation = appRouter.routerDelegate.currentConfiguration.uri.toString();
        if (currentLocation != '/record') {
          appRouter.push('/record');
        }
      }
    };
  }

  void _onRecordToggle() async {
    final state = ref.read(headlessRecordingProvider);

    if (state.isActive) {
      // Stopping needs no new foreground service: hide right away. The
      // shared stop also auto-transcribes, handing the service over.
      _toggleService.toggleDone(hide: true);
      await stopRecordingAndTranscribe(ref.read);
    } else {
      // Same start (title, error toast) as the record pill; holo stays in
      // front until the microphone service is up, and stays if it failed.
      await _toggleService.startThenHide(
        () => startRecorderRecording(ProviderScope.containerOf(context, listen: false), ref.read(glassToastsProvider)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeProvider);
    final reduceTransparency = ref.watch(reduceTransparencyProvider);

    // Theme switch = a 260 ms snapshot cross-fade of the whole screen
    // (instant with "Remove animations" on); the theme itself swaps at once.
    return ThemeCrossFade(
      themeKey: themeMode,
      child: MaterialApp.router(
        // The AppColors compat shim only refreshes on a full rebuild.
        key: ValueKey(themeMode),
        title: 'holo',
        theme: AppTheme.fromMode(themeMode, reduceTransparency: reduceTransparency),
        themeAnimationDuration: Duration.zero,
        routerConfig: appRouter,
        // No Android stretch/glow when pulling past a list's edge (F2).
        scrollBehavior: const HoloScrollBehavior(),
        debugShowCheckedModeBanner: false,
        // System-bar ink for screens that don't set their own (pages with a
        // HoloScreenBackground or an AppBar override it with the same style).
        builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
          value: context.holo.systemOverlay,
          // Glass toasts sit above every route and dialog (C1).
          child: ToastHost(child: child ?? const SizedBox.shrink()),
        ),
      ),
    );
  }
}
