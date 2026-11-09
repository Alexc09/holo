import 'package:flutter/material.dart';
import '../router/holo_page_transitions.dart';
import 'app_colors.dart';
import 'holo_theme_ext.dart';
import 'holo_tokens.dart';

class AppTheme {
  AppTheme._();

  /// Full Material theme for a holo theme: the generated `holoTheme(id)`
  /// (colour scheme, ripples off) plus the hand-written parts the generator
  /// doesn't emit (type roles, component themes, [HoloTheme] extension).
  static ThemeData fromMode(HoloThemeId mode, {bool reduceTransparency = false}) {
    final p = mode.palette;
    AppColors.setPalette(p);
    final holo = HoloTheme.from(p, reduceTransparency: reduceTransparency);
    final type = holo.textStyles;
    final base = holoTheme(mode);

    final controlRadius = BorderRadius.circular(HoloRadius.control);

    return base.copyWith(
      textTheme: base.textTheme.merge(type.textTheme),
      // The pastel accents are too faint for a caret; thin accent graphics
      // use accentText (`--accent-ink`).
      textSelectionTheme: TextSelectionThemeData(
        selectionColor: p.highlight,
        cursorColor: p.accentText,
        selectionHandleColor: p.accentText,
      ),
      iconTheme: IconThemeData(color: p.text, size: 24),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: p.text,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: type.barTitle,
        iconTheme: IconThemeData(color: p.text),
        // AppBar would otherwise guess the icon ink from its transparent
        // background (= light icons on every theme).
        systemOverlayStyle: holo.systemOverlay,
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: p.accent,
        foregroundColor: p.onAccent,
        elevation: 0,
        shape: const CircleBorder(),
      ),
      cardTheme: CardThemeData(
        color: p.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(HoloRadius.panel)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.surface,
        border: OutlineInputBorder(borderRadius: controlRadius, borderSide: BorderSide(color: p.line)),
        enabledBorder: OutlineInputBorder(borderRadius: controlRadius, borderSide: BorderSide(color: p.line)),
        focusedBorder: OutlineInputBorder(
          borderRadius: controlRadius,
          borderSide: BorderSide(color: p.accentText, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(borderRadius: controlRadius, borderSide: BorderSide(color: p.danger)),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: controlRadius,
          borderSide: BorderSide(color: p.danger, width: 1.5),
        ),
        labelStyle: TextStyle(color: p.textMuted),
        hintStyle: TextStyle(color: p.textSubtle),
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: p.surface,
        selectedItemColor: p.accentText,
        unselectedItemColor: p.textSubtle,
      ),
      dividerTheme: DividerThemeData(color: p.line, thickness: 1, space: 1),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: p.accentText,
        linearTrackColor: p.raised,
        circularTrackColor: Colors.transparent,
      ),
      // One calm fade for every route, incl. plain MaterialPageRoutes.
      pageTransitionsTheme: HoloPageTransitionsBuilder.theme,
      extensions: [p, holo],
    );
  }
}
