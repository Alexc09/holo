// Settings › Voice profiles (design v2-voice.js `vpListBody`, v2-voice.css
// "Settings › Voice profiles", HANDOFF §6.15 "List", FOR_CODE_AGENT D1 note
// 27). One line on what profiles do; each person with their 30 s bar; Add a
// person; IMPORT AND EXPORT; the footnote. Empty: what a profile does,
// "Only save people who've agreed.", Add a person, Import from a file.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/holo_routes.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/motion/motion.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../local_ai/providers/ai_place.dart' show AiPlace, aiPlaceProvider;
import '../../settings/screens/settings_screen.dart' show SettingsSubPageScaffold;
import '../../settings/widgets/settings_kit.dart';
import '../../transcription/widgets/recording_trays.dart' show SpeakerAvatar;
import '../../transcription/widgets/transcript_states.dart' show HoloTextButton;
import '../models/voice_models.dart';
import '../providers/voice_providers.dart';
import '../widgets/add_clip_flow.dart';
import '../widgets/voice_bar.dart';
import '../widgets/voice_io_trays.dart';

class VoiceProfilesPage extends ConsumerWidget {
  const VoiceProfilesPage({super.key});

  void _addPerson(BuildContext context, WidgetRef ref, BuildContext origin) =>
      showAddClipFlow(context, ref, start: const AddClipPickSource(newPersonOnly: true), origin: origin);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final people = ref.watch(voicePeopleProvider).valueOrNull;
    // Who hears the voices follows Where AI runs (QA 1.1.8 Bug 6; Help › Name speakers).
    final whereSent = switch (ref.watch(aiPlaceProvider)) {
      AiPlace.cloud => 'Voices are sent only to your speech-to-text provider, when a transcription uses them.',
      AiPlace.phone => 'holo matches voices on this phone: nothing is sent.',
      AiPlace.both =>
        'A cloud transcription sends voices only to your speech-to-text provider; on this phone, nothing is sent.',
    };
    return SettingsSubPageScaffold(
      page: SettingsPage.voices,
      children: [
        // Loading: nothing yet, so the empty state never flashes.
        if (people != null && people.isEmpty)
          VoiceEmptyState(
            title: 'No voices saved yet',
            body: 'Save a few seconds of someone’s voice, and holo can put their name on what they say in a transcript.',
            agree: true,
            actions: [
              Builder(
                builder: (origin) => HoloButton(
                  label: 'Add a person',
                  icon: HoloIcons.plus,
                  onTap: () => _addPerson(context, ref, origin),
                ),
              ),
              Builder(
                builder: (origin) => HoloTextButton(
                  label: 'Import from a file',
                  icon: HoloIcons.upload,
                  onTap: () => startVoiceImport(context, ref, origin: origin),
                ),
              ),
            ],
          )
        else if (people != null) ...[
          const SheetSub(
            'Before transcribing, tick the saved people who speak in it. holo uses their voices to name them.',
          ),
          SettingsGroup(
            bottom: HoloSpace.s3,
            children: [
              for (final p in people) _PersonRow(person: p, onTap: () => context.push(HoloRoutes.voiceProfile(p.id))),
            ],
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Builder(
              builder: (origin) => HoloButton(
                label: 'Add a person',
                icon: HoloIcons.plus,
                kind: HoloButtonKind.outline,
                onTap: () => _addPerson(context, ref, origin),
              ),
            ),
          ),
          const SizedBox(height: HoloSpace.s6),
          const GroupLabel('Import and export'),
          SettingsGroup(
            children: [
              Builder(
                builder: (origin) => SettingsRow(
                  leading: HoloIcon(HoloIcons.download, size: 22, color: context.holo.accentInk),
                  label: 'Export',
                  help: 'Pick who goes in a file for another phone',
                  onTap: () => showVoiceExportTray(context, ref, origin: origin),
                ),
              ),
              Builder(
                builder: (origin) => SettingsRow(
                  leading: HoloIcon(HoloIcons.upload, size: 22, color: context.holo.accentInk),
                  label: 'Import',
                  help: 'Add people from a voice profiles file',
                  onTap: () => startVoiceImport(context, ref, origin: origin),
                ),
              ),
            ],
          ),
          LegalText(
            'Voices stay on this phone and in your backups. A full backup always has every voice profile, and '
            'restoring one replaces them all. $whereSent A voice can identify someone, so only save people '
            'who’ve agreed.',
          ),
        ],
      ],
    );
  }
}

/// `.row-item.vp-row`: avatar 40 · name, the 30 s bar, "3 clips · 24 s of
/// 30 s" · chevron.
class _PersonRow extends StatelessWidget {
  const _PersonRow({required this.person, required this.onTap});
  final VoicePerson person;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final use = voicePersonUse(person);
    return HoloPressable(
      onTap: onTap,
      semanticLabel: person.name,
      semanticValue: use,
      scale: HoloMotionFixes.rowPressScale,
      focusRadius: 0,
      child: Container(
        constraints: const BoxConstraints(minHeight: 64),
        color: h.surface,
        padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4, vertical: HoloSpace.s3),
        child: Row(
          children: [
            SpeakerAvatar(name: person.name, color: h.speakerColorAt(person.profile.colorIndex), size: 40),
            const SizedBox(width: HoloSpace.s3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(person.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: rowLabelStyle(h)),
                  VoiceBar(
                    clipMs: [for (final c in person.clips) c.durationMs],
                    colorIndex: person.profile.colorIndex,
                    inGroup: true,
                  ),
                  Text(use, style: HoloType.tabular(rowHelpStyle(h))),
                ],
              ),
            ),
            const SizedBox(width: HoloSpace.s3),
            HoloIcon(HoloIcons.chevRight, size: 20, color: h.textSubtle),
          ],
        ),
      ),
    );
  }
}

/// `.empty` on a Settings page: the users icon in an accent-soft disc, the
/// title, the line, optionally "Only save people who've agreed." and actions.
/// Also the person page's "This person was deleted".
class VoiceEmptyState extends StatelessWidget {
  const VoiceEmptyState({super.key, required this.title, required this.body, this.agree = false, this.actions = const []});

  final String title;
  final String body;

  /// The shield line "Only save people who've agreed." (`.vp-agree`).
  final bool agree;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final t = h.textStyles;
    return Padding(
      padding: const EdgeInsets.only(top: HoloSpace.s6),
      child: Column(
        children: [
          ExcludeSemantics(
            child: Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(color: h.accentSoft, shape: BoxShape.circle),
              alignment: Alignment.center,
              child: HoloIcon(HoloIcons.users, size: 30, color: h.accentInk),
            ),
          ),
          const SizedBox(height: HoloSpace.s3),
          Semantics(header: true, child: Text(title, textAlign: TextAlign.center, style: t.barTitle)),
          const SizedBox(height: HoloSpace.s2),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Text(body, textAlign: TextAlign.center, style: t.secondary.copyWith(height: 1.5)),
          ),
          if (agree) ...[
            const SizedBox(height: HoloSpace.s3),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                HoloIcon(HoloIcons.shield, size: 18, color: h.accentInk),
                const SizedBox(width: HoloSpace.s2),
                Flexible(
                  child: Text(
                    'Only save people who’ve agreed.',
                    style: t.secondary.copyWith(color: h.text, fontWeight: FontWeight.w500),
                  ),
                ),
              ],
            ),
          ],
          for (final a in actions) ...[const SizedBox(height: HoloSpace.s2), a],
        ],
      ),
    );
  }
}
