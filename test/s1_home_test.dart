import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesper/core/database/app_database.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/core/widgets/glass_surface.dart';
import 'package:vesper/features/home/providers/recordings_provider.dart';
import 'package:vesper/features/home/widgets/date_sections.dart';
import 'package:vesper/features/home/providers/sort_order_provider.dart';
import 'package:vesper/features/home/widgets/home_formatting.dart';
import 'package:vesper/features/home/widgets/home_greeting.dart';
import 'package:vesper/features/library/providers/library_filter_provider.dart';
import 'package:vesper/features/library/services/folder_service.dart';
import 'package:visibility_detector/visibility_detector.dart';

Recording _rec(String id, {String title = 'Rec', String folder = 'Default', int durationMs = 60000, DateTime? createdAt}) =>
    Recording(
      id: id,
      title: title,
      folder: folder,
      audioFilePath: '/tmp/$id.m4a',
      durationMs: durationMs,
      fileSize: 1,
      isTranscribed: false,
      createdAt: createdAt ?? DateTime(2026, 11, 7, 12),
      jobStatus: JobStatus.idle,
    );

TranscriptSegment _seg(int i, String text) => TranscriptSegment(
      id: i,
      transcriptId: 't1',
      speakerId: 'A',
      speakerLabel: 'Emma',
      startMs: 1000 * i,
      endMs: 1000 * i + 500,
      segmentText: text,
      orderIndex: i,
    );

void main() {
  group('greeting', () {
    test('time of day → word (00:00-04:59 is \'Up late\')', () {
      expect(greetingWord(DateTime(2026, 1, 1, 6)), 'morning');
      expect(greetingWord(DateTime(2026, 1, 1, 12)), 'afternoon');
      expect(greetingWord(DateTime(2026, 1, 1, 16, 59)), 'afternoon');
      expect(greetingWord(DateTime(2026, 1, 1, 17)), 'evening');
      expect(greetingWord(DateTime(2026, 1, 1, 23)), 'evening');
      expect(greetingWord(DateTime(2026, 1, 1, 21)), 'evening');
      expect(greetingWord(DateTime(2026, 1, 1, 23, 59)), 'evening');
      expect(greetingWord(DateTime(2026, 1, 1, 5)), 'morning');
      expect(greetingWord(DateTime(2026, 1, 1, 2, 30)), 'late');
      expect(greetingPrefix(DateTime(2026, 1, 1, 2, 30)), 'Up');
      expect(greetingPrefix(DateTime(2026, 1, 1, 5)), 'Good');
      expect(greetingPrefix(DateTime(2026, 1, 1, 23, 59)), 'Good');
      expect(timeOfDay(DateTime(2026, 1, 1, 3)), DayPart.night);
    });

    test('week line copy', () {
      expect(weekLine(weekCount: 0, weekTotal: Duration.zero, allCount: 0, allTotal: Duration.zero),
          'Your recordings will show up here');
      expect(weekLine(weekCount: 0, weekTotal: Duration.zero, allCount: 3, allTotal: const Duration(minutes: 9)),
          'Nothing recorded this week yet');
      expect(
          weekLine(
              weekCount: 7,
              weekTotal: const Duration(hours: 4, minutes: 14),
              allCount: 16,
              allTotal: const Duration(hours: 20)),
          '7 recordings this week · 4 h 14 min');
      expect(weekLine(weekCount: 1, weekTotal: const Duration(minutes: 12), allCount: 1, allTotal: const Duration(minutes: 12)),
          '1 recording this week · 12 min');
      // Q1 #15: a 6 s clip is not "0 min".
      expect(weekLine(weekCount: 1, weekTotal: const Duration(seconds: 6), allCount: 1, allTotal: const Duration(seconds: 6)),
          '1 recording this week · <1 min');
      expect(weekLine(weekCount: 1, weekTotal: const Duration(seconds: 40), allCount: 1, allTotal: const Duration(seconds: 40)),
          '1 recording this week · 1 min');
      expect(weekLine(weekCount: 5, weekTotal: const Duration(hours: 1), allCount: 240, allTotal: const Duration(hours: 96)),
          '240 recordings · 96 h');
    });
  });

  group('row meta', () {
    final now = DateTime(2026, 11, 7, 12);
    test('day, time, duration', () {
      expect(formatDay(DateTime(2026, 11, 7, 9, 5), now: now), 'Today');
      expect(formatDay(DateTime(2026, 11, 6, 23), now: now), 'Yesterday');
      expect(formatDay(DateTime(2026, 11, 3), now: now), 'Nov 3');
      expect(formatDay(DateTime(2025, 10, 3), now: now), 'Oct 3, 2025');
      expect(formatTime(DateTime(2026, 11, 7, 9, 5)), '9:05 AM');
      expect(formatTime(DateTime(2026, 11, 7, 0, 0)), '12:00 AM');
      expect(formatTime(DateTime(2026, 11, 7, 12, 30)), '12:30 PM');
      expect(formatDuration(18 * 60000 + 5000), '18:05');
      expect(formatDuration(10 * 3600000 + 2 * 60000 + 7000), '10:02:07');
      expect(formatDuration(0), '--:--');
    });

    test('rowMeta joins them', () {
      final r = _rec('a', createdAt: DateTime(2026, 11, 7, 9, 5), durationMs: 18 * 60000 + 5000);
      expect(rowMeta(r, now: now), 'Today, 9:05 AM · 18:05');
    });
  });

  group('sections', () {
    final now = DateTime(2026, 11, 7, 12);
    test('keys and titles', () {
      expect(sectionOf(DateTime(2026, 11, 7, 1), now).title, 'Today');
      expect(sectionOf(DateTime(2026, 11, 6), now).title, 'Yesterday');
      expect(sectionOf(DateTime(2026, 11, 3), now).title, 'This week');
      expect(sectionOf(DateTime(2026, 11, 1), now).title, 'This week', reason: '6 days ago');
      expect(sectionOf(DateTime(2026, 11, 1), DateTime(2026, 11, 20)).title, 'Earlier this month');
      expect(sectionOf(DateTime(2026, 7, 9), now).title, 'July');
      expect(sectionOf(DateTime(2025, 7, 9), now).title, '2025');
      expect(sectionOf(DateTime(2025, 7, 9), now).bubble, '2025');
      expect(sectionOf(DateTime(2026, 7, 9), now).bubble, 'Jul 2026');
    });

    test('only ≥ 24 recordings sorted by date are sectioned', () {
      expect(isSectioned(23, SortOrder.newest), isFalse);
      expect(isSectioned(24, SortOrder.newest), isTrue);
      expect(isSectioned(240, SortOrder.nameAsc), isFalse);
    });

    test('groups consecutive rows', () {
      final recs = [
        _rec('1', createdAt: DateTime(2026, 11, 7, 9)),
        _rec('2', createdAt: DateTime(2026, 11, 7, 8)),
        _rec('3', createdAt: DateTime(2026, 11, 6)),
        _rec('4', createdAt: DateTime(2025, 2, 1)),
      ];
      final s = groupIntoSections(recs, now: now);
      expect(s.map((x) => x.title), ['Today', 'Yesterday', '2025']);
      expect(s.first.items.length, 2);
    });
  });

  test('sort orders', () {
    final a = _rec('a', title: 'beta', durationMs: 10, createdAt: DateTime(2026, 1, 1));
    final b = _rec('b', title: 'Alpha', durationMs: 20, createdAt: DateTime(2026, 1, 2));
    expect(sortRecordings([a, b], SortOrder.newest).first.id, 'b');
    expect(sortRecordings([a, b], SortOrder.oldest).first.id, 'a');
    expect(sortRecordings([a, b], SortOrder.nameAsc).first.id, 'b');
    expect(sortRecordings([a, b], SortOrder.nameDesc).first.id, 'a');
    expect(sortRecordings([a, b], SortOrder.longest).first.id, 'b');
    expect(sortRecordings([a, b], SortOrder.shortest).first.id, 'a');
    expect(SortOrderLabel.parse('garbage'), SortOrder.newest);
    expect(SortOrder.nameAsc.label, 'Name A–Z');
  });

  group('folders', () {
    test('≤ 6 folders are shown as they are', () {
      final f = ['Default', 'Work', 'Study'];
      expect(topFolders(f, lastUsed: const {}), f);
    });

    test('> 6: most recently used first, the open folder always makes the cut', () {
      final f = ['Default', 'A', 'B', 'C', 'D', 'E', 'F', 'G'];
      final used = {
        'G': DateTime(2026, 1, 8),
        'F': DateTime(2026, 1, 7),
        'E': DateTime(2026, 1, 6),
        'D': DateTime(2026, 1, 5),
        'C': DateTime(2026, 1, 4),
        'B': DateTime(2026, 1, 3),
      };
      final top = topFolders(f, lastUsed: used);
      expect(top, ['Default', 'G', 'F', 'E', 'D', 'C'], reason: 'Default pinned first, then last used');
      expect(top, isNot(contains('A')));
      final withOpen = topFolders(f, lastUsed: used, openFolder: 'A');
      expect(withOpen.length, 6);
      expect(withOpen.last, 'A');
    });

    // Q1 #16: Library and All folders used different orders and Default fell
    // out of the visible six. One order everywhere: Default, then last used.
    test('one folder order: Default pinned, then last used, ties keep creation order', () {
      final f = ['Default', 'Old', 'Mid', 'New', 'Never'];
      final used = {'Default': DateTime(2026, 1, 1), 'Old': DateTime(2026, 1, 2), 'New': DateTime(2026, 1, 9), 'Mid': DateTime(2026, 1, 5)};
      expect(foldersByUse(f, lastUsed: used), ['Default', 'New', 'Mid', 'Old', 'Never']);
      expect(topFolders(f, lastUsed: used), foldersByUse(f, lastUsed: used));
      expect(foldersByUse(['Default', 'B', 'A'], lastUsed: const {}), ['Default', 'B', 'A']);
    });

    test('unique "New folder" names', () {
      expect(uniqueFolderName(['Default']), 'New folder');
      expect(uniqueFolderName(['Default', 'new folder']), 'New folder 2');
      expect(uniqueFolderName(['New folder', 'New folder 2']), 'New folder 3');
    });

    test('plural', () {
      expect(plural(1, 'recording'), '1 recording');
      expect(plural(2, 'recording'), '2 recordings');
      expect(plural(3, 'more match', 'more matches'), '3 more matches');
    });
  });

  group('search', () {
    test('ranks title hits first, then by lines and summary', () {
      final recs = [_rec('t', title: 'Budget review'), _rec('l', title: 'Standup'), _rec('s', title: 'Retro'), _rec('x')];
      final hits = rankSearchHits(
        recordings: recs,
        query: 'budget',
        linesByRecording: {
          'l': [_seg(1, 'the budget is fine'), _seg(2, 'budget again'), _seg(3, 'budget'), _seg(4, 'budget')],
        },
        summaryLinesByRecording: {'s': ['Overview mentions it']},
      );
      expect(hits.map((h) => h.recording.id), ['t', 'l', 's']);
      expect(hits[1].more, 1);
    });

    test('tags count as a title match; empty query → nothing', () {
      final hits = rankSearchHits(
        recordings: [_rec('a')],
        query: 'work',
        linesByRecording: const {},
        summaryLinesByRecording: const {},
        tagsByRecording: {'a': ['work']},
      );
      expect(hits.single.inTitle, isTrue);
      expect(rankSearchHits(recordings: [_rec('a')], query: '  ', linesByRecording: const {}, summaryLinesByRecording: const {}), isEmpty);
    });

    test('snippet window', () {
      final long = '${'a' * 100} budget ${'b' * 100}';
      final s = snippetAround(long, 'budget');
      expect(s.startsWith('…'), isTrue);
      expect(s.endsWith('…'), isTrue);
      expect(s.contains('budget'), isTrue);
      expect(s.length, lessThan(100));
    });
  });

  group('LibraryFilter', () {
    test('folder, smart list and tags interact', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final n = c.read(libraryFilterProvider.notifier);
      n.setFolder('Work');
      n.toggleTag('x');
      expect(c.read(libraryFilterProvider).folder, 'Work');
      n.setSmartList(SmartList.thisWeek);
      expect(c.read(libraryFilterProvider).folder, isNull, reason: 'smart lists show all folders');
      expect(c.read(libraryFilterProvider).tags, isEmpty);
      n.setFolder('Work');
      expect(c.read(libraryFilterProvider).smartList, isNull, reason: 'a folder clears the smart list');
      n.toggleTag('a');
      n.toggleTag('a');
      expect(c.read(libraryFilterProvider).tags, isEmpty);
      n.folderRenamed('Work', 'Office');
      expect(c.read(libraryFilterProvider).folder, 'Office');
      n.folderRemoved('Office');
      expect(c.read(libraryFilterProvider).isAll, isTrue);
      expect(SmartList.needsSummary.label, 'Needs a summary');
    });
  });

  group('HomeGreeting widget', () {
    setUpAll(() => VisibilityDetectorController.instance.updateInterval = Duration.zero);

    testWidgets('reads as "Good afternoon" and loops only while live', (tester) async {
      final controller = HomeGreetingController();
      final theme = AppTheme.fromMode(HoloThemeId.pastel);
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: Scaffold(
          body: HomeGreeting(controller: controller, subtitle: '7 recordings this week · 4 h 14 min', now: DateTime(2026, 11, 7, 14)),
        ),
      ));
      await tester.pump();
      expect(find.bySemanticsLabel('Good afternoon'), findsOneWidget);
      expect(find.text('7 recordings this week · 4 h 14 min'), findsOneWidget);
      expect(tester.hasRunningAnimations, isTrue, reason: 'the 8 s flow and 24 s drift run while Home is live');

      controller.live = false;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.hasRunningAnimations, isFalse, reason: 'paused when Home is covered / the recorder is open');
      controller.dispose();
    });

    testWidgets('static under reduced motion', (tester) async {
      final controller = HomeGreetingController();
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Scaffold(body: HomeGreeting(controller: controller, subtitle: 'x', now: DateTime(2026, 11, 7, 8))),
        ),
      ));
      await tester.pump();
      controller.wave();
      await tester.pump();
      expect(tester.hasRunningAnimations, isFalse);
      expect(find.bySemanticsLabel('Good morning'), findsOneWidget);
      controller.dispose();
    });

    // Q3 #12: at 2.0× text on a narrow phone the letter-by-letter time word
    // can't break, and overflowed. It scales down to the line instead.
    testWidgets('the time word fits the line at 2.0× text instead of overflowing', (tester) async {
      final controller = HomeGreetingController();
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true, textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 220,
                child: HomeGreeting(controller: controller, subtitle: 'x', now: DateTime(2026, 11, 7, 19)),
              ),
            ),
          ),
        ),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.bySemanticsLabel('Good evening'), findsOneWidget);
      final word = tester.getRect(find.byType(FittedBox).first);
      expect(word.right, lessThanOrEqualTo(220.01));
      controller.dispose();
    });
  });
  group('homeSortOrderProvider', () {
    test('loads the pref, saves changes, reloads on invalidate', () async {
      SharedPreferences.setMockInitialValues({'sort_order': 'oldest'});
      final c = ProviderContainer();
      addTearDown(c.dispose);
      c.listen(homeSortOrderProvider, (_, _) {});
      expect(c.read(homeSortOrderProvider), SortOrder.newest);
      await pumpEventQueue();
      expect(c.read(homeSortOrderProvider), SortOrder.oldest);

      await c.read(homeSortOrderProvider.notifier).set(SortOrder.nameAsc);
      expect(c.read(homeSortOrderProvider), SortOrder.nameAsc);
      expect((await SharedPreferences.getInstance()).getString('sort_order'), 'nameAsc');

      // A settings import rewrote the pref: invalidate → Home follows.
      await (await SharedPreferences.getInstance()).setString('sort_order', 'longest');
      c.invalidate(homeSortOrderProvider);
      await pumpEventQueue();
      expect(c.read(homeSortOrderProvider), SortOrder.longest);
    });
  });

  group('folder delete with Undo', () {
    ProviderContainer make() => ProviderContainer(overrides: [
          folderCountsProvider.overrideWith((ref) => Stream.value({'Work': 2, 'Study': 1})),
        ]);

    test('pending delete hides the folder (rows stay); undo brings it back', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      final c = make();
      addTearDown(c.dispose);
      c.listen(folderProvider, (_, _) {});
      await c.read(folderCountsProvider.future);
      await pumpEventQueue();
      expect(c.read(folderProvider).folders, containsAll(['Default', 'Work', 'Study']));
      c.read(libraryFilterProvider.notifier).setFolder('Work');

      final p = c.read(folderProvider.notifier).deletePending('Work');
      final s = c.read(folderProvider);
      expect(s.folders, isNot(contains('Work')));
      expect(s.pendingDeletes, {'Work'});
      expect(c.read(libraryFilterProvider).folder, isNull, reason: 'Home leaves the deleted folder');
      expect(p.isPending, isTrue);

      p.undo();
      expect(p.isPending, isFalse);
      expect(c.read(folderProvider).folders, contains('Work'));
      expect(c.read(folderProvider).pendingDeletes, isEmpty);
      // A late commit (the toast closing after Undo) is a no-op.
      await p.commit();
      expect(c.read(folderProvider).folders, contains('Work'));
    });

    test('a second pending delete settles the first for the same name', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      final c = make();
      addTearDown(c.dispose);
      c.listen(folderProvider, (_, _) {});
      await c.read(folderCountsProvider.future);
      await pumpEventQueue();
      final p = c.read(folderProvider.notifier).deletePending('Study');
      expect(c.read(folderProvider).folders, isNot(contains('Study')));
      p.undo();
      expect(c.read(folderProvider).folders, contains('Study'));
      expect(p.isPending, isFalse);
    });
  });
  group('sticky date labels', () {
    const bar = 80.0;

    Widget app(ScrollController c) => MaterialApp(
          theme: AppTheme.fromMode(HoloThemeId.pastel),
          home: Scaffold(
            body: CustomScrollView(
              controller: c,
              slivers: [
                SliverPersistentHeader(pinned: true, delegate: _Spacer(bar)),
                const SliverToBoxAdapter(child: SizedBox(height: 300)),
                for (final t in ['Today', 'Yesterday'])
                  SliverMainAxisGroup(slivers: [
                    SliverClipBelowBar(
                      barHeight: bar,
                      sliver: SliverPersistentHeader(
                        pinned: true,
                        delegate: DateSectionHeader(title: t, count: 3),
                      ),
                    ),
                    SliverList.list(children: [for (var i = 0; i < 3; i++) const SizedBox(height: 100)]),
                  ]),
                const SliverToBoxAdapter(child: SizedBox(height: 2000)),
              ],
            ),
          ),
        );

    testWidgets('pin under the bar, get pushed out by the next section, and are clipped at the bar edge',
        (tester) async {
      final c = ScrollController();
      addTearDown(c.dispose);
      await tester.pumpWidget(app(c));
      expect(tester.getTopLeft(find.text('Today')).dy, greaterThan(bar), reason: 'in flow below the greeting');

      c.jumpTo(400);
      await tester.pump();
      expect(tester.getTopLeft(find.ancestor(of: find.text('Today'), matching: find.byType(GlassSurface)).first).dy, moreOrLessEquals(bar, epsilon: .5),
          reason: 'pinned right under the bar, not under it');

      // Group "Today" = 36 + 300 px; at 300 + 336 - 10 = 626 only 10 px of it remain: the label is
      // pushed 26 px up into the bar's area and the clip must start 26 px into it.
      c.jumpTo(626);
      await tester.pump();
      final todayTop = tester.getTopLeft(find.ancestor(of: find.text('Today'), matching: find.byType(GlassSurface)).first).dy;
      expect(todayTop, moreOrLessEquals(bar - 26, epsilon: .5), reason: 'pushed out by Yesterday');
      final clip = tester.renderObject<RenderSliverClipBelowBar>(find.byType(SliverClipBelowBar).first);
      expect(clip.debugLastClipTop, moreOrLessEquals(26, epsilon: .5),
          reason: 'the 26 px above the bar edge are cut off');
      final next = tester.renderObject<RenderSliverClipBelowBar>(find.byType(SliverClipBelowBar).last);
      expect(next.debugLastClipTop, 0, reason: '"Yesterday" is still below the bar: nothing to cut');
    });
  });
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
