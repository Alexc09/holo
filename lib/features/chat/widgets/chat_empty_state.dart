import 'package:flutter/material.dart';

import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/holo_logo.dart';

/// Suggested questions for an empty chat.
List<String> chatSuggestions({String? firstSpeaker}) => [
      'What were the action items?',
      'Summarize this in 3 bullet points',
      if (firstSpeaker != null && firstSpeaker.trim().isNotEmpty) 'What did ${firstSpeaker.trim()} decide or ask for?',
      'Draft a follow-up email',
    ];

/// "What would you like to know?" + suggestion chips (nothing below them).
class ChatEmptyState extends StatelessWidget {
  const ChatEmptyState({
    super.key,
    required this.title,
    required this.hasSummary,
    required this.suggestions,
    required this.onPick,
  });

  final String title;
  final bool hasSummary;
  final List<String> suggestions;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    // `.chat-empty`: 16 dp padding-top, 16 dp gaps.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: HoloSpace.s4),
        const HoloLogo(gradient: true, size: 32),
        const SizedBox(height: HoloSpace.s4),
        Text('What would you like to know?', style: t.screenTitle),
        const SizedBox(height: HoloSpace.s4),
        Text(
          'Answers use only the transcript${hasSummary ? ' and summary' : ''} of “$title”. '
          'Each one links to the moment it came from and shows what it cost.',
          style: t.secondary,
        ),
        const SizedBox(height: HoloSpace.s4),
        Wrap(
          spacing: HoloSpace.s2,
          runSpacing: HoloSpace.s2,
          children: [
            for (final q in suggestions)
              HoloPressable(
                onTap: () => onPick(q),
                semanticLabel: 'Ask: $q',
                focusRadius: HoloRadius.pill,
                child: Container(
                  constraints: const BoxConstraints(minHeight: HoloSpace.touchTargetMin),
                  padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4, vertical: HoloSpace.s2),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(HoloRadius.pill),
                    border: Border.all(color: holo.lineStrong),
                  ),
                  // A Row centres the label in the 44 dp pill (a bare Text in
                  // a min-height box paints at its top), as the other pills do.
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [Flexible(child: Text(q, style: t.chip.copyWith(fontWeight: FontWeight.w400, color: holo.text)))],
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
