// Q2 #1: opening the recorder from the Record pill is one continuous morph.
// The recording starts before the sheet opens (its native start used to
// freeze the morph mid-way), the title is final from the first frame, the
// sheet does not slide, and nothing of the sheet shows under the growing
// ghost.
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/services/device_storage.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/features/home/widgets/record_dock.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/recording/providers/recorder_sheet_provider.dart';
import 'package:holo/features/recording/screens/open_recorder.dart';
import 'package:holo/features/recording/screens/recording_screen.dart';
import 'package:holo/features/recording/services/audio_recorder_service.dart';
import 'package:holo/features/recording/services/headless_recording_controller.dart';
import 'package:holo/features/recording/widgets/recorder_ghost.dart';
import 'package:holo/features/recording/widgets/recorder_header.dart';
import 'package:holo/features/recording/widgets/recorder_title_field.dart';
import 'package:holo/features/widgets/services/widget_data_service.dart';

class _FakeRecorder extends HeadlessRecordingController {
  _FakeRecorder(AppDatabase db) : super(AudioRecorderService(), db, WidgetDataService(db));

  int starts = 0;
  bool sheetOpenAtStart = true;
  ProviderContainer? container;

  /// 'ok', 'fail' (returns false, nothing recording) or 'throw'.
  String mode = 'ok';

  void seed(HeadlessRecordingState s) => state = s;

  @override
  Future<bool> startRecording({String? title, String folder = 'Default'}) async {
    starts++;
    sheetOpenAtStart = container!.read(recorderSheetOpenProvider);
    if (mode == 'fail') return false;
    if (mode == 'throw') throw StateError('mic busy');
    state = HeadlessRecordingState(status: HeadlessRecordingStatus.recording, title: title ?? 'x', folder: folder);
    return true;
  }

  @override
  Future<void> cancelRecording() async => state = const HeadlessRecordingState();

  @override
  Future<String?> stopRecording({bool transcribing = false}) async {
    state = const HeadlessRecordingState();
    return null;
  }
}

/// Product of every opacity above [finder]'s widget.
double _opacityOf(WidgetTester tester, Finder finder) {
  var o = 1.0;
  for (final e in tester.widgetList(find.ancestor(of: finder, matching: find.byWidgetPredicate((w) => w is FadeTransition || w is Opacity)))) {
    o *= e is FadeTransition ? e.opacity.value : (e as Opacity).opacity;
  }
  return o;
}

void main() {
  late _FakeRecorder recorder;
  late ProviderContainer container;
  late GoRouter router;
  final barSeen = <bool>[];
  final sheetSeen = <bool>[];
  var permissionRequests = 0;

  /// [permission]: what the system prompt answers (permission_handler codes:
  /// 0 denied, 1 granted, 4 permanently denied). [status]: what a later status
  /// check answers (defaults to [permission]).
  Future<void> pump(
    WidgetTester tester, {
    bool reduceMotion = false,
    int permission = 1,
    int? status,
    String startMode = 'ok',
    HeadlessRecordingState? running,
  }) async {
    tester.view.physicalSize = const Size(412, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/permissions/methods'),
      (call) async {
        if (call.method != 'requestPermissions') return status ?? permission;
        permissionRequests++;
        return {for (final p in (call.arguments as List).cast<int>()) p: permission};
      },
    );
    permissionRequests = 0;
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    recorder = _FakeRecorder(db)..mode = startMode;
    if (running != null) recorder.seed(running);
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        headlessRecordingProvider.overrideWith((ref) => recorder),
        deviceStorageProvider.overrideWith((ref) async => null),
      ],
    );
    recorder.container = container;
    addTearDown(container.dispose);
    barSeen.clear();
    sheetSeen.clear();
    container.listen<bool>(recorderBarVisibleProvider, (_, v) => barSeen.add(v), fireImmediately: true);
    container.listen<bool>(recorderSheetOpenProvider, (_, v) => sheetSeen.add(v));
    router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          // Home's real dock (pill) plus a plain control standing in for the
          // slim "Recording · Open" bar.
          builder: (context, state) => Scaffold(
            body: Column(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Builder(
                  builder: (context) => TextButton(
                    onPressed: () => openRecorderSheet(context, origin: context, folder: 'Work'),
                    child: const Text('Open from bar'),
                  ),
                ),
                Consumer(
                  builder: (context, ref, _) => RecordDock(
                    onRecord: (origin) => openRecorderSheet(context, origin: origin, folder: 'Work'),
                    hidden: ref.watch(recorderSheetOpenProvider),
                    selection: null,
                  ),
                ),
              ],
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
      MediaQuery(
        data: MediaQueryData(size: const Size(412, 900), disableAnimations: reduceMotion),
        child: UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(theme: AppTheme.fromMode(HoloThemeId.opal), routerConfig: router),
        ),
      ),
    );
  }

  /// Unmounts the app and lets the providers' deferred updates run.
  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    // Toast timers run out on the fake clock.
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
  }

  List<HoloToast> toasts() => container.read(glassToastsProvider).toasts;

  /// Taps the pill and pumps a while without settling (the pill's flow loops
  /// while it is on screen).
  Future<void> tapAndWait(WidgetTester tester) async {
    await tester.tap(find.text('Record'));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// Taps the pill (or the bar stand-in) and pumps until the recorder's
  /// first frame.
  Future<void> tapRecord(WidgetTester tester, {bool pill = true}) async {
    await tester.tap(find.text(pill ? 'Record' : 'Open from bar'));
    for (var i = 0; i < 20 && find.byType(RecordingScreen).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
    expect(find.byType(RecordingScreen), findsOneWidget);
  }

  testWidgets('the recording starts before the sheet, with its final title on the first frame', (tester) async {
    await pump(tester);
    await tapRecord(tester);
    expect(recorder.starts, 1);
    expect(recorder.sheetOpenAtStart, isFalse, reason: 'started under the pill, before the sheet opened');
    final title = recorder.state.title;
    expect(title, startsWith('Recording '));
    expect(recorder.state.folder, 'Work');
    await tester.pump();
    final field = tester.widget<RecorderTitleField>(find.byType(RecorderTitleField));
    expect(field.initialTitle, title);
    await tester.pumpAndSettle();
    expect(tester.widget<RecorderTitleField>(find.byType(RecorderTitleField)).initialTitle, title);
    expect(barSeen.where((v) => v), isEmpty, reason: 'the slim "Recording · Open" bar never flashes');
    await finish(tester);
  });

  testWidgets('one morph: the sheet does not slide, and shows only as the ghost lands', (tester) async {
    await pump(tester);
    await tapRecord(tester);
    await tester.pump();
    final header = find.byType(RecorderHeader);
    final title = find.byType(RecorderTitleField);
    final top = tester.getTopLeft(header).dy;
    // First frames: the ghost covers the pill; the sheet and its content are
    // not on screen yet.
    expect(find.byType(RecorderGhost), findsOneWidget);
    expect(_opacityOf(tester, header), 0);
    expect(_opacityOf(tester, title), 0);
    var lastContent = 0.0;
    for (var ms = 16; ms <= RecorderGhost.openDuration.inMilliseconds + 32; ms += 16) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.getTopLeft(header).dy, top, reason: 'the sheet sits at rest from the first frame ($ms ms)');
      final p = (ms / RecorderGhost.openDuration.inMilliseconds).clamp(0.0, 1.0);
      final content = _opacityOf(tester, title);
      expect(content, greaterThanOrEqualTo(lastContent), reason: 'content only fades in ($ms ms)');
      if (RecorderGhost.opacityAt(p, closing: false) >= 1) {
        expect(content, 0, reason: 'nothing of the content under an opaque ghost ($ms ms)');
      }
      lastContent = content;
    }
    await tester.pumpAndSettle();
    expect(_opacityOf(tester, header), 1);
    expect(_opacityOf(tester, title), 1);
    await finish(tester);
  });

  testWidgets('reduced motion: no ghost, the sheet just fades in', (tester) async {
    await pump(tester, reduceMotion: true);
    await tapRecord(tester);
    await tester.pumpAndSettle();
    expect(find.byType(RecorderGhost), findsNothing);
    expect(_opacityOf(tester, find.byType(RecorderTitleField)), 1);
    expect(recorder.starts, 1);
    await finish(tester);
  });

  test('ghost schedule: opaque to 32 %, gone by 75 %; the sheet is whole before it fades, content after', () {
    expect(RecorderGhost.opacityAt(0.32, closing: false), 1);
    expect(RecorderGhost.opacityAt(0.535, closing: false), closeTo(0.5, 1e-9));
    expect(RecorderGhost.opacityAt(0.75, closing: false), 0);
    expect(RecorderGhost.sheetReveal.transform(0.12), 0);
    // Home never shows through: the sheet is fully in while the ghost is still opaque.
    for (var p = 0.0; p <= 1; p += 0.01) {
      if (RecorderGhost.opacityAt(p, closing: false) < 1) expect(RecorderGhost.sheetReveal.transform(p), 1);
    }
    expect(RecorderGhost.contentReveal.transform(0.4), 0);
    expect(RecorderGhost.contentReveal.transform(0.85), 1);
  });

  // ── The pill's face on the ghost's first frames ─────────────────────────

  testWidgets('from the pill, the first frame is the pill itself: dot and label, never a blank capsule', (tester) async {
    await pump(tester);
    final pillRect = tester.getRect(find.byType(RecordPillFace).first);
    await tapRecord(tester);
    final ghost = find.byType(RecorderGhost);
    expect(tester.widget<RecorderGhost>(ghost).originFace, isA<RecordPillFace>());
    final face = find.descendant(of: ghost, matching: find.byType(RecordPillFace));
    expect(face, findsOneWidget, reason: 'first frame');
    expect(tester.getRect(face), pillRect);
    expect(_opacityOf(tester, face), 1);
    expect(find.descendant(of: face, matching: find.text('Record')), findsOneWidget);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.descendant(of: ghost, matching: find.byType(RecordPillFace)), findsNothing,
        reason: 'faded by 12 % while the box grows');
    await tester.pumpAndSettle();
    await finish(tester);
  });

  testWidgets('from the slim bar, the ghost has no pill face', (tester) async {
    await pump(tester, running: const HeadlessRecordingState(
      status: HeadlessRecordingStatus.recording,
      title: 'Team sync',
    ));
    await tapRecord(tester, pill: false);
    expect(tester.widget<RecorderGhost>(find.byType(RecorderGhost)).originFace, isNull);
    await tester.pumpAndSettle();
    await finish(tester);
  });

  test('face schedule: whole on the first frame, gone by 12 %', () {
    expect(RecorderGhost.faceOpacityAt(0), 1);
    expect(RecorderGhost.faceOpacityAt(0.06), closeTo(0.5, 1e-9));
    expect(RecorderGhost.faceOpacityAt(0.12), 0);
  });

  // ── Edge paths of "start first, then open" ──────────────────────────────

  testWidgets('microphone not granted yet: the system prompt is asked; denying it starts nothing', (tester) async {
    await pump(tester, permission: 0);
    await tapAndWait(tester);
    expect(permissionRequests, 1, reason: 'the permission prompt was shown');
    expect(recorder.starts, 0);
    expect(find.byType(RecordingScreen), findsNothing);
    expect(toasts().map((t) => t.message), ['Can’t record without the microphone']);
    expect(toasts().single.sub, 'holo needs microphone access to record.');
    expect(sheetSeen, isNot(contains(true)), reason: 'the pill never hid');
    expect(container.read(recorderStartingProvider), isFalse);
    expect(barSeen.where((v) => v), isEmpty);
    await finish(tester);
  });

  testWidgets('microphone permanently denied: a toast with a Settings action, nothing starts', (tester) async {
    await pump(tester, permission: 4);
    await tapAndWait(tester);
    expect(recorder.starts, 0);
    expect(find.byType(RecordingScreen), findsNothing);
    expect(toasts().single.message, 'Can’t record without the microphone');
    expect(toasts().single.action?.label, 'Settings');
    expect(sheetSeen, isNot(contains(true)));
    await finish(tester);
  });

  testWidgets('starting fails: error toast, the pill stays, no sheet, no orphan "Recording · Open" bar', (tester) async {
    await pump(tester, startMode: 'fail');
    await tapAndWait(tester);
    expect(recorder.starts, 1);
    expect(find.byType(RecordingScreen), findsNothing);
    expect(toasts().single.message, 'Couldn’t start recording');
    expect(toasts().single.sub, 'The microphone may be in use by another app.');
    expect(sheetSeen, isNot(contains(true)), reason: 'the pill never hid');
    expect(container.read(recorderStartingProvider), isFalse);
    expect(barSeen.where((v) => v), isEmpty);
    expect(tester.widget<AnimatedOpacity>(
      find.ancestor(of: find.byType(RecordPillOrigin), matching: find.byType(AnimatedOpacity)).first,
    ).opacity, 1, reason: 'the pill is back to normal');
    // A second tap tries again.
    await tapAndWait(tester);
    expect(recorder.starts, 2);
    await finish(tester);
  });

  testWidgets('starting fails with the microphone permission off: the toast says so', (tester) async {
    // Granted at the prompt, revoked by the time the start fails.
    await pump(tester, startMode: 'fail', status: 0);
    await tapAndWait(tester);
    expect(recorder.starts, 1);
    expect(find.byType(RecordingScreen), findsNothing);
    expect(toasts().single.message, 'Couldn’t start recording');
    expect(toasts().single.sub, 'Microphone permission is off. Turn it on in Settings › Apps › holo › Permissions.');
    await finish(tester);
  });

  testWidgets('widget path (no preflight): permission off says so, granted keeps the busy-mic text', (tester) async {
    await pump(tester, startMode: 'fail', status: 0);
    final glass = container.read(glassToastsProvider);
    expect(await startRecorderRecording(container, glass), isFalse);
    expect(toasts().last.sub, micPermissionOffHint);
    await finish(tester);

    await pump(tester, startMode: 'fail', status: 1);
    expect(await startRecorderRecording(container, container.read(glassToastsProvider)), isFalse);
    expect(toasts().last.sub, 'The microphone may be in use by another app.');
    expect(permissionRequests, 0, reason: 'only checked, never prompted');
    await finish(tester);
  });

  testWidgets('starting throws: the error shows in the toast, nothing is left behind', (tester) async {
    await pump(tester, startMode: 'throw');
    await tapAndWait(tester);
    expect(find.byType(RecordingScreen), findsNothing);
    expect(toasts().single.message, 'Couldn’t start recording');
    expect(toasts().single.sub, contains('mic busy'));
    expect(container.read(recorderStartingProvider), isFalse);
    expect(barSeen.where((v) => v), isEmpty);
    await finish(tester);
  });

  testWidgets('a recording already running: the pill opens it, starts nothing, asks nothing', (tester) async {
    await pump(tester, running: const HeadlessRecordingState(
      status: HeadlessRecordingStatus.recording,
      elapsed: Duration(seconds: 65),
      title: 'Team sync',
      folder: 'Work',
    ));
    await tapRecord(tester);
    expect(recorder.starts, 0);
    expect(permissionRequests, 0);
    await tester.pump();
    expect(tester.widget<RecorderTitleField>(find.byType(RecorderTitleField)).initialTitle, 'Team sync');
    await tester.pumpAndSettle();
    expect(_opacityOf(tester, find.byType(RecorderTitleField)), 1);
    await finish(tester);
  });

  testWidgets('notification tap (/record pushed directly on a running recording): unchanged slide-in, no ghost', (tester) async {
    await pump(tester, running: const HeadlessRecordingState(
      status: HeadlessRecordingStatus.recording,
      title: 'Team sync',
    ));
    router.push(HoloRoutes.record);
    await tester.pump();
    await tester.pump();
    expect(find.byType(RecorderGhost), findsNothing);
    final header = find.byType(RecorderHeader);
    final y0 = tester.getTopLeft(header).dy;
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(header).dy, lessThan(y0), reason: 'the sheet still slides up into place');
    expect(_opacityOf(tester, find.byType(RecorderTitleField)), 1);
    expect(recorder.starts, 0);
    expect(tester.widget<RecorderTitleField>(find.byType(RecorderTitleField)).initialTitle, 'Team sync');
    await finish(tester);
  });

  testWidgets('/record pushed with nothing running (no opener): asks nothing, starts nothing, back on /', (tester) async {
    // A `route` from outside the app; only the in-app opener may start a recording.
    await pump(tester);
    router.push(HoloRoutes.record);
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(permissionRequests, 0);
    expect(recorder.starts, 0);
    expect(find.byType(RecordingScreen), findsNothing);
    expect(router.routerDelegate.currentConfiguration.uri.path, '/');
    await finish(tester);
  });
}
