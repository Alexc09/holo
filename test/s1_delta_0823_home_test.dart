// Home: H1 the month header reads
// "October · 17 recordings" with a 10 px fade under it while pinned; H4 the
// search count leaves out "· 0 transcript lines"; H5 the All folders list
// shows each folder's colour dot. Checked at 320 dp with 2.0× text in Light
// and Midnight.
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_theme_ext.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/holo_icon.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/home/widgets/date_sections.dart';
import 'package:holo/features/home/widgets/home_search.dart';
import 'package:holo/features/library/screens/all_folders_screen.dart';
import 'package:holo/features/library/services/folder_service.dart';

import 'c3_helpers.dart';
import 'screens/harness.dart' show loadAppFonts;

const _themes = [HoloThemeId.light, HoloThemeId.midnight];

/// Real fonts (Inter, Figtree): the 2.0x checks measure what the phone draws,
/// not the square test glyphs.
Future<void> _phone(WidgetTester tester, {double width = 320, double scale = 2.0}) async {
  await loadAppFonts();
  tester.view.physicalSize = Size(width * 3, 800 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

class _Spacer extends SliverPersistentHeaderDelegate {
  const _Spacer(this.h);
  final double h;
  @override
  double get minExtent => h;
  @override
  double get maxExtent => h;
  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) => const SizedBox.expand();
  @override
  bool shouldRebuild(_Spacer old) => old.h != h;
}

class _FakeFolders extends FolderNotifier {
  @override
  FolderState build() => const FolderState(folders: ['Default', 'Work', 'Study'], loaded: true);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('H1 month header', () {
    const bar = 80.0;

    Widget app(HoloThemeId theme, ScrollController c, List<(String, int)> sections) => MaterialApp(
          theme: AppTheme.fromMode(theme),
          home: Scaffold(
            body: CustomScrollView(
              controller: c,
              slivers: [
                SliverPersistentHeader(pinned: true, delegate: _Spacer(bar)),
                const SliverToBoxAdapter(child: SizedBox(height: 300)),
                for (final (t, n) in sections)
                  SliverMainAxisGroup(slivers: [
                    SliverClipBelowBar(
                      barHeight: bar,
                      sliver: SliverPersistentHeader(pinned: true, delegate: DateSectionHeader(title: t, count: n)),
                    ),
                    SliverList.list(children: [for (var i = 0; i < 3; i++) const SizedBox(height: 100)]),
                  ]),
                const SliverToBoxAdapter(child: SizedBox(height: 2000)),
              ],
            ),
          ),
        );

    for (final theme in _themes) {
      testWidgets('"October · 17 recordings", fade only while pinned (${theme.name}, 320 dp, 2.0x)', (tester) async {
        await _phone(tester);
        final c = ScrollController();
        addTearDown(c.dispose);
        await tester.pumpWidget(app(theme, c, const [('October', 17), ('September', 1)]));
        expect(tester.takeException(), isNull);
        expect(find.text('October'), findsOneWidget);
        expect(find.text('17 recordings'), findsOneWidget);
        expect(find.text('1 recording'), findsOneWidget, reason: 'singular');
        expect(find.text('·'), findsNWidgets(2));
        expect(find.text('17'), findsNothing, reason: 'the bare count is gone');
        expect(find.byKey(DateSectionHeader.fadeKey), findsNothing, reason: 'in flow: no rows under it');
        // Fits the width at 2.0x (shrinks to fit instead of overflowing or cutting the count).
        expect(tester.getRect(find.text('17 recordings')).right, lessThanOrEqualTo(320 - HoloSpace.homeSide + .5));

        c.jumpTo(400);
        await tester.pump();
        expect(tester.takeException(), isNull);
        final fade = find.byKey(DateSectionHeader.fadeKey);
        expect(fade, findsOneWidget, reason: 'pinned over the rows');
        final r = tester.getRect(fade);
        expect(r.top, moreOrLessEquals(bar + DateSectionHeader.height, epsilon: .5), reason: 'right under the label');
        expect(r.height, moreOrLessEquals(10, epsilon: .01));
        expect(r.width, 320);
        final bg = AppTheme.fromMode(theme).extension<HoloTheme>()!.background;
        final g = (tester.widget<DecoratedBox>(fade).decoration as BoxDecoration).gradient! as LinearGradient;
        expect(g.colors, [bg, bg, bg.withValues(alpha: 0)], reason: '`--bg` solid, then clear');
        expect(g.stops, [0, .4, 1], reason: 'solid for the first 4 px');
      });
    }

    testWidgets('the longest label fits 320 dp at 2.0x without overflow', (tester) async {
      await _phone(tester);
      final c = ScrollController();
      addTearDown(c.dispose);
      await tester.pumpWidget(app(HoloThemeId.light, c, const [('Earlier this month', 1204)]));
      expect(tester.takeException(), isNull);
      final count = tester.getRect(find.text('1204 recordings'));
      expect(count.right, lessThanOrEqualTo(320 - HoloSpace.homeSide + .5));
      expect(tester.getRect(find.text('Earlier this month')).left, greaterThanOrEqualTo(HoloSpace.homeSide - .5));
    });
  });

  group('H4 search count', () {
    Future<(AppDatabase, Recording)> seed(WidgetTester tester, {required bool withLine}) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      late Recording rec;
      await tester.runAsync(() async {
        await db.insertRecording(RecordingsCompanion.insert(id: 'r1', title: 'Risk review', audioFilePath: '/x.m4a'));
        if (withLine) {
          await db.insertTranscript(TranscriptsCompanion.insert(id: 't1', recordingId: 'r1', fullText: 'the risk is low'));
          await db.insertSegment(TranscriptSegmentsCompanion.insert(
            transcriptId: 't1',
            speakerId: 's1',
            speakerLabel: 'Speaker A',
            startMs: 0,
            endMs: 1000,
            segmentText: 'The risk is low.',
            orderIndex: 0,
          ));
        }
        rec = (await db.select(db.recordings).get()).single;
      });
      return (db, rec);
    }

    Future<void> pumpSearch(WidgetTester tester, AppDatabase db, Recording rec, HoloThemeId theme) async {
      await tester.pumpWidget(c3App(
        HomeSearchBody(
          query: 'risk',
          recordings: [rec],
          onPickRecent: (_) {},
          onOpenRecording: (_) {},
          onOpenLine: (_, _, _) {},
          onAsk: (_, _) {},
          onAskAcross: (_, _) {},
        ),
        theme: theme,
        overrides: [databaseProvider.overrideWithValue(db)],
      ));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 300)); // past the 250 ms debounce
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      }
      await tester.pump();
    }

    for (final theme in _themes) {
      testWidgets('no matching lines: "1 recording", no "· 0 transcript lines" (${theme.name}, 320 dp, 2.0x)',
          (tester) async {
        await _phone(tester);
        final (db, rec) = await seed(tester, withLine: false);
        addTearDown(() => tester.runAsync(db.close));
        await pumpSearch(tester, db, rec, theme);
        expect(find.text('1 recording'), findsOneWidget);
        expect(find.textContaining('transcript line'), findsNothing);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1)); // drift's stream-cancel timers
      });
    }

    testWidgets('a matching line still shows "1 recording · 1 transcript line"', (tester) async {
      await _phone(tester);
      final (db, rec) = await seed(tester, withLine: true);
      addTearDown(() => tester.runAsync(db.close));
      await pumpSearch(tester, db, rec, HoloThemeId.light);
      expect(find.text('1 recording · 1 transcript line'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  });

  group('H5 All folders colour dots', () {
    for (final theme in _themes) {
      testWidgets('folders wear a 12 dp colour dot; All recordings keeps its icon (${theme.name}, 320 dp, 2.0x)',
          (tester) async {
        await _phone(tester);
        await tester.pumpWidget(c3App(
          Builder(
            builder: (context) => TextButton(onPressed: () => showAllFoldersOverlay(context), child: const Text('open')),
          ),
          theme: theme,
          overrides: [
            folderProvider.overrideWith(_FakeFolders.new),
            visibleFolderCountsProvider.overrideWithValue(const {'Default': 3, 'Work': 2, 'Study': 1}),
            recordingsProvider.overrideWith((ref) => Stream.value(const <Recording>[])),
          ],
        ));
        await tester.tap(find.text('open'));
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(tester.takeException(), isNull);
        expect(find.text('Work'), findsOneWidget);

        final speakers = AppTheme.fromMode(theme).extension<HoloTheme>()!.speakers;
        final folders = ['Default', 'Work', 'Study'];
        for (final (i, f) in folders.indexed) {
          final dot = find.descendant(
            of: find.ancestor(of: find.text(f), matching: find.byType(Row)).first,
            matching: find.byWidgetPredicate((w) =>
                w is Container &&
                w.decoration is BoxDecoration &&
                (w.decoration! as BoxDecoration).shape == BoxShape.circle),
          );
          expect(dot, findsOneWidget, reason: '$f has a dot');
          expect(tester.getSize(dot), const Size(12, 12));
          expect(((tester.widget<Container>(dot)).decoration! as BoxDecoration).color, speakers[i],
              reason: '$f: the same colour as on the Library page');
        }
        expect(find.byWidgetPredicate((w) => w is HoloIcon && w.icon == HoloIcons.folder), findsNothing,
            reason: 'no folder glyph any more');
        expect(find.byWidgetPredicate((w) => w is HoloIcon && w.icon == HoloIcons.library), findsOneWidget,
            reason: 'All recordings keeps its library icon');
      });
    }
  });
}
