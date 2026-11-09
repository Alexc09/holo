// PromptEditor's `confirmReset` for Settings › Prompts: a morphing tray with
// the line diff (C3 PromptDiffView) and Cancel / Reset.

import 'package:flutter/material.dart';

import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/morphing_tray.dart';
import '../../../core/widgets/prompt_editor.dart';
import 'settings_kit.dart';

/// Builds a [PromptResetConfirm] for prompts with [placeholders].
PromptResetConfirm promptResetConfirm(List<String> placeholders) =>
    (context, current, def) async {
      final ok = await MorphingTray.show<bool>(
        context,
        step: TrayStep(
          title: 'Reset to default?',
          builder: (_) => PromptResetStep(before: current, after: def, placeholders: placeholders),
        ),
      );
      return ok ?? false;
    };

class PromptResetStep extends StatelessWidget {
  const PromptResetStep({super.key, required this.before, required this.after, required this.placeholders});
  final String before;
  final String after;
  final List<String> placeholders;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final tray = MorphingTray.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(HoloSpace.s3),
          decoration: BoxDecoration(color: h.surface, borderRadius: BorderRadius.circular(HoloRadius.control)),
          child: PromptDiffView(before: before, after: after, placeholders: placeholders),
        ),
        TrayActions(
          children: [
            HoloButton(label: 'Cancel', kind: HoloButtonKind.text, onTap: () => tray.close(false)),
            HoloButton(label: 'Reset', autofocus: true, onTap: () => tray.close(true)),
          ],
        ),
      ],
    );
  }
}
