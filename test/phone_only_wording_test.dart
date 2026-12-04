// With AI on this phone only (1.1.8, QA Bug 6), texts that described the
// cloud say what's true on the phone: Home's empty state promises no summary
// or Ask, setup's Done step no summary style, and Voice profiles and Before
// you save say nothing is sent. In the cloud they're unchanged; in Phone and
// cloud the voice texts say both.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/core/widgets/toast_host.dart';
import 'package:holo/features/home/widgets/home_empty_state.dart';
import 'package:holo/features/local_ai/providers/ai_place.dart';
import 'package:holo/features/onboarding/widgets/onboarding_done_page.dart';
import 'package:holo/features/voices/models/voice_models.dart';
import 'package:holo/features/voices/providers/voice_providers.dart';
import 'package:holo/features/voices/screens/voice_profiles_page.dart';
import 'package:holo/features/voices/widgets/voice_consent.dart';

Future<void> _pump(WidgetTester tester, Widget page, {AiPlace place = AiPlace.cloud}) async {
  final sarah = VoicePerson(
    profile: VoiceProfile(id: 'vp-sarah', name: 'Sarah', colorIndex: 2, sortOrder: 0, createdAt: DateTime(2026, 11, 20)),
    clips: const [],
  );
  await tester.pumpWidget(ProviderScope(
    overrides: [
      aiPlaceProvider.overrideWith((ref) => AiPlaceNotifier.fixed(place)),
      voicePeopleProvider.overrideWith((ref) => Stream.value([sarah])),
    ],
    child: MaterialApp(
      theme: AppTheme.fromMode(HoloThemeId.light),
      builder: (context, child) => ToastHost(controller: GlassToasts(), child: child!),
      home: page,
    ),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

Widget _box(Widget child) => Scaffold(body: SingleChildScrollView(child: child));

/// Finds a text (plain or rich) whose whole text contains [part].
Finder _textWith(String part) =>
    find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().contains(part));

void main() {
  testWidgets('Home empty state: no summary or Ask on this phone only', (tester) async {
    await _pump(tester, _box(HomeEmptyState(onImport: () {}, short: false)));
    expect(find.text('Tap Record and talk. holo writes it down and sums it up. You can ask it questions too.'),
        findsOneWidget);
    await _pump(tester, _box(HomeEmptyState(onImport: () {}, short: false, phoneOnly: true)));
    expect(find.text('Tap Record and talk. holo writes it down on this phone, free and offline.'), findsOneWidget);
    expect(_textWith('sums it up'), findsNothing);
  });

  testWidgets('setup Done: no summary style on this phone only', (tester) async {
    await _pump(tester, OnboardingDonePage(onFinish: () {}, finishing: false));
    expect(_textWith('Default with the standard summary style. Change either in Settings'), findsOneWidget);
    await _pump(tester, OnboardingDonePage(onFinish: () {}, finishing: false, phoneOnly: true));
    expect(_textWith('New recordings are saved to Default. Change it in Settings, or manage folders'), findsOneWidget);
    expect(_textWith('summary style'), findsNothing);
  });

  testWidgets('setup Done: a screen reader names the Open library button where the menu icon is', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester, OnboardingDonePage(onFinish: () {}, finishing: false));
    expect(
        find.bySemanticsLabel('New recordings are saved to Default with the standard summary style. Change either in '
            'Settings, or manage folders with the Open library button on Home.'),
        findsOneWidget);
    await _pump(tester, OnboardingDonePage(onFinish: () {}, finishing: false, phoneOnly: true));
    expect(
        find.bySemanticsLabel('New recordings are saved to Default. Change it in Settings, or manage folders with the '
            'Open library button on Home.'),
        findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'the\s+/?\s*menu')), findsNothing);
    handle.dispose();
  });

  for (final (place, sent) in [
    (AiPlace.cloud, 'Voices are sent only to your speech-to-text provider, when a transcription uses them.'),
    (AiPlace.phone, 'holo matches voices on this phone: nothing is sent.'),
    (AiPlace.both, 'A cloud transcription sends voices only to your speech-to-text provider; on this phone, nothing is sent.'),
  ]) {
    testWidgets('Voice profiles · ${place.label}: who hears the voices', (tester) async {
      await _pump(tester, const VoiceProfilesPage(), place: place);
      expect(find.text('Before transcribing, tick the saved people who speak in it. holo uses their voices to match audio.'),
          findsOneWidget);
      expect(_textWith('restoring one replaces them all. $sent A voice can identify someone'), findsOneWidget);
    });
  }

  for (final (place, sent) in [
    (AiPlace.cloud, 'They go to your speech-to-text provider only when a transcription uses them.'),
    (AiPlace.phone, 'holo matches them on this phone: nothing is sent.'),
    (AiPlace.both, 'A cloud transcription sends them only to your speech-to-text provider; on this phone, nothing is sent.'),
  ]) {
    testWidgets('Before you save · ${place.label}: who hears the clips', (tester) async {
      await _pump(tester, _box(Builder(builder: voiceConsentStep(onAccept: () {}).builder)), place: place);
      expect(find.text('Clips stay on this phone and in your backups. $sent'), findsOneWidget);
    });
  }
}
