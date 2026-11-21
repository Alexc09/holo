// Play Store phone screenshots: the real app through the screen harness
// (test/screens/harness.dart) with its demo fixtures, no personal data.
// Each scene renders once per size (kind):
//   - `<name>-plain`  1080×1920 (9:16; Play's promotion size, and ≤ 2:1 as Play requires)
//   - `<name>-tall`   1080×2340 (a 9:19.5 phone, used inside the captioned frames)
//   - `<name>-tab7`   1080×1920, a 7" tablet in portrait (600×1067 dp at 1.8)
//   - `<name>-tab10`  1620×2880, a 10" tablet in portrait (810×1440 dp at 2.0)
// Render-only; skipped unless HOLO_SCREENS is set.
//
// Run (evening time zone, render lock):
//   HOLO_SHOTS_DIR=/abs/dir ./test/screens/run_screens.sh test/store/store_shots_test.dart
// One kind only: add `--plain-name '(tab10)'` (test names are `<name> (<kind>)`).
// The Play listing set is composed from these by store_listing/screenshots/src/;
// the landing page's 1.1.8 still (local-inference.webp) from 12-local-inference-tall
// by holo-landing/tools/compose_still.py.
@Tags(['screens'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/chat/services/library_ask.dart';
import 'package:holo/features/chat/view_models/library_chat_view_model.dart';
import 'package:holo/features/settings/providers/custom_models_provider.dart';
import 'package:holo/features/recording/services/headless_recording_controller.dart';
import 'package:holo/features/recording/widgets/recorder_format.dart';
import 'package:holo/features/transcription/widgets/audio_player_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../screens/fixtures.dart';
import '../screens/harness.dart';
import 'phone_ai_store_setup.dart';

/// Status bar and gesture strip of a current phone, in dp.
const double _top = 30;
const double _bottom = 20;

/// Recording page scroll that leaves the mini player and the tabs on top.
const double _scroll = 300;

/// Scrolls the recording page so the gist line sits right under the mini
/// player (the title has scrolled away whole, at every size; a fixed offset
/// left the title half under the player on the 10" tablet).
Future<void> _underPlayer(WidgetTester tester, ScreenHarness h) async {
  await h.jumpScroll(_scroll);
  final pos = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
  final gist = tester.getTopLeft(find.byKey(const ValueKey('recording-gist'))).dy;
  final player = tester.getBottomLeft(find.byType(MiniPlayer)).dy;
  var target = pos.pixels + gist - player - 12;
  if (target > pos.maxScrollExtent) {
    // The page nearly fits (10" tablet): the end can't lift the gist that
    // far, so keep the title whole under the player instead.
    final title = find.text('Weekly product sync').evaluate().map((e) => tester.getTopLeft(find.byElementPredicate((x) => x == e)).dy).reduce(math.max);
    target = pos.pixels + title - player - 12;
  }
  await h.jumpScroll(target);
}


/// Every kind: name, physical size in px, device pixel ratio.
const _phone = [('plain', Size(1080, 1920), kDpr), ('tall', Size(1080, 2340), kDpr)];
const _tablets = [('tab7', Size(1080, 1920), 1.8), ('tab10', Size(1620, 2880), 2.0)];
const _all = [..._phone, ..._tablets];

/// Registers [name] once per kind in [kinds]. [body] pumps the app (the
/// harness geometry), then calls `fit(h)` to switch to the store size before
/// the interactions, and finally takes the shot with `shot(h)`, which writes
/// `<name>-<kind>.png` at the kind's exact pixel size.
void store(
  String name,
  Future<void> Function(WidgetTester t, Future<void> Function(ScreenHarness) fit, Future<void> Function(ScreenHarness) shot) body, {
  List<(String, Size, double)> kinds = _all,
}) {
  for (final (kind, px, dpr) in kinds) {
    testWidgets('$name ($kind)', skip: !screensEnabled, (tester) async {
      await loadAppFonts();
      Future<void> fit(ScreenHarness h) async {
        tester.view.devicePixelRatio = dpr;
        tester.view.physicalSize = px;
        tester.view.padding = FakeViewPadding(top: _top * dpr, bottom: _bottom * dpr);
        tester.view.viewPadding = FakeViewPadding(top: _top * dpr, bottom: _bottom * dpr);
        await h.settle(800);
      }

      Future<void> shot(ScreenHarness h) async {
        await tester.pump();
        final boundary = h.shotKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: dpr);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          final file = File('$shotsDir/$name-$kind.png');
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes!.buffer.asUint8List());
        });
      }

      try {
        await body(tester, fit, shot);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });
  }
}

/// Home without the fixture's half-finished rows, so the list reads as a
/// normal week: one transcription still running, the rest done.
Future<void> _calmWeek(AppDatabase db) async {
  for (final id in ['r-transcribing', 'r6', 'r8']) {
    await db.deleteRecording(id);
  }
}

/// What holo writes today, copied from a real run of these recordings on the
/// emulator (2026-11-14, Gemini 3.5 Flash-Lite, holo's default; see
/// landing_emulator_seed_test.dart): every recording's one-line gist (the
/// line under its title on Home), and "Weekly product sync"'s summary and
/// chat. The chat and summary defaults move to Gemini, with a Gemini key.
Future<void> _gemini(AppDatabase db) async {
  const gists = {
    'r1': 'Team plans offline mode beta and onboarding updates.',
    'r2': 'Dr Parker sets consultation recording terms',
    'r4': 'Emma and Sarah adjust workload and meetings.',
    'r5': 'Lecture on memory limits and testing effect.',
    'r7': 'Publishing API costs in public.',
    'r9': 'Apartment rental terms and deadline.',
    'r10': 'Scheduling a dental crown fitting',
    'r-lecture': 'How sleep consolidates memory.',
    'r-emptychat': 'Candidate moves to final round.',
    'r-nosummary': 'Ruth and I discuss balcony repairs.',
    'r-longchat': 'Team confirms launch readiness for Tuesday.',
    'r-sumfailed': 'Emma sets three product bets for Q1.',
  };
  for (final e in gists.entries) {
    await db.saveGist('t-${e.key}', e.value);
  }
  final summary = {
    'v': 1,
    'overview': 'Emma led a team meeting where Daniel, Sarah, and Tom discussed project updates regarding offline mode, '
        'onboarding drop-offs, and export changes. They decided to ship offline mode behind a flag, revise the permissions '
        'screen, and cut the export redesign to focus solely on PDF margins.',
    'points': [
      'Offline mode is delayed by about a week due to sync conflicts on edited transcripts, but can reach the beta group by the 20th if QA starts on Monday.',
      'Onboarding completion improved after moving the API key step, but users still drop off at the permissions page because they misunderstand the notification requirement.',
      'The team agreed to cut the export redesign for this cycle and only fix the PDF margins.',
    ],
    'decisions': [
      'Ship offline mode behind a flag, targeting the beta group by the 20th assuming QA starts on Monday.',
      'Update the permissions screen copy to explain notifications in one line and make the step skippable.',
      'Cut the export redesign from the current cycle and only fix the PDF margins.',
    ],
    'actions': [
      {'owner': 'Daniel', 'text': 'Write up the conflict rules.'},
      {'owner': 'Sarah', 'text': 'Have a new version of the permissions screen ready by Thursday.'},
      {'owner': 'Tom', 'text': 'Pull and send the three clearest customer quotes to Sarah today.'},
    ],
  };
  final now = DateTime.now();
  await (db.update(db.transcripts)..where((t) => t.id.equals('t-r1'))).write(TranscriptsCompanion(
    summary: Value(summary['overview'] as String),
    summaryJson: Value(jsonEncode(summary)),
    summaryModel: const Value(AppConstants.geminiFlashLite),
    summaryAt: Value(now.subtract(const Duration(minutes: 30))),
  ));
  // The two questions and Gemini's answers; sources are line indexes.
  final lines = await db.getSegments('t-r1');
  int line(int order) => lines.firstWhere((s) => s.orderIndex == order).id;
  await db.deleteChatMessages('r1');
  final chats = [
    ('When does offline mode reach the beta group?', 'Offline mode can reach the beta group by the 20th, assuming QA starts on Monday.', [2, 3], 0.0003316),
    ('Who is fixing the permissions screen?', 'Sarah is having a new version of the permissions screen ready by Thursday.', [7], 0.0003178),
  ];
  var when = now.subtract(const Duration(minutes: 20));
  for (var i = 0; i < chats.length; i++) {
    final (q, a, src, cost) = chats[i];
    await db.into(db.chatMessages).insert(ChatMessagesCompanion.insert(
        id: 'r1-q$i', recordingId: 'r1', role: 'user', content: q, model: AppConstants.geminiFlashLite, createdAt: Value(when)));
    when = when.add(const Duration(seconds: 5));
    await db.into(db.chatMessages).insert(ChatMessagesCompanion.insert(
      id: 'r1-a$i',
      recordingId: 'r1',
      role: 'assistant',
      content: a,
      model: AppConstants.geminiFlashLite,
      createdAt: Value(when),
      costUsd: Value(cost),
      sources: Value(jsonEncode([for (final s in src) line(s)])),
    ));
    when = when.add(const Duration(minutes: 1));
  }
  await const FlutterSecureStorage().write(key: 'gemini_api_key', value: 'AIza-demo-holo');
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(PrefKeys.defaultChatModel, AppConstants.geminiFlashLite);
  await prefs.setString(PrefKeys.defaultSummaryModel, AppConstants.geminiFlashLite);
}

/// [_calmWeek] with [_gemini].
Future<void> _calmGemini(AppDatabase db) async {
  await _calmWeek(db);
  await _gemini(db);
}

/// Only a (demo) Gemini key: the fixture's OpenAI, Bedrock and Meta keys go.
Future<void> _oneGeminiKey(AppDatabase db) async {
  const storage = FlutterSecureStorage();
  for (final k in ['openai_api_key', 'bedrock_api_key', 'meta_api_key']) {
    await storage.delete(key: k);
  }
  await storage.write(key: 'gemini_api_key', value: 'AIza-demo-holo-5e8d');
}

/// Three recordings tagged #budget and one question asked across them, as
/// "Ask across recordings" saves it: the answer cites a line from two of
/// them, and the thread read all three.
Future<void> _budgetAsk(AppDatabase db) async {
  final review = DemoRec(
    id: 'b1',
    title: 'Q1 budget review',
    folder: 'Work',
    createdAt: at(2, 10, 0),
    duration: 1080,
    status: 'transcribed',
    tags: ['budget', 'meeting'],
    speakers: const [DemoSpeaker('s1', 'Jake'), DemoSpeaker('s2', 'Megan')],
    segments: [
      DemoSeg('s1', 0, 6, "Let's lock the Q1 budget today, so nobody has to guess."),
      DemoSeg('s2', 42, 50, "I'd keep the total at forty-eight thousand dollars."),
      DemoSeg('s1', 70, 78, 'Fine, as long as six thousand moves from events to paid ads.'),
      DemoSeg('s2', 91, 97, 'Deal. Forty-eight thousand in total, and six thousand moves to ads.'),
    ],
  );
  final marketing = DemoRec(
    id: 'b2',
    title: 'Marketing plan sync',
    folder: 'Work',
    createdAt: at(1, 14, 30),
    duration: 900,
    status: 'transcribed',
    tags: ['budget'],
    speakers: const [DemoSpeaker('s1', 'Chris'), DemoSpeaker('s2', 'Megan')],
    segments: [
      DemoSeg('s1', 0, 6, 'Paid ads brought in more sign-ups than the trade shows did.'),
      DemoSeg('s2', 8, 15, 'Then we skip the spring trade show and keep that money for ads.'),
    ],
  );
  final vendor = DemoRec(
    id: 'b3',
    title: 'Call with Brightline Studio',
    folder: 'Work',
    createdAt: at(4, 16, 0),
    duration: 1500,
    status: 'transcribed',
    tags: ['budget'],
    speakers: const [DemoSpeaker('s1', 'Lisa'), DemoSpeaker('s2', 'Jake')],
    segments: [
      DemoSeg('s1', 0, 5, 'Our retainer would be three thousand dollars a month.'),
      DemoSeg('s2', 245, 252, 'We can do twenty-five hundred a month, capped, for the first quarter.'),
      DemoSeg('s1', 254, 257, 'Twenty-five hundred works for us.'),
    ],
  );
  await seedDatabase(db, DemoSet(recordings: [review, marketing, vendor], usage: const [], folders: const ['Default', 'Work']));
  Future<int> seg(String rec, int order) async => (await db.getSegments('t-$rec')).firstWhere((s) => s.orderIndex == order).id;
  final cited = [LibrarySource('b1', await seg('b1', 3)), LibrarySource('b3', await seg('b3', 1))];
  final asked = at(0, 17, 40);
  await db.insertLibraryThread(LibraryThreadsCompanion.insert(
    id: 'ask-budget',
    scope: const LibraryScope.filters(tag: 'budget').encode(),
    recordingIds: Value(jsonEncode(['b1', 'b2', 'b3'])),
    scopeCount: const Value(3),
    picked: const Value(false),
    createdAt: Value(asked),
  ));
  await db.insertLibraryMessage(LibraryMessagesCompanion.insert(
    id: 'ask-budget-q',
    threadId: 'ask-budget',
    role: 'user',
    content: 'What did we decide on the budget?',
    model: AppConstants.geminiFlashLite,
    createdAt: Value(asked),
  ));
  await db.insertLibraryMessage(LibraryMessagesCompanion.insert(
    id: 'ask-budget-a',
    threadId: 'ask-budget',
    role: 'assistant',
    content: 'The Q1 budget stays at \$48,000 in total, and \$6,000 moves from events to paid ads. '
        'Jake also capped the Brightline Studio retainer at \$2,500 a month for the first quarter.',
    model: AppConstants.geminiFlashLite,
    createdAt: Value(asked.add(const Duration(seconds: 6))),
    costUsd: const Value(0.004),
    sources: Value(LibrarySource.encodeList(cited)),
    lookedIn: const Value(3),
  ));
}

void main() {
  store('01-home', (tester, fit, shot) async {
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, seedExtra: _calmGemini);
    await fit(h);
    await shot(h);
  });

  store('02-summary', (tester, fit, shot) async {
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, route: HoloRoutes.transcript('r1', tab: RecordingTab.summary), seedExtra: _gemini);
    await fit(h);
    // Past the player and tags: the summary itself fills the screen.
    await _underPlayer(tester, h);
    await shot(h);
  });

  store('03-transcript', (tester, fit, shot) async {
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, route: HoloRoutes.transcript('r1', tab: RecordingTab.transcript), seedExtra: _gemini);
    await fit(h);
    await _underPlayer(tester, h);
    await shot(h);
  });

  store('04-chat', (tester, fit, shot) async {
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, route: HoloRoutes.transcript('r1', tab: RecordingTab.chat), seedExtra: _gemini);
    await fit(h);
    // Starts clean at the first question, under the "This chat" row (which
    // pins under the tabs): its whole answer with both sources, then the next
    // question. The header scrolls with the list, so step until it settles.
    final first = find.text('When does offline mode reach the beta group?');
    final row = find.textContaining('This chat ·', findRichText: true);
    await h.jumpScroll(0); // the chat opens at its end; build the first question
    for (var i = 0; i < 20; i++) {
      final pos = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
      final delta = tester.getTopLeft(first).dy - tester.getBottomLeft(row).dy - 28;
      if (delta.abs() < .5 || pos.pixels >= pos.maxScrollExtent) break;
      await h.jumpScroll(pos.pixels + delta);
    }
    await shot(h);
  });

  store('05-recorder', (tester, fit, shot) async {
    // Animations on: with reduced motion the orb never swells. A recording
    // started at 7:20 PM today, the time the drawn status bar shows (the
    // recorder opened from its bar, as from the notification).
    final now = DateTime.now();
    final h = await ScreenHarness.pump(
      tester,
      theme: HoloThemeId.light,
      reducedMotion: false,
      seedExtra: _calmWeek,
      recording: HeadlessRecordingState(
        status: HeadlessRecordingStatus.recording,
        title: recorderDefaultTitle(DateTime(now.year, now.month, now.day, 19, 20)),
        folder: 'Default',
      ),
    );
    await fit(h);
    h.router.push(HoloRoutes.record);
    await h.settle(1500);
    await h.tapLabel('Expand recorder to full screen', settleMs: 1200);
    h.recorder.seed(h.recorder.state.copyWith(elapsed: const Duration(minutes: 12, seconds: 48)));
    await h.settle(600);
    await shot(h);
    // Leave the recorder before teardown (its dispose writes a provider).
    await h.tapLabel('Discard recording', settleMs: 800);
    await h.tapText('Discard', settleMs: 2500);
  });

  store('06-search', (tester, fit, shot) async {
    // The same summary the summary shot shows, so the summary hits match it.
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, seedExtra: _gemini);
    await fit(h);
    await h.tapLabel('Search recordings');
    await tester.enterText(find.byType(TextField).first, 'offline');
    await h.settle(900);
    await shot(h);
  });

  store('07-hold-menu', (tester, fit, shot) async {
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, seedExtra: _calmGemini);
    await fit(h);
    final row = find.text('Weekly product sync').first;
    await h.holdAt(tester.getCenter(row), hold: const Duration(milliseconds: 700));
    await h.release();
    await h.settle(500);
    await shot(h);
  }, kinds: _phone);

  store('08-themes', (tester, fit, shot) async {
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.midnight, route: HoloRoutes.settingsPage(SettingsPage.appearance));
    await fit(h);
    await shot(h);
  }, kinds: _phone);

  store('09-ask-across', (tester, fit, shot) async {
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, route: HoloRoutes.askAcross(past: true), seedExtra: _budgetAsk);
    await fit(h);
    await h.tapText('What did we decide on the budget?', settleMs: 1200);
    // The composer on Gemini (holo's default), as on a new install.
    final gemini = h.container.read(allModelsProvider).firstWhere((m) => m.id == AppConstants.geminiFlashLite);
    h.container.read(libraryChatViewModelProvider.notifier).selectModel(gemini);
    await h.settle(600);
    // The short frame opens scrolled to the answer's end: show the question too.
    await h.scrollBy(find.ancestor(of: find.text('What did we decide on the budget?'), matching: find.byType(Scrollable)).first, -600);
    await shot(h);
  });

  store('10-citation-jump', (tester, fit, shot) async {
    // Where tapping source 1 of "Who is fixing the permissions screen?"
    // lands: Emma's line, highlighted, with the player at that moment.
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, route: HoloRoutes.transcript('r1', tab: RecordingTab.transcript, segment: 7), seedExtra: _gemini);
    await fit(h);
    // The harness's audio never loads, so its seek can't land; park the
    // playhead where the app's seek puts it (Emma's line starts at 3:23).
    tester.widget<MiniPlayer>(find.byType(MiniPlayer)).player.position.value = const Duration(seconds: 203);
    await h.settle(900);
    await shot(h);
  }, kinds: _phone);

  store('11-ai-keys', (tester, fit, shot) async {
    // API keys with one Gemini key (holo's recommended start); the other
    // providers wait for a key. Demo key ends in a made-up 5e8d.
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, route: HoloRoutes.settingsPage(SettingsPage.keys), seedExtra: _oneGeminiKey);
    await fit(h);
    await shot(h);
  });

  store('12-local-inference', (tester, fit, shot) async {
    // 1.1.8: Settings › Local inference on a phone that runs phone AI, with
    // every model but the optional SenseVoice downloaded.
    usePhoneAiPhone(addTearDown);
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, route: HoloRoutes.settingsPage(SettingsPage.phone), overrides: phoneAiOverrides());
    await fit(h);
    await shot(h);
  });
}
