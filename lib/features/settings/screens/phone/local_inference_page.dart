// Settings › Local inference (1.1.8, route id `phone`; HANDOFF 6.12). Only
// where PhoneAiSupport says this phone can run phone AI: the route sends
// other phones to the Settings index (settingsPageRedirect).

import 'package:flutter/widgets.dart';

import '../../../../core/router/holo_routes.dart';
import '../settings_screen.dart';

class LocalInferencePage extends StatelessWidget {
  const LocalInferencePage({super.key});

  @override
  Widget build(BuildContext context) => const SettingsSubPageScaffold(page: SettingsPage.phone, children: []);
}
