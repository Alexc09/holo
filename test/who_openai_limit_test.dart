// D3 (HANDOFF §6.16, FOR_CODE_AGENT D3 notes 16–22): OpenAI's limit of 4
// people in "Any known speakers?".
// - Under the limit: the quiet "OpenAI takes up to 4 people · 2 ticked"
//   (no count with nobody ticked).
// - At it: "That’s 4, the most OpenAI allows." in a live region, the help
//   line and Change model; people past it at 60 %, read as unavailable but
//   still tappable.
// - A 5th tap: nothing ticked, a light haptic, the notice re-announced and
//   flashed for 0.9 s, the chip shaken (not with reduced motion).
// - Change model: the Settings Transcription menu over the tray (cloud
//   groups, keyless rows greyed, the "Also changes…" note); a pick saves the
//   app-wide setting, redraws the picker, toasts "Model saved" and focuses
//   Transcribe. Gemini adds Why?, whose step × and Escape return with the
//   ticks kept.
// - Fits at 320 and 412 dp with 2.0x text, light and midnight.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/widgets/full_screen_overlay.dart' show HoloPressable, HoloRoundButton;
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/voices/services/voice_repository.dart';
import 'package:holo/features/voices/widgets/who_is_in.dart';
import 'package:holo/features/voices/widgets/who_limit_note.dart';

import 'screens/harness.dart';

const _names = ['Sarah', 'Mike', 'Emily', 'David', 'Chris'];
const _full = 'That’s 4, the most OpenAI allows.';
const _help = 'Untick someone to swap, or use another speech-to-text model.';

String _speechName(ApiProvider p) =>
    AppConstants.transcriptionModels.firstWhere((m) => m.apiProvider == p).displayName;

void main() {
  late List<String> haptics;

  /// "Any known speakers?" (the sheet after a stop), on OpenAI's speech model
  /// (the demo default), with [ticked] of the five people pre-ticked.
  Future<ScreenHarness> open(
    WidgetTester tester, {
    int ticked = 4,
    HoloThemeId theme = HoloThemeId.light,
    bool reducedMotion = true,
    double? width,
    bool bigText = false,
    bool geminiKey = false,
  }) async {
    await loadAppFonts();
    if (bigText) {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    }
    late String recId;
    final h = await ScreenHarness.pump(
      tester,
      theme: theme,
      reducedMotion: reducedMotion,
      online: false, // closing the sheet starts a job: it parks as "Waiting for a connection"
      seedExtra: (db) async {
        final repo = VoiceProfileRepository(db);
        final ids = <String>[];
        for (final n in _names) {
          ids.add((await repo.createPerson(n)).id);
        }
        recId = (await db.getAllRecordings()).first.id;
        await db.setVoicePick(recId, ids.take(ticked).toList());
      },
    );
    if (width != null) tester.view.physicalSize = Size(width * kDpr, kPhysical.height);
    expect(h.container.read(settingsProvider).valueOrNull?.defaultTranscriptionModel,
        AppConstants.transcriptionModels.firstWhere((m) => m.apiProvider == ApiProvider.openai).id,
        reason: 'the demo speech model is OpenAI’s');
    if (geminiKey) {
      await h.container.read(settingsProvider.notifier).saveApiKey(ApiProvider.gemini.secureStorageKey, 'test-gemini');
    }
    haptics = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') haptics.add(call.arguments as String);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final nav = h.router.routerDelegate.navigatorKey.currentContext!;
    unawaited(showWhoWasSpeakingSheet(nav, recordingId: recId));
    await h.settle(900);
    haptics.clear(); // the tray's own opening haptic
    return h;
  }

  Finder chip(String name) => find.ancestor(of: find.text(name), matching: find.byType(HoloPressable)).first;
  bool ticked(WidgetTester tester, String name) => tester.widget<HoloPressable>(chip(name)).selected!;
  Color panelColor(WidgetTester tester) {
    final box = tester.widget<AnimatedContainer>(
        find.descendant(of: find.byType(WhoLimitNote), matching: find.byType(AnimatedContainer)).first);
    return (box.decoration! as BoxDecoration).color!;
  }

  testWidgets('under the limit: a quiet count, none with nobody ticked', (tester) async {
    try {
      var h = await open(tester, ticked: 2);
      expect(find.text('OpenAI takes up to 4 people · 2 ticked'), findsOneWidget);
      expect(find.text(_full), findsNothing);
      expect(find.text('Change model'), findsNothing);
      await h.tap(chip('Sarah'), settleMs: 300);
      expect(find.text('OpenAI takes up to 4 people · 1 ticked'), findsOneWidget);
      await h.tap(chip('Mike'), settleMs: 300);
      expect(find.text('OpenAI takes up to 4 people'), findsOneWidget, reason: 'nobody ticked: no count');
      await ScreenHarness.finish(tester);
      h = await open(tester, ticked: 0);
      expect(find.text('OpenAI takes up to 4 people'), findsOneWidget);
    } finally {
      await ScreenHarness.finish(tester);
    }
  });

  testWidgets('at the limit: the notice (live region), Change model, the 5th faded but tappable', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      final h = await open(tester, ticked: 3);
      expect(find.text(_full), findsNothing);
      await h.tap(chip('David'), settleMs: 300);
      expect(find.text(_full), findsOneWidget);
      expect(find.text(_help), findsOneWidget);
      expect(find.textContaining('OpenAI takes up to'), findsNothing);
      final title = tester.widget<Text>(find.text(_full));
      expect(title.style!.fontWeight, FontWeight.w500);
      expect(title.style!.color, HoloThemeId.light.palette.text);
      expect(panelColor(tester), HoloThemeId.light.palette.surface);

      final notice = tester.getSemantics(find.text(_full));
      expect(notice, isSemantics(isLiveRegion: true));
      expect(notice.label, contains(_help));

      final change = find.ancestor(of: find.text('Change model'), matching: find.byType(HoloPressable)).first;
      expect(tester.getSize(change).height, greaterThanOrEqualTo(44));
      expect(tester.getSemantics(change), isSemantics(label: 'Change model', isButton: true, isEnabled: true));

      // Chris: 60 %, unavailable to screen readers, still a button with a tap.
      final opacity = tester.widget<Opacity>(find.ancestor(of: chip('Chris'), matching: find.byType(Opacity)).first);
      expect(opacity.opacity, .6);
      final chris = tester.getSemantics(chip('Chris'));
      expect(chris, isSemantics(label: 'Chris', isButton: true, hasEnabledState: true, isEnabled: false, hasTapAction: true));
      expect(tester.widget<HoloPressable>(chip('Chris')).onTap, isNotNull);
      // A ticked chip stays fully on.
      final sarahOpacity =
          tester.widget<Opacity>(find.ancestor(of: chip('Sarah'), matching: find.byType(Opacity)).first);
      expect(sarahOpacity.opacity, 1);

      // Untick one: under the limit again, Chris is back to normal.
      await h.tap(chip('Sarah'), settleMs: 300);
      expect(find.text(_full), findsNothing);
      expect(find.text('OpenAI takes up to 4 people · 3 ticked'), findsOneWidget);
    } finally {
      await ScreenHarness.finish(tester);
      semantics.dispose();
    }
  });

  testWidgets('a 5th tap: nothing ticked, haptic, read out again, flash for 0.9 s, the chip shakes', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      final h = await open(tester, reducedMotion: false);
      tester.takeAnnouncements();
      final rest = tester.getCenter(chip('Chris')).dx;
      await tester.tap(chip('Chris'));
      final xs = <double>[];
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 25));
        xs.add(tester.getCenter(chip('Chris')).dx);
      }
      expect(xs.any((x) => (x - rest).abs() > 1), isTrue, reason: 'the chip shakes sideways: $xs');
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.getCenter(chip('Chris')).dx, closeTo(rest, .01), reason: 'and settles');
      expect(ticked(tester, 'Chris'), isFalse);
      expect([for (final n in _names.take(4)) ticked(tester, n)], everyElement(isTrue));
      expect(haptics, ['HapticFeedbackType.lightImpact']);
      expect(tester.takeAnnouncements().map((a) => a.message), ['$_full $_help']);
      expect(panelColor(tester), HoloThemeId.light.palette.accentSoft, reason: 'the notice flashes');
      await h.settle(1000);
      expect(panelColor(tester), HoloThemeId.light.palette.surface, reason: 'back after 0.9 s');

      // Every 5th tap does it again.
      await h.tap(chip('Chris'), settleMs: 100);
      expect(haptics, hasLength(2));
      expect(tester.takeAnnouncements(), hasLength(1));
      expect(panelColor(tester), HoloThemeId.light.palette.accentSoft);
    } finally {
      await ScreenHarness.finish(tester);
      semantics.dispose();
    }
  });

  testWidgets('reduced motion: no shake, the flash and haptic still happen', (tester) async {
    try {
      await open(tester);
      final rest = tester.getCenter(chip('Chris')).dx;
      await tester.tap(chip('Chris'));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 25));
        expect(tester.getCenter(chip('Chris')).dx, rest, reason: 'no shake with reduced motion');
      }
      expect(haptics, ['HapticFeedbackType.lightImpact']);
      expect(panelColor(tester), HoloThemeId.light.palette.accentSoft);
    } finally {
      await ScreenHarness.finish(tester);
    }
  });

  testWidgets('Change model: the Transcription menu, cloud only, keyless greyed; a pick is app-wide', (tester) async {
    try {
      final h = await open(tester);
      await h.tapText('Change model', settleMs: 900);
      expect(find.text('Transcription model'), findsOneWidget);
      expect(find.text('Also changes Settings › Models & defaults.'), findsOneWidget);
      expect(find.text('Any known speakers?'), findsOneWidget, reason: 'the menu opens over the tray');
      for (final p in [ApiProvider.gemini, ApiProvider.openai, ApiProvider.meta, ApiProvider.deepgram]) {
        expect(find.text(_speechName(p)), findsWidgets, reason: p.name);
      }
      // The demo has keys for OpenAI and Meta only: Gemini and Deepgram say so.
      expect(find.textContaining('Needs a key'), findsNWidgets(2));

      await h.tapText(_speechName(ApiProvider.meta), settleMs: 900);
      expect(find.text('Transcription model'), findsNothing);
      final meta = AppConstants.transcriptionModels.firstWhere((m) => m.apiProvider == ApiProvider.meta);
      expect(h.container.read(settingsProvider).valueOrNull?.defaultTranscriptionModel, meta.id,
          reason: 'the same setting as Settings › Models & defaults › Transcription');
      // The picker redraws: no limit, Meta's cost line, no Why?.
      expect(find.text(_full), findsNothing);
      expect(find.textContaining('takes up to'), findsNothing);
      expect(find.textContaining('Adds up to 30 s of audio per person'), findsOneWidget);
      expect(find.text('Why?'), findsNothing);
      expect([for (final n in _names.take(4)) ticked(tester, n)], everyElement(isTrue), reason: 'ticks kept');
      expect(find.text('Model saved'), findsOneWidget);
      expect(find.text('${meta.displayName} · ${meta.providerLabel}'), findsOneWidget);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Transcribe');
      // No limit now: Chris can be ticked.
      await h.tap(chip('Chris'), settleMs: 300);
      expect(ticked(tester, 'Chris'), isTrue);
    } finally {
      await ScreenHarness.finish(tester);
    }
  });

  testWidgets('Change model to Gemini adds Why?; × and Escape on its step return with the ticks kept',
      (tester) async {
    try {
      final h = await open(tester, geminiKey: true);
      await h.tapText('Change model', settleMs: 900);
      await h.tapText(_speechName(ApiProvider.gemini), settleMs: 900);
      expect(find.textContaining('Asks Gemini Flash who’s speaking in each piece'), findsOneWidget);
      expect(find.text('Why?'), findsOneWidget);

      await h.tapText('Why?', settleMs: 900);
      expect(find.text('Why Gemini Flash?'), findsOneWidget);
      await h.tap(find.byWidgetPredicate((w) => w is HoloRoundButton && w.semanticLabel == 'Close'), settleMs: 900);
      expect(find.text('Any known speakers?'), findsOneWidget, reason: '× goes back');
      expect([for (final n in _names.take(4)) ticked(tester, n)], everyElement(isTrue));

      await h.tapText('Why?', settleMs: 900);
      expect(find.text('Why Gemini Flash?'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await h.settle(900);
      expect(find.text('Any known speakers?'), findsOneWidget, reason: 'Escape goes back');
      expect([for (final n in _names.take(4)) ticked(tester, n)], everyElement(isTrue));
    } finally {
      await ScreenHarness.finish(tester);
    }
  });

  for (final theme in [HoloThemeId.light, HoloThemeId.midnight]) {
    for (final width in [320.0, 412.0]) {
      testWidgets('fits at $width dp, 2.0x text (${theme.name}): under, full, 5th tap, menu', (tester) async {
        try {
          var h = await open(tester, ticked: 2, theme: theme, width: width, bigText: true);
          expect(tester.takeException(), isNull, reason: 'under');
          expect(find.text('OpenAI takes up to 4 people · 2 ticked'), findsOneWidget);
          await ScreenHarness.finish(tester);

          h = await open(tester, theme: theme, width: width, bigText: true);
          expect(tester.takeException(), isNull, reason: 'full');
          await tester.ensureVisible(find.text('Change model'));
          await h.settle(300);
          final button = tester.getRect(find.text('Change model'));
          expect(button.right, lessThanOrEqualTo(width + .5));
          expect(tester.getRect(find.text(_help)).right, lessThanOrEqualTo(width + .5));
          await tester.ensureVisible(chip('Chris'));
          await h.tap(chip('Chris'), settleMs: 300);
          expect(tester.takeException(), isNull, reason: '5th tap');
          await tester.ensureVisible(find.text('Change model'));
          await h.tapText('Change model', settleMs: 900);
          expect(find.text('Also changes Settings › Models & defaults.'), findsOneWidget);
          expect(tester.takeException(), isNull, reason: 'menu');
        } finally {
          await ScreenHarness.finish(tester);
        }
      });
    }
  }
}
