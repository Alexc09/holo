// Settings › Prompts: C3 PromptEditor for the cloud Summary and Tagging
// prompts, and on a phone that can run phone AI the Local tagging prompt and
// the Local summary prompt (saved as you type, "Saved ✓"). Reset asks in a
// tray with the diff, then "… reset to default · Undo". A local box warns
// when its text is edited while the picked local model learned the default.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_text.dart';
import '../../../core/config/app_tuning.dart';
import '../../../core/config/phone_model_facts.dart' show PhoneModelPack;
import '../../../core/local_ai/phone_ai_support.dart';
import '../../../core/router/holo_routes.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/prompt_editor.dart';
import '../../local_ai/services/local_ai.dart' show isLocalSummaryModel, isLocalTagModel, localTextPackOrDefault;
import '../../local_ai/services/rough_notes.dart' show roughPointsForSeconds;
import '../providers/settings_provider.dart';
import '../widgets/prompt_reset_tray.dart';
import '../widgets/settings_kit.dart';
import 'settings_screen.dart';

/// The Local summary editor's label and note (holo v2's wording; the numbers
/// are app.json `phoneAi.roughNotes`).
String get roughNotesPromptLabel => AppText.localSummaryPromptLabel;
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

/// The warning under a local box: shown when its text isn't the default and
/// the local model the job runs ([pack]) learned the default prompt
/// (`strictListPrompt`); else null. [pack] is null when the job's pick is a
/// cloud model: the local prompt then feeds nothing the job runs.
String? localPromptWarning({
  required bool edited,
  required PhoneModelPack? pack,
  required String Function(String model) wording,
}) =>
    edited && pack != null && pack.strictListPrompt ? wording(pack.name) : null;

/// The Local tagging prompt's warning for [s]: only while the Tags and gists
/// pick is a local model (review note, 2026-11-26).
String? localTagPromptWarningFor(SettingsState s) => localPromptWarning(
      edited: !SettingsState.isDefaultLocalTagPrompt(s.localTagPrompt),
      pack: isLocalTagModel(s.defaultTagModel) ? localTextPackOrDefault(s.defaultTagModel) : null,
      wording: AppText.localTagPromptWarning,
    );

/// The Local summary prompt's warning for [s]: only while the Summaries pick
/// is a local model.
String? localSummaryPromptWarningFor(SettingsState s) => localPromptWarning(
      edited: s.roughNotesPrompt.trim().isNotEmpty && s.roughNotesPrompt != SettingsState.defaultRoughNotesPrompt,
      pack: isLocalSummaryModel(s.defaultSummaryModel) ? localTextPackOrDefault(s.defaultSummaryModel) : null,
      wording: AppText.localSummaryPromptWarning,
    );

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

    void resetToast(String title, VoidCallback undo) =>
        showHoloToast(context, '$title reset to default', kind: ToastKind.success, undo: undo);
    final localTagWarning = localTagPromptWarningFor(s);
    final localSummaryWarning = localSummaryPromptWarningFor(s);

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
                onReset: (before) => resetToast('Summary prompt', () => n.setSummaryPrompt(before)),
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
                onReset: (before) => resetToast('Tagging prompt', () => n.setTagPrompt(before)),
              ),
              FieldNote(showsRoughNotes ? AppText.tagPromptCloudNoteLocal : AppText.tagPromptCloudNote),
            ],
          ),
        ),
        // What the local models are asked when they tag on the phone.
        if (showsRoughNotes)
          SettingsPanel(
            bottom: HoloSpace.s4,
            child: Column(
              key: const ValueKey('local-tag-prompt'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FieldLabel(AppText.localTagPromptLabel),
                PromptEditor(
                  title: AppText.localTagPromptTitle,
                  // A blank or default shows the switch's local default (what is sent).
                  value: s.effectiveLocalTagPrompt,
                  placeholders: PromptPlaceholders.tagging,
                  defaultValue: s.defaultLocalTagPromptForSwitch,
                  onSaved: n.setLocalTagPrompt,
                  confirmReset: promptResetConfirm(PromptPlaceholders.tagging),
                  onReset: (before) => resetToast(AppText.localTagPromptTitle, () => n.setLocalTagPrompt(before)),
                ),
                FieldNote(AppText.localTagPromptNote),
                if (localTagWarning != null)
                  FieldNote(localTagWarning, key: const ValueKey('local-tag-prompt-warning'), error: true),
              ],
            ),
          ),
        // What each part of a local summary is asked on the phone.
        if (showsRoughNotes)
          SettingsPanel(
            child: Column(
              key: const ValueKey('rough-notes-prompt'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FieldLabel(roughNotesPromptLabel),
                PromptEditor(
                  title: AppText.localSummaryPromptTitle,
                  value: s.roughNotesPrompt,
                  placeholders: PromptPlaceholders.roughNotes,
                  defaultValue: SettingsState.defaultRoughNotesPrompt,
                  onSaved: n.setRoughNotesPrompt,
                  confirmReset: promptResetConfirm(PromptPlaceholders.roughNotes),
                  onReset: (before) =>
                      resetToast(AppText.localSummaryPromptTitle, () => n.setRoughNotesPrompt(before)),
                ),
                FieldNote(roughNotesPromptNote),
                if (localSummaryWarning != null)
                  FieldNote(localSummaryWarning, key: const ValueKey('local-summary-prompt-warning'), error: true),
              ],
            ),
          ),
      ],
    );
  }
}
