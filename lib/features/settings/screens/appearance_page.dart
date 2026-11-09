// Settings › Appearance: the theme grid (2 columns, an odd last card centred
// at the same width) and Reduce transparency. The theme change itself is
// MaterialApp's crossfade (F1).

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/router/holo_routes.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/theme/holo_tokens.dart';
import '../../../core/theme/theme_provider.dart';
import '../../../core/widgets/glass_toasts.dart';
import '../widgets/settings_kit.dart';
import '../widgets/theme_card.dart';
import 'settings_screen.dart';

class AppearancePage extends ConsumerWidget {
  const AppearancePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(themeProvider);
    final reduce = ref.watch(reduceTransparencyProvider);

    Future<void> pick(HoloThemeId id) async {
      if (id == current) return;
      await ref.read(themeProvider.notifier).setTheme(id);
      if (context.mounted) showHoloToast(context, '${id.label} theme on', kind: ToastKind.success);
    }

    return SettingsSubPageScaffold(
      page: SettingsPage.appearance,
      children: [
        Semantics(
          label: 'Theme',
          container: true,
          // Two per row; both cards of a row are as tall as the taller one
          // (a 2-line description no longer leaves its neighbour short, Q2
          // #17). An odd last card is centred at the same width.
          child: LayoutBuilder(
            builder: (context, c) {
              final w = (c.maxWidth - HoloSpace.s3) / 2;
              const ids = HoloThemeId.values;
              Widget card(HoloThemeId id) => ThemeCard(id: id, selected: id == current, onTap: () => pick(id));
              return Column(
                spacing: HoloSpace.s3,
                children: [
                  for (var i = 0; i < ids.length; i += 2)
                    IntrinsicHeight(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: HoloSpace.s3,
                        children: [
                          SizedBox(width: w, child: card(ids[i])),
                          if (i + 1 < ids.length) SizedBox(width: w, child: card(ids[i + 1])),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        ),
        const SizedBox(height: HoloSpace.s4),
        const LegalText('Changes this phone only. It’s saved with your settings backup.'),
        const SizedBox(height: HoloSpace.s5),
        SettingsGroup(
          bottom: 0,
          children: [
            SwitchRow(
              label: 'Reduce transparency',
              help: 'Solid backgrounds instead of glass, so text is easier to read.',
              value: reduce,
              onChanged: (v) => ref.read(reduceTransparencyProvider.notifier).set(v),
            ),
          ],
        ),
      ],
    );
  }
}
