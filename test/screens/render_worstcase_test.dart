// Q3 — worst-case data stress shots. Feeds the real screens the
// longest / shortest / non-Latin / huge values a real user can produce and
// renders them at narrow widths and large text sizes, then logs every
// FlutterError (RenderFlex overflow etc.) per shot to `<shots>/errors.txt`.
//
// Skipped unless HOLO_WORSTCASE is defined (like the live tests). Run:
//   HOLO_SHOTS_DIR=/abs/dir ./test/screens/run_screens.sh --tags worstcase \
//     --dart-define=HOLO_WORSTCASE=1 test/screens/render_worstcase_test.dart
// Add `--plain-name <shot>` to re-run one case.
@Tags(['screens', 'worstcase'])
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesper/core/config/custom_models.dart';
import 'package:vesper/core/config/pref_keys.dart';
import 'package:vesper/core/database/app_database.dart';
import 'package:vesper/core/router/holo_routes.dart';
import 'package:vesper/core/services/key_health.dart';
import 'package:vesper/core/services/key_verifier.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/features/library/providers/library_filter_provider.dart';
import 'package:vesper/features/onboarding/providers/onboarding_provider.dart';

import 'fixtures.dart';
import 'harness.dart';

const bool worstcaseEnabled = String.fromEnvironment('HOLO_WORSTCASE') != '';

// ---------------------------------------------------------------------------
// Worst-case values (each one a real naming pattern, not keyboard mash)
// ---------------------------------------------------------------------------

const longTitle =
    'Quarterly business review with Northwind Industries Holdings — APAC expansion, pricing tiers and the 2027 hiring plan (part 2 of 3)';
const urlTitle = 'https://meet.northwind-industries-holdings.example.com/rec/2026-11-07/standup-7f3a9c1e';
const emailTitle = 'bartholomew.fitzgerald@northwind-industries-holdings.example.com';
const germanTitle = 'Donaudampfschifffahrtsgesellschaftskapitänsversammlungsprotokoll';
const zhTitle = '产品周会：离线模式延期、引导流程数据与导出重设计的取舍讨论';
const arTitle = 'اجتماع مراجعة المنتج الأسبوعي — خطة الإطلاق والتسعير';
const hiTitle = 'साप्ताहिक उत्पाद बैठक — लॉन्च योजना और मूल्य निर्धारण';
const emojiTitle = '🎙️ Standup 🚀🔥 w/ the team 👩‍💻👨‍💻🇸🇬';
const longFolder = 'Product team weekly syncs, roadmap planning and quarterly reviews 2026';
const fileTitle = 'WhatsApp Audio 2026-11-07 at 09.41.27_7f3a9c1e-0b2d-4e8f-9a1c-3d5e7f9b1a2c.opus';

const wSpeakers = [
  DemoSpeaker('s1', 'Aleksandra Wiśniewska-Kowalczyk'),
  DemoSpeaker('s2', 'Bartholomew Fitzgerald III'),
  DemoSpeaker('s3', 'Jo'),
  DemoSpeaker('s4', '王小明'),
  DemoSpeaker('s5', 'محمد عبد الرحمن'),
  DemoSpeaker('s6', 'Hannah Ramaswamy-Venkataraman'),
  DemoSpeaker('s7', 'Head of Customer Success, APAC (Singapore office)'),
  DemoSpeaker('s8', '😀'),
  DemoSpeaker('s9', 'Dr. Maximilian von Hohenzollern-Sigmaringen'),
];

const manyTags = [
  'meeting', 'product', 'roadmap', 'q4-planning-and-budget-review-2026', 'customer', 'apac', 'pricing', 'hiring',
  'northwind-industries-holdings', 'okrs', 'x', 'ux', 'research', 'interview', '会议', 'اجتماع', 'बैठक', '🚀',
  'legal-and-compliance-follow-ups', 'design', 'eng', 'sales', 'marketing', 'support', 'finance', 'ops', 'board',
  'investor-update', 'retro', 'standup', 'one-on-one', 'personal', 'ideas', 'todo',
];

List<DemoSeg> _wSegments() {
  final segs = <DemoSeg>[
    DemoSeg('s1', 0, 42,
        'Okay, let us start. Three things today: the APAC launch slip, the Northwind pricing tiers and whether we freeze hiring until the board meeting.'),
    DemoSeg('s2', 42, 75, 'Send the deck to $emailTitle before Friday, and the recording link is $urlTitle.'),
    DemoSeg('s3', 75, 77, 'Yes.'),
    DemoSeg('s4', 77, 120, '我同意，但是新加坡团队需要在下周一之前拿到最终的价格表，否则无法按时上线。'),
    DemoSeg('s5', 120, 160, 'نحن بحاجة إلى موافقة الفريق القانوني قبل الإطلاق في دبي، وهذا قد يستغرق أسبوعين.'),
    DemoSeg('s6', 160, 200, 'मुझे लगता है कि हमें पहले भारत में एक छोटा पायलट चलाना चाहिए।'),
    DemoSeg('s7', 200, 260, 'From the support side: $germanTitle is literally the name of the file the customer sent us 🙃.'),
    DemoSeg('s8', 260, 262, '👍'),
    DemoSeg('s9', 262, 330,
        'Let me be precise about the numbers, because they matter: we budgeted 1,234,567.89 Singapore dollars for the first two quarters, we have spent 43 percent of it, and at the current run rate we will be out of money in the third week of February, which is before the board meeting, which is why I am proposing the hiring freeze, the pricing change and the slip together rather than one at a time.'),
  ];
  // Long tail: the meeting runs past ten hours (timestamps 10:00:00+).
  for (var i = 0; i < 6; i++) {
    final t = 36000 + i * 240;
    segs.add(DemoSeg(wSpeakers[i % 9].id, t, t + 200, 'Late segment ${i + 1}: still going at ten hours in, wrapping up the action items one by one.'));
  }
  return segs;
}

const _nestedSummaryPoints = [
  '**Pricing**: the Northwind tiers move from three to five — _Starter_, **Team**, `Business`, Enterprise and a new APAC-only plan — with annual discounts of 15–22 % depending on seat count, and the change needs legal review in Singapore, Dubai and India before the launch slips past the board meeting in February.',
  '- Nested bullet the model wrote inside a bullet\n  - and a second level under it\n    1. with a numbered third level',
  'See $urlTitle for the deck; questions to $emailTitle.',
  '新加坡团队需要在下周一之前拿到最终的价格表。',
  'يحتاج الفريق القانوني إلى أسبوعين للموافقة.',
  '## A heading the model put inside a bullet',
];

DemoRec _w1() => DemoRec(
      id: 'w-long',
      title: longTitle,
      folder: longFolder,
      createdAt: at(0, 9, 5),
      duration: 37477, // 10:24:37
      status: 'transcribed',
      tags: manyTags,
      speakers: wSpeakers,
      segments: _wSegments(),
      summary: DemoSummary(
        model: 'Claude Sonnet 5.5',
        at: at(0, 19, 55),
        overview:
            '# Overview\nThe team agreed to **slip the APAC launch** by three weeks, rework the Northwind pricing tiers and freeze hiring until the board meeting. See $urlTitle.\n\n- point one inside the overview\n- point two',
        points: _nestedSummaryPoints,
        decisions: const [
          'Hiring freeze until the February board meeting; the two open engineering roles stay open but no offers go out.',
          'x',
        ],
        actions: [
          for (final s in wSpeakers) DemoAction(s.id, 'Send the revised pricing deck and the legal checklist to everyone on the APAC launch thread before Friday.'),
        ],
      ),
      chats: [
        DemoChat(
          'Summarize every decision, owner and deadline from this meeting as a numbered list with the exact quotes and timestamps, and flag anything that conflicts with the budget.',
          '## Decisions\n\n1. **Slip the APAC launch three weeks.** Aleksandra Wiśniewska-Kowalczyk proposed it at 00:00 and nobody objected.\n2. **Freeze hiring** until the board meeting (Dr. Maximilian von Hohenzollern-Sigmaringen, 04:22).\n   - The two open roles stay open.\n   - No offers go out.\n3. Pricing tiers go from three to five.\n\n## Owners\n\n- 王小明: final price list before Monday (01:17).\n- محمد عبد الرحمن: legal sign-off in Dubai, about two weeks (02:00).\n- Hannah Ramaswamy-Venkataraman: a small pilot in India first (02:40).\n- Bartholomew Fitzgerald III: send the deck to $emailTitle; link $urlTitle.\n\n## Budget conflicts\n\nAt the current run rate the 1,234,567.89 SGD budget runs out in the third week of February, before the board meeting. `$germanTitle` was the file name support mentioned.\n\n---\n\n${List.filled(6, 'This paragraph is here to make the answer very long, the way a detailed model answer really is, so the bubble has to scroll well past one screen.').join(' ')}',
          [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14],
          'Claude Sonnet 5.5',
          1.87,
        ),
      ],
    );

DemoRec _row(String id, String title, {required int h, int m = 0, int days = 0, String folder = 'Default', List<String> tags = const [], int dur = 600, String status = 'none'}) =>
    DemoRec(id: id, title: title, folder: folder, createdAt: at(days, h, m), duration: dur, status: status, tags: tags);

List<String> fiftyFolders() => [
      'Default',
      longFolder,
      'X',
      'Статистика II — семинары',
      '会议记录',
      'اجتماعات العمل',
      '🎧 Podcasts',
      for (var i = 1; i <= 43; i++) i.isEven ? 'Client ${i.toString().padLeft(2, '0')} — Northwind Industries Holdings' : 'Folder $i',
    ];

DemoSet worstSet() {
  final w1 = _w1();
  final recs = <DemoRec>[
    w1,
    _row('w-url', urlTitle, h: 8, m: 50, folder: 'X', tags: ['northwind-industries-holdings'], dur: 1),
    _row('w-email', emailTitle, h: 8, m: 40, folder: longFolder),
    _row('w-j', 'J', h: 8, m: 30, folder: 'X', tags: ['x']),
    _row('w-zh', zhTitle, h: 8, m: 20, folder: '会议记录', tags: ['会议'], dur: 3600),
    _row('w-ar', arTitle, h: 8, m: 10, folder: 'اجتماعات العمل', tags: ['اجتماع'], dur: 36000),
    _row('w-hi', hiTitle, h: 8, m: 0, tags: ['बैठक']),
    _row('w-emoji', emojiTitle, h: 7, m: 50, folder: '🎧 Podcasts', tags: ['🚀']),
    _row('w-de', germanTitle, h: 7, m: 40),
    _row('w-file', fileTitle, h: 7, m: 30, dur: 359999), // 99:59:59
    DemoRec(
      id: 'w-empty',
      title: 'Empty transcript',
      folder: 'Default',
      createdAt: at(1, 9, 0),
      duration: 4,
      status: 'transcribed',
      speakers: const [],
      segments: const [],
    ),
    DemoRec(
      id: 'w-tiny',
      title: 'T',
      folder: 'X',
      createdAt: at(1, 8, 0),
      duration: 1,
      status: 'transcribed',
      tags: ['x'],
      speakers: const [DemoSpeaker('s1', 'J')],
      segments: [DemoSeg('s1', 0, 1, 'Hi.')],
      summary: DemoSummary(model: 'Claude Sonnet 5.5', at: at(1, 8, 2), overview: 'Hi.'),
    ),
  ];
  final usage = [
    DemoUsage('transcription', 'GPT-4o Transcribe', 'w-long', at(0, 19, 40), 1200.00),
    DemoUsage('summary', 'Claude Sonnet 5.5', 'w-long', at(0, 19, 55), 32.69),
    DemoUsage('chat', 'Claude Sonnet 5.5', 'w-long', at(0, 20, 5), 1.87),
    DemoUsage('tagging', 'GPT-6 Luna', 'w-long', at(0, 19, 41), 0.0004),
    DemoUsage('transcription', 'Muse Voice Transcribe', 'w-tiny', at(1, 8, 1), 0.0001),
    DemoUsage('summary', 'w-custom-long', 'w-tiny', at(1, 8, 2), 0.0003),
    for (var d = 0; d < 30; d++) DemoUsage('transcription', 'Gemini 3 Flash Audio', 'w-zh', at(d, 12), 98765.43),
  ];
  return DemoSet(recordings: recs, usage: usage, folders: fiftyFolders());
}

const longCustomModels = [
  '{"id":"anthropic/claude-sonnet-5.5-20261021-extended-thinking-preview","name":"Claude Sonnet 5.5 (extended thinking preview, my meeting-notes prompt)","input":3,"output":15,"provider":"openrouter"}',
  '{"id":"us.meta.llama5-maverick-400b-instruct-v1:0","name":"us.meta.llama5-maverick-400b-instruct-v1:0","input":0.0001,"output":12345.67,"provider":"bedrock"}',
  '{"id":"w-custom-long","name":"Q","input":1,"output":2,"provider":"bedrock"}',
];

/// Seeds [set] through the same boundary as the demo data (database + prefs),
/// then overrides the prefs the worst case needs.
Future<void> Function(AppDatabase) seedWorst(DemoSet set, HoloThemeId theme, {bool longModels = true}) => (db) async {
      await seedDatabase(db, set);
      seedPrefs(set, themeName: theme.name);
      final p = await SharedPreferences.getInstance();
      await p.setStringList(PrefKeys.configuredTags, manyTags);
      if (longModels) {
        await p.setStringList(PrefKeys.customModels, longCustomModels);
        await p.setString(PrefKeys.defaultSummaryModel, 'anthropic/claude-sonnet-5.5-20261021-extended-thinking-preview');
        await p.setString(PrefKeys.defaultChatModel, 'us.meta.llama5-maverick-400b-instruct-v1:0');
      }
      await p.setStringList(PrefKeys.recentSearches, [emailTitle, '会议', 'x', urlTitle]);
      await CustomModelStore.load();
    };

/// 1,000 recordings (unpaginated list) + one row per extra.
DemoSet thousandSet() {
  final names = ['Standup', 'Weekly product sync', 'Customer interview — Harbor Dental', longTitle, 'J', zhTitle];
  return DemoSet(
    recordings: [
      for (var i = 0; i < 1000; i++)
        DemoRec(
          id: 'k$i',
          title: '${names[i % names.length]} #${i + 1}',
          folder: i.isEven ? 'Work' : longFolder,
          createdAt: at(i ~/ 8, 8 + (i % 8), 5),
          duration: 60 * (1 + i % 90),
          status: 'none',
          tags: i % 5 == 0 ? const ['meeting', 'q4-planning-and-budget-review-2026'] : const [],
        ),
    ],
    usage: [],
    folders: ['Default', 'Work', longFolder],
  );
}

DemoSet oneSet() => DemoSet(
      recordings: [
        DemoRec(id: 'one', title: 'J', folder: 'Default', createdAt: at(0, 9), duration: 1, status: 'transcribed', tags: ['x'],
            speakers: const [DemoSpeaker('s1', 'J')], segments: [DemoSeg('s1', 0, 1, 'Hi.')]),
      ],
      usage: [DemoUsage('transcription', 'GPT-4o Transcribe', 'one', at(0, 9, 1), 0.0001)],
      folders: ['Default'],
    );

// ---------------------------------------------------------------------------
// Variants: theme × width × text scale
// ---------------------------------------------------------------------------

class V {
  const V(this.theme, this.width, this.scale);
  final HoloThemeId theme;
  final double width;
  final double scale;
  String get tag => '${theme == HoloThemeId.light ? 'light' : 'midnight'}-w${width.round()}-x${scale.toString().replaceAll('.', '')}';
}

const vMain = [
  V(HoloThemeId.light, 360, 1.0),
  V(HoloThemeId.midnight, 360, 1.3),
  V(HoloThemeId.light, 320, 2.0),
  V(HoloThemeId.midnight, 412, 1.0),
];
const vLite = [V(HoloThemeId.light, 360, 1.3), V(HoloThemeId.midnight, 320, 2.0)];

// Harness limit: the app bundles only Latin faces (Inter, Figtree) and the
// test engine has no system fallback (a FontLoader font is never used as a
// fallback), so CJK / Arabic / Devanagari / emoji draw as "NO GLYPH" boxes
// here. Layout (direction, wrapping, overflow) is still real; glyph coverage
// has to be checked on a device, where Android's Noto fonts fill in.

String get _dir => shotsDir;

final _errLog = <String>[];

void wc(String name, List<V> variants, Future<void> Function(WidgetTester tester, V v, Future<void> Function(ScreenHarness h, String shot) shot) body) {
  for (final v in variants) {
    testWidgets('$name ${v.tag}', skip: !worstcaseEnabled, (tester) async {
      await loadAppFonts();
      tester.platformDispatcher.textScaleFactorTestValue = v.scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final orig = FlutterError.onError;
      final errs = <String>[];
      FlutterError.onError = (d) {
        final s = d.toString();
        final lines = s.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty && !l.startsWith('═')).toList();
        final first = lines.firstWhere((l) => l.contains('overflowed by'), orElse: () => lines.isEmpty ? s : lines.first);
        final where = RegExp(r'(lib/[\w/]+\.dart:\d+)').allMatches(s).map((m) => m.group(1)).toSet().take(3).join(', ');
        errs.add('${first.trim()}  @ $where');
      };
      Future<void> shot(ScreenHarness h, String n) async {
        await h.shot('$n-${v.tag}');
        final list = errs.toList();
        errs.clear();
        _errLog.add('## $n-${v.tag}: ${list.length} error(s)\n${list.map((e) => '  - $e').join('\n')}');
      }

      try {
        await body(tester, v, shot);
      } finally {
        await ScreenHarness.finish(tester);
        FlutterError.onError = orig;
        if (errs.isNotEmpty) _errLog.add('## $name-${v.tag} (teardown): ${errs.length}\n${errs.map((e) => '  - $e').join('\n')}');
        File('$_dir/errors.txt')
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(_errLog.map((e) => '$e\n').join(), mode: FileMode.append);
        _errLog.clear();
      }
    });
  }
}

/// Pumps the worst-case set at [route], then narrows the view to [V.width].
Future<ScreenHarness> pumpWorst(WidgetTester tester, V v, {String route = '/', DemoSet? set, bool reducedMotion = true, bool onboarding = true}) async {
  final data = set ?? worstSet();
  final h = await ScreenHarness.pump(
    tester,
    scenario: 'empty',
    theme: v.theme,
    route: '/',
    reducedMotion: reducedMotion,
    onboardingComplete: onboarding,
    seedExtra: onboarding ? seedWorst(data, v.theme) : null,
  );
  tester.view.physicalSize = Size(v.width * kDpr, kPhysical.height);
  await h.settle(300);
  if (route != '/') {
    h.router.go(route);
    await h.settle(1000);
  }
  return h;
}

Future<void> _tapIf(ScreenHarness h, Finder f, {int settleMs = 700}) async {
  if (f.evaluate().isEmpty) {
    // ignore: avoid_print
    print('Q3: not found: $f');
    return;
  }
  await h.tap(f, settleMs: settleMs);
}

String _rec(String id, RecordingTab tab) => HoloRoutes.transcript(id, tab: tab);

Future<void> _scrollShots(ScreenHarness h, Future<void> Function(ScreenHarness, String) shot, String name, {int pages = 3, double step = 700}) async {
  await shot(h, '$name-p0');
  for (var i = 1; i < pages; i++) {
    final s = find.byType(Scrollable);
    if (s.evaluate().isEmpty) return;
    final state = h.tester.state<ScrollableState>(s.first);
    if (state.position.pixels >= state.position.maxScrollExtent - 1) return;
    await h.jumpScroll(step * i);
    await shot(h, '$name-p$i');
  }
}

void main() {
  // ---- Home ---------------------------------------------------------------
  wc('home-list', vMain, (tester, v, shot) async {
    final h = await pumpWorst(tester, v);
    await h.settle(600);
    await _scrollShots(h, shot, 'home-list', pages: 3, step: 600);
  });

  wc('home-search', vLite, (tester, v, shot) async {
    final h = await pumpWorst(tester, v);
    await h.tapLabel('Search recordings');
    await shot(h, 'home-search-recent');
    await tester.enterText(find.byType(TextField).first, 'northwind');
    await h.settle(900);
    await shot(h, 'home-search-results');
  });

  wc('home-tags-menu', vMain, (tester, v, shot) async {
    final h = await pumpWorst(tester, v);
    await h.tapLabel('Filter by tag');
    await shot(h, 'home-tags-menu');
    final t = find.bySemanticsLabel(RegExp(r'^q4-planning'));
    if (t.evaluate().isNotEmpty) {
      await h.tap(t);
      await shot(h, 'home-tags-picked');
      final done = find.text('Done');
      if (done.evaluate().isNotEmpty) await h.tap(done);
      await shot(h, 'home-tags-filtered');
    }
  });

  wc('home-select', vLite, (tester, v, shot) async {
    final h = await pumpWorst(tester, v);
    await h.tapLabel('More list options');
    await shot(h, 'home-more-sheet');
    await _tapIf(h, find.text('Select recordings'), settleMs: 2500);
    await _tapIf(h, find.text(longTitle));
    await _tapIf(h, find.text(urlTitle));
    await shot(h, 'home-select');
  });

  wc('home-hold-card', vLite, (tester, v, shot) async {
    final h = await pumpWorst(tester, v);
    final row = find.text(longTitle).first;
    await h.holdAt(tester.getCenter(row), hold: const Duration(milliseconds: 700));
    await h.release();
    await h.settle(500);
    await shot(h, 'home-hold-card');
  });

  wc('home-1000', [const V(HoloThemeId.light, 360, 1.0), const V(HoloThemeId.midnight, 320, 2.0)], (tester, v, shot) async {
    final h = await pumpWorst(tester, v, set: thousandSet());
    await h.settle(800);
    await shot(h, 'home-1000-top');
    await h.jumpScroll(30000);
    await shot(h, 'home-1000-deep');
  });

  wc('home-one', [const V(HoloThemeId.light, 360, 1.0)], (tester, v, shot) async {
    final h = await pumpWorst(tester, v, set: oneSet());
    await h.settle(600);
    await shot(h, 'home-one');
    h.router.go(HoloRoutes.library);
    await h.settle(900);
    await shot(h, 'library-one');
    h.router.go(_rec('one', RecordingTab.transcript));
    await h.settle(1000);
    await shot(h, 'recording-one');
  });

  // ---- Library ------------------------------------------------------------
  wc('library', vMain, (tester, v, shot) async {
    final h = await pumpWorst(tester, v, route: HoloRoutes.library);
    await _scrollShots(h, shot, 'library', pages: 3);
    final all = find.bySemanticsLabel(RegExp(r'^See all \d+ folders'));
    if (all.evaluate().isNotEmpty) {
      await h.jumpScroll(0);
      await h.tap(all);
      await _scrollShots(h, shot, 'all-folders', pages: 2, step: 1500);
      await h.tapLabel('Edit folders');
      await shot(h, 'all-folders-edit');
    }
  });

  // ---- Recording page -----------------------------------------------------
  wc('recording-summary', vMain, (tester, v, shot) async {
    final h = await pumpWorst(tester, v, route: _rec('w-long', RecordingTab.summary));
    await h.settle(600);
    await _scrollShots(h, shot, 'recording-summary', pages: 5, step: 650);
  });

  wc('recording-transcript', vMain, (tester, v, shot) async {
    final h = await pumpWorst(tester, v, route: _rec('w-long', RecordingTab.transcript));
    await h.settle(600);
    await _scrollShots(h, shot, 'recording-transcript', pages: 4, step: 700);
  });

  wc('recording-chat', vMain, (tester, v, shot) async {
    final h = await pumpWorst(tester, v, route: _rec('w-long', RecordingTab.chat));
    await h.settle(1000);
    await shot(h, 'recording-chat-end');
    // The chat opens at its last answer; walk it from the top.
    await h.jumpScroll(0);
    await _scrollShots(h, shot, 'recording-chat', pages: 6, step: 700);
  });

  wc('recording-more', vLite, (tester, v, shot) async {
    final h = await pumpWorst(tester, v, route: _rec('w-long', RecordingTab.summary));
    await h.tapLabel('More');
    await shot(h, 'recording-more');
  });

  for (final (id, tab) in const [
    ('w-url', RecordingTab.summary),
    ('w-ar', RecordingTab.summary),
    ('w-emoji', RecordingTab.transcript),
    ('w-empty', RecordingTab.transcript),
    ('w-empty', RecordingTab.summary),
    ('w-tiny', RecordingTab.summary),
    ('w-file', RecordingTab.summary),
  ]) {
    wc('recording-$id-${tab.name}', vLite, (tester, v, shot) async {
      final h = await pumpWorst(tester, v, route: _rec(id, tab));
      await h.settle(600);
      await shot(h, 'recording-$id-${tab.name}');
    });
  }

  // ---- Recorder -----------------------------------------------------------
  wc('recorder', vLite, (tester, v, shot) async {
    final h = await pumpWorst(tester, v, reducedMotion: false);
    // Home filtered to the long folder, so the recorder saves there.
    h.container.read(libraryFilterProvider.notifier).setFolder(longFolder);
    await h.settle(500);
    await h.tapLabel('Record', settleMs: 1500);
    final field = find.byType(EditableText);
    if (field.evaluate().isNotEmpty) {
      await tester.enterText(field.first, longTitle);
      await h.settle(500);
    }
    await shot(h, 'recorder-sheet');
    await h.tap(find.bySemanticsLabel(RegExp(r'^Save to folder')));
    await shot(h, 'recorder-folder-sheet');
    await h.tap(find.text(longFolder).last);
    await h.settle(500);
    await shot(h, 'recorder-longfolder');
    final expand = find.bySemanticsLabel('Expand recorder to full screen');
    if (expand.evaluate().isNotEmpty) {
      await h.tap(expand, settleMs: 1200);
      await shot(h, 'recorder-full');
    }
    final discard = find.bySemanticsLabel('Discard recording');
    if (discard.evaluate().isNotEmpty) {
      await h.tap(discard, settleMs: 800);
      final d = find.text('Discard');
      if (d.evaluate().isNotEmpty) await h.tap(d, settleMs: 2500);
    }
  });

  // ---- Settings -----------------------------------------------------------
  for (final page in const [SettingsPage.models, SettingsPage.custom, SettingsPage.tags, SettingsPage.keys]) {
    wc('settings-${page.name}', vMain, (tester, v, shot) async {
      final h = await pumpWorst(tester, v, route: HoloRoutes.settingsPage(page));
      await h.settle(600);
      await _scrollShots(h, shot, 'settings-${page.name}', pages: 3);
    });
  }

  wc('settings-index', vLite, (tester, v, shot) async {
    final h = await pumpWorst(tester, v, route: HoloRoutes.settings);
    await _scrollShots(h, shot, 'settings-index', pages: 3);
  });

  wc('settings-usage', vMain, (tester, v, shot) async {
    final h = await pumpWorst(tester, v, route: HoloRoutes.usage);
    await h.settle(900);
    await _scrollShots(h, shot, 'settings-usage', pages: 4);
  });

  wc('settings-model-menu', vLite, (tester, v, shot) async {
    final h = await pumpWorst(tester, v, route: HoloRoutes.settingsPage(SettingsPage.models));
    await h.settle(600);
    await h.tap(find.bySemanticsLabel(RegExp(r'^Summaries model')), settleMs: 1000);
    await shot(h, 'settings-model-menu');
  });

  // ---- Onboarding (no user data: text scale + width only) -----------------
  wc('onboarding', vLite, (tester, v, shot) async {
    final h = await pumpWorst(tester, v, onboarding: false, set: DemoSet(recordings: [], usage: [], folders: ['Default']));
    await h.settle(1200);
    await shot(h, 'onboarding-intro');
    final n = h.container.read(onboardingProvider.notifier);
    n.next();
    await h.settle(900);
    await shot(h, 'onboarding-datause');
    unawaited(n.agree());
    await h.settle(900);
    await _scrollShots(h, shot, 'onboarding-provider', pages: 3);
    await h.jumpScroll(0);
    n.setKey(ApiProvider.openai, 'sk-proj-${'A1b2C3d4' * 20}');
    await h.settle(100);
    n.next();
    await h.settle(900);
    await shot(h, 'onboarding-key');
    h.verifier.answer = (p) => KeyCheckResult(provider: p, status: KeyCheckStatus.invalid, message: 'OpenAI rejected the key (401). It may have been revoked, or it belongs to a project that was deleted. Check the key on platform.openai.com and try again.');
    unawaited(n.verify(ApiProvider.openai));
    await h.settle(900);
    await shot(h, 'onboarding-key-error');
    for (final step in ['mic', 'notif', 'done']) {
      n.next();
      await h.settle(900);
      await shot(h, 'onboarding-$step');
    }
  });
}
