import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_tokens.dart';

/// A themed app around [child] for the C3 widget tests.
Widget c3App(
  Widget child, {
  HoloThemeId theme = HoloThemeId.pastel,
  bool reduceMotion = false,
  List<Override> overrides = const [],
}) {
  return ProviderScope(
    overrides: overrides,
    child: MaterialApp(
      theme: AppTheme.fromMode(theme),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
          child: Scaffold(body: SafeArea(child: Padding(padding: const EdgeInsets.all(16), child: child))),
        ),
      ),
    ),
  );
}
