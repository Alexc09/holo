// Settings › Prompts: C3 PromptEditor for the summary and tagging prompts,
// and on a phone that can run phone AI the Phone summary prompt (saved as you
// type, "Saved ✓"). Reset asks in a tray with the diff, then "… reset to
// default · Undo".

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_tuning.dart';
import '../../../core/local_ai/phone_ai_support.dart';
import '../../../core/router/holo_routes.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/prompt_editor.dart';
import '../../local_ai/services/rough_notes.dart' show roughPointsForSeconds;
import '../providers/settings_provider.dart';
import '../widgets/prompt_reset_tray.dart';
import '../widgets/settings_kit.dart';
import 'settings_screen.dart';

/// The Phone summary editor's label and note (holo v2's wording; the numbers
/// are app.json `phoneAi.roughNotes`).
const roughNotesPromptLabel = 'Phone summary prompt · Local model';
String get roughNotesPromptNote {
  final points = appTuning.phoneAi.roughNotes;
  return 'What the local model is asked for each part of a recording when it writes a summary on this phone. '
      'holo adds the part’s lines and its language around it. {max_points} is filled in for each part: about one '
      'point per ${points.secondsPerPoint} seconds of that part, from ${points.minPoints} to ${points.maxPoints}, '
      'so a short clip gets ${points.minPoints} or ${points.minPoints + 1} and each 10-minute part of a long '
      'recording gets ${roughPointsForSeconds(_tenMinutesSeconds)}. holo keeps at most that many. Cloud summaries '
      'use the Summary prompt above.';
}

const double _tenMinutesSeconds = 600;

/// The default tagging prompt depends on whether AI may suggest new tags (v1).
String defaultTagPromptFor(SettingsState s) => s.defaultTagPromptForSwitch;

class PromptsPage extends ConsumerWidget {
  const PromptsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider).valueOrNull;
    final n = ref.read(settingsProvider.notifier);
    // Only where phone AI can run; elsewhere the page is as in 1.1.7.
    final showsRoughNotes = ref.watch(phoneAiSupportProvider).valueOrNull ?? false;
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
          bottom: showsRoughNotes ? HoloSpace.s4 : 0,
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
        // What each part of a phone summary is asked on the phone.
        if (showsRoughNotes)
          SettingsPanel(
            child: Column(
              key: const ValueKey('rough-notes-prompt'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const FieldLabel(roughNotesPromptLabel),
                PromptEditor(
                  title: 'Phone summary prompt',
                  value: s.roughNotesPrompt,
                  placeholders: PromptPlaceholders.roughNotes,
                  defaultValue: SettingsState.defaultRoughNotesPrompt,
                  onSaved: n.setRoughNotesPrompt,
                  confirmReset: promptResetConfirm(PromptPlaceholders.roughNotes),
                  onReset: (before) => resetToast('Phone summary', () => n.setRoughNotesPrompt(before)),
                ),
                FieldNote(roughNotesPromptNote),
              ],
            ),
          ),
      ],
    );
  }
}
