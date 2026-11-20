import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/holo_routes.dart';
import '../../../core/utils/constants.dart';
import '../../../core/widgets/morphing_tray.dart';
import 'key_tray.dart';

/// "Add key" for [model] (the model menus' greyed "Needs a key" rows): that
/// provider's key tray, growing from [origin]. Opened from a tray (the
/// Summarize tray), the tray morphs into the key tray as a step of its own,
/// and adding the key (or ← / ✕) comes back to the step it was opened from
/// (QA2 N3). An OpenAI-compatible model has its own key, added in Settings ›
/// Custom models (an open tray closes first).
Future<void> openAddKey(BuildContext context, AIModel model, {BuildContext? origin}) async {
  if (!context.mounted) return;
  final provider = model.apiProvider;
  final tray = MorphingTray.maybeOf(context);
  if (provider.perModelKey) {
    final router = GoRouter.of(context);
    tray?.close();
    await router.push(HoloRoutes.settingsPage(SettingsPage.custom));
    return;
  }
  if (tray != null) {
    tray.go(keyTrayStep(provider, returns: true));
    return;
  }
  await openKeyTray(context, provider, origin: origin);
}
