import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../../../core/config/app_text.dart';
import '../../../core/router/holo_routes.dart';
import '../../../core/widgets/glass_toasts.dart';

/// A tap that would transcribe with a speech model [providerLabel] has
/// switched off: says so, with Change model (Settings › Models & defaults).
/// Nothing is sent, and holo never picks another model itself.
void showSpeechModelEndedToast(BuildContext context, String providerLabel) => showHoloToast(
      context,
      AppText.speechModelEnded(providerLabel),
      kind: ToastKind.error,
      sub: AppText.speechModelEndedPick,
      action: ToastAction(
          AppText.changeSpeechModel, () => context.push(HoloRoutes.settingsPage(SettingsPage.models))),
    );
