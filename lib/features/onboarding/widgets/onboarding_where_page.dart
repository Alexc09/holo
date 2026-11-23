// Where should holo run AI? (HANDOFF 6.1 "three branches"), asked first on
// a phone that can run phone AI: On this phone · In the cloud (your own
// key) · Both. In the cloud is picked at first (user decision 2026-11-21;
// the design picks Both). The phone skips the data-use agreement and the
// key steps; Both asks for a key for summaries and Ask only
// (OnboardingState.flow). Arrow keys move and pick, as Android radio groups
// do.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_text.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/holo_icon.dart';
import '../providers/onboarding_provider.dart';
import 'onboarding_choice.dart';
import 'onboarding_kit.dart';

/// The Where choices, in order: (place, title, what it does, glyph). Both
/// starts with the phone for transcripts and tags; each job's model can then
/// be picked (its line is Settings' own, AppText.whereBothSub).
List<(AiPlace, String, String, HoloIcons)> get whereChoices => [
  (AiPlace.phone, 'On this phone', 'Transcripts, speakers, tags, gist. Nothing leaves your phone. No key.', HoloIcons.lock),
  (
    AiPlace.cloud,
    'In the cloud (your own key)',
    'Everything, including summaries and Ask. Best for other languages.',
    HoloIcons.globe,
  ),
  (AiPlace.both, AiPlace.both.label, AppText.whereBothSub, HoloIcons.merge),
];

/// The line under Continue: what comes next.
String whereNextLine(AiPlace place) => switch (place) {
      AiPlace.phone => 'Next: download the phone models. No key needed.',
      AiPlace.cloud => 'Next: how your data is used, then your key.',
      AiPlace.both => 'Next: the phone models, then a key for summaries and Ask.',
    };

class OnboardingWherePage extends ConsumerWidget {
  const OnboardingWherePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final place = ref.watch(onboardingProvider.select((s) => s.place)) ?? AiPlace.cloud;
    final notifier = ref.read(onboardingProvider.notifier);
    return WhereView(
      place: place,
      onPick: notifier.pickPlace,
      onContinue: () => notifier.next(from: OnboardingStep.where),
    );
  }
}

/// The Where page itself (a Help demo can draw it too).
class WhereView extends StatefulWidget {
  const WhereView({super.key, required this.place, required this.onPick, required this.onContinue});

  final AiPlace place;
  final ValueChanged<AiPlace> onPick;
  final VoidCallback onContinue;

  @override
  State<WhereView> createState() => _WhereViewState();
}

class _WhereViewState extends State<WhereView> {
  late final _nodes = {for (final c in whereChoices) c.$1: FocusNode(debugLabel: 'where-${c.$1.name}')};

  @override
  void dispose() {
    for (final n in _nodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  /// Arrows move and pick (roving focus), wrapping round.
  KeyEventResult _onKey(AiPlace from, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final step = switch (e.logicalKey) {
      LogicalKeyboardKey.arrowDown || LogicalKeyboardKey.arrowRight => 1,
      LogicalKeyboardKey.arrowUp || LogicalKeyboardKey.arrowLeft => -1,
      _ => 0,
    };
    if (step == 0) return KeyEventResult.ignored;
    final i = whereChoices.indexWhere((c) => c.$1 == from);
    final to = whereChoices[(i + step) % whereChoices.length].$1;
    HoloHaptics.selection();
    widget.onPick(to);
    _nodes[to]!.requestFocus();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final place = widget.place;
    return ObPage(
      body: [
        const ObTitle('Where should holo run AI?'),
        const ObLead(
          'On this phone works offline and understands Mandarin and English. '
          'You can change this later in Settings.',
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (p, title, sub, glyph) in whereChoices) ...[
              if (p != whereChoices.first.$1) const SizedBox(height: HoloSpace.s2),
              ObChoice(
                key: ValueKey('where-${p.name}'),
                selected: place == p,
                title: title,
                sub: sub,
                subMaxLines: 3,
                meta: '',
                stackAbove: 0,
                glyph: glyph,
                focusNode: _nodes[p],
                onKeyEvent: (_, e) => _onKey(p, e),
                onTap: () => widget.onPick(p),
              ),
            ],
          ],
        ),
      ],
      footer: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ObPrimaryButton(label: 'Continue', onPressed: widget.onContinue),
          const SizedBox(height: HoloSpace.s2),
          Semantics(
            liveRegion: true,
            child: Text(
              whereNextLine(place),
              textAlign: TextAlign.center,
              style: h.textStyles.secondary.copyWith(color: h.textMuted, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }
}
