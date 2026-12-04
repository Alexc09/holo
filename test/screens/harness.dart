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

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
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
import 'package:holo/features/recording/services/headless_recording_controller.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';

import '../support/app_harness.dart';
import '../support/fakes.dart';
import '../support/platform_mocks.dart';
import 'fixtures.dart';

// Screen tests use these with the harness; one import brings them all.
export '../support/app_harness.dart' show loadAppFonts;
export '../support/fakes.dart';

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
// Theme
// ---------------------------------------------------------------------------

class _FixedTheme extends ThemeNotifier {
  _FixedTheme(this.id);
  final HoloThemeId id;
  @override
  HoloThemeId build() => id;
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
    final db = memoryDb();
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

/// Test-only: the test engine has no emoji face and no system font
/// fallback, so emoji (the Language for AI notes flags) draw "NO GLYPH".
/// A render that loads an emoji face under this family name (store shots)
/// sets it here; the theme's text then falls back to it, as a phone falls
/// back to its system emoji. Null: unchanged.
String? shotEmojiFamily;

ThemeData _withEmoji(ThemeData t) {
  final family = shotEmojiFamily;
  return family == null ? t : t.copyWith(textTheme: t.textTheme.apply(fontFamilyFallback: [family]));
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
        theme: _withEmoji(AppTheme.fromMode(theme)),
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
