// Screen-render harness: pumps the real app (router + screens) in a widget
// test at the reference phone geometry (412×915 logical, DPR 2.625 →
// 1082×2402 px), with the bundled fonts loaded, and writes PNG screenshots.
//
// Run:  test/screens/run_screens.sh            (all, evening TZ for "Good evening")
//       flutter test --tags screens test/screens/render_home_test.dart
//
// Platform plugins are either faked through the app's own seams
// (headlessRecordingProvider, keyVerifierProvider,
// onboardingPermissionsProvider, deviceStorageProvider) or through mock
// method channels (permission_handler, package_info_plus, just_audio).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/router/app_router.dart';
import 'package:holo/core/services/device_storage.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/services/key_verifier.dart';
import 'package:holo/core/services/network_status.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/theme/theme_provider.dart';
import 'package:holo/core/widgets/toast_host.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/onboarding/providers/onboarding_provider.dart';
import 'package:holo/features/recording/providers/recording_provider.dart';
import 'package:holo/features/recording/services/audio_recorder_service.dart';
import 'package:holo/features/recording/services/headless_recording_controller.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';
import 'package:holo/features/widgets/services/widget_data_service.dart';

import 'fixtures.dart';

/// Where shots land. Override with `--dart-define=HOLO_SHOTS_DIR=…` (the run
/// script forwards `$HOLO_SHOTS_DIR`) so experiments don't clobber app-shots.
const _shotsOverride = String.fromEnvironment('HOLO_SHOTS_DIR');
final shotsDir = _shotsOverride.isNotEmpty
    ? _shotsOverride
    : '${Directory.systemTemp.path}/holo-screens/app-shots';

/// Reference phone: 412×915 CSS px at DPR 2.625.
const double kDpr = 2.625;
const Size kPhysical = Size(1082, 2402);

/// Demo status bar (52 px) and gesture strip (24 px), in logical px.
const double kStatusBar = 52;
const double kGestureBar = 24;

// ---------------------------------------------------------------------------
// Fonts
// ---------------------------------------------------------------------------

bool _fontsLoaded = false;

/// Loads every font in the app's FontManifest (Inter, Figtree, Material
/// icons) so text renders with the real faces instead of Ahem.
Future<void> loadAppFonts() async {
  if (_fontsLoaded) return;
  _fontsLoaded = true;
  final manifest = jsonDecode(await rootBundle.loadString('FontManifest.json')) as List<dynamic>;
  for (final family in manifest.cast<Map<String, dynamic>>()) {
    final name = family['family'] as String;
    final loader = FontLoader(name);
    for (final font in (family['fonts'] as List).cast<Map<String, dynamic>>()) {
      loader.addFont(rootBundle.load(font['asset'] as String));
    }
    await loader.load();
  }
  // The app asks for `fontFamily: 'monospace'` (key fields) but bundles no
  // mono face, so the test engine would draw Ahem boxes. Test-only: borrow
  // the first mono face found on this machine under that family name.
  for (final path in const [
    '/System/Library/Fonts/SFNSMono.ttf',
    '/System/Library/Fonts/Supplemental/Courier New.ttf',
    '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',
  ]) {
    final f = File(path);
    if (!f.existsSync()) continue;
    // Sync read: a real async file read never completes inside the test's
    // fake-async zone.
    final bytes = f.readAsBytesSync();
    await (FontLoader('monospace')..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    break;
  }
}

// ---------------------------------------------------------------------------
// Fakes behind the app's seams
// ---------------------------------------------------------------------------

/// The recorder's state machine without the microphone, files or the
/// foreground service.
/// No microphone: feeds the ring a steady stream of mid-level samples so the
/// bars look like speech instead of rest dots.
class FakeAudioRecorderService extends AudioRecorderService {
  Timer? _timer;
  int _i = 0;
  late final StreamController<double> _ctl = StreamController<double>.broadcast(
    onListen: () => _timer ??= Timer.periodic(const Duration(milliseconds: 80), (_) {
      _i++;
      // 0.25–0.75, two beating sines: varied but deterministic.
      _ctl.add(0.5 + 0.18 * math.sin(_i * 0.9) + 0.09 * math.sin(_i * 2.3));
    }),
    onCancel: () {
      _timer?.cancel();
      _timer = null;
    },
  );

  @override
  Stream<double> get amplitudeStream => _ctl.stream;
}

class FakeRecorder extends HeadlessRecordingController {
  FakeRecorder(AppDatabase db, FakeAudioRecorderService audio) : super(audio, db, WidgetDataService(db));

  void seed(HeadlessRecordingState s) => state = s;

  @override
  Future<bool> startRecording({String? title, String folder = 'Default'}) async {
    // The real controller awaits the platform first; mutating state inside
    // the screen's initState is a Riverpod error.
    await Future<void>.delayed(Duration.zero);
    state = HeadlessRecordingState(
      status: HeadlessRecordingStatus.recording,
      title: title ?? 'Recording',
      folder: folder,
      elapsed: const Duration(seconds: 2),
    );
    return true;
  }

  @override
  Future<void> togglePause() async {
    state = state.copyWith(status: state.isPaused ? HeadlessRecordingStatus.recording : HeadlessRecordingStatus.paused);
  }

  @override
  Future<String?> stopRecording({bool transcribing = false}) async {
    state = const HeadlessRecordingState();
    return null;
  }

  @override
  Future<void> cancelRecording() async {
    state = const HeadlessRecordingState();
  }
}

/// Answers verifies with a queued result (default: never completes, so the
/// "checking" state holds).
class FakeVerifier extends KeyVerifier {
  KeyCheckResult Function(ApiProvider p)? answer;

  @override
  Future<KeyCheckResult> verify(ApiProvider provider, String key, {String? region}) async {
    final a = answer;
    if (a == null) return Completer<KeyCheckResult>().future;
    await Future<void>.delayed(const Duration(milliseconds: 30));
    return a(provider);
  }
}

/// Replaces connectivity_plus (no plugin in a widget test). Flip [online]
/// to drive the manager's "Waiting for a connection" state.
class FakeConnectivity implements ConnectivitySource {
  FakeConnectivity({bool online = true}) : _online = online; // ignore: prefer_initializing_formals
  bool _online;
  final _changes = StreamController<bool>.broadcast();

  bool get online => _online;
  set online(bool v) {
    if (v == _online) return;
    _online = v;
    _changes.add(v);
  }

  @override
  Future<bool> isOnline() async => _online;
  @override
  Stream<bool> get onlineChanges => _changes.stream;
}

class FakePerms implements OnboardingPermissions {
  PermissionStatus mic = PermissionStatus.denied;
  PermissionStatus notif = PermissionStatus.denied;

  @override
  Future<PermissionStatus> status(Permission p) async => p == Permission.microphone ? mic : notif;
  @override
  Future<PermissionStatus> request(Permission p) async => PermissionStatus.granted;
  @override
  Future<bool> openSettings() async => true;
}

class _FixedTheme extends ThemeNotifier {
  _FixedTheme(this.id);
  final HoloThemeId id;
  @override
  HoloThemeId build() => id;
}

// ---------------------------------------------------------------------------
// Mock platform channels
// ---------------------------------------------------------------------------

void installChannelMocks() {
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  // permission_handler: everything granted.
  messenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'), (call) async {
    switch (call.method) {
      case 'checkPermissionStatus':
        return 1;
      case 'requestPermissions':
        final list = (call.arguments as List).cast<int>();
        return {for (final p in list) p: 1};
      case 'shouldShowRequestPermissionRationale':
        return false;
      case 'openAppSettings':
        return true;
    }
    return null;
  });

  // package_info_plus
  PackageInfo.setMockInitialValues(
    appName: 'holo',
    packageName: 'com.holo.assistant',
    version: '2.0.0',
    buildNumber: '41',
    buildSignature: '',
    installerStore: null,
  );

  // just_audio: an inert player (no file is ever decoded).
  messenger.setMockMethodCallHandler(const MethodChannel('com.ryanheise.just_audio.methods'), (call) async {
    if (call.method == 'init') {
      final id = (call.arguments as Map)['id'] as String;
      messenger.setMockMethodCallHandler(MethodChannel('com.ryanheise.just_audio.methods.$id'), (c) async {
        if (c.method == 'load') return {'duration': 0};
        return <String, dynamic>{};
      });
      for (final ch in ['com.ryanheise.just_audio.events.$id', 'com.ryanheise.just_audio.data.$id']) {
        messenger.setMockStreamHandler(EventChannel(ch), MockStreamHandler.inline(onListen: (_, _) {}));
      }
    }
    // init / disposePlayer / disposeAllPlayers all expect a map back.
    return <String, dynamic>{};
  });

  // holo/hotkey (free space): the app's own channel; the fake answers the
  // storage query the same way Android would.
  messenger.setMockMethodCallHandler(const MethodChannel('holo/hotkey'), (call) async {
    if (call.method == 'getFreeSpace') return {'free': 38400000000, 'total': 128000000000};
    return null;
  });
}

// ---------------------------------------------------------------------------
// Harness
// ---------------------------------------------------------------------------

class ScreenHarness {
  ScreenHarness._(this.tester, this.db, this.set, this.router, this.recorder, this.verifier, this.perms, this.connectivity);

  final WidgetTester tester;
  final AppDatabase db;
  final DemoSet set;
  final GoRouter router;
  final FakeRecorder recorder;
  final FakeVerifier verifier;
  final FakePerms perms;
  final FakeConnectivity connectivity;
  final shotKey = GlobalKey();

  /// Pumps the app at [route] with [scenario] data and [theme].
  /// [online] false starts the phone offline (the transcription manager then
  /// parks new jobs as "Waiting for a connection").
  static Future<ScreenHarness> pump(
    WidgetTester tester, {
    String scenario = 'week',
    required HoloThemeId theme,
    String route = '/',
    bool onboardingComplete = true,
    bool reducedMotion = true,
    bool online = true,
    List<Override> overrides = const [],
    double? freeGb,
    List<String> extraFolders = const [],
    Future<void> Function(AppDatabase db)? seedExtra,
    TextDirection? textDirection,
    HeadlessRecordingState? recording,
  }) async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    // flutter_test paints every BoxShadow as a hard, unblurred band. The
    // phone blurs them, so render like the phone; [finish] restores the flag
    // (the binding checks it at the end of the test body).
    debugDisableShadows = false;
    tester.view.devicePixelRatio = kDpr;
    tester.view.physicalSize = kPhysical;
    tester.view.padding = FakeViewPadding(top: kStatusBar * kDpr, bottom: kGestureBar * kDpr);
    tester.view.viewPadding = FakeViewPadding(top: kStatusBar * kDpr, bottom: kGestureBar * kDpr);
    addTearDown(tester.view.reset);

    final set = demoScenario(scenario);
    set.folders.addAll(extraFolders);
    seedPrefs(set, themeName: theme.name, onboardingComplete: onboardingComplete);
    KeyHealth.resetForTest();
    installChannelMocks();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await tester.runAsync(() async {
      await seedDatabase(db, set);
      if (seedExtra != null) await seedExtra(db);
    });

    final audio = FakeAudioRecorderService();
    final recorder = FakeRecorder(db, audio);
    if (recording != null) recorder.seed(recording);
    final verifier = FakeVerifier();
    final perms = FakePerms();
    final connectivity = FakeConnectivity(online: online);
    final gb = freeGb ?? set.flags.storageLeftGB;
    final space = StorageSpace(freeBytes: (gb * 1e9).round(), totalBytes: (set.flags.storageTotalGB * 1e9).round());

    final router = createAppRouter(showOnboarding: !onboardingComplete);
    late final ScreenHarness h;
    final scope = ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        themeProvider.overrideWith(() => _FixedTheme(theme)),
        interruptedJobsRecoveryProvider.overrideWith((ref) async => 0),
        deviceStorageProvider.overrideWith((ref) async => space),
        headlessRecordingProvider.overrideWith((ref) => recorder),
        audioRecorderServiceProvider.overrideWithValue(audio),
        keyVerifierProvider.overrideWithValue(verifier),
        onboardingPermissionsProvider.overrideWithValue(perms),
        connectivitySourceProvider.overrideWithValue(connectivity),
        ...overrides,
      ],
      child: Builder(builder: (context) {
        return _ShotApp(shotKey: h.shotKey, router: router, theme: theme, reducedMotion: reducedMotion, textDirection: textDirection);
      }),
    );
    h = ScreenHarness._(tester, db, set, router, recorder, verifier, perms, connectivity);
    _current = h;
    await tester.pumpWidget(scope);
    await h.settle(400);
    if (route != '/' && route != HoloRoutes.onboarding) {
      router.go(route);
      await h.settle(900);
    } else {
      await h.settle(500);
    }
    return h;
  }

  /// Lets async work (database, assets, timers) run and pumps frames for
  /// about [ms] of wall time (frames advance 50 ms each).
  Future<void> settle(int ms) async {
    final n = (ms / 50).ceil();
    for (var i = 0; i < n; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 12)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  BuildContext get context => tester.element(find.byKey(shotKey));

  ProviderContainer get container => ProviderScope.containerOf(context, listen: false);

  static ScreenHarness? _current;

  /// Unmounts the app inside the test body (so dispose-time errors of app
  /// widgets are drained here instead of failing the test at teardown) and
  /// closes the database.
  static Future<void> finish(WidgetTester tester) async {
    debugDisableShadows = true;
    final h = _current;
    _current = null;
    if (h == null) return;
    await h.release();
    await tester.pumpWidget(const SizedBox());
    await h.settle(300);
    // Let toast timers, debounces and leaked spring tickers run out on the
    // fake clock, so teardown's "timer still pending" check stays quiet.
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    while (tester.takeException() != null) {}
    await tester.runAsync(h.db.close);
  }

  /// Captures the whole app and writes `<name>.png` into [shotsDir].
  Future<void> shot(String name) async {
    await tester.pump();
    final boundary = shotKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: kDpr);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      final file = File('$shotsDir/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
    });
  }

  // ---- Gestures ---------------------------------------------------------

  Future<void> tap(Finder f, {int settleMs = 700}) async {
    await tester.tap(f.first, warnIfMissed: false);
    await settle(settleMs);
  }

  Future<void> tapLabel(String label, {int settleMs = 700}) => tap(find.bySemanticsLabel(label), settleMs: settleMs);

  Future<void> tapText(String text, {int settleMs = 700}) => tap(find.text(text), settleMs: settleMs);

  /// Scrolls [f] into view only as far as needed. tester.ensureVisible aligns
  /// it to the top edge, which moves a menu row under the menu header.
  Future<void> reveal(Finder f) async {
    final ctx = f.evaluate().first;
    await Scrollable.ensureVisible(ctx, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
    await Scrollable.ensureVisible(ctx, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
    await settle(300);
  }

  /// Press and hold without moving for [hold] (then keep holding while the
  /// shot is taken; call [release] after).
  TestGesture? _held;
  Future<void> holdAt(Offset at, {Duration hold = const Duration(milliseconds: 600)}) async {
    _held = await tester.startGesture(at);
    final n = (hold.inMilliseconds / 50).ceil();
    for (var i = 0; i < n; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 12)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> release() async {
    await _held?.up();
    _held = null;
    await settle(400);
  }

  Future<void> scrollBy(Finder scrollable, double dy, {int settleMs = 700}) async {
    await tester.drag(scrollable, Offset(0, -dy), warnIfMissed: false);
    await settle(settleMs);
  }

  /// Jumps a scroll position (no fling physics).
  Future<void> jumpScroll(double offset, {Finder? scrollable}) async {
    final f = scrollable ?? find.byType(Scrollable).first;
    final state = tester.state<ScrollableState>(f);
    final pos = state.position;
    // jumpTo does not clamp; past the end the content leaves the viewport.
    state.position.jumpTo(offset.clamp(pos.minScrollExtent, pos.maxScrollExtent));
    await settle(500);
  }
}

class _ShotApp extends StatelessWidget {
  const _ShotApp({required this.shotKey, required this.router, required this.theme, required this.reducedMotion, this.textDirection});
  final bool reducedMotion;

  /// Forces the app's text direction (RTL checks); null keeps the locale's.
  final TextDirection? textDirection;
  final GlobalKey shotKey;
  final GoRouter router;
  final HoloThemeId theme;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      key: shotKey,
      child: MaterialApp.router(
        title: 'holo',
        theme: AppTheme.fromMode(theme),
        routerConfig: router,
        debugShowCheckedModeBanner: false,
        builder: (context, child) => MediaQuery(
          // Renders with the reduced-motion setting when asked.
          data: MediaQuery.of(context).copyWith(disableAnimations: reducedMotion),
          child: textDirection == null
              ? ToastHost(child: child ?? const SizedBox.shrink())
              : Directionality(textDirection: textDirection!, child: ToastHost(child: child ?? const SizedBox.shrink())),
        ),
      ),
    );
  }
}

/// Both themes the references were captured in.
const themes = [(HoloThemeId.light, 'light'), (HoloThemeId.midnight, 'midnight')];

/// Runs [body] once per theme as its own test.
/// Opt-in: a plain `flutter test` skips the harness (see dart_test.yaml).
const bool screensEnabled = String.fromEnvironment('HOLO_SCREENS') != '';

void forBothThemes(String name, Future<void> Function(WidgetTester tester, HoloThemeId theme, String suffix) body) {
  for (final (id, suffix) in themes) {
    testWidgets('$name ($suffix)', skip: !screensEnabled, (tester) async {
      await loadAppFonts();
      try {
        await body(tester, id, suffix);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });
  }
}
