// Play Store phone screenshots: the real app through the screen harness
// (test/screens/harness.dart) with its demo fixtures, no personal data.
// Each scene renders twice:
//   - `<name>-plain`  1080×1920 (9:16; Play's promotion size, and ≤ 2:1 as Play requires)
//   - `<name>-tall`   1080×2340 (a 9:19.5 phone, used inside the captioned frames)
// Render-only; skipped unless HOLO_SCREENS is set.
//
// Run (evening time zone, render lock):
//   HOLO_SHOTS_DIR=/abs/dir ./test/screens/run_screens.sh test/store/store_shots_test.dart
@Tags(['screens'])
library;

import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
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
import 'package:holo/features/transcription/widgets/audio_player_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../screens/fixtures.dart';
import '../screens/harness.dart';

/// Status bar and gesture strip of a current phone, in dp.
const double _top = 30;
const double _bottom = 20;

/// Recording page scroll that leaves the mini player and the tabs on top.
const double _scroll = 300;

/// How far above the end of the chat to stop.
const double _chatBack = 50;

const _sizes = [('plain', Size(1080, 1920)), ('tall', Size(1080, 2340))];

/// Registers [name] once per size. [body] pumps the app (the harness
/// geometry), then calls `fit(h)` to switch to the store size before the
/// interactions, and finally takes the shot with `h.shot(file)`.
void store(String name, Future<void> Function(WidgetTester t, Future<void> Function(ScreenHarness) fit, String file) body) {
  for (final (kind, px) in _sizes) {
    testWidgets('$name ($kind)', skip: !screensEnabled, (tester) async {
      await loadAppFonts();
      Future<void> fit(ScreenHarness h) async {
        tester.view.physicalSize = px;
        tester.view.padding = const FakeViewPadding(top: _top * kDpr, bottom: _bottom * kDpr);
        tester.view.viewPadding = const FakeViewPadding(top: _top * kDpr, bottom: _bottom * kDpr);
        await h.settle(800);
      }

      try {
        await body(tester, fit, '$name-$kind');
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
  store('01-home', (tester, fit, file) async {
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, seedExtra: _calmGemini);
    await fit(h);
    await h.shot(file);
  });

  store('02-summary', (tester, fit, file) async {
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, route: HoloRoutes.transcript('r1', tab: RecordingTab.summary), seedExtra: _gemini);
    await fit(h);
    // Past the player and tags: the summary itself fills the screen.
    await h.jumpScroll(_scroll);
    await h.shot(file);
  });

  store('03-transcript', (tester, fit, file) async {
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, route: HoloRoutes.transcript('r1', tab: RecordingTab.transcript), seedExtra: _gemini);
    await fit(h);
    await h.jumpScroll(_scroll);
    await h.shot(file);
  });

  store('04-chat', (tester, fit, file) async {
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, route: HoloRoutes.transcript('r1', tab: RecordingTab.chat), seedExtra: _gemini);
    await fit(h);
    // The last question and its answer with sources, the question in view.
    final pos = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    await h.jumpScroll(pos.maxScrollExtent - _chatBack);
    await h.shot(file);
  });

  store('05-recorder', (tester, fit, file) async {
    // Animations on: with reduced motion the orb never swells.
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, reducedMotion: false, seedExtra: _calmWeek);
    await fit(h);
    await h.tapLabel('Record', settleMs: 1500);
    await h.tapLabel('Expand recorder to full screen', settleMs: 1200);
    h.recorder.seed(h.recorder.state.copyWith(elapsed: const Duration(minutes: 12, seconds: 48)));
    await h.settle(600);
    await h.shot(file);
    // Leave the recorder before teardown (its dispose writes a provider).
    await h.tapLabel('Discard recording', settleMs: 800);
    await h.tapText('Discard', settleMs: 2500);
  });

  store('06-search', (tester, fit, file) async {
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light);
    await fit(h);
    await h.tapLabel('Search recordings');
    await tester.enterText(find.byType(TextField).first, 'offline');
    await h.settle(900);
    await h.shot(file);
  });

  store('07-hold-menu', (tester, fit, file) async {
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, seedExtra: _calmGemini);
    await fit(h);
    final row = find.text('Weekly product sync').first;
    await h.holdAt(tester.getCenter(row), hold: const Duration(milliseconds: 700));
    await h.release();
    await h.settle(500);
    await h.shot(file);
  });

  store('08-themes', (tester, fit, file) async {
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.midnight, route: HoloRoutes.settingsPage(SettingsPage.appearance));
    await fit(h);
    await h.shot(file);
  });

  store('09-ask-across', (tester, fit, file) async {
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, route: HoloRoutes.askAcross(past: true), seedExtra: _budgetAsk);
    await fit(h);
    await h.tapText('What did we decide on the budget?', settleMs: 1200);
    // The composer on Gemini (holo's default), as on a new install.
    final gemini = h.container.read(allModelsProvider).firstWhere((m) => m.id == AppConstants.geminiFlashLite);
    h.container.read(libraryChatViewModelProvider.notifier).selectModel(gemini);
    await h.settle(600);
    // The short frame opens scrolled to the answer's end: show the question too.
    await h.scrollBy(find.ancestor(of: find.text('What did we decide on the budget?'), matching: find.byType(Scrollable)).first, -600);
    await h.shot(file);
  });

  store('10-citation-jump', (tester, fit, file) async {
    // Where tapping source 1 of "Who is fixing the permissions screen?"
    // lands: Emma's line, highlighted, with the player at that moment.
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, route: HoloRoutes.transcript('r1', tab: RecordingTab.transcript, segment: 7), seedExtra: _gemini);
    await fit(h);
    // The harness's audio never loads, so its seek can't land; park the
    // playhead where the app's seek puts it (Emma's line starts at 3:23).
    tester.widget<MiniPlayer>(find.byType(MiniPlayer)).player.position.value = const Duration(seconds: 203);
    await h.settle(900);
    await h.shot(file);
  });
}
