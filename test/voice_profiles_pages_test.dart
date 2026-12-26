// Voice profiles (P1a): the list, its empty state and a person's page build
// without layout errors on a phone and a tablet, in a light and a dark theme.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/core/widgets/toast_host.dart';
import 'package:holo/features/voices/models/voice_models.dart';
import 'package:holo/features/voices/providers/voice_providers.dart';
import 'package:holo/features/home/widgets/tray_pieces.dart';
import 'package:holo/features/voices/screens/voice_profile_screen.dart';
import 'package:holo/features/voices/screens/voice_profiles_page.dart';

ProfileClip _clip(String id, String profileId, int ms, VoiceClipSource source, {String? title, int? at}) => ProfileClip(
      id: id,
      profileId: profileId,
      fileName: '$profileId/$id.m4a',
      durationMs: ms,
      source: source,
      sourceTitle: title,
      sourceStartMs: at,
      orderIndex: 0,
      createdAt: DateTime(2026, 11, 20),
    );

VoicePerson _person(String id, String name, int color, List<ProfileClip> clips) => VoicePerson(
      profile: VoiceProfile(id: id, name: name, colorIndex: color, sortOrder: 0, createdAt: DateTime(2026, 11, 20)),
      clips: clips,
    );

final _people = [
  _person('vp-sarah', 'Sarah', 2, [
    _clip('c1', 'vp-sarah', 9000, VoiceClipSource.recording, title: 'Weekly product sync', at: 96000),
    _clip('c2', 'vp-sarah', 7000, VoiceClipSource.recording, title: 'Weekly product sync', at: 172000),
    _clip('c3', 'vp-sarah', 8000, VoiceClipSource.live),
  ]),
  _person('vp-mike', 'Mike', 3, [_clip('c4', 'vp-mike', 12000, VoiceClipSource.live)]),
  _person('vp-emily', 'Emily', 4, [
    _clip('c5', 'vp-emily', 12000, VoiceClipSource.live),
    _clip('c6', 'vp-emily', 9000, VoiceClipSource.file, title: 'emily-voicemail.m4a'),
    _clip('c7', 'vp-emily', 9000, VoiceClipSource.live),
  ]),
];

Future<void> _pump(WidgetTester tester, Widget page, List<VoicePerson> people, HoloThemeId theme, Size size) async {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      voicePeopleProvider.overrideWith((ref) => Stream.value(people)),
      voicePersonProvider.overrideWith((ref, id) => Stream.value(people.where((p) => p.id == id).firstOrNull)),
    ],
    child: MaterialApp(
      theme: AppTheme.fromMode(theme),
      builder: (context, child) => ToastHost(controller: GlassToasts(), child: child!),
      home: page,
    ),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  for (final (theme, size) in [
    (HoloThemeId.light, const Size(360, 780)),
    (HoloThemeId.midnight, const Size(800, 1280)),
  ]) {
    testWidgets('list · ${theme.name} · ${size.width.toInt()}', (tester) async {
      await _pump(tester, const VoiceProfilesPage(), _people, theme, size);
      expect(tester.takeException(), isNull);
      expect(find.text('Sarah'), findsOneWidget);
      expect(find.text('3 clips · 24 s of 30 s'), findsOneWidget);
      expect(find.text('3 clips · Full'), findsOneWidget);
      expect(find.text('IMPORT AND EXPORT'), findsOneWidget);
    });

    testWidgets('empty list · ${theme.name}', (tester) async {
      await _pump(tester, const VoiceProfilesPage(), const [], theme, size);
      expect(tester.takeException(), isNull);
      expect(find.text('No voices saved yet'), findsOneWidget);
      expect(find.text('Only save people who’ve agreed.'), findsOneWidget);
      expect(find.text('Import from a file'), findsOneWidget);
    });

    testWidgets('person page · ${theme.name}', (tester) async {
      await _pump(tester, const VoiceProfileScreen(profileId: 'vp-sarah'), _people, theme, size);
      expect(tester.takeException(), isNull);
      expect(find.text('24 s of 30 s'), findsOneWidget);
      expect(find.text('Play as the AI hears it'), findsOneWidget);
      expect(find.textContaining('The pauses don’t count toward the 30 s.'), findsOneWidget);
      expect(find.text('1:36 · 9 s'), findsOneWidget);
      expect(find.text('Recorded live'), findsOneWidget);
      expect(find.text('Delete this person'), findsOneWidget);
    });
  }

  testWidgets('Rename: the shared rename window, and its empty error', (tester) async {
    await _pump(tester, const VoiceProfileScreen(profileId: 'vp-sarah'), _people, HoloThemeId.light, const Size(360, 780));
    await tester.tap(find.bySemanticsLabel(RegExp('Rename')).first);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final step = find.byType(TrayRenameStep);
    for (final t in ['Name', 'Cancel', 'Save']) {
      expect(find.descendant(of: step, matching: find.text(t)), findsOneWidget, reason: t);
    }
    await tester.enterText(find.byType(TextField), '');
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(find.text('Enter a name.'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(step, findsNothing);
  });

  testWidgets('a deleted person', (tester) async {
    await _pump(tester, const VoiceProfileScreen(profileId: 'gone'), _people, HoloThemeId.light, const Size(360, 780));
    expect(find.text('This person was deleted'), findsOneWidget);
  });
}
