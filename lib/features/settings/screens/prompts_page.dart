// Settings › Prompts: C3 PromptEditor for the summary and tagging prompts
// (saved as you type, "Saved ✓"). Reset asks in a tray with the diff, then
// "… reset to default · Undo".

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/router/holo_routes.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/prompt_editor.dart';
import '../providers/settings_provider.dart';
import '../widgets/prompt_reset_tray.dart';
import '../widgets/settings_kit.dart';
import 'settings_screen.dart';

/// The default tagging prompt depends on whether AI may suggest new tags (v1).
String defaultTagPromptFor(SettingsState s) => s.defaultTagPromptForSwitch;

class PromptsPage extends ConsumerWidget {
  const PromptsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider).valueOrNull;
    final n = ref.read(settingsProvider.notifier);
    if (s == null) {
      return const SettingsSubPageScaffold(page: SettingsPage.prompts, children: []);
    }

    void resetToast(String what, VoidCallback undo) =>
        showHoloToast(context, '$what prompt reset to default', kind: ToastKind.success, undo: undo);

    return SettingsSubPageScaffold(
      page: SettingsPage.prompts,
      children: [
        SettingsPanel(
          bottom: HoloSpace.s4,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const FieldLabel('Summary prompt'),
              PromptEditor(
                title: 'Summary prompt',
                value: s.summaryPrompt,
                placeholders: PromptPlaceholders.summary,
                defaultValue: SettingsState.defaultSummaryPrompt,
                onSaved: n.setSummaryPrompt,
                confirmReset: promptResetConfirm(PromptPlaceholders.summary),
                onReset: (before) => resetToast('Summary', () => n.setSummaryPrompt(before)),
              ),
            ],
          ),
        ),
        SettingsPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const FieldLabel('Tagging prompt'),
              PromptEditor(
                title: 'Tagging prompt',
                // A saved default shows the switch's default (what is sent).
                value: s.effectiveTagPrompt,
                placeholders: PromptPlaceholders.tagging,
                defaultValue: defaultTagPromptFor(s),
                onSaved: n.setTagPrompt,
                confirmReset: promptResetConfirm(PromptPlaceholders.tagging),
                onReset: (before) => resetToast('Tagging', () => n.setTagPrompt(before)),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
