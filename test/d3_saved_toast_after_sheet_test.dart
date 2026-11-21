// D3 note 24 / question 1: after the recorder's Stop with Auto-transcribe on
// and voice profiles saved, "Any known speakers?" opens first and the
// "Saved to …" toast shows about 0.45 s later, already above the sheet (it
// used to show at the bottom first and jump up when the sheet opened).
// Without the question the toast shows at once; with no navigator to ask on,
// the toast still shows and the transcription starts with nobody picked.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/features/recording/screens/saved_after_stop.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';
import 'package:holo/features/voices/services/voice_repository.dart';

import 'screens/harness.dart';

void main() {
  Future<(ScreenHarness, String)> pump(WidgetTester tester, {bool reducedMotion = true}) async {
    late String recId;
    final h = await ScreenHarness.pump(
      tester,
      theme: HoloThemeId.light,
      reducedMotion: reducedMotion,
      online: false, // a started job parks as "Waiting for a connection"
      seedExtra: (db) async {
        final repo = VoiceProfileRepository(db);
        for (final n in ['Sarah', 'Mike']) {
          await repo.createPerson(n);
        }
        recId = (await db.getAllRecordings()).first.id;
      },
    );
    return (h, recId);
  }

  Future<void> stop(ScreenHarness h, String recId, {required bool askPeople, bool withNav = true}) async {
    final nav = h.router.routerDelegate.navigatorKey.currentContext!;
    unawaited(showSavedAfterStop(
      container: h.container,
      toasts: GlassToasts.of(nav),
      message: 'Saved to Work',
      action: ToastAction('Open', () {}),
      recordingId: recId,
      askPeople: askPeople,
      nav: withNav ? nav : null,
    ));
  }

  testWidgets('asked: the sheet opens first, the toast ~0.45 s later sits above it', (tester) async {
    try {
      final (h, recId) = await pump(tester);
      await stop(h, recId, askPeople: true);
      await h.settle(300);
      expect(find.text('Any known speakers?'), findsOneWidget);
      expect(find.text('Saved to Work'), findsNothing, reason: 'not before the sheet is up');

      await h.settle(600);
      expect(find.text('Saved to Work'), findsOneWidget);
      final toast = tester.getRect(find.text('Saved to Work'));
      expect(toast.bottom, lessThan(tester.getRect(find.text('Any known speakers?')).top), reason: 'above the sheet');
      for (final b in ['Skip', 'Transcribe']) {
        expect(toast.overlaps(tester.getRect(find.text(b))), isFalse, reason: b);
      }
      expect(h.container.read(backgroundTranscriptionProvider).containsKey(recId), isFalse,
          reason: 'the sheet starts the job');
    } finally {
      await ScreenHarness.finish(tester);
    }
  });

  // QA 2026-11-21 part 2, B1 (K4): after Stop, "Don’t ask again" turned the
  // switch off and transcribed, but its toast never showed on that build.
  // Not reproduced on main (emulator, 2026-11-22); this guards the path with
  // motion on and the "Saved to …" toast still up.
  testWidgets('asked: Don’t ask again shows its toast with Undo over the "Saved to …" toast', (tester) async {
    try {
      final (h, recId) = await pump(tester, reducedMotion: false);
      await stop(h, recId, askPeople: true);
      await h.settle(900);
      expect(find.text('Saved to Work'), findsOneWidget);

      await h.tapText('Don’t ask again', settleMs: 900);
      expect(find.text('Any known speakers?'), findsNothing);
      expect(h.container.read(settingsProvider).valueOrNull?.askWhoWasSpeaking, isFalse);
      expect(find.text('holo won’t ask again'), findsOneWidget);
      expect(find.text('Turn it back on with Ask for known speakers in Settings › Models & defaults'), findsOneWidget);
      expect(h.container.read(backgroundTranscriptionProvider).containsKey(recId), isTrue);

      await h.tapText('Undo', settleMs: 600);
      expect(h.container.read(settingsProvider).valueOrNull?.askWhoWasSpeaking, isTrue);
    } finally {
      await ScreenHarness.finish(tester);
    }
  });

  testWidgets('not asked: the toast shows at once and no sheet opens', (tester) async {
    try {
      final (h, recId) = await pump(tester);
      await stop(h, recId, askPeople: false);
      await h.settle(100);
      expect(find.text('Saved to Work'), findsOneWidget);
      expect(find.text('Any known speakers?'), findsNothing);
    } finally {
      await ScreenHarness.finish(tester);
    }
  });

  testWidgets('asked but no navigator: the toast shows at once and the job starts with nobody', (tester) async {
    try {
      final (h, recId) = await pump(tester);
      await stop(h, recId, askPeople: true, withNav: false);
      await h.settle(100);
      expect(find.text('Saved to Work'), findsOneWidget);
      expect(find.text('Any known speakers?'), findsNothing);
      expect(h.container.read(backgroundTranscriptionProvider).containsKey(recId), isTrue);
    } finally {
      await ScreenHarness.finish(tester);
    }
  });
}
