import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:vesper/core/config/pref_keys.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/splash_theme.dart';
import 'holo_tokens.dart';

/// Parses a saved theme id. The persisted values are the [HoloThemeId] names;
/// v1 saved `darkGlass` / `light` / `pastel` / `midnight`, which are still
/// valid names, and the legacy `dark` means `darkGlass`. Anything
/// else falls back to `pastel` (Pastel Sky). Never throws.
HoloThemeId parseThemeId(String? saved) {
  if (saved == 'dark') return HoloThemeId.darkGlass;
  return HoloThemeId.fromName(saved);
}

class ThemeNotifier extends Notifier<HoloThemeId> {
  static const _key = PrefKeys.appThemeMode;

  @override
  HoloThemeId build() {
    _load();
    return HoloThemeId.pastel;
  }

  void _load() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_key);
    if (saved != null) {
      state = parseThemeId(saved);
    }
    // Once per start, so the next cold-start splash matches (Android 13+).
    SplashTheme.apply(saved != null ? parseThemeId(saved) : HoloThemeId.pastel);
  }

  Future<void> setTheme(HoloThemeId mode) async {
    state = mode;
    SplashTheme.apply(mode);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, mode.name);
  }
}

final themeProvider = NotifierProvider<ThemeNotifier, HoloThemeId>(
  ThemeNotifier.new,
);

/// Settings › Appearance › "Reduce transparency". When on, every glass
/// surface is solid (see `HoloTheme.solidGlass`). Default off.
class ReduceTransparencyNotifier extends Notifier<bool> {
  static const _key = PrefKeys.reduceTransparency;

  @override
  bool build() {
    _load();
    return false;
  }

  void _load() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getBool(_key);
    if (saved != null) state = saved;
  }

  Future<void> set(bool value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key, value);
  }
}

final reduceTransparencyProvider =
    NotifierProvider<ReduceTransparencyNotifier, bool>(
  ReduceTransparencyNotifier.new,
);
