// Landing-page loops (useholo.app): the real app through the screen harness,
// rendered frame by frame on the fake clock at a steady 60 fps (transitions
// included). Taps, drags and holds are real pointer events at known times, so
// the app shows its own press feedback; each touch is logged so the tap ring
// is drawn in post exactly in sync. Typing goes straight into the field (the
// test engine draws no keyboard, and none takes space). The AI text is the
// real Gemini 3.5 Flash-Lite output saved from the emulator runs
// (2026-11-14), replayed: no key, no network.
//
// Frames land in `<shots dir>/clip-<name>/f00000.png…` (1080×2340, frame k =
// app time k/60 s) with `touches.json` ([frame, down|move|up, x, y, kind] in
// frame px; kind "edge" is the system back swipe). Render-only; skipped
// unless HOLO_SCREENS is set.
//
// Run with the local clock at about 15:30 ("Good afternoon", as the 3:30
// status bar): a POSIX TZ with minutes, e.g. UTC 10:47 → TZ=UTC-04:43.
//   TZ=UTC-04:43 flutter test --tags screens --dart-define=HOLO_SCREENS=1 \
//     --dart-define=HOLO_SHOTS_DIR=/abs/dir test/store/landing_reels_test.dart
//
// Post (the stills' drawn 3:30 status bar, the tap ring, 540×1170 ffv1),
// then H.264 + VP9 at 60 fps CFR: /tmp/landing-reels/scripts/compose.py and
// enc.sh (recipes from the landing clips handoff).
@Tags(['screens'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show Override;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/ai_http.dart' show CancelToken;
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/router/holo_page_transitions.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/chat/view_models/library_chat_view_model.dart';
import 'package:holo/features/transcription/widgets/audio_player_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../screens/fixtures.dart';
import '../screens/harness.dart';

/// Status bar and gesture strip of a current phone, in dp (as the stills).
const double _top = 30;
const double _bottom = 20;
const _tall = Size(1080, 2340);

const _fps = 60;

/// Records frames of the harness's app, one per 1/60 s of app time, and
/// drives touches at frame-exact times.
class _Clip {
  _Clip(this.h, this.name);
  final ScreenHarness h;
  final String name;
  int _n = 0;
  final _touches = <List<Object>>[];
  TestGesture? _g;
  Offset _at = Offset.zero;
  String _kind = 'tap';

  /// Runs before every frame (e.g. to move the playhead).
  void Function(Duration now)? onFrame;

  /// Runs after every frame is taken, with its index (checks).
  void Function(int frame)? afterFrame;

  WidgetTester get t => h.tester;

  int _us(int n) => (n * 1000000 / _fps).round();

  /// App time of the next frame, from the clip's start.
  Duration get now => Duration(microseconds: _us(_n));

  Future<void> frame() async {
    onFrame?.call(now);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 4)));
    await t.pump(Duration(microseconds: _us(_n + 1) - _us(_n)));
    await h.shot('clip-$name/f${_n.toString().padLeft(5, '0')}');
    afterFrame?.call(_n);
    _n++;
  }

  /// Lets [ms] of app time pass, a frame every 1/60 s.
  Future<void> play(int ms) async {
    final end = _n + (ms * _fps / 1000).round();
    while (_n < end) {
      await frame();
    }
  }

  /// Plays until the clip is [ms] long.
  Future<void> until(int ms) => play(math.max(0, ms - (_n * 1000 / _fps).round()));

  void _log(String what) => _touches.add([_n, what, _at.dx * kDpr, _at.dy * kDpr, _kind]);

  /// A touch of [kind]; "edge" is the system's back swipe, which the app
  /// never sees (only its ring is logged; the clip sends the back itself).
  Future<void> down(Offset p, {String kind = 'tap'}) async {
    _kind = kind;
    _at = p;
    if (kind != 'edge') {
      _g = await t.createGesture();
      await _g!.down(p, timeStamp: now);
    }
    _log('down');
  }

  Future<void> move(Offset p) async {
    _at = p;
    await _g?.moveTo(p, timeStamp: now);
    _log('move');
  }

  Future<void> up() async {
    await _g?.up(timeStamp: now);
    _log('up');
    _g = null;
  }

  Future<void> tap(Offset p, {int holdMs = 66}) async {
    await down(p);
    await play(holdMs);
    await up();
  }

  /// Moves the held finger to [to] over [ms] (cosine ease), a step per frame.
  Future<void> slide(Offset to, int ms) async {
    final from = _at;
    final n = (ms * _fps / 1000).round();
    for (var i = 1; i <= n; i++) {
      final f = (1 - math.cos(math.pi * i / n)) / 2;
      await move(Offset.lerp(from, to, f)!);
      await frame();
    }
  }

  /// Press at [from], slide to [to] over [ms], hold still [holdMs], let go.
  Future<void> drag(Offset from, Offset to, int ms, {int holdMs = 120, String kind = 'tap'}) async {
    await down(from, kind: kind);
    await frame();
    await slide(to, ms);
    await play(holdMs);
    await up();
  }

  void writeTouches() {
    File('$shotsDir/clip-$name/touches.json').writeAsStringSync(jsonEncode({'fps': _fps, 'frames': _n, 'touches': _touches}));
  }
}

/// just_audio and audio_session for a page whose player must play: the
/// harness's inert player never leaves "loading", so play never starts.
/// This one loads at once (ready, [_duration] long), and [report] sets
/// where the playhead is.
class _Audio {
  _Audio(this._duration);
  final Duration _duration;
  MockStreamHandlerEventSink? _sink;

  void install() {
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('com.ryanheise.just_audio.methods'), (call) async {
      if (call.method == 'init') {
        final id = (call.arguments as Map)['id'] as String;
        m.setMockMethodCallHandler(MethodChannel('com.ryanheise.just_audio.methods.$id'), (c) async {
          if (c.method == 'load') {
            Timer(const Duration(milliseconds: 1), () => report(Duration.zero));
            return {'duration': _duration.inMicroseconds};
          }
          // The player's own report once the seek lands (a hair past it,
          // as a decoder lands).
          if (c.method == 'seek') {
            final at = Duration(microseconds: ((c.arguments as Map)['position'] as int?) ?? 0);
            Timer(const Duration(milliseconds: 40), () => report(at + const Duration(milliseconds: 15)));
          }
          return <String, dynamic>{};
        });
        m.setMockStreamHandler(EventChannel('com.ryanheise.just_audio.events.$id'), MockStreamHandler.inline(onListen: (_, s) {
          _sink = s;
        }));
        m.setMockStreamHandler(EventChannel('com.ryanheise.just_audio.data.$id'), MockStreamHandler.inline(onListen: (_, _) {}));
      }
      return <String, dynamic>{};
    });
    m.setMockMethodCallHandler(const MethodChannel('com.ryanheise.audio_session'), (call) async => null);
    m.setMockMethodCallHandler(const MethodChannel('com.ryanheise.android_audio_manager'), (call) async {
      return call.method == 'requestAudioFocus' ? true : null;
    });
  }

  /// A playback event: the playhead at [at] now (just_audio adds the wall
  /// time since, a few ms, while playing).
  void report(Duration at) => _sink?.success({
        'processingState': 3,
        'updateTime': DateTime.now().millisecondsSinceEpoch,
        'updatePosition': at.inMicroseconds,
        'bufferedPosition': _duration.inMicroseconds,
        'duration': _duration.inMicroseconds,
        'currentIndex': 0,
      });
}

/// Answers with [template], streamed on the clip's clock.
/// `{Name: words}` in the template becomes the `[#n]` handle of the prompt
/// line where Name says those words, so the citations land on the real
/// lines whatever order the recordings are listed in.
class _ScriptedChat extends ChatService {
  _ScriptedChat(this.template);
  final String template;
  final controller = StreamController<String>();
  String _system = '';
  bool asked = false;

  String get text => template.replaceAllMapped(RegExp(r'\{([^:}]+): ([^}]+)\}'), (m) {
        final line = RegExp('\\[#(\\d+) [^\\]]*\\] ${RegExp.escape(m[1]!)}: ${RegExp.escape(m[2]!)}').firstMatch(_system);
        if (line == null) throw StateError('no line where ${m[1]} says "${m[2]}"');
        return '[#${line[1]}]';
      });

  /// Streams the answer [perFrame] characters a frame (a citation handle
  /// counts as one, so it never shows half-typed), so the text grows on
  /// every frame.
  Future<void> feed(_Clip clip, {int perFrame = 3}) async {
    final units = [for (final m in RegExp(r'\[#\d+\]|.', dotAll: true).allMatches(text)) m[0]!];
    for (var i = 0; i < units.length; i += perFrame) {
      controller.add(units.sublist(i, math.min(i + perFrame, units.length)).join());
      await clip.frame();
    }
    await controller.close();
  }

  @override
  Stream<String> sendMessageStream(
    String message,
    String transcriptContext,
    List<Map<String, String>> history, {
    required String model,
    ProviderKeys? keys,
    String? openaiKey,
    String? bedrockApiKey,
    String? bedrockRegion,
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
    _system = system ?? '';
    asked = true;
    onUsage?.call(9200, 80);
    return controller.stream;
  }
}

/// The landing week (landing_emulator_seed_test: the fixture week without
/// its half-finished rows and r3), with what Gemini 3.5 Flash-Lite wrote for
/// it on the emulator (as store_shots_test `_gemini`): every gist, "Weekly
/// product sync"'s summary and its chat. A Gemini key is set, and Gemini is
/// the chat and summary model.
Future<void> _week(AppDatabase db) async {
  for (final id in ['r-transcribing', 'r6', 'r8', 'r3']) {
    await db.deleteRecording(id);
  }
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

/// [_week] plus the three #budget recordings of the store's "09-ask-across"
/// scene (no saved question; the clip asks it), with their Gemini gists.
Future<void> _budgetWeek(AppDatabase db) async {
  await _week(db);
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
  const gists = {
    'b1': 'Jake and Megan lock the Q1 budget.',
    'b2': 'Megan and Chris skip the spring trade show.',
    'b3': 'Lisa and Jake agree on a monthly retainer.',
  };
  for (final e in gists.entries) {
    await db.saveGist('t-${e.key}', e.value);
  }
}

/// Registers clip [name]: pumps the app with [seed] at [route] (Light,
/// animations on), switches to the landing frame, runs [body], and writes
/// the touch log.
void _clip(String name, Future<void> Function(_Clip c) body,
    {Future<void> Function(AppDatabase db) seed = _week, String route = '/', List<Override> overrides = const []}) {
  testWidgets('clip $name', skip: !screensEnabled, (tester) async {
    await loadAppFonts();
    try {
      final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, reducedMotion: false, route: route, seedExtra: seed, overrides: overrides);
      tester.view.physicalSize = _tall;
      tester.view.padding = const FakeViewPadding(top: _top * kDpr, bottom: _bottom * kDpr);
      tester.view.viewPadding = const FakeViewPadding(top: _top * kDpr, bottom: _bottom * kDpr);
      await h.settle(1200);
      final c = _Clip(h, name);
      await body(c);
      c.writeTouches();
    } finally {
      await ScreenHarness.finish(tester);
    }
  }, timeout: const Timeout(Duration(minutes: 40)));
}

Offset _center(WidgetTester t, Finder f) => t.getCenter(f.first);

/// How opaque [e] is drawn: the product of the opacities above it (0 when
/// an Offstage hides it).
double _opacity(Element e) {
  var o = 1.0;
  void look(RenderObject? r) {
    if (r is RenderAnimatedOpacity) o *= r.opacity.value;
    if (r is RenderOpacity) o *= r.opacity;
    if (r is RenderOffstage && r.offstage) o = 0;
  }

  look(e.renderObject);
  e.visitAncestorElements((a) {
    if (a is RenderObjectElement) look(a.renderObject);
    return o > 0;
  });
  return o;
}

/// How much of [e] shows: its [_opacity], under its page's cover (the
/// screen ground a page transition lays over the page underneath).
double _shown(Element e) {
  var o = _opacity(e);
  e.visitAncestorElements((a) {
    if (a.widget is! HoloPageTransition) return true;
    final page = find.byElementPredicate((x) => identical(x, a));
    for (final cover in find.descendant(of: page, matching: find.byKey(HoloPageTransition.coverKey)).evaluate()) {
      o *= 1 - _opacity(cover);
    }
    return false;
  });
  return o;
}

/// The middle of the Home row titled [title] (where a thumb lands).
Offset _row(WidgetTester t, String title) => Offset(t.view.physicalSize.width / kDpr / 2, t.getCenter(find.text(title).first).dy);

/// Search with the Tag budget, type the question, tap "Ask holo: …" as soon
/// as the last key lands (inside search's 250 ms debounce, so its phrase
/// search never runs), and the answer streams in with its sources.
void _askAcross(String name, String template) {
  final chat = _ScriptedChat(template);
  _clip(name, seed: _budgetWeek, overrides: [libraryChatServiceProvider.overrideWithValue(chat)], (c) async {
    final t = c.t;
    // Frames where search's empty state or "Thinking" is drawn (a page
    // being covered stays in the tree, faded out, until its route settles).
    final noMatches = <int>[], covered = <String>[], thinking = <int>[];
    c.afterFrame = (n) {
      for (final e in find.textContaining('No matches').evaluate()) {
        final o = _shown(e);
        if (o > 0.004) {
          noMatches.add(n);
        } else {
          covered.add('$n');
        }
      }
      if (find.textContaining('Thinking').evaluate().isNotEmpty) thinking.add(n);
    };
    await c.play(500);
    await c.tap(_center(t, find.bySemanticsLabel('Search recordings')));
    await c.play(1300);
    await c.tap(_center(t, find.bySemanticsLabel('Tag')));
    await c.play(1300);
    await c.tap(_center(t, find.text('budget').last));
    await c.play(1100);
    const q = 'What did we decide on the budget?';
    for (var i = 1; i <= q.length; i++) {
      await t.enterText(find.byType(TextField).first, q.substring(0, i));
      await c.play(i == q.length ? 50 : 130);
    }
    await c.tap(_center(t, find.textContaining('Ask holo: ')));
    // The page opens and sends at once: "Thinking" shows briefly.
    while (!chat.asked) {
      await c.frame();
    }
    await c.play(450);
    await chat.feed(c);
    await c.play(2000);
    // ignore: avoid_print
    print('$name: "No matches" drawn in frames $noMatches (in the tree, faded out: ${covered.join(',')}); '
        '"Thinking" ${thinking.length} frames ${thinking.isEmpty ? '' : '${thinking.first}-${thinking.last}'}');
    expect(noMatches, isEmpty);
  });
}

void main() {
  // Home → tap "Weekly product sync" → its Summary (Gemini's gist and
  // summary) → three scrolls → Back to Home.
  _clip('summary', (c) async {
    final t = c.t;
    await c.play(2400);
    await c.tap(_row(t, 'Weekly product sync'));
    await c.until(4760);
    for (final at in [4760, 7090, 9410]) {
      await c.until(at);
      await c.drag(const Offset(213, 740), const Offset(213, 400), 800);
    }
    await c.until(12360);
    await c.tap(_center(t, find.bySemanticsLabel('Back')));
    await c.until(14750);
  });

  // Pull Home down to search → type "cost" → the matching lines → Back →
  // hold "Weekly product sync", slide to Move to folder → the picker → X.
  _clip('find', (c) async {
    final t = c.t;
    await c.play(2240);
    await c.drag(const Offset(206, 470), const Offset(206, 720), 850, holdMs: 450);
    await c.until(3800);
    for (final q in ['c', 'co', 'cos', 'cost']) {
      await t.enterText(find.byType(TextField).first, q);
      await c.play(200);
    }
    await c.until(9330);
    await c.tap(_center(t, find.bySemanticsLabel('Close search')));
    await c.until(10860);
    await c.down(_row(t, 'Weekly product sync'));
    await c.play(900);
    await c.slide(_center(t, find.text('Move to folder')), 600);
    await c.play(200);
    await c.up();
    await c.until(14580);
    await c.tap(_center(t, find.bySemanticsLabel('Close')));
    await c.until(16200);
  });

  // In "Weekly product sync"'s Chat: tap the answer's source → the Transcript
  // opens on Emma's line → play, pause at 3:25 → back swipe → Chat.
  _clip('citation-jump', (c) async {
    final t = c.t;
    final audio = _Audio(const Duration(minutes: 47, seconds: 12))..install(); // r1's length
    c.h.router.go(HoloRoutes.transcript('r1', tab: RecordingTab.chat));
    await c.h.settle(1500);
    final pos = t.state<ScrollableState>(find.byType(Scrollable).first).position;
    pos.jumpTo(pos.maxScrollExtent - 50);
    final player = t.widget<MiniPlayer>(find.byType(MiniPlayer)).player;
    // Where the clip ends (paused at 3:25), so the loop joins.
    unawaited(player.seekTo(const Duration(seconds: 205)));
    await c.h.settle(400);
    await c.play(2080);
    await c.tap(_center(t, find.textContaining('Good. Sarah, can you have')));
    await c.until(3800);
    final play = find.descendant(of: find.byType(MiniPlayer), matching: find.byType(PlayButton));
    await c.tap(_center(t, play));
    // Playing: the playhead runs on the clip's clock from Emma's 3:23.
    Duration? from;
    c.onFrame = (now) {
      if (!player.playing) return;
      from ??= now;
      audio.report(const Duration(seconds: 203) + (now - from!));
    };
    await c.until(5900);
    await c.tap(_center(t, play));
    await c.play(100);
    c.onFrame = null;
    await c.until(6940);
    await c.drag(const Offset(1.5, 514), const Offset(130, 514), 320, holdMs: 0, kind: 'edge');
    await t.binding.handlePopRoute();
    await c.until(9300);
  });

  // (A) Gemini's own answer (the emulator take "ask6"): Megan in Q1 budget review.
  _askAcross(
    'ask-across',
    'According to the "Q1 budget review" recording, Megan and Jake decided to keep the total Q1 budget at forty-eight '
        'thousand dollars, with six thousand dollars moving from events to paid ads. {Megan: Deal. Forty}',
  );

  // (B) The earlier two-recording answer: Megan in Q1 budget review and Jake
  // in Call with Brightline Studio.
  _askAcross(
    'ask-across-b',
    'The Q1 budget stays at \$48,000 in total, and \$6,000 moves from events to paid ads. {Megan: Deal. Forty} '
        'Jake also capped the Brightline Studio retainer at \$2,500 a month for the first quarter. {Jake: We can do}',
  );
}
