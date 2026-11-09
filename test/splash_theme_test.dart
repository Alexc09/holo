import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesper/core/config/pref_keys.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/core/theme/theme_provider.dart';

/// The native splash follows the app theme: Dart reports the theme on the
/// `vesper/hotkey` channel (`setSplashTheme`, argument = HoloThemeId.name)
/// once at startup and on every change.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('vesper/hotkey');
  late List<MethodCall> calls;

  setUp(() {
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

  List<Object?> splashArgs() => calls.where((c) => c.method == 'setSplashTheme').map((c) => c.arguments).toList();

  test('startup reports the saved theme', () async {
    SharedPreferences.setMockInitialValues({PrefKeys.appThemeMode: 'midnight'});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(themeProvider);
    await settle();
    expect(splashArgs(), ['midnight']);
  });

  test('startup with nothing saved reports the default (pastel)', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(themeProvider);
    await settle();
    expect(splashArgs(), ['pastel']);
  });

  test('every theme change is reported', () async {
    SharedPreferences.setMockInitialValues({PrefKeys.appThemeMode: 'light'});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(themeProvider);
    await settle();
    await container.read(themeProvider.notifier).setTheme(HoloThemeId.opal);
    await container.read(themeProvider.notifier).setTheme(HoloThemeId.loom);
    await settle();
    expect(splashArgs(), ['light', 'opal', 'loom']);
  });

  test('a missing native handler never throws', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(themeProvider);
    await container.read(themeProvider.notifier).setTheme(HoloThemeId.midnight);
    await settle();
    expect(container.read(themeProvider), HoloThemeId.midnight);
  });
}
