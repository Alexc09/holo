import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/app_text.dart';
import '../../../core/config/pref_keys.dart';
import '../../../core/database/app_database.dart';
import '../../../core/motion/motion.dart';
import '../../../core/router/holo_routes.dart';
import '../../../core/services/device_storage.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/confirm_dialog.dart';
import '../../../core/widgets/content_column.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloGrabHandle;
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/orb_ring_painter.dart';
import '../../../core/widgets/rolling_ticker.dart';
import '../../../core/widgets/spring_sheet.dart';
import '../../../core/widgets/toast_host.dart';
import '../../home/providers/recordings_provider.dart';
import '../../home/widgets/record_dock.dart' show RecordPillFace;
import '../providers/recorder_sheet_provider.dart';
import '../providers/recording_provider.dart';
import '../services/headless_recording_controller.dart';
import '../services/recording_pieces.dart' show piecesKeptLine;
import '../services/stop_recording.dart';
import '../widgets/recorder_controls.dart';
import '../widgets/recorder_format.dart';
import '../widgets/recorder_ghost.dart';
import '../widgets/recorder_header.dart';
import '../widgets/recorder_orb.dart';
import '../widgets/recorder_title_field.dart';
import 'open_recorder.dart';
import 'saved_after_stop.dart';

/// The recorder: a spring sheet over Home. It is
/// only a view: `headlessRecordingProvider` owns the recording, so the
/// home-screen widget and the notification keep working with the sheet open
/// or closed.
///
/// Opened through [openRecorderSheet] (Record pill / slim bar) or by the
/// notification tap pushing `/record` directly. Pops with null: Stop saves,
/// starts auto-transcription (v1 rule: only when the pref is on) and shows the
/// "Saved to …" toast itself.
class RecordingScreen extends ConsumerStatefulWidget {
  const RecordingScreen({super.key, this.launch});

  final RecorderLaunch? launch;

  @override
  ConsumerState<RecordingScreen> createState() => _RecordingScreenState();
}

/// Half sheet = 70 % of the screen.
const double _halfDetent = 0.7;

/// The half sheet on a phone held sideways ([recorderSideways]): at 0.7 its
/// 411 dp height left the recorder 84 dp between the header and the
/// controls, too little for the timer.
const double _sidewaysHalfDetent = 0.9;

double _halfFor(Size size) => recorderSideways(size) ? _sidewaysHalfDetent : _halfDetent;

class _RecordingScreenState extends ConsumerState<RecordingScreen> with TickerProviderStateMixin {
  final SpringSheetController _sheet = SpringSheetController();
  late final RecorderLevel _level = RecorderLevel(vsync: this);
  late final AnimationController _ghost = AnimationController(vsync: this, duration: RecorderGhost.openDuration);
  late final StateController<bool> _openCtl;
  late final ProviderContainer _container;

  StreamSubscription<double>? _ampSub;
  ProviderSubscription<HeadlessRecordingState>? _stateSub;

  Rect? _ghostFrom;
  Rect? _ghostTo;
  bool _ghostClosing = false;
  bool _ghostPrepared = false;

  /// Opening from the Record pill: the ghost morphs pill → sheet while the
  /// sheet (already at rest, no slide) fades in under it, then its content.
  bool _morphIn = false;
  Animation<double> _sheetReveal = kAlwaysCompleteAnimation;
  Animation<double> _contentReveal = kAlwaysCompleteAnimation;

  /// The sheet is bound to a running recording.
  bool _started = false;

  /// Stop / Discard / back / an outside stop is under way.
  bool _closing = false;

  /// Completes when the sheet's route is gone, so "Any known speakers?" isn't
  /// pushed under its closing pop.
  final Completer<void> _gone = Completer<void>();

  /// The Discard dialog is up: its scrim replaces the sheet's (no double dim).
  bool _confirming = false;

  int _session = 0;
  String _initialTitle = '';
  List<String> _folders = const ['Default'];
  final GlobalKey _bodyKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _openCtl = ref.read(recorderSheetOpenProvider.notifier);
    _container = ProviderScope.containerOf(context, listen: false);
    _ampSub = ref.read(audioRecorderServiceProvider).amplitudeStream.listen(_level.addSample);
    _stateSub = ref.listenManual<HeadlessRecordingState>(headlessRecordingProvider, _onState);
    // The notification tap pushes /record without the opener: flag it here
    // too (outside the build phase).
    scheduleMicrotask(() {
      if (mounted && !_closing) _openCtl.state = true;
    });
    _loadFolders();
    final current = ref.read(headlessRecordingProvider);
    if (current.isActive) {
      // Attach to a running recording (home-screen widget, collapsed sheet).
      _started = true;
      _initialTitle = current.title;
      _session = 1;
      _level.paused = current.isPaused;
    } else if (widget.launch != null) {
      _begin();
    } else {
      // Opened bare (a cold-start `route` from outside the app) with nothing
      // running: only the in-app opener may start a recording, so just go
      // back to Home without asking or starting anything.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_closing) _leave(_Exit.drop);
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ghostPrepared) return;
    _ghostPrepared = true;
    final origin = widget.launch?.origin;
    if (origin == null || context.reduceMotion) return;
    final size = MediaQuery.sizeOf(context);
    _ghostFrom = origin;
    // Wide screens: the half-height sheet is as wide as the content column.
    final side = HoloLayout.sideInset(size.width);
    final half = _halfFor(size);
    _ghostTo = Rect.fromLTWH(side, size.height * (1 - half), size.width - 2 * side, size.height * half);
    _morphIn = true;
    _sheetReveal = CurvedAnimation(parent: _ghost, curve: RecorderGhost.sheetReveal);
    _contentReveal = CurvedAnimation(parent: _ghost, curve: RecorderGhost.contentReveal);
    _ghost.duration = RecorderGhost.openDuration;
    _ghost.forward(from: 0).whenComplete(() {
      if (mounted && !_ghostClosing) setState(_endMorphIn);
    });
  }

  /// The open morph is over (or cut short by a close): the sheet and its
  /// content stay fully shown from here on.
  void _endMorphIn() {
    _sheetReveal = kAlwaysCompleteAnimation;
    _contentReveal = kAlwaysCompleteAnimation;
  }

  @override
  void dispose() {
    _ampSub?.cancel();
    _stateSub?.close();
    _level.dispose();
    _ghost.dispose();
    _sheet.dispose();
    if (!_gone.isCompleted) _gone.complete();
    final open = _openCtl;
    // The whole ProviderScope may be going away with this route (app exit).
    scheduleMicrotask(() {
      if (open.mounted) open.state = false;
    });
    super.dispose();
  }

  // ── Recording lifecycle ─────────────────────────────────────────────────

  /// Starts a new recording (never called with one running). Every
  /// setState here comes after the first await, i.e. after initState.
  Future<void> _begin() async {
    // The title the recording will get, from the first frame.
    final title = recorderDefaultTitle(DateTime.now());
    _initialTitle = title;
    if (!(widget.launch?.preflightDone ?? false)) {
      if (!await recorderPreflight(context)) {
        if (mounted) _leave(_Exit.drop);
        return;
      }
      if (!mounted) return;
    }
    final ok = await startRecorderRecording(
      _container,
      GlassToasts.of(context),
      folder: widget.launch?.folder,
      title: title,
    );
    if (!mounted) return;
    if (ok) {
      _attach(ref.read(headlessRecordingProvider));
    } else {
      _leave(_Exit.drop);
    }
  }

  void _attach(HeadlessRecordingState s) {
    if (_closing) return;
    _level.paused = s.isPaused;
    setState(() {
      _started = true;
      _initialTitle = s.title;
      _session++;
    });
    _loadFolders();
  }

  void _onState(HeadlessRecordingState? prev, HeadlessRecordingState next) {
    _level.paused = next.isPaused;
    if (_started && !_closing && prev != null && prev.isActive && !next.isActive) {
      // Stopped or deleted from the notification or the home-screen widget.
      _endedElsewhere(next.lastEnd);
    }
  }

  /// The controller says how it ended ([RecordingEnd]); never guessed from
  /// timestamps (a lookup by time missed every recording over ~30 s, since
  /// rows carry the START time, and called them deleted).
  Future<void> _endedElsewhere(RecordingEnd? end) async {
    _closing = true;
    final toasts = GlassToasts.of(context);
    final router = GoRouter.of(context);
    final savedId = end?.kind == RecordingEndKind.saved ? end?.id : null;
    if (mounted) await _leave(savedId != null ? _Exit.sink : _Exit.drop);
    switch (end?.kind) {
      case RecordingEndKind.saved when savedId != null:
        toasts.show(
          recorderSavedMessage(end!.folder, transcribing: end.transcribing),
          kind: ToastKind.success,
          action: ToastAction('Open', () => router.push(HoloRoutes.transcript(savedId))),
        );
      case RecordingEndKind.discarded:
        toasts.show('Recording deleted', kind: ToastKind.delete);
      case RecordingEndKind.failed:
      case RecordingEndKind.saved:
        // Unless nothing was recorded, the audio is kept and the next start adds it.
        toasts.show(AppText.recordingNotSaved,
            kind: ToastKind.error,
            sub: end!.nothingRecorded ? AppText.nothingRecorded : piecesKeptLine(end.freeUpBytes));
      case null:
        // No outcome reported: say nothing rather than something wrong.
        break;
    }
  }

  Future<void> _togglePause() async {
    if (!_started || _closing) return;
    final toasts = GlassToasts.of(context);
    final container = _container;
    final isResume = container.read(headlessRecordingProvider).isPaused;
    await container.read(headlessRecordingProvider.notifier).togglePause();
    if (isResume && container.read(headlessRecordingProvider).isWaitingForSound) {
      toasts.show(AppText.microphoneBusy, sub: AppText.microphoneBusySub);
    }
  }

  void _stop() {
    if (!_started || _closing) return;
    _closing = true;
    final s = ref.read(headlessRecordingProvider);
    final router = GoRouter.of(context);
    final toasts = GlassToasts.of(context);
    _container.read(recorderFinishingProvider.notifier).state = true;
    unawaited(_save(router, toasts, s.folder));
    _leave(_Exit.sink);
  }

  /// Runs past the sheet's life: only captured objects, no `ref`/`context`.
  Future<void> _save(GoRouter router, GlassToasts toasts, String folder) async {
    final container = _container;
    final started = DateTime.now();
    String? id;
    Object? error;
    var transcribing = false;
    var askPeople = false;
    try {
      // The same stop as the widget and the notification (auto-transcribe).
      // Only this Stop can ask "Any known speakers?" first.
      (:id, :transcribing, :askPeople) = await stopRecordingAndTranscribe(container.read, canAskPeople: true);
    } catch (e) {
      error = e;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      if (id != null) {
        await prefs.setString(
          PrefKeys.folderLastUsed,
          bumpFolderLastUsed(prefs.getString(PrefKeys.folderLastUsed), folder, DateTime.now().millisecondsSinceEpoch),
        );
      }
    } catch (_) {
      // Only next time's folder order is lost; the recording is saved.
    }
    container.invalidate(deviceStorageProvider);
    // Cause, then effect: the toast starts when the ghost lands in the pill.
    final wait = const Duration(milliseconds: 300) - DateTime.now().difference(started);
    if (wait > Duration.zero) await Future<void>.delayed(wait);
    container.read(recorderFinishingProvider.notifier).state = false;
    if (id == null) {
      final end = container.read(headlessRecordingProvider).lastEnd;
      final isKept = end != null && end.kind == RecordingEndKind.failed && !end.nothingRecorded;
      toasts.show(
        AppText.recordingNotSaved,
        kind: ToastKind.error,
        sub: error != null ? '$error' : (isKept ? piecesKeptLine(end.freeUpBytes) : AppText.nothingRecorded),
      );
      return;
    }
    final savedId = id;
    // "Any known speakers?" goes on the root navigator once the sheet is gone.
    if (askPeople) await _gone.future.timeout(const Duration(seconds: 3), onTimeout: () {});
    await showSavedAfterStop(
      container: container,
      toasts: toasts,
      message: recorderSavedMessage(folder, transcribing: transcribing),
      action: ToastAction('Open', () => router.push(HoloRoutes.transcript(savedId))),
      recordingId: savedId,
      askPeople: askPeople,
      nav: askPeople ? router.routerDelegate.navigatorKey.currentContext : null,
    );
  }

  Future<void> _discard() async {
    if (!_started || _closing) return;
    // The recording goes on behind the dialog, so its length does too.
    final message = ValueNotifier(recorderDiscardMessage(ref.read(headlessRecordingProvider).elapsed));
    final ticks = ref.listenManual(headlessRecordingProvider.select((s) => s.elapsed), (was, now) {
      if (now > (was ?? Duration.zero)) message.value = recorderDiscardMessage(now);
    });
    // The dialog's scrim covers the whole screen, sheet included; the sheet's
    // own scrim fades out meanwhile so Home is dimmed once, not twice (design).
    setState(() => _confirming = true);
    final ok = await showConfirmDialog(
      context,
      title: 'Discard this recording?',
      liveMessage: message,
      confirmLabel: 'Discard',
      cancelLabel: 'Keep recording',
      destructive: true,
      icon: HoloIcons.trash,
    );
    ticks.close();
    message.dispose();
    if (mounted) setState(() => _confirming = false);
    if (!ok || !mounted || _closing) return;
    _closing = true;
    final container = _container;
    final toasts = GlassToasts.of(context);
    container.read(recorderFinishingProvider.notifier).state = true;
    unawaited(
      container.read(headlessRecordingProvider.notifier).cancelRecording().whenComplete(() {
        container.read(recorderFinishingProvider.notifier).state = false;
      }),
    );
    await _leave(_Exit.drop);
    toasts.show('Recording discarded', kind: ToastKind.delete);
  }

  /// Android back at the half sheet, or the grab bar pulled down past half the
  /// sheet's height: the recording keeps going and Home shows the slim
  /// "Recording · Open" bar (D-H6 B). Never a discard prompt.
  void _collapse() {
    if (_closing) return;
    _closing = true;
    _leave(_Exit.drop);
  }

  /// Plays the exit, then pops. Sink = Stop (sinks 72 px and fades while the
  /// ghost shrinks into the pill; pill back at 240 ms). Drop = Discard / back
  /// (off the bottom; pill back at 120 ms).
  Future<void> _leave(_Exit exit) async {
    // Rebuild without the sheet's toast anchor, so toasts from here on sit
    // above Home's Record pill instead of the leaving sheet.
    setState(() {
      _closing = true;
      _endMorphIn();
    });
    final reduce = context.reduceMotion;
    final open = _openCtl;
    final pillBack = reduce ? Duration.zero : Duration(milliseconds: exit == _Exit.sink ? 240 : 120);
    unawaited(Future<void>.delayed(pillBack, () => open.state = false));

    Future<void>? ghost;
    final origin = widget.launch?.origin;
    if (exit == _Exit.sink && origin != null && !reduce && _sheet.isAttached) {
      final size = MediaQuery.sizeOf(context);
      final top = _sheet.offset.clamp(0.0, size.height);
      final side = _sheet.inset;
      setState(() {
        _endMorphIn();
        _ghostFrom = Rect.fromLTWH(side, top, size.width - 2 * side, size.height - top);
        _ghostTo = origin;
        _ghostClosing = true;
      });
      _ghost.duration = RecorderGhost.closeDuration;
      ghost = _ghost.forward(from: 0).orCancel.catchError((Object _) {
        // The recorder was torn down mid-close: nothing is left to wait for.
      }, test: (e) => e is TickerCanceled);
    }
    if (_sheet.isAttached) {
      await (exit == _Exit.sink ? _sheet.close(sinkBy: 72, fade: true) : _sheet.close());
    }
    if (ghost != null) await ghost;
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _loadFolders() async {
    try {
      final db = ref.read(databaseProvider);
      final dbFolders = await db.getDistinctFolders();
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() {
        _folders = orderRecorderFolders(
          dbFolders: dbFolders,
          customFolders: prefs.getStringList(PrefKeys.customFolders) ?? const [],
          lastUsed: parseFolderLastUsed(prefs.getString(PrefKeys.folderLastUsed)),
          current: ref.read(headlessRecordingProvider).folder,
        );
      });
    } catch (e) {
      // The folder list keeps what it has; logged so a failing read shows up.
      if (kDebugMode) debugPrint('[Recorder] folders not loaded: $e');
    }
  }

  void _toggleSize() {
    _sheet.animateTo(_sheet.detent.value == 0 ? 1 : 0);
  }

  // ── Build ───────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final mq = MediaQuery.of(context);
    final screenH = mq.size.height;
    final half = _halfFor(mq.size);
    final span = screenH * (1 - half);
    final safeTop = mq.padding.top;
    // Large text takes the room: the orb ring drops to its small size first.
    final small = screenH < 800 || MediaQuery.textScalerOf(context).scale(16) > 16 * 1.3;
    final paused = ref.watch(headlessRecordingProvider.select((s) => s.isPaused));
    final isWaiting = ref.watch(headlessRecordingProvider.select((s) => s.isWaitingForSound));
    final folder = ref.watch(headlessRecordingProvider.select((s) => s.folder));

    double yc(double f) => (1 - f) * span;

    final header = _Follow(
      expansion: _sheet.expansion,
      transform: (f) => Matrix4.translationValues(0, safeTop * f, 0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // .rec-handle: a 28 dp box with the bar centred; the 48 dp top row
          // follows directly (its 36 dp chips start 6 dp lower).
          const SizedBox(height: 28, child: Center(child: HoloGrabHandle(top: 0))),
          ValueListenableBuilder<int>(
            valueListenable: _sheet.detent,
            builder: (context, detent, _) => RecorderHeader(
              paused: paused,
              folder: folder,
              folders: _folders,
              onFolderChanged: _started && !_closing
                  ? (f) => ref.read(headlessRecordingProvider.notifier).updateFolder(f)
                  : null,
              expanded: detent > 0,
              onToggleSize: _toggleSize,
            ),
          ),
        ],
      ),
    );

    final ringOrb = small ? OrbRing.orbSmall : OrbRing.orbLarge;
    final ringGap = small ? OrbRing.gapSmall : OrbRing.gapLarge;
    final ringBar = small ? OrbRing.barLengthSmall : OrbRing.barLengthLarge;
    final ringExtent = ringOrb + 2 * (ringGap + ringBar);
    // `#recorder .rec-time { font-size: clamp(44px, 13vw, 54px) }`, line-height 1.05.
    final timerStyle = HoloType.tabular(h.textStyles.timer).copyWith(
      fontSize: (mq.size.width * 0.13).clamp(44.0, 54.0),
      letterSpacing: -0.02 * (mq.size.width * 0.13).clamp(44.0, 54.0),
    );
    final timerH = timerStyle.fontSize! * 1.05;

    final orbRing = OrbRing(
      level: _level,
      orbDiameter: ringOrb,
      gap: ringGap,
      barLength: ringBar,
      child: AnimatedBuilder(
        animation: _level,
        builder: (context, child) => Transform.scale(
          scale: RecorderLevel.orbScale(_level.value, paused: _level.paused, reduceMotion: context.reduceMotion),
          child: child,
        ),
        child: RepaintBoundary(child: RecorderOrb(paused: paused)),
      ),
    );
    final largeText = MediaQuery.textScalerOf(context).scale(16) > 16 * 1.3;
    // A phone held sideways (about 891 × 411 dp): the column (title, ring,
    // timer, status) is taller than the half sheet, so the timer fell off
    // the bottom and the ring ran into the controls (open since 1.1.3). There
    // the ring sits beside the text. Tablets and portrait keep the column.
    final sideways = recorderSideways(mq.size);
    final statusText = recorderStatusText(paused: paused, isWaitingForSound: isWaiting, freeBytes: ref.watch(deviceStorageProvider).valueOrNull?.freeBytes);

    Widget sidewaysContent(double box) {
      // The ring fits the half sheet's height, and at full height grows by
      // half at most, as far as the taller box allows.
      final fit = ((box - 2 * HoloSpace.s3) / ringExtent).clamp(0.5, 1.0);
      final grow = ((box + span - 2 * HoloSpace.s3) / (ringExtent * fit) - 1).clamp(0.0, 0.5);
      final ring = fit >= 1
          ? orbRing
          : SizedBox.square(
              dimension: ringExtent * fit,
              child: FittedBox(child: SizedBox.square(dimension: ringExtent, child: orbRing)),
            );
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Grows toward the outside edge, away from the text.
          _Follow(
            expansion: _sheet.expansion,
            alignment: AlignmentDirectional.centerEnd.resolve(Directionality.of(context)),
            transform: (f) => _scale(1 + grow * f),
            child: ring,
          ),
          const SizedBox(width: HoloSpace.s8),
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  RecorderTitleField(
                    key: ValueKey(_session),
                    initialTitle: _initialTitle,
                    onChanged: (t) => ref.read(headlessRecordingProvider.notifier).updateTitle(t),
                  ),
                  const SizedBox(height: HoloSpace.s2),
                  _Timer(style: timerStyle),
                  const SizedBox(height: HoloSpace.s1),
                  _StatusLine(paused: paused),
                ],
              ),
            ),
          ),
        ],
      );
    }

    Widget content(double box, double width) {
      if (sideways) return sidewaysContent(box);
      // Large text at the half-height sheet (QA, font scale 2.0): the
      // title, timer and status keep the system size and the ring shrinks
      // (to half at most) so the status line isn't cut at the bottom edge.
      // Past that the content still scrolls.
      final fit = largeText
          ? recorderRingFit(
              box: box,
              width: width,
              ringExtent: ringExtent,
              scaler: MediaQuery.textScalerOf(context),
              title: h.textStyles.barTitle,
              timer: timerStyle,
              status: h.textStyles.secondary,
              statusText: statusText,
            )
          : 1.0;
      final ring = fit >= 1
          ? orbRing
          : SizedBox.square(
              dimension: ringExtent * fit,
              child: FittedBox(child: SizedBox.square(dimension: ringExtent, child: orbRing)),
            );
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Follow(
            expansion: _sheet.expansion,
            transform: (f) => Matrix4.translationValues(0, -ringExtent * 0.25 * f - 6 * f, 0),
            child: RecorderTitleField(
              key: ValueKey(_session),
              initialTitle: _initialTitle,
              onChanged: (t) => ref.read(headlessRecordingProvider.notifier).updateTitle(t),
            ),
          ),
          const SizedBox(height: HoloSpace.s3),
          _Follow(expansion: _sheet.expansion, transform: (f) => _scale(1 + 0.5 * f), child: ring),
          const SizedBox(height: HoloSpace.s3),
          _Follow(
            expansion: _sheet.expansion,
            transform: (f) => Matrix4.translationValues(0, ringExtent * 0.25 * f + 6 * f, 0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _Follow(
                  expansion: _sheet.expansion,
                  alignment: Alignment.topCenter,
                  transform: (f) => _scale(1 + 0.25 * f),
                  child: _Timer(style: timerStyle),
                ),
                const SizedBox(height: HoloSpace.s1),
                _Follow(
                  expansion: _sheet.expansion,
                  transform: (f) => Matrix4.translationValues(0, timerH * 0.25 * f, 0),
                  child: _StatusLine(paused: paused),
                ),
              ],
            ),
          ),
        ],
      );
    }

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, c) {
              final box = math.max(0.0, c.maxHeight - span);
              return _Follow(
                expansion: _sheet.expansion,
                transform: (f) => Matrix4.translationValues(0, (safeTop * f - yc(f)) / 2, 0),
                child: Center(
                  child: SizedBox(
                    height: box,
                    width: c.maxWidth,
                    // Text keeps the system size. When it no longer fits
                    // (largest font on a small phone) the content scrolls.
                    child: SingleChildScrollView(
                      physics: const ClampingScrollPhysics(),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(minHeight: box),
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s5),
                            child: content(box, c.maxWidth - 2 * HoloSpace.s5),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        _Follow(
          expansion: _sheet.expansion,
          transform: (f) => Matrix4.translationValues(0, -yc(f), 0),
          child: Padding(
            padding: EdgeInsets.fromLTRB(HoloSpace.s5, HoloSpace.s3, HoloSpace.s5, mq.padding.bottom + HoloSpace.s2),
            child: RecorderControls(
              level: _level,
              paused: paused,
              enabled: _started && !_closing,
              onDiscard: _discard,
              onPause: _togglePause,
              onStop: _stop,
            ),
          ),
        ),
      ],
    );

    return Material(
      type: MaterialType.transparency,
      child: Semantics(
        scopesRoute: true,
        namesRoute: true,
        explicitChildNodes: true,
        label: 'Recorder',
        child: Stack(
          fit: StackFit.expand,
          children: [
            TweenAnimationBuilder<double>(
              tween: Tween(end: _confirming ? 0 : 1),
              duration: _confirming ? HoloMotion.s : HoloMotion.xs,
              curve: HoloMotion.out,
              builder: (context, scrimShare, _) => FadeTransition(
                opacity: _sheetReveal,
                child: SpringSheet(
                controller: _sheet,
                detents: [half, 1.0],
                // From the pill the ghost is the motion: the sheet sits at
                // rest and fades in under it (no second, sliding animation).
                animateIn: !_morphIn,
                enterFrom: 0.22,
                enterSpring: const HoloSpring(0.42),
                dismissible: false,
                dragFromBody: false,
                showHandle: false,
                coverStatusBar: true,
                onBackAtLowest: _collapse,
                // Pulled down past half its height: the same as Back (B4).
                onPulledDown: _collapse,
                backdrop: widget.launch?.backdrop,
                scrimColor: h.scrim.withValues(alpha: h.scrim.a * scrimShare),
                header: FadeTransition(opacity: _contentReveal, child: header),
                child: _closing
                    ? KeyedSubtree(key: _bodyKey, child: FadeTransition(opacity: _contentReveal, child: body))
                    : ToastAnchor(
                        solid: true,
                        child: KeyedSubtree(key: _bodyKey, child: FadeTransition(opacity: _contentReveal, child: body)),
                      ),
                ),
              ),
            ),
            if (_ghostFrom != null && _ghostTo != null)
              RecorderGhost(
                progress: _ghost,
                from: _ghostFrom!,
                to: _ghostTo!,
                closing: _ghostClosing,
                pillRadius: (widget.launch?.origin?.height ?? 56) / 2,
                originFace: widget.launch?.fromPill ?? false ? const RecordPillFace() : null,
              ),
          ],
        ),
      ),
    );
  }
}

enum _Exit { sink, drop }

Matrix4 _scale(double s) => Matrix4.diagonal3Values(s, s, 1);

/// Turns the sheet's expansion (0 half → 1 full) into a paint-only transform
/// on [child] (the sheet is laid out once at full height; nothing relayouts
/// while it moves).
class _Follow extends StatelessWidget {
  const _Follow({
    required this.expansion,
    required this.transform,
    required this.child,
    this.alignment = Alignment.center,
  });

  final ValueListenable<double> expansion;
  final Matrix4 Function(double f) transform;
  final Alignment alignment;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: expansion,
      child: child,
      builder: (context, f, child) => Transform(transform: transform(f), alignment: alignment, child: child),
    );
  }
}

/// The rolling timer. Rebuilds once a second (not on every 500 ms tick).
class _Timer extends ConsumerWidget {
  const _Timer({required this.style});

  final TextStyle style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final seconds = ref.watch(headlessRecordingProvider.select((s) => s.elapsed.inSeconds));
    final d = Duration(seconds: seconds);
    // At the largest font "12:34:56" is wider than the phone: only the
    // big clock shrinks to the width; it stays far above body size.
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: RollingTicker(
        recorderClock(d),
        style: style,
        duration: HoloMotion.s,
        semanticsLabel: recorderSpokenClock(d),
      ),
    );
  }
}

class _StatusLine extends ConsumerWidget {
  const _StatusLine({required this.paused});

  final bool paused;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = context.holo;
    final free = ref.watch(deviceStorageProvider).valueOrNull?.freeBytes;
    final isWaiting = ref.watch(headlessRecordingProvider.select((s) => s.isWaitingForSound));
    final text = recorderStatusText(paused: paused, isWaitingForSound: isWaiting, freeBytes: free);
    return Semantics(
      liveRegion: true,
      child: Text(
        text,
        textAlign: TextAlign.center,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: h.textStyles.secondary.copyWith(color: h.text),
      ),
    );
  }
}

/// How much of its size the orb ring keeps (0.5 to 1) so the title, timer
/// and status line fit in [box] at their system text size (QA, font scale
/// 2.0: the status line was cut at the half-height sheet's edge).
@visibleForTesting
/// A phone held sideways: wider than tall and under 600 dp on its short side
/// (a 10" tablet is 800), so the half sheet is too short for the recorder's
/// column.
bool recorderSideways(Size size) => size.width > size.height && size.shortestSide < 600;

double recorderRingFit({
  required double box,
  required double width,
  required double ringExtent,
  required TextScaler scaler,
  required TextStyle title,
  required TextStyle timer,
  required TextStyle status,
  required String statusText,
}) {
  double height(String text, TextStyle style, double maxWidth, int maxLines) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textScaler: scaler,
      textDirection: TextDirection.ltr,
      maxLines: maxLines,
      ellipsis: '…',
    )..layout(maxWidth: math.max(0, maxWidth));
    final h = tp.height;
    tp.dispose();
    return h;
  }

  // Column gaps (s3, s3, s1) and the title's s1 padding above and below.
  const gaps = HoloSpace.s3 * 2 + HoloSpace.s1 * 3;
  final text = height('Ag', title, math.min(340, width), 1) +
      height('00:00', timer, double.infinity, 1) +
      height(statusText, status, width, 2);
  final room = box - text - gaps;
  return (room / ringExtent).clamp(0.5, 1.0);
}
