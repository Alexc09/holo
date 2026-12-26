// D37: the recording page ⋮ = "Menu at ⋮": a glass popup whose
// top-right corner sits on the ⋮ button's top-right corner, 150 ms in / 100 ms
// out, no dim, no page sink, one list in three groups (edits | AI and info |
// Delete), rows that don't apply left out, and no Share / Copy / Export rows
// (they moved to the share icon's "Share or export" tray, tested here too).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_theme_ext.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/glass_surface.dart';
import 'package:holo/features/library/services/folder_service.dart';
import 'package:holo/features/settings/providers/retag_provider.dart';
import 'package:holo/features/transcription/services/tag_service.dart';
import 'package:holo/features/transcription/widgets/recording_more_menu.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'screens/harness.dart';

class _FakeTagService extends TagService {
  Completer<void>? gate;
  var calls = 0;

  @override
  Future<TagSuggestion> suggestTags(
    String transcriptText, {
    required String model,
    ProviderKeys? keys,
    String? openaiKey,
    String? bedrockApiKey,
    String? bedrockRegion,
    List<String>? allowedTags,
    String? customPrompt,
    bool allowAiSuggestedTags = false,
    String? summary,
    String? language,
  }) async {
    calls++;
    await gate?.future;
    // r1 already has meeting, product, roadmap (AI): one new tag.
    return TagSuggestion(tags: const ['meeting', 'product', 'roadmap', 'launch'], inputTokens: 10, outputTokens: 2, billedModel: model);
  }
}

Future<void> _run(WidgetTester tester, Future<void> Function() body) async {
  await loadAppFonts();
  try {
    await body();
  } finally {
    await ScreenHarness.finish(tester);
  }
}

Future<ScreenHarness> _open(
  WidgetTester tester,
  String id, {
  bool reduced = true,
  _FakeTagService? tags,
  HoloThemeId theme = HoloThemeId.light,
}) =>
    ScreenHarness.pump(
      tester,
      theme: theme,
      route: HoloRoutes.transcript(id, tab: RecordingTab.summary),
      reducedMotion: reduced,
      overrides: [if (tags != null) tagServiceProvider.overrideWithValue(tags)],
    );

Finder get _more => find.bySemanticsLabel('More');

/// The menu's glass card (its route is on top while it is open).
Finder get _card => find.ancestor(of: find.text('Details and cost'), matching: find.byType(GlassSurface)).first;

/// Labels of the menu's rows, top to bottom.
List<String> _rows(WidgetTester tester) {
  const all = [
    'Rename',
    'Move to folder',
    'Add tags',
    'Rename speakers',
    'Regenerate summary',
    'Generate summary',
    'Transcribe again',
    'Transcribe',
    'Suggest tags',
    'Details and cost',
    'Delete',
  ];
  final card = _card;
  final found = <(double, String)>[];
  for (final l in [...all, for (var n = 1; n < 40; n++) 'Clear chat ($n message${n == 1 ? '' : 's'})']) {
    final f = find.descendant(of: card, matching: find.text(l));
    if (f.evaluate().isNotEmpty) found.add((tester.getRect(f.first).top, l));
  }
  found.sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final f in found) f.$2];
}

Future<void> _openMenu(ScreenHarness h) => h.tap(_more, settleMs: 400);

Future<void> _pick(ScreenHarness h, String label, {int settleMs = 900}) =>
    h.tap(find.descendant(of: _card, matching: find.text(label)), settleMs: settleMs);

void main() {
  group('rows per state (design detMenuItems)', () {
    testWidgets('normal: one list in three groups, the cost on the right, no Share rows', (tester) async {
      await _run(tester, () async {
        final h = await _open(tester, 'r1');
        await _openMenu(h);
        expect(_rows(tester), [
          'Rename',
          'Move to folder',
          'Add tags',
          'Rename speakers',
          'Regenerate summary',
          'Transcribe again',
          'Suggest tags',
          'Details and cost',
          'Clear chat (4 messages)',
          'Delete',
        ]);
        for (final gone in ['Copy full transcript', 'Copy summary', 'Export or share', 'Share', 'Organize', 'Actions', 'SHARE']) {
          expect(find.descendant(of: _card, matching: find.text(gone)), findsNothing, reason: gone);
        }
        // "Details and cost   $0.39": the amount right-aligned, 14/400 textSubtle, tabular.
        final amount = find.descendant(of: _card, matching: find.text(r'$0.39'));
        expect(amount, findsOneWidget);
        final style = tester.widget<Text>(amount).style!;
        expect(style.fontSize, 14);
        expect(style.fontWeight, FontWeight.w400);
        expect(style.fontFeatures, contains(const FontFeature.tabularFigures()));
        final card = tester.getRect(_card);
        expect(tester.getRect(amount).right, closeTo(card.right - 6 - 12, 1));
        // Two hairlines: edits | AI and info | Delete.
        final hairlines = find.descendant(
          of: _card,
          matching: find.byWidgetPredicate((w) => w is SizedBox && w.height == 1),
        );
        expect(hairlines, findsNWidgets(2));
        final del = tester.getRect(find.descendant(of: _card, matching: find.text('Delete')));
        final clear = tester.getRect(find.descendant(of: _card, matching: find.text('Clear chat (4 messages)')));
        expect(tester.getRect(hairlines.last).top, inExclusiveRange(clear.bottom, del.top));
        // Delete in red.
        final delStyle = tester.widget<Text>(find.descendant(of: _card, matching: find.text('Delete'))).style!;
        expect(delStyle.color, tester.element(_card).holo.danger);
        // Inside a Material: no debug yellow underline on the labels.
        expect(find.ancestor(of: find.text('Rename').last, matching: find.byType(Material)), findsWidgets);
        // Rows: 44 dp, 16/500 labels.
        final row = tester.widget<Text>(find.descendant(of: _card, matching: find.text('Rename')));
        expect(row.style!.fontSize, 16);
        expect(row.style!.fontWeight, FontWeight.w500);
        expect(tester.getRect(find.bySemanticsLabel('Rename').last).height, greaterThanOrEqualTo(44));
      });
    });

    testWidgets('no summary: "Generate summary"; no chat: no Clear chat', (tester) async {
      await _run(tester, () async {
        final h = await _open(tester, 'r-nosummary');
        await _openMenu(h);
        expect(_rows(tester), [
          'Rename',
          'Move to folder',
          'Add tags',
          'Rename speakers',
          'Generate summary',
          'Transcribe again',
          'Suggest tags',
          'Details and cost',
          'Delete',
        ]);
      });
    });

    testWidgets('transcribing: no Generate, Transcribe, Suggest tags or Clear chat', (tester) async {
      await _run(tester, () async {
        final h = await _open(tester, 'r-transcribing');
        await _openMenu(h);
        final rows = _rows(tester);
        expect(rows.first, 'Rename');
        expect(rows.last, 'Delete');
        for (final hidden in ['Regenerate summary', 'Generate summary', 'Transcribe again', 'Transcribe', 'Suggest tags']) {
          expect(rows, isNot(contains(hidden)), reason: hidden);
        }
        expect(rows.any((r) => r.startsWith('Clear chat')), isFalse);
        expect(rows, containsAllInOrder(['Rename', 'Move to folder', 'Add tags', 'Details and cost', 'Delete']));
      });
    });

    testWidgets('no transcript yet: Transcribe; no speakers, Generate summary or Suggest tags', (tester) async {
      await _run(tester, () async {
        final h = await _open(tester, 'r8');
        await _openMenu(h);
        expect(_rows(tester), ['Rename', 'Move to folder', 'Add tags', 'Transcribe', 'Details and cost', 'Delete']);
      });
    });

    testWidgets('summarizing (busy): no Regenerate summary, Transcribe again or Clear chat', (tester) async {
      await _run(tester, () async {
        final h = await _open(tester, 'r6');
        await _openMenu(h);
        final rows = _rows(tester);
        for (final hidden in ['Regenerate summary', 'Generate summary', 'Transcribe again', 'Transcribe']) {
          expect(rows, isNot(contains(hidden)), reason: hidden);
        }
        expect(rows.any((r) => r.startsWith('Clear chat')), isFalse);
        expect(rows, containsAllInOrder(['Rename', 'Move to folder', 'Add tags', 'Details and cost', 'Delete']));
      });
    });

    testWidgets('Suggest tags is hidden while it runs', (tester) async {
      await _run(tester, () async {
        final tags = _FakeTagService()..gate = Completer<void>();
        final h = await _open(tester, 'r1', tags: tags);
        await _openMenu(h);
        await _pick(h, 'Suggest tags', settleMs: 400);
        expect(tags.calls, 1);
        await _openMenu(h);
        expect(_rows(tester), isNot(contains('Suggest tags')));
        await h.tester.tapAt(const Offset(20, 600)); // the clear barrier closes it
        await h.settle(300);
        tags.gate!.complete();
        await h.settle(600);
        expect(find.text('Added 1 tag'), findsOneWidget);
      });
    });
  });

  group('anchor and position', () {
    testWidgets('top-right corner on the ⋮ button\'s top-right corner; ≥ 208 dp wide; inside the safe area', (tester) async {
      await _run(tester, () async {
        final h = await _open(tester, 'r1');
        final button = tester.getRect(_more);
        await _openMenu(h);
        final card = tester.getRect(_card);
        final screen = tester.getRect(find.byKey(h.shotKey));
        expect(card.right, closeTo(button.right, .5));
        expect(card.top, closeTo(button.top < kStatusBar + 4 ? kStatusBar + 4 : button.top, .5));
        expect(card.width, greaterThanOrEqualTo(RecordingMoreMenu.minWidth));
        expect(card.left, greaterThanOrEqualTo(8));
        expect(card.bottom, lessThanOrEqualTo(screen.bottom - kGestureBar - 8 + .5));
        // No dim: nothing paints over the page behind the menu.
        expect(find.byType(ModalBarrier), findsWidgets);
        final barrier = tester.widget<ModalBarrier>(find.byType(ModalBarrier).last);
        expect(barrier.color, isNull);
        // The clear barrier closes it.
        await h.tester.tapAt(Offset(screen.left + 30, screen.bottom - 200));
        await h.settle(300);
        expect(find.text('Details and cost'), findsNothing);
      });
    });

    // QA 2026-12-14: opened in portrait, the menu stayed at its old spot
    // after a turn to landscape, away from the ⋮ button.
    testWidgets('a rotation keeps the menu on the ⋮ button', (tester) async {
      await _run(tester, () async {
        final h = await _open(tester, 'r1');
        await _openMenu(h);
        tester.view.physicalSize = Size(kPhysical.height, kPhysical.width);
        await h.settle(400);
        final button = tester.getRect(_more);
        final card = tester.getRect(_card);
        expect(card.right, closeTo(button.right, .5));
        expect(find.text('Details and cost'), findsOneWidget, reason: 'still open');
      });
    });

    testWidgets('RTL: top-left corner on the ⋮ button\'s top-left corner', (tester) async {
      await _run(tester, () async {
        final h = await ScreenHarness.pump(
          tester,
          theme: HoloThemeId.light,
          route: HoloRoutes.transcript('r1', tab: RecordingTab.summary),
          textDirection: TextDirection.rtl,
        );
        final button = tester.getRect(_more);
        await _openMenu(h);
        final card = tester.getRect(_card);
        expect(card.left, closeTo(button.left < 8 ? 8 : button.left, .5));
      });
    });

    testWidgets('2.0× text at 320 dp: no overflow, the menu stays on screen and scrolls', (tester) async {
      await _run(tester, () async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final h = await _open(tester, 'r1');
        tester.view.physicalSize = Size(320 * kDpr, kPhysical.height);
        await h.settle(400);
        await _openMenu(h);
        expect(tester.takeException(), isNull);
        final card = tester.getRect(_card);
        expect(card.left, greaterThanOrEqualTo(8 - .5));
        expect(card.right, lessThanOrEqualTo(320 - 8 + .5));
        expect(card.bottom, lessThanOrEqualTo(kPhysical.height / kDpr - kGestureBar - 8 + .5));
        // "Details and cost" keeps whole words: the amount drops under it
        // rather than squeezing it (no "Detai/ls").
        final label = find.descendant(of: _card, matching: find.text('Details and cost'));
        final amount = find.descendant(of: _card, matching: find.text(r'$0.39'));
        final words = TextPainter(
          text: TextSpan(text: 'Details', style: tester.widget<Text>(label).style),
          textDirection: TextDirection.ltr,
          textScaler: const TextScaler.linear(2),
        )..layout();
        expect(tester.getRect(label).width, greaterThanOrEqualTo(words.width - .5));
        words.dispose();
        expect(tester.getRect(amount).right, lessThanOrEqualTo(card.right - 6 + .5));
      });
    });
  });

  group('motion', () {
    double scaleOf(WidgetTester tester) {
      final t = tester.widget<Transform>(find.ancestor(of: _card, matching: find.byType(Transform)).first);
      return t.transform.storage[0];
    }

    testWidgets('opens 150 ms (scale .96 → 1 + fade, from the top right), closes 100 ms (to .98)', (tester) async {
      await _run(tester, () async {
        final h = await _open(tester, 'r1', reduced: false);
        await tester.tap(_more);
        await tester.pump();
        final route = ModalRoute.of(tester.element(find.text('Details and cost')))! as TransitionRoute<void>;
        expect(route.transitionDuration, const Duration(milliseconds: 150));
        expect(route.reverseTransitionDuration, const Duration(milliseconds: 100));
        expect(route.opaque, isFalse);
        final t = tester.widget<Transform>(find.ancestor(of: _card, matching: find.byType(Transform)).first);
        expect(t.alignment, Alignment.topRight);
        expect(scaleOf(tester), closeTo(.96, .005));
        await tester.pump(const Duration(milliseconds: 75));
        expect(scaleOf(tester), inExclusiveRange(.96, 1));
        await tester.pump(const Duration(milliseconds: 80));
        expect(scaleOf(tester), closeTo(1, .001));
        // The page behind doesn't sink: the top bar is where it was.
        expect(tester.getRect(_more).right, closeTo(tester.getRect(_card).right, .5));

        // Close: fade + scale to .98 in 100 ms, then gone.
        await h.tester.tapAt(const Offset(30, 700));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(scaleOf(tester), inInclusiveRange(.98, 1));
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pump();
        expect(find.text('Details and cost'), findsNothing);
      });
    });

    testWidgets('a picked row hands over to its tray 100 ms after the menu closed', (tester) async {
      await _run(tester, () async {
        await _open(tester, 'r1', reduced: false);
        await tester.tap(_more);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        await tester.tap(find.descendant(of: _card, matching: find.text('Rename')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 90));
        expect(find.text('Rename recording'), findsNothing, reason: 'waits for the menu to go');
        await tester.pump(const Duration(milliseconds: 20));
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('Rename recording'), findsOneWidget);
      });
    });

    testWidgets('reduced motion: fades only, 120 ms in / 80 ms out, the tray opens at once', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await _run(tester, () async {
        await _open(tester, 'r1');
        await tester.tap(_more);
        await tester.pump();
        final route = ModalRoute.of(tester.element(find.text('Details and cost')))! as TransitionRoute<void>;
        expect(route.transitionDuration, const Duration(milliseconds: 120));
        expect(route.reverseTransitionDuration, const Duration(milliseconds: 80));
        expect(scaleOf(tester), 1);
        await tester.pump(const Duration(milliseconds: 60));
        expect(scaleOf(tester), 1);
        // Android "Remove animations" (which cuts normal controllers to 5 %)
        // still shows the 120 ms fade: half way it is half faded in.
        final glass = tester.widget<GlassSurface>(_card);
        expect(glass.opacity, inExclusiveRange(.2, 1));
        await tester.pump(const Duration(milliseconds: 80));
        expect(tester.widget<GlassSurface>(_card).opacity, 1);
        await tester.tap(find.descendant(of: _card, matching: find.text('Rename')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));
        expect(scaleOf(tester), 1, reason: 'no scale on the way out either');
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('Rename recording'), findsOneWidget);
      });
    });
  });

  group('every row\'s action', () {
    for (final (row, expected) in const [
      ('Rename', 'Rename recording'),
      ('Move to folder', 'Move to folder'),
      ('Add tags', 'Add tags'),
      ('Rename speakers', 'Rename speakers'),
      ('Regenerate summary', 'Regenerate summary'),
      ('Transcribe again', 'Transcribe again?'),
      ('Details and cost', 'Cost for this recording'),
      ('Clear chat (4 messages)', 'Clear this chat?'),
      ('Delete', 'Delete this recording?'),
    ]) {
      testWidgets('$row → "$expected"', (tester) async {
        await _run(tester, () async {
          final h = await _open(tester, 'r1');
          await _openMenu(h);
          await _pick(h, row, settleMs: 1200);
          expect(find.descendant(of: find.byType(GlassSurface), matching: find.text('Suggest tags')), findsNothing,
              reason: 'the menu has gone');
          expect(find.text(expected), findsWidgets);
        });
      });
    }

    // QA 2026-12-14: a folder made from here only lived in the recording's
    // folder field, so it vanished from Home and Library with its last
    // recording. It is a folder the user keeps until they delete it.
    testWidgets('Move to folder › New folder makes a folder that stays when emptied', (tester) async {
      await _run(tester, () async {
        final h = await _open(tester, 'r1');
        await _openMenu(h);
        await _pick(h, 'Move to folder', settleMs: 1200);
        await h.tapText('New folder', settleMs: 900);
        await tester.enterText(find.byType(TextField).last, 'Home QA');
        // Done on the keyboard (a tap on "Create and move" doesn't reach
        // the button in this harness).
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await h.settle(1200);
        // The folder save and the move are real async work (prefs, drift).
        for (var i = 0; i < 3; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
          await h.settle(300);
        }
        expect((await tester.runAsync(() => h.db.getRecording('r1')))!.folder, 'Home QA');
        final prefs = (await tester.runAsync(SharedPreferences.getInstance))!;
        expect(prefs.getStringList(PrefKeys.customFolders), contains('Home QA'),
            reason: 'saved as a folder of its own, not only on the recording');
        expect(h.container.read(folderProvider).folders, contains('Home QA'));
      });
    });

    testWidgets('Transcribe again says the chat stays', (tester) async {
      await _run(tester, () async {
        final h = await _open(tester, 'r1');
        await _openMenu(h);
        await _pick(h, 'Transcribe again', settleMs: 1200);
        expect(find.textContaining(RegExp(r'^This makes a new transcript for “.+”\. Your chat and your own tags stay\. Speaker names don’t carry over\.$')),
            findsOneWidget);
      });
    });

    testWidgets('Suggest tags runs in place (no tray) and toasts', (tester) async {
      await _run(tester, () async {
        final tags = _FakeTagService();
        final h = await _open(tester, 'r1', tags: tags);
        await _openMenu(h);
        await _pick(h, 'Suggest tags');
        expect(tags.calls, 1);
        expect(find.text('Added 1 tag'), findsOneWidget);
      });
    });

    testWidgets('Transcribe (no transcript yet) starts at once: no confirm', (tester) async {
      await _run(tester, () async {
        final h = await _open(tester, 'r8');
        await _openMenu(h);
        await _pick(h, 'Transcribe');
        expect(find.text('Details and cost'), findsNothing, reason: 'the menu has gone');
        expect(find.text('Transcribe again?'), findsNothing);
      });
    });

    testWidgets('Delete keeps D8: confirm first, Keep it leaves the recording', (tester) async {
      await _run(tester, () async {
        final h = await _open(tester, 'r1');
        await _openMenu(h);
        await _pick(h, 'Delete');
        expect(find.text('Delete this recording?'), findsOneWidget);
        expect(find.textContaining('This can’t be undone.'), findsOneWidget);
        await h.tapText('Keep it', settleMs: 900);
        expect(await tester.runAsync(() => h.db.getRecording('r1')), isNotNull);
      });
    });
  });

  testWidgets('Clear chat from ⋮: the same confirm as New chat (D30), then Undo brings it back', (tester) async {
    await _run(tester, () async {
      final h = await _open(tester, 'r1');
      await _openMenu(h);
      await _pick(h, 'Clear chat (4 messages)');
      expect(find.text('Clear this chat?'), findsOneWidget);
      expect(
        find.text('This removes every question and answer here. The transcript and summary stay. Past costs stay in API usage.'),
        findsOneWidget,
      );
      await h.tapText('Clear chat', settleMs: 900);
      expect((await tester.runAsync(() => h.db.getChatMessages('r1')))!, isEmpty);
      expect(find.text('Chat cleared'), findsOneWidget);
      // The menu no longer offers it.
      await h.tapText('Undo', settleMs: 900);
      expect((await tester.runAsync(() => h.db.getChatMessages('r1')))!, hasLength(4));
      await _openMenu(h);
      expect(_rows(tester), contains('Clear chat (4 messages)'));
    });
  });

  group('the share icon\'s tray: "Share or export"', () {
    List<String> order(WidgetTester tester, List<String> labels) {
      final found = [
        for (final l in labels)
          if (find.text(l).evaluate().isNotEmpty) (tester.getRect(find.text(l).last).top, l),
      ]..sort((a, b) => a.$1.compareTo(b.$1));
      return [for (final f in found) f.$2];
    }

    const labels = ['Copy full transcript', 'Copy summary', 'Plain text', 'SubRip', 'WebVTT', 'PDF'];

    testWidgets('Copy full transcript and Copy summary on top, then the export formats', (tester) async {
      await _run(tester, () async {
        final h = await _open(tester, 'r1');
        await h.tapLabel('Export or share', settleMs: 1200);
        expect(find.text('Share or export'), findsOneWidget);
        expect(find.text('Copy the text, or pick a file format.'), findsOneWidget);
        expect(order(tester, labels), labels);
        expect(find.text('A document with the summary at the end'), findsOneWidget);
        await h.tapText('Copy summary', settleMs: 900);
        expect(find.text('Summary copied'), findsOneWidget);
        expect(find.text('Share or export'), findsNothing, reason: 'a Copy row closes the tray');
        await h.tapLabel('Export or share', settleMs: 1200);
        await h.tapText('Copy full transcript', settleMs: 900);
        expect(find.text('Transcript copied'), findsOneWidget);
      });
    });

    testWidgets('no summary: no Copy summary row', (tester) async {
      await _run(tester, () async {
        final h = await _open(tester, 'r-nosummary');
        await h.tapLabel('Export or share', settleMs: 1200);
        expect(order(tester, labels), ['Copy full transcript', 'Plain text', 'SubRip', 'WebVTT', 'PDF']);
        expect(find.text('A document with speaker names and times'), findsOneWidget);
        expect(find.text('A document with the summary at the end'), findsNothing);
      });
    });
  });
  // At 411 dp: "$0.04" wrapped under "Details and cost".
  // The menu takes its width from its widest row (width:
  // auto, rows nowrap, the amount 12 dp after the label), so at 1.0× text the
  // label and the amount always share one line, the amount right-aligned.
  group('Details and cost: label and amount on one line at 1.0×', () {
    Future<void> pumpMenu(WidgetTester tester, {required double width, required double cost}) async {
      await loadAppFonts();
      tester.view.devicePixelRatio = kDpr;
      tester.view.physicalSize = Size(width * kDpr, kPhysical.height);
      addTearDown(tester.view.reset);
      void none(BuildContext _) {}
      final actions = RecordingMenuActions(
        rename: none,
        moveToFolder: none,
        addTags: none,
        renameSpeakers: none,
        summarize: none,
        transcribe: none,
        suggestTags: none,
        detailsAndCost: none,
        clearChat: none,
        delete: none,
      );
      // No speakers, no chat: "Details and cost" + the amount is the widest row.
      final state = RecordingMenuState(
        hasTranscript: true,
        hasSummary: true,
        isTranscribing: false,
        isSummarizing: false,
        isTagging: false,
        hasSpeakers: false,
        totalCost: cost,
        chatMessages: 0,
      );
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: Padding(
              padding: const EdgeInsets.only(top: 60, right: 8),
              child: Builder(
                builder: (ctx) => TextButton(
                  onPressed: () => RecordingMoreMenu.show(ctx, origin: ctx, title: 'Standup', state: state, actions: actions),
                  child: const Text('More'),
                ),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
    }

    for (final width in [360.0, 384.0, 411.0]) {
      for (final (cost, amount) in [(0.04, r'$0.04'), (12.34, r'$12.34')]) {
        testWidgets('${width.toInt()} dp, $amount', (tester) async {
          await pumpMenu(tester, width: width, cost: cost);
          expect(tester.takeException(), isNull);
          final card = tester.getRect(_card);
          expect(card.width, greaterThanOrEqualTo(RecordingMoreMenu.minWidth));
          expect(card.width, lessThanOrEqualTo(width - 16));
          final labelF = find.descendant(of: _card, matching: find.text('Details and cost'));
          final amountF = find.descendant(of: _card, matching: find.text(amount));
          final label = tester.getRect(labelF);
          final trail = tester.getRect(amountF);
          // The label is a single line.
          final line = TextPainter(
            text: TextSpan(text: 'Details and cost', style: tester.widget<Text>(labelF).style),
            textDirection: TextDirection.ltr,
          )..layout();
          expect(label.height, closeTo(line.height, .5), reason: 'the label stays on one line');
          line.dispose();
          // The amount sits on the label's line, after it, right-aligned.
          expect(trail.center.dy, closeTo(label.center.dy, 1), reason: 'the amount must not drop under the label');
          expect(trail.left, greaterThanOrEqualTo(label.right + 12 - .5));
          expect(trail.right, closeTo(card.right - 6 - 12, 1));
        });
      }
    }
  });
}
