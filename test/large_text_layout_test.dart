// QA 1.1.2 at font scale 2.0 (shots 80, 85): Home's "Storage almost full"
// card squeezed its text into a narrow column beside "Free up space", and the
// recorder's status line was cut at the half-height sheet's edge.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:holo/core/services/device_storage.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_theme_ext.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/home/widgets/home_banners.dart';
import 'package:holo/features/recording/screens/recording_screen.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Settings extends SettingsNotifier {
  @override
  Future<SettingsState> build() async => const SettingsState(geminiApiKey: 'AIza-test-gemini-0003');
}

Future<void> _pumpBanners(WidgetTester tester, double scale) async {
  final router = GoRouter(routes: [
    GoRoute(
      path: '/',
      builder: (_, _) => const Scaffold(body: SafeArea(child: HomeBanners(hasRecordings: true))),
    ),
  ]);
  addTearDown(router.dispose);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      settingsProvider.overrideWith(_Settings.new),
      deviceStorageProvider.overrideWith((ref) async => const StorageSpace(freeBytes: 1300000000, totalBytes: 128000000000)),
      offlineNoticeProvider.overrideWithValue(null),
    ],
    child: MediaQuery(
      data: MediaQueryData(size: const Size(412, 900), textScaler: TextScaler.linear(scale)),
      child: MaterialApp.router(theme: AppTheme.fromMode(HoloThemeId.light), routerConfig: router),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    KeyHealth.resetForTest();
  });
  tearDown(KeyHealth.resetForTest);

  group('Home storage card', () {
    testWidgets('normal text: the button sits beside the text', (tester) async {
      await _pumpBanners(tester, 1);
      final title = tester.getRect(find.text('Storage almost full'));
      final button = tester.getRect(find.text('Free up space'));
      expect(button.left, greaterThan(title.right));
      expect(tester.takeException(), isNull);
    });

    testWidgets('font scale 2.0: the button moves under the text, which keeps the full width', (tester) async {
      await _pumpBanners(tester, 2);
      final title = tester.getRect(find.text('Storage almost full'));
      final sub = tester.getRect(find.text('1.3 GB left on this phone'));
      final button = tester.getRect(find.text('Free up space'));
      expect(button.top, greaterThan(sub.bottom));
      // Before: the text was squeezed into about a third of the card.
      expect(title.width, greaterThan(200));
      expect(tester.takeException(), isNull);
    });
  });

  group('recorder ring fit', () {
    double fit(BuildContext context, double box, double scale) {
      final h = context.holo;
      return recorderRingFit(
        box: box,
        width: 340,
        ringExtent: 200,
        scaler: TextScaler.linear(scale),
        title: h.textStyles.barTitle,
        timer: h.textStyles.timer.copyWith(fontSize: 54),
        status: h.textStyles.secondary,
        statusText: 'Storage almost full · 1.3 GB left',
      );
    }

    testWidgets('room to spare keeps the full ring; a tight box shrinks it, to half at most', (tester) async {
      late BuildContext ctx;
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: Builder(builder: (c) {
          ctx = c;
          return const SizedBox();
        }),
      ));
      expect(fit(ctx, 1000, 2), 1.0);
      final tight = fit(ctx, 420, 2);
      expect(tight, lessThan(1.0));
      expect(tight, greaterThan(0.5));
      expect(fit(ctx, 100, 2), 0.5);
      // Bigger text leaves less room for the ring.
      expect(fit(ctx, 420, 2), lessThan(fit(ctx, 420, 1.3)));
    });
  });
}
