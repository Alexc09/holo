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
// The Play listing set and the landing page's 1.1.8 still
// (local-inference.webp, from 12-local-inference-tall) are composed from these.
@Tags(['screens'])
library;

import 'dart:async' show StreamController, unawaited;
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data' show ByteData;
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show BooleanExpressionOperators, Value;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/ai_http.dart' show CancelToken;
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/app_text.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/theme/holo_theme_ext.dart' show HoloSpace;
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/prompt_editor.dart' show PromptEditor;
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/widgets/holo_screen_background.dart';
import 'package:holo/core/widgets/rich_select.dart' show RichMenuRow;
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/chat/services/library_ask.dart';
import 'package:holo/features/home/providers/recordings_provider.dart' show clockProvider, databaseProvider;
import 'package:holo/features/chat/view_models/chat_view_model.dart';
import 'package:holo/features/chat/view_models/library_chat_view_model.dart';
import 'package:holo/features/local_ai/providers/ai_place.dart' show AiPlace;
import 'package:holo/features/settings/providers/custom_models_provider.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/settings/screens/models_page.dart';
import 'package:holo/features/settings/widgets/settings_kit.dart' show FieldLabel, GroupLabel, SettingsPanel, SheetSub;
import 'package:holo/features/settings/widgets/model_select.dart';
import 'package:holo/features/recording/services/headless_recording_controller.dart';
import 'package:holo/features/recording/widgets/recorder_format.dart';
import 'package:holo/features/transcription/widgets/audio_player_bar.dart';
import 'package:holo/features/transcription/widgets/transcript_tab.dart' show SpeakerChip;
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


/// Test-only: the test engine has no emoji face, so the Language for AI
/// notes flag (🎙️ for "Same as the recording") drew a "NO GLYPH" box. Load
/// the Mac's emoji face for the shots; the harness's theme falls back to it
/// (shotEmojiFamily). The Flutter SDK's NotoColorEmoji.ttf (bitmap glyphs)
/// draws nothing in the test engine, so it is not used.
const _emojiFonts = [
  '/System/Library/Fonts/Apple Color Emoji.ttc',
];
bool _emojiLoaded = false;
Future<void> _loadEmoji() async {
  if (_emojiLoaded) return;
  _emojiLoaded = true;
  for (final path in _emojiFonts) {
    final f = File(path);
    if (!f.existsSync()) continue;
    // Sync read: an async read never completes in the test's fake-async zone.
    await (FontLoader('HoloShotEmoji')..addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())))).load();
    shotEmojiFamily = 'HoloShotEmoji';
    return;
  }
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
      await _loadEmoji();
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
  await _oneGeminiKey(db);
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

/// [_gemini], but "Weekly product sync"'s summary was written on the phone
/// by the default local text model (1.1.8): the same overview and key points
/// (a phone summary has no decisions or action items), so the
/// Summary tab shows "Written on this phone · Qwen3.5 0.8B (fine-tuned)".
Future<void> _phoneSummary(AppDatabase db) async {
  await _gemini(db);
  final t = await (db.select(db.transcripts)..where((t) => t.id.equals('t-r1'))).getSingle();
  final cloud = jsonDecode(t.summaryJson!) as Map<String, dynamic>;
  final phone = {'v': cloud['v'], 'overview': cloud['overview'], 'points': cloud['points']};
  await (db.update(db.transcripts)..where((t) => t.id.equals('t-r1'))).write(TranscriptsCompanion(
    summaryJson: Value(jsonEncode(phone)),
    summaryModel: const Value(AppConstants.roughNotesModelQwen),
  ));
}

/// "Weekly product sync"'s speakers as the speech model leaves them: ids
/// A–D in order of first turn. [named] puts each saved voice profile's name
/// on its speaker, as a voice match does, and records the match (the
/// transcript's voiceMatches), so the chips and the "Matched from voice
/// profiles" line show; otherwise they stay Speaker A–D.
Future<void> Function(AppDatabase) _voices({required bool named}) => (db) async {
  await _gemini(db);
  const people = {'s1': ('A', 'Emma'), 's2': ('B', 'Daniel'), 's3': ('C', 'Sarah'), 's4': ('D', 'Tom')};
  for (final MapEntry(key: from, value: (id, name)) in people.entries) {
    await (db.update(db.transcriptSegments)..where((s) => s.transcriptId.equals('t-r1') & s.speakerId.equals(from)))
        .write(TranscriptSegmentsCompanion(speakerId: Value(id), speakerLabel: Value(named ? name : id)));
  }
  if (!named) return;
  await (db.update(db.transcripts)..where((t) => t.id.equals('t-r1'))).write(TranscriptsCompanion(
    voiceMatches: Value(jsonEncode({
      'v': 1,
      'matched': {
        for (final (id, name) in people.values) id: {'profileId': 'vp-${name.toLowerCase()}', 'name': name},
      },
    })),
  ));
};

/// The default models for each job in the cloud: Gemini for speech to text,
/// summaries, chat and tags (with [_gemini]'s demo Gemini key).
Future<void> _cloudPicks(AppDatabase db) async {
  await _gemini(db);
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(PrefKeys.defaultTranscriptionModel, 'gemini-transcribe-1');
  await prefs.setString(PrefKeys.defaultTagModel, AppConstants.geminiFlashLite);
}

/// The default models for each job on the phone: its speech model, and
/// Qwen3.5 0.8B (fine-tuned) for tags and gists and for summaries.
Future<void> _phonePicks(AppDatabase db) async {
  await _gemini(db);
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(PrefKeys.defaultTranscriptionModel, AppConstants.transcriptionModelLocal);
  await prefs.setString(PrefKeys.defaultTagModel, AppConstants.tagModelQwen);
  await prefs.setString(PrefKeys.defaultSummaryModel, AppConstants.roughNotesModelQwen);
}

/// Three saved voice profiles (Settings › Voice profiles): the demo cast,
/// each with clips from the demo recordings, a live take or a file.
Future<void> _voiceProfiles(AppDatabase db) async {
  const people = [
    ('emma', 'Emma', [(9000, VoiceClipSource.recording, 'Weekly product sync'), (8000, VoiceClipSource.live, null), (7000, VoiceClipSource.recording, '1:1 with Sarah')]),
    ('daniel', 'Daniel', [(11000, VoiceClipSource.recording, 'Weekly product sync'), (6000, VoiceClipSource.file, 'Daniel voice memo.m4a')]),
    ('sarah', 'Sarah', [(12000, VoiceClipSource.recording, '1:1 with Sarah')]),
  ];
  for (final (i, (id, name, clips)) in people.indexed) {
    await db.into(db.voiceProfiles).insert(VoiceProfilesCompanion.insert(id: 'vp-$id', name: name, colorIndex: Value(i), sortOrder: Value(i)));
    for (final (j, (ms, source, title)) in clips.indexed) {
      await db.into(db.voiceProfileClips).insert(VoiceProfileClipsCompanion.insert(
            id: 'vc-$id-$j',
            profileId: 'vp-$id',
            fileName: 'vp-$id/vc-$id-$j.m4a',
            durationMs: ms,
            source: source,
            sourceTitle: Value(title),
            orderIndex: Value(j),
          ));
    }
  }
}

/// The landing page's interactive phone: Models & defaults' tappable fields,
/// each with the menu it opens (scene names in [_menuShot]).
Finder _modelsField(String id) => switch (id) {
      'place' => find.byKey(const ValueKey('where-ai-runs')),
      'language' => find.byKey(const ValueKey('summary-language')),
      _ => find.byWidgetPredicate((w) => w is ModelSelect && w.semanticLabel == '${_fieldLabel[id]} model'),
    };

final _fieldLabel = {'stt': 'Transcription', 'sum': 'Summaries', 'chat': 'Chat', 'tags': AppText.tagsAndGists};

/// The open menu's card only (the glass card under its 26 dp corners, no
/// shadow, transparent outside), at the store DPR: `<name>.png`. Returns
/// the part of the shot it was cut from, in px.
Future<Rect> _menuShot(WidgetTester tester, ScreenHarness h, String title, String name) async {
  await tester.pump();
  final card = _menuCard(title);
  expect(card, findsOneWidget, reason: 'the "$title" menu is open');
  final boundary = h.shotKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
  final r = tester.getRect(card).shift(-boundary.localToGlobal(Offset.zero));
  var src = Rect.fromLTRB((r.left * kDpr).floorToDouble(), (r.top * kDpr).floorToDouble(), (r.right * kDpr).ceilToDouble(), (r.bottom * kDpr).ceilToDouble());
  // Even sizes, so the half-size webp is exactly half (the extra px is
  // outside the corners: transparent).
  src = Rect.fromLTWH(src.left, src.top, src.width + src.width % 2, src.height + src.height % 2);
  await tester.runAsync(() async {
    final full = await boundary.toImage(pixelRatio: kDpr);
    final rec = ui.PictureRecorder();
    final out = Offset.zero & src.size;
    Canvas(rec)
      // The card's own edges in the cut (src starts on a whole px, the card
      // may not), so its border and all four corners are inside.
      ..clipRRect(RRect.fromRectAndRadius((r * kDpr).shift(-src.topLeft), const Radius.circular(26 * kDpr)))
      ..drawImageRect(full, src, out, Paint());
    final image = await rec.endRecording().toImage(src.width.toInt(), src.height.toInt());
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    full.dispose();
    final file = File('$shotsDir/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
  });
  return src;
}

/// The open menu titled [title]: its glass card under 26 dp corners.
Finder _menuCard(String title) => find.ancestor(
      of: find.text(title),
      matching: find.byWidgetPredicate((w) => w is ClipRRect && w.borderRadius == BorderRadius.circular(26)),
    );

extension on Rect {
  Rect operator *(double k) => Rect.fromLTRB(left * k, top * k, right * k, bottom * k);
}


/// [picks] with a made-up key for every provider (never a real key), so
/// no menu row says "Needs a key" or shows Add key.
Future<void> Function(AppDatabase) _everyKey(Future<void> Function(AppDatabase) picks) => (db) async {
  await picks(db);
  const storage = FlutterSecureStorage();
  for (final p in ApiProvider.keyed) {
    await storage.write(key: p.secureStorageKey, value: 'demo-${p.id}-holo-0000');
  }
};

/// Sets the saved pick of Models & defaults' [row] to [id] (any id: one in
/// no menu leaves every row unticked).
void _setPick(ScreenHarness h, String row, String id) {
  final n = h.container.read(settingsProvider.notifier);
  unawaited(switch (row) {
    'stt' => n.setTranscriptionModel(id),
    'sum' => n.saveModel(PrefKeys.defaultSummaryModel, id),
    'chat' => n.saveModel(PrefKeys.defaultChatModel, id),
    _ => n.saveTagModel(id),
  });
}

String _pickOf(ScreenHarness h, String row) {
  final s = h.container.read(settingsProvider).value!;
  return switch (row) {
    'stt' => s.defaultTranscriptionModel,
    'sum' => s.defaultSummaryModel,
    'chat' => s.defaultChatModel,
    _ => s.defaultTagModel,
  };
}

/// Never answers; the shot feeds the model's thinking through [think].
class _ThinkingChat extends ChatService {
  final _answer = StreamController<String>();
  late void Function(String delta) think;

  @override
  Stream<String> sendMessageStream(
    String message,
    String transcriptContext,
    List<Map<String, String>> history, {
    required String model,
    ProviderKeys? keys,
    String? summary,
    bool citations = false,
    String? system,
    void Function(int inputTokens, int outputTokens)? onUsage,
    void Function(String model)? onBilledModel,
    bool cache = false,
    int systemStable = 0,
    void Function(int written, int read)? onCacheUsage,
    void Function(String delta)? onThinking,
    CancelToken? cancel,
  }) {
    think = onThinking!;
    return _answer.stream;
  }
}

/// [_gemini] with only the first question and answer in the chat.
Future<void> _oneAnswer(AppDatabase db) async {
  await _gemini(db);
  await (db.delete(db.chatMessages)..where((m) => m.id.isIn(['r1-q1', 'r1-a1']))).go();
}

/// A model id as a file name part.
String _fileId(String id) => id.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');

Future<void> _writePng(WidgetTester tester, ui.Image image, String name) => tester.runAsync(() async {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('$shotsDir/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
    });

/// [r] (dp) in px of the half-size (540 px wide) images.
Map<String, int> _half(Rect r) => {
      'top': (r.top * kDpr / 2).round(),
      'bottom': (r.bottom * kDpr / 2).round(),
      'left': (r.left * kDpr / 2).round(),
      'right': (r.right * kDpr / 2).round(),
    };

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

  // The question 10-citation-jump's source answers, while the model thinks.
  store('44-chat-thinking', (tester, fit, shot) async {
    var now = DateTime.now();
    final chat = _ThinkingChat();
    final h = await ScreenHarness.pump(tester,
        theme: HoloThemeId.light,
        route: HoloRoutes.transcript('r1', tab: RecordingTab.chat),
        seedExtra: _oneAnswer,
        overrides: [chatServiceProvider.overrideWithValue(chat), clockProvider.overrideWithValue(() => now)]);
    await fit(h);
    final vm = h.container.read(chatViewModelProvider('r1').notifier);
    vm.selectModel(h.container.read(allModelsProvider).firstWhere((m) => m.id == 'muse-spark-1.3'));
    unawaited(vm.sendMessage('Who is fixing the permissions screen?'));
    await h.settle(600);
    chat.think('**Finding the permissions screen**\n\nEmma asks Sarah for a new version of that screen by Thursday. '
        'Tom only sends her customer quotes, so Sarah is the one fixing it.');
    now = now.add(const Duration(seconds: 12));
    await h.settle(1100);
    await shot(h);
    vm.stop();
    await h.settle(600);
  }, kinds: const [('tall', Size(1080, 2340), kDpr)]);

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
  // The landing page's "What makes holo different": each pair is stacked
  // and swapped, so both shots of a pair share everything but what differs.
  // Phone AI in Both, so a cloud and a phone summary are equally at home.
  for (final (name, seed) in [('13-mode-cloud', _gemini), ('14-mode-phone', _phoneSummary)]) {
    store(name, (tester, fit, shot) async {
      final h = await ScreenHarness.pump(tester,
          theme: HoloThemeId.light,
          route: HoloRoutes.transcript('r1', tab: RecordingTab.summary),
          seedExtra: seed,
          overrides: phoneAiOverrides());
      await fit(h);
      await _underPlayer(tester, h);
      await shot(h);
    }, kinds: const [('tall', Size(1080, 2340), kDpr)]);
  }

  for (final (name, named) in [('15-voices-unnamed', false), ('16-voices-named', true)]) {
    store(name, (tester, fit, shot) async {
      final h = await ScreenHarness.pump(tester,
          theme: HoloThemeId.light, route: HoloRoutes.transcript('r1', tab: RecordingTab.transcript), seedExtra: _voices(named: named));
      await fit(h);
      await _underPlayer(tester, h);
      await shot(h);
    }, kinds: const [('tall', Size(1080, 2340), kDpr)]);
  }
  // The landing page's settings for each mode, before the result shots
  // above: Models & defaults with Where AI runs, and a model menu.
  const tall = [('tall', Size(1080, 2340), kDpr)];
  store('17-cloud-settings', (tester, fit, shot) async {
    usePhoneAiPhone(addTearDown);
    final h = await ScreenHarness.pump(tester,
        theme: HoloThemeId.light,
        route: HoloRoutes.settingsPage(SettingsPage.models),
        seedExtra: _cloudPicks,
        overrides: phoneAiOverrides(place: AiPlace.cloud));
    await fit(h);
    await shot(h);
  }, kinds: tall);

  store('18-cloud-models', (tester, fit, shot) async {
    usePhoneAiPhone(addTearDown);
    final h = await ScreenHarness.pump(tester,
        theme: HoloThemeId.light,
        route: HoloRoutes.settingsPage(SettingsPage.models),
        seedExtra: _cloudPicks,
        overrides: phoneAiOverrides(place: AiPlace.cloud));
    await fit(h);
    await h.tapText('Gemini Transcribe 1', settleMs: 1200);
    await shot(h);
  }, kinds: tall);

  store('19-phone-settings', (tester, fit, shot) async {
    usePhoneAiPhone(addTearDown);
    final h = await ScreenHarness.pump(tester,
        theme: HoloThemeId.light,
        route: HoloRoutes.settingsPage(SettingsPage.models),
        seedExtra: _phonePicks,
        overrides: phoneAiOverrides(place: AiPlace.phone));
    await fit(h);
    await shot(h);
  }, kinds: tall);

  store('20-phone-models', (tester, fit, shot) async {
    usePhoneAiPhone(addTearDown);
    final h = await ScreenHarness.pump(tester,
        theme: HoloThemeId.light,
        route: HoloRoutes.settingsPage(SettingsPage.phone),
        seedExtra: _phonePicks,
        overrides: phoneAiOverrides(place: AiPlace.phone));
    await fit(h);
    // Past the speech models (Models & defaults shows X-ASR): Speaker
    // detection's two models and Qwen3.5 0.8B (fine-tuned) under Tags and
    // gists, Speaker detection right under the top bar.
    final pos = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    final label = tester.getTopLeft(find.text('SPEAKER DETECTION')).dy;
    await h.jumpScroll(pos.pixels + label - 125);
    await shot(h);
  }, kinds: tall);

  // The landing page's interactive phone (scenes 21–31, 33, 34): the whole Models &
  // defaults page as one tall image with its tappable fields (hotspots in
  // `<name>.json`, in px of the half-size image), and each field's open
  // menu as a card alone. Cloud picks with In the cloud; phone picks with
  // On this phone (where Chat gives way to "AI runs on this phone only").
  for (final (mode, seed, place, fields) in [
    ('cloud', _cloudPicks, AiPlace.cloud, ['place', 'stt', 'sum', 'language', 'chat', 'tags']),
    ('phone', _phonePicks, AiPlace.phone, ['place', 'stt', 'sum', 'language', 'tags']),
  ]) {
    Future<ScreenHarness> models(WidgetTester tester, Future<void> Function(ScreenHarness) fit) async {
      usePhoneAiPhone(addTearDown);
      final h = await ScreenHarness.pump(tester,
          theme: HoloThemeId.light, route: HoloRoutes.settingsPage(SettingsPage.models), seedExtra: seed, overrides: phoneAiOverrides(place: place));
      await fit(h);
      return h;
    }

    store('${mode == 'cloud' ? 21 : 22}-settings-$mode-full', (tester, fit, shot) async {
      final h = await models(tester, fit);
      // As tall as the page, so nothing scrolls: the screen plus what scrolled.
      // A ListView only guesses its length until its end is laid out: scroll
      // to the end until the length holds, then back to the top.
      final pos = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
      for (var last = -1.0; pos.maxScrollExtent != last;) {
        last = pos.maxScrollExtent;
        await h.jumpScroll(last);
      }
      final end = pos.maxScrollExtent;
      await h.jumpScroll(0);
      var px = (tester.view.physicalSize.height + end * kDpr).ceil();
      px += px.isOdd ? 1 : 0;
      tester.view.physicalSize = Size(1080, px.toDouble());
      await h.settle(800);
      expect(tester.state<ScrollableState>(find.byType(Scrollable).first).position.maxScrollExtent, lessThan(1));
      final boundary = h.shotKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final origin = boundary.localToGlobal(Offset.zero);
      const half = kDpr / 2;
      final rows = [
        for (final id in fields)
          if (tester.getRect(_modelsField(id)).shift(-origin) case final r)
            {
              'id': id,
              'menu': 'menu-$id-$mode',
              'top': (r.top * half).round(),
              'bottom': (r.bottom * half).round(),
              'left': (r.left * half).round(),
              'right': (r.right * half).round(),
            },
      ];
      await tester.runAsync(() => File('$shotsDir/settings-$mode-full.json').writeAsString(jsonEncode({
            'page': 'settings-$mode-full',
            'width': 540,
            'height': px ~/ 2,
            'rows': rows,
          })));
      await shot(h);
    }, kinds: tall);

    for (final id in fields) {
      final title = switch (id) {
        'place' => 'Where AI runs',
        'language' => AppText.aiNotesLanguage,
        _ => '${_fieldLabel[id]} model',
      };
      // Scenes 23–27 cloud, 28–31 phone; Language (added later) 33 and 34.
      final rest = fields.where((f) => f != 'language').toList();
      final n = id == 'language' ? (mode == 'cloud' ? 33 : 34) : 23 + rest.indexOf(id) + (mode == 'cloud' ? 0 : 5);
      store('$n-menu-$id-$mode', (tester, fit, shot) async {
        final h = await models(tester, fit);
        final field = _modelsField(id);
        await h.reveal(field);
        await h.tap(field, settleMs: 1200);
        await _menuShot(tester, h, title, 'menu-$id-$mode');
      }, kinds: tall);
    }
  }

  store('32-voice-profiles', (tester, fit, shot) async {
    usePhoneAiPhone(addTearDown);
    final h = await ScreenHarness.pump(tester,
        theme: HoloThemeId.light, route: HoloRoutes.settingsPage(SettingsPage.voices), seedExtra: _voiceProfiles, overrides: phoneAiOverrides());
    await fit(h);
    await shot(h);
  }, kinds: tall);

  // The landing page's clickable settings (scenes 35, 36): Models & defaults
  // cut down to one screen with no scrolling: the top bar and title, Speech
  // to text and Summaries, Chat and Tags and gists, without Where AI runs,
  // Language for AI notes, Automation and Speed. Every pixel comes from the
  // real page: its screen background alone (the page's own
  // HoloScreenBackground with nothing on it) under slices of the page's
  // content layer cut at section and field edges (getRect), so the cards
  // keep their real corners and spacing. Every provider has a (made-up)
  // key and every phone model is on the phone, so every menu row can be
  // picked. Also each menu at full length (every option, no scroll) with
  // no row ticked (menu2-<row>-<mode>), and each row as it looks with each
  // option of its menu picked
  // (row-<mode>-<row>-<id>); places in settings-fit-<mode>.json.
  for (final (mode, picks, place, rows) in [
    ('cloud', _cloudPicks, AiPlace.cloud, ['stt', 'sum', 'chat', 'tags']),
    ('phone', _phonePicks, AiPlace.phone, ['stt', 'sum', 'tags']),
  ]) {
    store('${mode == 'cloud' ? 35 : 36}-settings-fit-$mode', (tester, fit, shot) async {
      usePhoneAiPhone(addTearDown);
      final h = await ScreenHarness.pump(tester,
          theme: HoloThemeId.light,
          route: HoloRoutes.settingsPage(SettingsPage.models),
          seedExtra: _everyKey(picks),
          overrides: phoneAiOverrides(place: place, everyModel: true));
      await fit(h);
      final screen = h.shotKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final origin = screen.localToGlobal(Offset.zero);
      final screenPx = (screen.size * kDpr);

      // The screen background alone, at the screen's size.
      final plateKey = GlobalKey();
      final plateEntry = OverlayEntry(builder: (_) => RepaintBoundary(key: plateKey, child: const HoloScreenBackground()));
      Overlay.of(tester.element(find.byType(ModelsPage)), rootOverlay: true).insert(plateEntry);
      await tester.pump();
      final plateBox = plateKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      expect(plateBox.localToGlobal(Offset.zero), origin);
      expect(plateBox.size, screen.size);
      final plate = (await tester.runAsync(() => plateBox.toImage(pixelRatio: kDpr)))!;
      plateEntry.remove();
      await tester.pump();

      // Each menu as the app opens it (on the screen-sized page), with a
      // pick that is in no menu so no row is ticked.
      final picked = {for (final row in rows) row: _pickOf(h, row)};
      final menus = <String, Map<String, Object?>>{};
      final options = <String, List<(String id, String label, Rect px)>>{};
      // A view tall enough for every menu to open at full length (no
      // scroll), so the card lists every option; back to the screen after.
      final screenSize = tester.view.physicalSize;
      tester.view.physicalSize = Size(screenSize.width, screenSize.height + 3000 * kDpr);
      await h.settle(800);
      for (final row in rows) {
        _setPick(h, row, 'none');
        await h.settle(400);
        final field = _modelsField(row);
        await h.reveal(field);
        await h.tap(field, settleMs: 1200);
        final title = '${_fieldLabel[row]} model';
        final name = 'menu2-$row-$mode';
        final src = await _menuShot(tester, h, title, name);
        final card = _menuCard(title);
        final list = find.descendant(of: card, matching: find.byType(Scrollable)).first;
        expect(tester.state<ScrollableState>(list).position.maxScrollExtent, 0, reason: '$name opens at full length');
        final view = tester.getRect(list);
        final shown = <(String, String, Rect)>[];
        var ticked = false;
        for (final e in find.descendant(of: card, matching: find.byWidgetPredicate((w) => w is RichMenuRow)).evaluate()) {
          final w = e.widget as RichMenuRow<AIModel>;
          expect(w.item.enabled, isTrue, reason: '${w.item.label} can be picked');
          expect(w.item.needsKey, isFalse, reason: '${w.item.label} has a key');
          ticked |= w.selected;
          final box = e.renderObject! as RenderBox;
          final r = box.localToGlobal(Offset.zero) & box.size;
          expect(r.top >= view.top - .5 && r.bottom <= view.bottom + .5, isTrue, reason: '${w.item.label} is in full view');
          shown.add((w.item.value.id, w.item.label, r.shift(-origin) * kDpr));
        }
        expect(ticked, isFalse, reason: 'no row of $name is ticked');
        options[row] = shown;
        menus[name] = {
          'row': row,
          'width': src.width / 2,
          'height': src.height / 2,
          'fullHeight': src.height / 2,
          'ticked': ticked,
          'options': [
            for (final (id, label, r) in shown)
              {
                'id': id,
                'label': label,
                'top': ((r.top - src.top) / 2).round(),
                'bottom': ((r.bottom - src.top) / 2).round(),
                'rowImage': 'row-$mode-$row-${_fileId(id)}',
              },
          ],
        };
        Navigator.of(tester.element(find.text(title))).pop();
        await h.settle(800);
        _setPick(h, row, picked[row]!);
        await h.settle(400);
      }
      tester.view.physicalSize = screenSize;
      await h.settle(800);

      // The whole page laid out at once (as scene 21), so every section is
      // painted; its content layer (no background) is what gets cut.
      await h.jumpScroll(0);
      final pos = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
      for (var last = -1.0; pos.maxScrollExtent != last;) {
        last = pos.maxScrollExtent;
        await h.jumpScroll(last);
      }
      final end = pos.maxScrollExtent;
      await h.jumpScroll(0);
      tester.view.physicalSize = Size(screenPx.width, (screenPx.height + end * kDpr + 2).ceilToDouble());
      await h.settle(800);
      final content = tester.renderObject<RenderRepaintBoundary>(find
          .descendant(of: find.descendant(of: find.byType(ModelsPage), matching: find.byType(HoloScreenBackground)), matching: find.byType(RepaintBoundary))
          .first);
      final at = content.localToGlobal(Offset.zero);
      expect(at, origin);
      double top(Finder f) => (tester.getRect(f).top - at.dy) * kDpr;
      Finder group(String t) => find.byWidgetPredicate((w) => w is GroupLabel && w.text == t);
      Finder label(String t) => find.byWidgetPredicate((w) => w is FieldLabel && w.text == t);
      final chatTop = mode == 'cloud' ? top(label('Chat')) : top(find.byKey(const ValueKey('chat-phone-only')));
      final panelEnd = (tester.getRect(find.ancestor(of: _modelsField('tags'), matching: find.byType(SettingsPanel)).first).bottom - at.dy) * kDpr;
      // [from, to) of the content layer in px, and where it goes.
      final aEnd = top(group('Where AI runs')).roundToDouble();
      final bFrom = top(group('Speech to text')).roundToDouble();
      final bTo = top(label(AppText.aiNotesLanguage)).roundToDouble();
      final cFrom = chatTop.roundToDouble();
      final cTo = panelEnd.ceilToDouble();
      final slices = [(0.0, aEnd, 0.0), (bFrom, bTo, aEnd), (cFrom, cTo, aEnd + bTo - bFrom)];
      expect(slices.last.$3 + cTo - cFrom, lessThan(screenPx.height), reason: 'the cut page fits one screen');
      double fitShift(double px) => slices.lastWhere((s) => px >= s.$1).$3 - slices.lastWhere((s) => px >= s.$1).$1;

      Future<ui.Image> layer(Rect dp) => tester.runAsync(() => (content.debugLayer! as OffsetLayer).toImage(dp, pixelRatio: kDpr)).then((i) => i!);
      final whole = await layer(Offset.zero & content.size);
      final rec = ui.PictureRecorder();
      final canvas = Canvas(rec)..drawImage(plate, Offset.zero, Paint());
      for (final (from, to, dest) in slices) {
        canvas.drawImageRect(whole, Rect.fromLTRB(0, from, screenPx.width, to), Rect.fromLTRB(0, dest, screenPx.width, dest + to - from), Paint());
      }
      final page = (await tester.runAsync(() => rec.endRecording().toImage(screenPx.width.round(), screenPx.height.round())))!;
      await _writePng(tester, page, 'settings-fit-$mode');

      // Each row's place on the cut page, then the row with each option.
      final rowsJson = <Map<String, Object?>>[];
      final rowImages = <String, Object>{};
      for (final row in [...rows, if (mode == 'phone') 'chat']) {
        final f = row == 'chat' && mode == 'phone' ? find.byKey(const ValueKey('chat-phone-only')) : _modelsField(row);
        final r = tester.getRect(f).shift(-at);
        final shift = fitShift(r.top * kDpr) / kDpr;
        rowsJson.add({'id': row, 'menu': options.containsKey(row) ? 'menu2-$row-$mode' : null, ..._half(r.shift(Offset(0, shift)))});
      }
      // Each option's row is cut at the row's place on the cut page (whole
      // half-size px), so the page can swap it in. An option whose field is
      // shorter than the row's (one-line name where the pick has two) is
      // topped up with the panel under it; a taller one keeps its height.
      for (final row in rows) {
        final slot = rowsJson.firstWhere((j) => j['id'] == row);
        final dest = Rect.fromLTRB(2.0 * (slot['left']! as int), 2.0 * (slot['top']! as int), 2.0 * (slot['right']! as int), 2.0 * (slot['bottom']! as int));
        final images = <String, Object>{};
        // Where the row's cut starts in the content layer with the saved pick.
        final r0 = tester.getRect(_modelsField(row)).shift(-at) * kDpr;
        final top0 = dest.top - fitShift(r0.top);
        for (final (id, _, _) in options[row]!) {
          _setPick(h, row, id);
          await h.settle(400);
          // Some picks add a note above the row (LFM2.5's language note):
          // follow the field.
          final r = tester.getRect(_modelsField(row)).shift(-at) * kDpr;
          final top = top0 + (r.top - r0.top).roundToDouble();
          final fieldH = 2 * ((r.bottom - top) / 2).roundToDouble();
          final height = math.max(fieldH, dest.height);
          final layerNow = await layer(Offset.zero & content.size);
          final rec = ui.PictureRecorder();
          final canvas = Canvas(rec)
            ..drawImageRect(plate, Rect.fromLTWH(dest.left, dest.top, dest.width, height), Rect.fromLTWH(0, 0, dest.width, height), Paint())
            ..drawImageRect(layerNow, Rect.fromLTWH(dest.left, top, dest.width, fieldH), Rect.fromLTWH(0, 0, dest.width, fieldH), Paint());
          if (fieldH < height) {
            // One px row of bare panel from just under the field, stretched.
            canvas.drawImageRect(layerNow, Rect.fromLTWH(dest.left, top + fieldH + 2, dest.width, 1), Rect.fromLTWH(0, fieldH, dest.width, height - fieldH), Paint());
          }
          final image = (await tester.runAsync(() => rec.endRecording().toImage(dest.width.round(), height.round())))!;
          final name = 'row-$mode-$row-${_fileId(id)}';
          await _writePng(tester, image, name);
          images[id] = {
            'image': name,
            'width': dest.width / 2,
            'height': height / 2,
            if (fieldH < dest.height) 'toppedUp': (dest.height - fieldH) / 2,
            if (fieldH > dest.height) 'tallerThanRow': (fieldH - dest.height) / 2,
          };
        }
        rowImages[row] = images;
        _setPick(h, row, picked[row]!);
        await h.settle(400);
      }
      await tester.runAsync(() => File('$shotsDir/settings-fit-$mode.json').writeAsString(const JsonEncoder.withIndent('  ').convert({
            'page': 'settings-fit-$mode',
            'width': screenPx.width / 2,
            'height': screenPx.height / 2,
            'rows': rowsJson,
            'menus': menus,
            'rowImages': rowImages,
          })));
    }, kinds: tall);
  }

  // Where the landing page's arrows point (scene 37): the names in Voice
  // profiles (voice-profiles.webp, scene 32) and the speaker chips and first
  // line labels in the named transcript (voices-named.webp, scene 16), in
  // px of the half-size images. Same setups as those scenes; the check
  // shots must match theirs.
  const cast = ['Emma', 'Daniel', 'Sarah'];
  store('37-arrows-voice-profiles', (tester, fit, shot) async {
    usePhoneAiPhone(addTearDown);
    final h = await ScreenHarness.pump(tester,
        theme: HoloThemeId.light, route: HoloRoutes.settingsPage(SettingsPage.voices), seedExtra: _voiceProfiles, overrides: phoneAiOverrides());
    await fit(h);
    final at = (h.shotKey.currentContext!.findRenderObject() as RenderRepaintBoundary).localToGlobal(Offset.zero);
    await tester.runAsync(() => File('$shotsDir/arrows-voice-profiles.json').writeAsString(jsonEncode({
          for (final name in cast) name: _half(tester.getRect(find.text(name)).shift(-at)),
        })));
    await shot(h);
  }, kinds: tall);

  store('37-arrows-voices-named', (tester, fit, shot) async {
    final h = await ScreenHarness.pump(tester,
        theme: HoloThemeId.light, route: HoloRoutes.transcript('r1', tab: RecordingTab.transcript), seedExtra: _voices(named: true));
    await fit(h);
    await _underPlayer(tester, h);
    final box = h.shotKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final at = box.localToGlobal(Offset.zero);
    final screen = Offset.zero & box.size;
    Map<String, Object?>? onScreen(Rect r) => r.overlaps(screen) ? {..._half(r), 'cutOff': !(screen.contains(r.topLeft) && screen.contains(r.bottomRight - const Offset(.01, .01)))} : null;
    final out = <String, Object?>{};
    for (final name in cast) {
      final chip = find.byWidgetPredicate((w) => w is SpeakerChip && w.label == name);
      final chipRect = tester.getRect(chip).shift(-at);
      final lines = [
        for (final e in find.text(name).evaluate())
          if (find.ancestor(of: find.byElementPredicate((x) => x == e), matching: chip).evaluate().isEmpty)
            tester.getRect(find.byElementPredicate((x) => x == e)).shift(-at),
      ]..sort((a, b) => a.top.compareTo(b.top));
      final first = lines.where((r) => r.top > chipRect.bottom).firstOrNull;
      out[name] = {
        'chip': onScreen(chipRect),
        'chipName': onScreen(tester.getRect(find.descendant(of: chip, matching: find.text(name))).shift(-at)),
        'firstLine': first == null ? null : onScreen(first),
      };
    }
    await tester.runAsync(() => File('$shotsDir/arrows-voices-named.json').writeAsString(jsonEncode(out)));
    await shot(h);
  }, kinds: tall);

  // The landing page's Costs step (costs.webp): Settings › API usage on its
  // first period (7 days), with a calm week of small costs across Gemini,
  // OpenAI, Anthropic, Meta and OpenRouter, and one Ask across recordings.
  store('38-usage', (tester, fit, shot) async {
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, route: HoloRoutes.usage, seedExtra: _usageWeek);
    await fit(h);
    await h.settle(900);
    await shot(h);
  }, kinds: tall);

  // The landing page's Set up step: a fan of four cards (voice-profiles.webp
  // from scene 32 and these three). Models & defaults in Both with a mix of
  // phone and cloud picks; Local inference at Tags, gists and summaries run on (CPU or GPU) down
  // to CPU cores; Prompts with its four boxes.
  store('39-fan-models', (tester, fit, shot) async {
    usePhoneAiPhone(addTearDown);
    final h = await ScreenHarness.pump(tester,
        theme: HoloThemeId.light, route: HoloRoutes.settingsPage(SettingsPage.models), seedExtra: _mixedPicks, overrides: phoneAiOverrides());
    await fit(h);
    // Where AI runs, Speech to text and Summaries, then Tags and gists
    // (Language for AI notes and Chat cut out).
    await _cutPage(tester, h, '39-fan-models', (at) => [
          (0, at(_label(AppText.aiNotesLanguage)).top),
          (at(_label(AppText.tagsAndGists)).top, at(_panelOf(_modelsField('tags'))).bottom),
        ]);
  }, kinds: tall);

  store('40-fan-local', (tester, fit, shot) async {
    usePhoneAiPhone(addTearDown);
    final h = await ScreenHarness.pump(tester,
        theme: HoloThemeId.light, route: HoloRoutes.settingsPage(SettingsPage.phone), seedExtra: _mixedPicks, overrides: phoneAiOverrides());
    await fit(h);
    // The title and intro (not the space used), then Tags and gists' Tags
    // run on (CPU or GPU) and GPU check (its model rows and Long recordings
    // cut out), then Speed's CPU cores.
    await _cutPage(tester, h, '40-fan-local', (at) {
      final panel = _panelOf(find.byKey(const ValueKey('local-tags-backend')));
      final box = at(find.descendant(of: panel, matching: find.byType(DecoratedBox)).first);
      final speed = at(_group('Speed'));
      return [
        (0, at(find.textContaining('on this phone.').first).top),
        (at(find.byType(SheetSub).first).top, at(_group('Speech to text')).top),
        (at(_group('Tags, gists and summaries')).top, at(_group('Tags, gists and summaries')).bottom),
        (box.top, at(_label(AppText.localLongRecordingsLabel)).top - 2 * HoloSpace.s4),
        (box.bottom - HoloSpace.s4, at(panel).bottom),
        (speed.top, at(_panelOf(find.byKey(const ValueKey('local-threads')))).bottom),
      ];
    });
  }, kinds: tall);

  store('41-fan-prompts', (tester, fit, shot) async {
    usePhoneAiPhone(addTearDown);
    final h = await ScreenHarness.pump(tester,
        theme: HoloThemeId.light, route: HoloRoutes.settingsPage(SettingsPage.prompts), seedExtra: _mixedPicks, overrides: phoneAiOverrides());
    await fit(h);
    // The page as it really looks, from the top: the Summary prompt being
    // edited (focused, after a sentence the user typed; no caret drawn, "Saved ✓" and
    // Reset in its footer), then the Tagging prompt (its note is below the
    // screen).
    final editor = find.byType(PromptEditor).first;
    final field = find.descendant(of: editor, matching: find.byType(EditableText));
    final def = tester.widget<EditableText>(field).controller.text;
    const anchor = 'leave it out.';
    const added = ' Keep it under 150 words.';
    final caret = def.indexOf(anchor) + anchor.length;
    expect(caret, greaterThan(anchor.length - 1), reason: 'the default Summary prompt has "$anchor"');
    final edited = def.replaceRange(caret, caret, added);
    final cursor = EditableText.debugDeterministicCursor;
    EditableText.debugDeterministicCursor = true; // no blink timer: the caret's state stays as set below
    addTearDown(() => EditableText.debugDeterministicCursor = cursor);
    await tester.showKeyboard(field);
    tester.testTextInput.updateEditingValue(
        TextEditingValue(text: edited, selection: TextSelection.collapsed(offset: caret + added.length)));
    await h.settle(200);
    // The box scrolled to its end: the typed sentence, then Transcript: and
    // the tinted {transcript}.
    await h.jumpScroll(1e6, scrollable: find.descendant(of: editor, matching: find.byType(Scrollable)).first);
    await h.settle(200); // "Saved ✓" 600 ms after the last keystroke
    expect(find.text('Saved'), findsOneWidget);
    // Still focused (blue border and halo), but no caret drawn (the user's
    // choice for the landing picture).
    tester.state<EditableTextState>(field).renderEditable.showCursor.value = false;
    await shot(h);
  }, kinds: tall);

  _landingSummary();
  _landingFindJump();
}

// The landing page's Find step: search "cost" (written as 43-find-search-tall,
// to check against find.webp), then a real tap on Dr. Lucy Parker's 3:34 line,
// which opens Customer interview — Harbor Dental on its Transcript at that
// line (43-find-jump-tall). Also writes where the result line, the
// highlighted line and the player sit (px of the 540×1170 still).
void _landingFindJump() {
  store('43-find-jump', (tester, fit, shot) async {
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, seedExtra: _gemini);
    await fit(h);
    final box = h.shotKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final at = box.localToGlobal(Offset.zero);
    Map<String, int> rect(Finder f) => _half(tester.getRect(f).shift(-at));

    final cursor = EditableText.debugDeterministicCursor;
    EditableText.debugDeterministicCursor = true; // no blink timer: the caret stays hidden once hidden below
    addTearDown(() => EditableText.debugDeterministicCursor = cursor);
    await h.tapLabel('Search recordings');
    await tester.enterText(find.byType(TextField).first, 'cost');
    await h.settle(900);
    // Still focused, but no caret drawn after "cost" (the user's choice for the landing picture).
    tester.state<EditableTextState>(find.byType(EditableText).first).renderEditable.showCursor.value = false;
    await tester.pump();
    final hit = find.textContaining('want to see what each summary', findRichText: true).first;
    // The result: its speaker row (Dr. Lucy Parker 3:34) down to the line's text.
    final speaker = find.text('Dr. Lucy Parker').first;
    final result = rect(hit);
    final top = rect(speaker)['top']!;
    final search = (await tester.runAsync(() => box.toImage(pixelRatio: kDpr)))!;
    await _writePng(tester, search, '43-find-search-tall');

    await h.tap(hit, settleMs: 1500);
    // The harness's audio never loads, so the app's seek to the line can't
    // land; park the playhead where that seek puts it (the line's start).
    final db = h.container.read(databaseProvider);
    final rec = await tester.runAsync(() => db.getRecording('r2'));
    final segs = (await tester.runAsync(() => db.getSegments('t-r2')))!;
    final seg = segs.firstWhere((s) => s.segmentText.contains('want to see what each summary'));
    debugPrint('JUMP ${rec?.title}: segment ${seg.orderIndex} at ${seg.startMs} ms');
    tester.widget<MiniPlayer>(find.byType(MiniPlayer)).player.position.value = Duration(milliseconds: seg.startMs);
    await h.settle(900);
    final line = find.textContaining('want to see what each summary', findRichText: true).first;
    final out = {
      'find': {'result': {...result, 'top': top}},
      'jump': {'line': rect(line), 'player': rect(find.byType(MiniPlayer))},
    };
    await tester.runAsync(() => File('$shotsDir/arrows-find.json').writeAsString(jsonEncode(out)));
    await shot(h);
  }, kinds: const [('tall', Size(1080, 2340), kDpr)]);
}

// The landing page's Summarise step (summary.webp): Weekly product sync's
// Summary tab from the top, as 02-summary but with a short overview and short
// key points (_shortSummary) so the Key points show under it. Also writes
// where the gist, the Summary heading, the overview, Key points and the first
// point sit (px of the 540×1170 still), for the page's doodle arrows.
void _landingSummary() {
  store('42-landing-summary', (tester, fit, shot) async {
    final h = await ScreenHarness.pump(tester,
        theme: HoloThemeId.light, route: HoloRoutes.transcript('r1', tab: RecordingTab.summary), seedExtra: _shortSummary);
    await fit(h);
    await h.jumpScroll(0);
    final box = h.shotKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final at = box.localToGlobal(Offset.zero);
    final screen = Offset.zero & box.size;
    Map<String, Object?> rect(Finder f) {
      final r = tester.getRect(f).shift(-at);
      return {..._half(r), 'cutOff': !(screen.contains(r.topLeft) && screen.contains(r.bottomRight - const Offset(.01, .01)))};
    }

    // "Summary" is both the tab and the heading under the tabs: the heading is the lower one.
    final heading = find.text('Summary').evaluate().map((e) => find.byElementPredicate((x) => x == e)).reduce((a, b) => tester.getRect(a).top > tester.getRect(b).top ? a : b);
    final out = {
      'gist': rect(find.byKey(const ValueKey('recording-gist'))),
      'summaryHeading': rect(heading),
      'summaryText': rect(find.textContaining(_shortOverview, findRichText: true).first),
      'keyPointsHeading': rect(find.text('Key points').first),
      'firstKeyPoint': rect(find.textContaining(_shortPoints.first, findRichText: true).first),
    };
    await tester.runAsync(() => File('$shotsDir/arrows-summary.json').writeAsString(jsonEncode(out)));
    await shot(h);
  }, kinds: const [('tall', Size(1080, 2340), kDpr)]);
}

const _shortOverview = 'Team agreed to ship offline mode behind a flag and fix onboarding.';
const _shortPoints = [
  'Offline mode beta by the 20th if QA starts Monday.',
  'Users still drop off at the permissions screen.',
  'Export redesign cut; only PDF margins get fixed.',
];

/// [_gemini], with "Weekly product sync"'s summary overview and key points
/// made short (decisions and action items unchanged).
Future<void> _shortSummary(AppDatabase db) async {
  await _gemini(db);
  final t = await (db.select(db.transcripts)..where((t) => t.id.equals('t-r1'))).getSingle();
  final summary = jsonDecode(t.summaryJson!) as Map<String, Object?>;
  summary['overview'] = _shortOverview;
  summary['points'] = _shortPoints;
  await (db.update(db.transcripts)..where((t) => t.id.equals('t-r1')))
      .write(TranscriptsCompanion(summary: const Value(_shortOverview), summaryJson: Value(jsonEncode(summary))));
}

Finder _label(String t) => find.byWidgetPredicate((w) => w is FieldLabel && w.text == t);
Finder _group(String t) => find.byWidgetPredicate((w) => w is GroupLabel && w.text == t);
Finder _panelOf(Finder f) => find.ancestor(of: f, matching: find.byType(SettingsPanel)).first;

/// Cuts the settings page on screen down to one screen, as scene 35 does:
/// lays the whole page out at once, then stacks [slices] (top to bottom,
/// [from, to) in dp of the whole page, given each finder's rect there via
/// `at`) on the screen background. Writes `<name>-tall.png`.
Future<void> _cutPage(WidgetTester tester, ScreenHarness h, String name, List<(double, double)> Function(Rect Function(Finder) at) slices) async {
  final screen = h.shotKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
  final origin = screen.localToGlobal(Offset.zero);
  final screenPx = screen.size * kDpr;
  // The page's own background (the one around its panels).
  final background = find.ancestor(of: find.byType(SettingsPanel).first, matching: find.byType(HoloScreenBackground)).first;

  // The screen background alone, at the screen's size.
  final plateKey = GlobalKey();
  final plateEntry = OverlayEntry(builder: (_) => RepaintBoundary(key: plateKey, child: const HoloScreenBackground()));
  Overlay.of(tester.element(background), rootOverlay: true).insert(plateEntry);
  await tester.pump();
  final plateBox = plateKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  expect(plateBox.size, screen.size);
  final plate = (await tester.runAsync(() => plateBox.toImage(pixelRatio: kDpr)))!;
  plateEntry.remove();
  await tester.pump();

  // The whole page laid out at once, so every part is painted.
  await h.jumpScroll(0);
  final pos = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
  for (var last = -1.0; pos.maxScrollExtent != last;) {
    last = pos.maxScrollExtent;
    await h.jumpScroll(last);
  }
  final end = pos.maxScrollExtent;
  await h.jumpScroll(0);
  tester.view.physicalSize = Size(screenPx.width, (screenPx.height + end * kDpr + 2).ceilToDouble());
  await h.settle(800);
  final content = tester.renderObject<RenderRepaintBoundary>(
      find.descendant(of: background, matching: find.byType(RepaintBoundary)).first);
  final at = content.localToGlobal(Offset.zero);
  expect(at, origin);
  final cuts = slices((f) => tester.getRect(f).shift(-at));

  final whole = (await tester.runAsync(() => (content.debugLayer! as OffsetLayer).toImage(Offset.zero & content.size, pixelRatio: kDpr)))!;
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec)..drawImage(plate, Offset.zero, Paint());
  var dest = 0.0;
  for (final (from, to) in cuts) {
    final a = (from * kDpr).roundToDouble();
    final b = (to * kDpr).roundToDouble();
    canvas.drawImageRect(whole, Rect.fromLTRB(0, a, screenPx.width, b), Rect.fromLTRB(0, dest, screenPx.width, dest + b - a), Paint());
    dest += b - a;
  }
  debugPrint('CUT $name: ${(dest / kDpr).round()} of ${(screenPx.height / kDpr).round()} dp');
  expect(dest, lessThanOrEqualTo(screenPx.height - _bottom * kDpr), reason: 'the cut page fits one screen');
  final page = (await tester.runAsync(() => rec.endRecording().toImage(screenPx.width.round(), screenPx.height.round())))!;
  await _writePng(tester, page, '$name-tall');
}

/// Scene 39-41's picks: speech to text on the phone (X-ASR), summaries in
/// the cloud (Gemini 3.5 Flash-Lite), tags and gists on the phone (Qwen3.5
/// 0.8B fine-tuned).
Future<void> _mixedPicks(AppDatabase db) async {
  await _gemini(db);
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(PrefKeys.defaultTranscriptionModel, AppConstants.transcriptionModelLocal);
  await prefs.setString(PrefKeys.defaultSummaryModel, AppConstants.geminiFlashLite);
  await prefs.setString(PrefKeys.defaultTagModel, AppConstants.tagModelQwen);
}

/// The usage log for scene 38, replacing the fixture's: (task, model id,
/// provider, recording or null for Ask across recordings, when, cost in USD).
Future<void> _usageWeek(AppDatabase db) async {
  await db.delete(db.usageLogs).go();
  String id(String name) => modelId(name);
  final rows = [
    ('chat', 'claude-sonnet-5-6', 'anthropic', 'r1', at(0, 14, 5), 0.018),
    ('tagging', id('Gemini 3 Flash-Lite'), 'gemini', 'r1', at(0, 10, 54), 0.001),
    ('summary', id('Gemini 3 Flash-Lite'), 'gemini', 'r1', at(0, 10, 53), 0.002),
    ('transcription', id('Gemini 3 Flash Audio'), 'gemini', 'r1', at(0, 10, 52), 0.041),
    ('chat', id('Gemini 3 Flash'), 'gemini', null, at(1, 17, 20), 0.006),
    ('tagging', id('GPT-6 Luna'), 'openai', 'r3', at(1, 15, 42), 0.001),
    ('summary', id('GPT-6.2 Sol'), 'openai', 'r3', at(1, 15, 41), 0.012),
    ('transcription', id('GPT-4o Transcribe'), 'openai', 'r3', at(1, 15, 38), 0.118),
    ('summary', id('DeepSeek V4'), 'openrouter', 'r4', at(2, 11, 31), 0.004),
    ('transcription', id('Muse Voice Transcribe'), 'meta', 'r4', at(2, 11, 29), 0.064),
    ('summary', 'claude-haiku-5-5', 'anthropic', 'r7', at(4, 9, 12), 0.008),
    ('transcription', id('Gemini 3 Flash Audio'), 'gemini', 'r7', at(4, 9, 10), 0.052),
  ];
  for (final (op, model, provider, rec, time, cost) in rows) {
    await db.into(db.usageLogs).insert(UsageLogsCompanion.insert(
          operationType: op,
          model: model,
          provider: provider,
          costUsd: cost,
          recordingId: Value(rec),
          createdAt: Value(time),
          inputTokens: Value(op == 'transcription' ? 0 : (cost * 400000).round()),
          outputTokens: Value(op == 'transcription' ? 0 : (cost * 20000).round()),
          audioDurationSeconds: Value(op == 'transcription' ? (cost / 0.0001).round() : 0),
        ));
  }
}
