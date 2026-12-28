import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/services/device_storage.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/full_screen_overlay.dart' show HoloGrabHandle;
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/recording/providers/recorder_sheet_provider.dart';
import 'package:holo/features/recording/screens/open_recorder.dart';
import 'package:holo/features/recording/screens/recording_screen.dart';
import 'package:holo/features/recording/services/audio_recorder_service.dart';
import 'package:holo/features/recording/services/headless_recording_controller.dart';
import 'package:holo/features/recording/widgets/recorder_format.dart';
import 'package:holo/features/recording/widgets/recorder_ghost.dart';
import 'package:holo/features/widgets/services/widget_data_service.dart';
import 'package:holo/core/widgets/orb_ring_painter.dart' show OrbRing;
import 'package:holo/features/recording/widgets/recorder_controls.dart';
import 'support/app_harness.dart';

/// The real controller's state machine without the microphone, files or the
/// foreground service.
class _FakeRecorder extends HeadlessRecordingController {
  _FakeRecorder(AppDatabase db) : super(AudioRecorderService(), db, WidgetDataService(db));

  int stops = 0, cancels = 0, toggles = 0, starts = 0;
  String? lastStartTitle;

  void seed(HeadlessRecordingState s) => state = s;

  @override
  Future<bool> startRecording({String? title, String folder = 'Default'}) async {
    starts++;
    lastStartTitle = title;
    state = HeadlessRecordingState(status: HeadlessRecordingStatus.recording, title: title ?? 'x', folder: folder);
    return true;
  }

  @override
  Future<void> togglePause() async {
    toggles++;
    if (state.isWaitingForSound) return; // Refused: a call has the microphone.
    state = state.copyWith(status: state.isPaused ? HeadlessRecordingStatus.recording : HeadlessRecordingStatus.paused);
  }

  /// How the next Stop fails; null: it saves.
  RecordingEnd? failWith;

  @override
  Future<String?> stopRecording({bool transcribing = false}) async {
    stops++;
    if (failWith case final end?) {
      state = HeadlessRecordingState(lastEnd: end);
      return null;
    }
    // Like the real controller: the idle state says it was saved, and where.
    state = HeadlessRecordingState(
        lastEnd: RecordingEnd(RecordingEndKind.saved, id: 'rec-1', folder: state.folder, transcribing: transcribing));
    return 'rec-1';
  }

  @override
  Future<void> cancelRecording() async {
    cancels++;
    state = const HeadlessRecordingState(lastEnd: RecordingEnd(RecordingEndKind.discarded));
  }
}

const _running = HeadlessRecordingState(
  status: HeadlessRecordingStatus.recording,
  elapsed: Duration(seconds: 65),
  title: 'Team sync',
  folder: 'Work',
);

class _Harness {
  _Harness(this.container, this.recorder);
  final ProviderContainer container;
  final _FakeRecorder recorder;
  bool get sheetOpen => container.read(recorderSheetOpenProvider);
}

Future<_Harness> _pump(WidgetTester tester, {HeadlessRecordingState seed = _running}) async {
  tester.view.physicalSize = const Size(412, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final db = memoryDb();
  addTearDown(db.close);
  final recorder = _FakeRecorder(db)..seed(seed);
  final container = ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(db),
      headlessRecordingProvider.overrideWith((ref) => recorder),
      deviceStorageProvider.overrideWith((ref) async => null),
    ],
  );
  addTearDown(container.dispose);
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => Scaffold(
          body: Center(
            child: Builder(
              builder: (context) => TextButton(
                onPressed: () => openRecorderSheet(context, origin: context),
                child: const Text('Record'),
              ),
            ),
          ),
        ),
      ),
      GoRoute(
        path: HoloRoutes.record,
        pageBuilder: (context, state) => CustomTransitionPage<void>(
          key: state.pageKey,
          opaque: false,
          transitionDuration: Duration.zero,
          reverseTransitionDuration: Duration.zero,
          transitionsBuilder: (_, _, _, child) => child,
          child: RecordingScreen(launch: state.extra is RecorderLaunch ? state.extra! as RecorderLaunch : null),
        ),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(theme: AppTheme.fromMode(HoloThemeId.pastel), routerConfig: router),
    ),
  );
  return _Harness(container, recorder);
}

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.text('Record'));
  await tester.pumpAndSettle();
}

void main() {
  group('recorder text', () {
    test('timer face shows hours only from an hour on', () {
      expect(recorderClock(Duration.zero), '00:00');
      expect(recorderClock(const Duration(minutes: 4, seconds: 12)), '04:12');
      expect(recorderClock(const Duration(hours: 1, minutes: 4, seconds: 22)), '1:04:22');
      expect(recorderClock(const Duration(hours: 12, seconds: 5)), '12:00:05');
      expect(recorderClock(const Duration(seconds: -3)), '00:00');
    });

    test('spoken timer and discard length', () {
      expect(recorderSpokenClock(const Duration(minutes: 1, seconds: 1)), 'Elapsed 1 minute 1 second');
      expect(
        recorderSpokenClock(const Duration(hours: 2, minutes: 4, seconds: 12)),
        'Elapsed 2 hours 4 minutes 12 seconds',
      );
      expect(recorderShortDuration(const Duration(seconds: 5)), '0:05');
      expect(recorderShortDuration(const Duration(hours: 1, minutes: 2, seconds: 3)), '1:02:03');
      expect(
        recorderDiscardMessage(const Duration(minutes: 4, seconds: 12)),
        "The 4:12 you just recorded will be deleted. This can’t be undone.",
      );
    });

    test('default title follows the design', () {
      expect(recorderDefaultTitle(DateTime(2026, 11, 7, 12)), 'Recording Nov 7, 12:00 PM');
      expect(recorderDefaultTitle(DateTime(2026, 1, 30, 9, 5)), 'Recording Jan 30, 9:05 AM');
    });

    test('storage: block under 200 MB, warn up to 2 GB', () {
      expect(recorderStorageVerdict(null), RecorderStorage.unknown);
      expect(recorderStorageVerdict(120 * 1000 * 1000), RecorderStorage.blocked);
      expect(recorderStorageVerdict(1600 * 1000 * 1000), RecorderStorage.low);
      expect(recorderStorageVerdict(2 * 1000 * 1000 * 1000), RecorderStorage.low);
      expect(recorderStorageVerdict(64 * 1000 * 1000 * 1000), RecorderStorage.ok);
      expect(formatFreeSpace(120 * 1000 * 1000), '120 MB');
      expect(formatFreeSpace(1600 * 1000 * 1000), '1.6 GB');
      expect(formatFreeSpace(64 * 1000 * 1000 * 1000), '64 GB');
      expect(recorderStatusText(paused: false), 'Keeps recording with the screen off.');
      expect(recorderStatusText(paused: true, freeBytes: 1), 'Paused. Tap Resume to keep recording.');
      expect(recorderStatusText(paused: true, isWaitingForSound: true), 'Paused while the microphone is in use.');
      expect(recorderStatusText(paused: false, freeBytes: 1600 * 1000 * 1000), 'Storage almost full · 1.6 GB left');
    });

    test('folders: Default first, then most recently used, then A→Z', () {
      final f = orderRecorderFolders(
        dbFolders: ['Work', 'Default', 'study', ''],
        customFolders: ['Ideas', 'Work'],
        lastUsed: {'Ideas': 5, 'Work': 9},
        current: 'Lectures',
      );
      expect(f, ['Default', 'Work', 'Ideas', 'Lectures', 'study']);
    });

    test('folder_last_used survives bad data', () {
      expect(parseFolderLastUsed('not json'), isEmpty);
      expect(parseFolderLastUsed('{"Work": 3, "x": "y"}'), {'Work': 3});
      expect(parseFolderLastUsed(bumpFolderLastUsed('{"Work": 3}', 'Study', 7)), {'Work': 3, 'Study': 7});
    });

    test('ghost: opaque until 32 %, gone by 75 %; closing fades as it lands', () {
      expect(RecorderGhost.opacityAt(0.3, closing: false), 1);
      expect(RecorderGhost.opacityAt(1, closing: false), 0);
      expect(RecorderGhost.opacityAt(0.535, closing: false), closeTo(0.5, 1e-9));
      expect(RecorderGhost.opacityAt(0, closing: true), 1);
      expect(RecorderGhost.opacityAt(1, closing: true), 0);
    });
  });

  group('recorder sheet', () {
    testWidgets('attaches to a running recording and shows its state', (tester) async {
      final h = await _pump(tester);
      await _open(tester);
      expect(find.byType(RecordingScreen), findsOneWidget);
      expect(h.sheetOpen, isTrue);
      expect(h.recorder.starts, 0, reason: 'a running recording is attached, not restarted');
      expect(find.text('RECORDING'), findsOneWidget);
      expect(find.text('Team sync'), findsWidgets); // the field, and its ellipsis copy out of focus
      expect(find.text('Work'), findsOneWidget);
      expect(find.text('Keeps recording with the screen off.'), findsOneWidget);
      expect(find.bySemanticsLabel('Elapsed 1 minute 5 seconds'), findsOneWidget);
    });

    testWidgets('pause toggles the controller and the labels', (tester) async {
      final h = await _pump(tester);
      await _open(tester);
      await tester.tap(find.text('Pause'));
      await tester.pumpAndSettle();
      expect(h.recorder.toggles, 1);
      expect(find.text('PAUSED'), findsOneWidget);
      expect(find.text('Resume'), findsOneWidget);
      expect(find.text('Paused. Tap Resume to keep recording.'), findsOneWidget);
    });

    testWidgets('a call: the line says why it is paused, and Resume says it goes on by itself', (tester) async {
      final h = await _pump(tester);
      await _open(tester);
      h.recorder.seed(h.recorder.state.copyWith(status: HeadlessRecordingStatus.paused, isWaitingForSound: true));
      await tester.pumpAndSettle();
      expect(find.text('Paused while the microphone is in use.'), findsOneWidget);
      await tester.tap(find.text('Resume'));
      await tester.pump(const Duration(milliseconds: 100));
      final toast = h.container.read(glassToastsProvider).toasts.first;
      expect((toast.message, toast.sub),
          ('The microphone is in use', 'Recording goes on by itself when it’s free again.'));
      await tester.pumpAndSettle();
    });

    testWidgets('discard asks first; keeping it changes nothing', (tester) async {
      final h = await _pump(tester);
      await _open(tester);
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(find.text('Discard this recording?'), findsOneWidget);
      expect(find.text("The 1:05 you just recorded will be deleted. This can’t be undone."), findsOneWidget);
      // The recording goes on behind the dialog, and the number with it.
      h.recorder.seed(_running.copyWith(elapsed: const Duration(seconds: 67)));
      await tester.pump();
      expect(find.text("The 1:07 you just recorded will be deleted. This can’t be undone."), findsOneWidget);
      await tester.tap(find.text('Keep recording'));
      await tester.pumpAndSettle();
      expect(h.recorder.cancels, 0);
      expect(find.byType(RecordingScreen), findsOneWidget);

      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(GestureDetector, 'Discard').last);
      await tester.pumpAndSettle();
      expect(h.recorder.cancels, 1);
      expect(find.byType(RecordingScreen), findsNothing);
      expect(h.sheetOpen, isFalse);
      expect(h.container.read(glassToastsProvider).toasts.first.message, 'Recording discarded');
    });

    testWidgets('stop saves, closes and confirms with a toast', (tester) async {
      final h = await _pump(tester);
      await _open(tester);
      await tester.tap(find.text('Stop & save'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(h.recorder.stops, 1);
      expect(find.byType(RecordingScreen), findsNothing);
      expect(h.sheetOpen, isFalse);
      expect(h.container.read(recorderFinishingProvider), isFalse);
      final toast = h.container.read(glassToastsProvider).toasts.first;
      expect(toast.message, 'Saved to Work');
      final prefs = await SharedPreferences.getInstance();
      expect(parseFolderLastUsed(prefs.getString('folder_last_used')).keys, contains('Work'));
    });

    testWidgets('with room, the state and folder chips share one line', (tester) async {
      // The test font draws every glyph 1 em wide, so give it a wider phone.
      await _pump(tester);
      tester.view.physicalSize = const Size(600, 900);
      await tester.pumpAndSettle();
      await _open(tester);
      expect(
        tester.getRect(find.bySemanticsLabel(RegExp('^Save to folder'))).center.dy,
        closeTo(tester.getRect(find.text('RECORDING')).center.dy, 2),
      );
    });

    testWidgets('the folder chip moves the recording to another folder', (tester) async {
      final h = await _pump(tester);
      SharedPreferences.setMockInitialValues({'custom_folders': ['Ideas']});
      await _open(tester);
      await tester.tap(find.bySemanticsLabel(RegExp('^Save to folder')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ideas').last);
      await tester.pumpAndSettle();
      expect(h.recorder.state.folder, 'Ideas');
      expect(find.byType(RecordingScreen), findsOneWidget, reason: 'picking a folder keeps the sheet open');
    });

    testWidgets('back at the half sheet collapses to the bar; the recording keeps going', (tester) async {
      final h = await _pump(tester);
      await _open(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(RecordingScreen), findsNothing);
      expect(h.recorder.stops + h.recorder.cancels, 0);
      expect(h.container.read(recorderBarVisibleProvider), isTrue);
    });

    // B4: pulling the grab bar down past half the sheet's height does what
    // Back does; a smaller pull snaps back. The recording never stops.
    for (final reduced in [false, true]) {
      testWidgets('dragging the grab bar down past half tucks it into the bar${reduced ? ' (reduced motion)' : ''}',
          (tester) async {
        if (reduced) {
          tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
          addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
        }
        final h = await _pump(tester);
        await _open(tester);
        // The sheet shows 70 % of 900: past half is more than 315.
        await tester.timedDrag(find.byType(HoloGrabHandle), const Offset(0, 400), const Duration(milliseconds: 800));
        await tester.pumpAndSettle();
        expect(find.byType(RecordingScreen), findsNothing);
        expect(h.recorder.stops + h.recorder.cancels, 0);
        expect(h.recorder.state.isActive, isTrue);
        expect(h.container.read(recorderBarVisibleProvider), isTrue);
      });
    }

    testWidgets('a smaller drag down snaps the recorder back', (tester) async {
      final h = await _pump(tester);
      await _open(tester);
      await tester.timedDrag(find.byType(HoloGrabHandle), const Offset(0, 200), const Duration(milliseconds: 800));
      await tester.pumpAndSettle();
      expect(find.byType(RecordingScreen), findsOneWidget);
      expect(h.sheetOpen, isTrue);
      expect(find.text('Stop & save'), findsOneWidget);
    });

    testWidgets('back at full height shrinks to half first', (tester) async {
      await _pump(tester);
      await _open(tester);
      await tester.tap(find.bySemanticsLabel('Expand recorder to full screen'));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Shrink recorder'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(RecordingScreen), findsOneWidget);
      expect(find.bySemanticsLabel('Expand recorder to full screen'), findsOneWidget);
    });

    // Open since 1.1.3: a phone held sideways (2340 × 1080 px at 420 dpi ≈
    // 891 × 411 dp) pushed the timer below the screen and the ring into the
    // controls. Both detents: the timer and the whole ring show, above the
    // controls and below the header.
    testWidgets('phone sideways: the timer shows and the ring fits, at half and full height', (tester) async {
      await _pump(tester);
      tester.view.physicalSize = const Size(891, 411);
      await tester.pumpAndSettle();
      await _open(tester);
      for (final full in [false, true]) {
        if (full) {
          await tester.tap(find.bySemanticsLabel('Expand recorder to full screen'));
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
        const screen = Rect.fromLTWH(0, 0, 891, 411);
        final controls = tester.getRect(find.byType(RecorderControls));
        final header = tester.getRect(find.text('RECORDING'));
        final timer = tester.getRect(find.bySemanticsLabel('Elapsed 1 minute 5 seconds'));
        final ring = tester.getRect(find.byType(OrbRing));
        for (final (what, r) in [('timer', timer), ('ring', ring)]) {
          expect(screen.intersect(r), r, reason: '$what inside the screen (full: $full)');
          expect(r.bottom, lessThanOrEqualTo(controls.top), reason: '$what above the controls (full: $full)');
          expect(r.top, greaterThan(header.bottom), reason: '$what below the header (full: $full)');
        }
        expect(ring.right, lessThan(timer.left), reason: 'the ring sits beside the text');
      }
    });

    testWidgets('portrait phones and a 10" tablet either way keep the ring above the timer', (tester) async {
      expect([for (final s in const [Size(891, 411), Size(780, 360)]) recorderSideways(s)], [true, true]);
      expect([for (final s in const [Size(412, 900), Size(1280, 800), Size(800, 1280)]) recorderSideways(s)],
          [false, false, false]);
      await _pump(tester);
      tester.view.physicalSize = const Size(1280, 800);
      await tester.pumpAndSettle();
      await _open(tester);
      final timer = tester.getRect(find.bySemanticsLabel('Elapsed 1 minute 5 seconds'));
      final ring = tester.getRect(find.byType(OrbRing));
      expect(ring.bottom, lessThanOrEqualTo(timer.top));
      expect(ring.center.dx, closeTo(640, 1));
    });

    testWidgets('turning the phone while the recorder is open moves the half sheet', (tester) async {
      await _pump(tester);
      await _open(tester);
      tester.view.physicalSize = const Size(891, 411);
      await tester.pumpAndSettle();
      final timer = tester.getRect(find.bySemanticsLabel('Elapsed 1 minute 5 seconds'));
      expect(timer.bottom, lessThanOrEqualTo(tester.getRect(find.byType(RecorderControls)).top));
      expect(tester.takeException(), isNull);
    });

    testWidgets('worst case: long names, 12 h, small screen, largest font', (tester) async {
      final h = await _pump(
        tester,
        seed: const HeadlessRecordingState(
          status: HeadlessRecordingStatus.paused,
          elapsed: Duration(hours: 12, minutes: 34, seconds: 56),
          title: 'Quarterly planning with Alexandra Wiśniewska-Kowalczyk and the Northwind Industries leadership team',
          folder: 'Northwind Industries Holdings — leadership offsite 2026 (Kraków)',
        ),
      );
      tester.view.physicalSize = const Size(360, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      await _open(tester);
      expect(tester.takeException(), isNull);
      expect(find.bySemanticsLabel('Elapsed 12 hours 34 minutes 56 seconds'), findsOneWidget);
      // Text follows the system size (no cap): the 12 dp caption is at 2×.
      expect(tester.getSize(find.text('PAUSED')).height, greaterThanOrEqualTo(24));
      // No room beside the state chip: the folder chip moves to its own line.
      expect(
        tester.getRect(find.bySemanticsLabel(RegExp('^Save to folder'))).top,
        greaterThan(tester.getRect(find.text('PAUSED')).bottom),
      );
      // Every control is still on screen at the half sheet.
      for (final label in ['Discard', 'Resume', 'Stop & save']) {
        final r = tester.getRect(find.text(label));
        expect(r.bottom, lessThanOrEqualTo(640), reason: label);
      }
      await tester.tap(find.bySemanticsLabel('Expand recorder to full screen'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(h.recorder.toggles, 0);
    });

    testWidgets('a stop from the notification closes the open sheet', (tester) async {
      final h = await _pump(tester);
      await _open(tester);
      await h.recorder.cancelRecording(); // notification "Delete"
      await tester.pumpAndSettle();
      expect(find.byType(RecordingScreen), findsNothing);
      expect(h.sheetOpen, isFalse);
      expect(h.container.read(glassToastsProvider).toasts.first.message, 'Recording deleted');
    });

    // Regression QA 1.1.2: Stop in the notification after ~40 s said
    // "Recording deleted" although the recording was saved. The screen
    // looked the row up by a 30 s window on createdAt, which is the START
    // time. Now the controller reports the outcome.
    testWidgets('notification Stop on a 55 s recording says "Saved to …" with Open, not "deleted"', (tester) async {
      final h = await _pump(
        tester,
        seed: const HeadlessRecordingState(
          status: HeadlessRecordingStatus.recording,
          elapsed: Duration(seconds: 55),
          title: 'Recording Nov 13, 12:39 AM',
          folder: 'Default',
        ),
      );
      await _open(tester);
      await h.recorder.stopRecording(); // what the notification's Stop calls
      await tester.pumpAndSettle();
      expect(find.byType(RecordingScreen), findsNothing);
      final toast = h.container.read(glassToastsProvider).toasts.first;
      expect(toast.message, 'Saved to Default');
      expect(toast.kind, ToastKind.success);
      expect(toast.action?.label, 'Open');
    });

    testWidgets('an outside stop that auto-transcribes says so, like the in-app Stop', (tester) async {
      final h = await _pump(tester);
      await _open(tester);
      await h.recorder.stopRecording(transcribing: true);
      await tester.pumpAndSettle();
      expect(h.container.read(glassToastsProvider).toasts.first.message, 'Saved to Work · transcribing');
    });

    testWidgets('a stop elsewhere that failed with audio on the phone says it is kept', (tester) async {
      final h = await _pump(tester);
      await _open(tester);
      h.recorder.seed(const HeadlessRecordingState(lastEnd: RecordingEnd(RecordingEndKind.failed)));
      await tester.pumpAndSettle();
      final toast = h.container.read(glassToastsProvider).toasts.first;
      expect((toast.message, toast.sub), (
        'Couldn’t save the recording',
        'Its audio is kept. holo will try to put it together again the next time it opens.',
      ));
    });

    testWidgets('its own Stop that failed says whether there is audio left', (tester) async {
      for (final (end, sub) in const [
        (
          RecordingEnd(RecordingEndKind.failed),
          'Its audio is kept. holo will try to put it together again the next time it opens.',
        ),
        (RecordingEnd(RecordingEndKind.failed, nothingRecorded: true), 'Nothing was recorded.'),
      ]) {
        final h = await _pump(tester);
        await _open(tester);
        h.recorder.failWith = end;
        await tester.tap(find.text('Stop & save'));
        await tester.pumpAndSettle();
        final toast = h.container.read(glassToastsProvider).toasts.first;
        expect((toast.message, toast.sub), ('Couldn’t save the recording', sub));
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      }
    });

    testWidgets('a stop elsewhere that saved nothing says so, never "deleted" or "saved"', (tester) async {
      final h = await _pump(tester);
      await _open(tester);
      h.recorder.seed(HeadlessRecordingState(lastEnd: RecordingEnd(RecordingEndKind.failed, nothingRecorded: true)));
      await tester.pumpAndSettle();
      expect(find.byType(RecordingScreen), findsNothing);
      final toast = h.container.read(glassToastsProvider).toasts.first;
      expect((toast.message, toast.sub), ('Couldn’t save the recording', 'Nothing was recorded.'));
      expect(toast.kind, ToastKind.error);
    });
  });
}
