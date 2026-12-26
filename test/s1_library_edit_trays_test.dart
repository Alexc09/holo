// ☰ Library page folder editing + trays:
// - every tray sits 16 dp above the keyboard (viewInsets.bottom + 16; the
//   gesture inset + 16 when it is closed) and shrinks so its top stays clear
//   of the status bar; New folder and Rename folder open as trays;
// - Library Folders card Edit ⇄ Done: Rename + Delete per row in the slot of
//   the count + ›, nothing moves (rows, label widths, the hint, the cards
//   below); Default has only a lock (it can't be renamed or deleted); All
//   recordings has no actions; the same in "See all N folders";
// - holding a folder row opens the folder sheet (Rename · Delete · Select
//   all in folder; Default: Rename shown off), and Select all lands on Home in
//   select mode with that folder's recordings ticked;
// - the Tags row opens with a 180 ms fade from 4 dp above and closes at once;
// - "+ New folder" on Home opens the New folder tray.
// Checked at 320 dp with 2.0× text in Light and Midnight (no overflow).
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_theme_ext.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/full_screen_overlay.dart' show HoloPanelSurface;
import 'package:holo/core/widgets/morphing_tray.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/home/widgets/folder_chip_rail.dart';
import 'package:holo/features/home/widgets/home_trays.dart';
import 'package:holo/features/library/providers/library_filter_provider.dart';
import 'package:holo/features/library/screens/all_folders_screen.dart';
import 'package:holo/features/library/screens/library_screen.dart';
import 'package:holo/features/library/services/folder_service.dart';
import 'package:holo/features/library/widgets/library_rows.dart';

import 'screens/harness.dart';

const _themes = [HoloThemeId.light, HoloThemeId.midnight];
const _long = 'Quarterly planning with the whole design and research team';
const _folders = ['Default', 'Work', 'Study', _long];
const _counts = {'Default': 3, 'Work': 2, 'Study': 0, _long: 1};

const double _w = 320, _hgt = 800, _top = 24, _gesture = 24;

/// A 320 × 800 dp phone, 24 dp status bar and gesture inset, 2.0× text,
/// real fonts.
Future<void> _phone(WidgetTester tester, {double scale = 2.0}) async {
  await loadAppFonts();
  tester.view.physicalSize = const Size(_w * 3, _hgt * 3);
  tester.view.devicePixelRatio = 3;
  tester.view.padding = const FakeViewPadding(top: _top * 3, bottom: _gesture * 3);
  tester.view.viewPadding = const FakeViewPadding(top: _top * 3, bottom: _gesture * 3);
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

void _keyboard(WidgetTester tester, double dp) {
  tester.view.viewInsets = FakeViewPadding(bottom: dp * 3);
  addTearDown(tester.view.resetViewInsets);
}

class _Folders extends FolderNotifier {
  _Folders(this.list);
  final List<String> list;
  @override
  FolderState build() => FolderState(folders: list, loaded: true);
}

List<Override> _overrides({List<String> folders = _folders}) => [
      folderProvider.overrideWith(() => _Folders(folders)),
      visibleFolderCountsProvider.overrideWithValue(_counts),
      libraryCountsProvider.overrideWithValue(
        const AsyncData(LibraryCounts(needsSummary: 2, inProgress: 1, notTranscribed: 1, thisWeek: 4)),
      ),
      tagCountsProvider.overrideWith((ref) => Stream.value(const {'customer': 3, 'design': 2, 'budget': 1})),
      recordingsProvider.overrideWith((ref) => Stream.value(const <Recording>[])),
    ];

/// A base page with buttons that open the Library page or call [open].
Future<ProviderContainer> _pump(
  WidgetTester tester,
  HoloThemeId theme, {
  void Function(BuildContext context, WidgetRef ref)? open,
  bool reduceMotion = false,
}) async {
  final container = ProviderContainer(overrides: _overrides());
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      key: ValueKey(theme),
      theme: AppTheme.fromMode(theme),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
        child: child!,
      ),
      home: Builder(
        builder: (context) => Scaffold(
          body: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const LibraryScreen())),
                child: const Text('library'),
              ),
              if (open != null)
                Consumer(
                  builder: (context, ref, _) =>
                      TextButton(onPressed: () => open(context, ref), child: const Text('open')),
                ),
            ],
          ),
        ),
      ),
    ),
  ));
  await tester.pump();
  return container;
}

Future<void> _frames(WidgetTester tester, [int n = 20]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _openLibrary(WidgetTester tester) async {
  await tester.tap(find.text('library'));
  await _frames(tester);
}

Finder _folderRow(String name) => find.ancestor(of: find.text(name), matching: find.byType(FolderRow));

/// The open tray's glass surface.
Finder get _tray => find.byType(HoloPanelSurface).last;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('trays sit 16 dp above the keyboard', () {
    for (final theme in _themes) {
      testWidgets('New folder tray: 16 dp above the gesture inset, then 16 dp above the keyboard (${theme.name})',
          (tester) async {
        await _phone(tester);
        await _pump(tester, theme, open: (c, _) => askNewFolder(c));
        await tester.tap(find.text('open'));
        await _frames(tester);

        expect(find.text('New folder'), findsOneWidget);
        expect(find.text('Folder name'), findsOneWidget);
        // Keyboard closed: the gesture inset + 16.
        expect(tester.getRect(_tray).bottom, moreOrLessEquals(_hgt - _gesture - 16, epsilon: .5));

        // Keyboard up (300 dp). The test view keeps padding.bottom at 24 (a
        // phone drops it to 0), so this also proves the tray clears the
        // larger of the two, not their sum.
        _keyboard(tester, 300);
        await tester.pump();
        expect(tester.getRect(_tray).bottom, moreOrLessEquals(_hgt - 300 - 16, epsilon: .5));
        final field = tester.getRect(find.byType(TextField));
        expect(field.bottom, lessThanOrEqualTo(_hgt - 300 - 16), reason: 'the text field is at least 16 dp above the keyboard');
        expect(tester.getRect(_tray).top, greaterThanOrEqualTo(_top + 24 - .5), reason: 'title clear of the status bar');
        expect(tester.takeException(), isNull);

        // A tall keyboard: the tray shrinks (its body scrolls), still 16 dp up.
        _keyboard(tester, 560);
        await _frames(tester, 4);
        expect(tester.getRect(_tray).bottom, moreOrLessEquals(_hgt - 560 - 16, epsilon: .5));
        expect(tester.getRect(_tray).top, greaterThanOrEqualTo(_top + 24 - .5));
        expect(tester.takeException(), isNull);
      });

      testWidgets('Rename folder tray from the Library page: 16 dp above the keyboard, name selected (${theme.name})',
          (tester) async {
        await _phone(tester);
        await _pump(tester, theme);
        await _openLibrary(tester);
        await tester.tap(find.bySemanticsLabel('Edit folders'));
        await _frames(tester, 6);
        await tester.tap(find.bySemanticsLabel('Rename Work'));
        await _frames(tester);

        expect(find.text('Rename folder'), findsOneWidget);
        final edit = tester.widget<EditableText>(find.byType(EditableText));
        expect(edit.controller.selection, const TextSelection(baseOffset: 0, extentOffset: 4), reason: 'whole name selected');
        _keyboard(tester, 320);
        await tester.pump();
        expect(tester.getRect(_tray).bottom, moreOrLessEquals(_hgt - 320 - 16, epsilon: .5));
        expect(tester.getRect(find.byType(TextField)).bottom, lessThanOrEqualTo(_hgt - 320 - 16));
        expect(tester.takeException(), isNull);

        // Only upper and lower case changed: not another folder of that name.
        await tester.enterText(find.byType(TextField), 'WORK');
        await tester.tap(find.text('Save'));
        await _frames(tester);
        expect(find.textContaining('already exists'), findsNothing);
        expect(find.byType(TextField), findsNothing);
      });
    }

    testWidgets('any tray step with a text field (tags, API key, custom model, rename recording) gets the same gap',
        (tester) async {
      await _phone(tester, scale: 1);
      await _pump(
        tester,
        HoloThemeId.light,
        open: (c, _) => MorphingTray.show<void>(
          c,
          step: TrayStep(title: 'Add a tag', builder: (_) => const TextField(key: Key('tag'))),
        ),
      );
      await tester.tap(find.text('open'));
      await _frames(tester);
      _keyboard(tester, 280);
      await tester.pump();
      expect(tester.getRect(_tray).bottom, moreOrLessEquals(_hgt - 280 - 16, epsilon: .5));
      expect(tester.getRect(find.byKey(const Key('tag'))).bottom, lessThanOrEqualTo(_hgt - 280 - 16));
    });

    test('trayBottomInset = the larger of the keyboard and the gesture inset', () {
      const closed = MediaQueryData(padding: EdgeInsets.only(bottom: 24));
      expect(trayBottomInset(closed), 24);
      // On a phone the keyboard zeroes padding.bottom.
      expect(trayBottomInset(const MediaQueryData(viewInsets: EdgeInsets.only(bottom: 300))), 300);
      expect(
        trayBottomInset(const MediaQueryData(padding: EdgeInsets.only(bottom: 24), viewInsets: EdgeInsets.only(bottom: 300))),
        300,
      );
      expect(MorphingTray.keyboardGap, 16);
    });

    testWidgets('New folder: a name that exists says so in full, at 320 dp and 2.0× text', (tester) async {
      await _phone(tester);
      await _pump(tester, HoloThemeId.light, open: (c, _) => askNewFolder(c));
      await tester.tap(find.text('open'));
      await _frames(tester);
      await tester.enterText(find.byType(TextField), _long);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await _frames(tester);
      final error = find.text('A folder called “$_long” already exists. Choose another name.');
      expect(error, findsOneWidget);
      expect(tester.renderObject<RenderParagraph>(error).didExceedMaxLines, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('New folder on its own: Cancel is tonal like Rename (design fieldBox)', (tester) async {
      await _phone(tester, scale: 1);
      await _pump(tester, HoloThemeId.light, open: (c, _) => askNewFolder(c));
      await tester.tap(find.text('open'));
      await _frames(tester);
      final h = AppTheme.fromMode(HoloThemeId.light).extension<HoloTheme>()!;
      final cancel = find.descendant(
        of: find.widgetWithText(TrayButton, 'Cancel'),
        matching: find.byWidgetPredicate((w) => w is Container && w.decoration is BoxDecoration),
      );
      expect((tester.widget<Container>(cancel).decoration! as BoxDecoration).color, h.accentSoft);
    });
  });

  group('Library page: Edit ⇄ Done', () {
    for (final theme in _themes) {
      testWidgets('nothing moves; Rename + Delete in the count slot; Default rename-only (${theme.name}, 320 dp, 2.0x)',
          (tester) async {
        await _phone(tester);
        final sem = tester.ensureSemantics();
        await _pump(tester, theme);
        await _openLibrary(tester);
        expect(tester.takeException(), isNull);

        final watched = [
          for (final f in _folders) find.text(f),
          for (final f in _folders) _folderRow(f),
          find.text('All recordings'),
          // The whole Folders card + the hint: what sits below can't move.
          find.ancestor(of: find.text('All recordings'), matching: find.byType(LibraryGroup)),
          find.byType(FolderEditHint).first,
        ];
        final before = [for (final f in watched) tester.getRect(f)];
        expect(find.bySemanticsLabel('Delete Work'), findsNothing, reason: 'hidden outside edit mode');

        await tester.tap(find.bySemanticsLabel('Edit folders'));
        await _frames(tester, 6);
        expect(tester.takeException(), isNull);
        final after = [for (final f in watched) tester.getRect(f)];
        for (var i = 0; i < watched.length; i++) {
          expect(after[i], before[i], reason: '${watched[i]} must not move or resize');
        }
        expect(find.bySemanticsLabel('Done editing folders'), findsOneWidget);

        // Rename + Delete on every folder, 48 dp each, ending 4 dp from the
        // row's edge (the count + › trail ends at 16, both 100 dp wide).
        final row = tester.getRect(_folderRow('Work'));
        final del = tester.getRect(find.bySemanticsLabel('Delete Work'));
        final ren = tester.getRect(find.bySemanticsLabel('Rename Work'));
        expect(del.size, const Size(48, 48));
        expect(ren.size, const Size(48, 48));
        expect(del.right, moreOrLessEquals(row.right - 4, epsilon: .5));
        expect(ren.left, moreOrLessEquals(row.right - 100, epsilon: .5));
        final count = tester.getRect(find.descendant(of: _folderRow('Work'), matching: find.text('2')));
        expect(count.right, lessThanOrEqualTo(row.right - 16 - 8 - 20 + .5), reason: 'count, gap 8, chevron 20, padding 16');

        // Default: no Rename, no Delete, a quiet lock in the trash's place (A2).
        expect(find.bySemanticsLabel('Rename Default'), findsNothing);
        expect(find.bySemanticsLabel('Delete Default'), findsNothing);
        expect(
          find.descendant(of: _folderRow('Default'), matching: find.byTooltip('Default can’t be renamed or deleted')),
          findsOneWidget,
        );
        // All recordings has no actions.
        expect(find.bySemanticsLabel(RegExp('^(Rename|Delete) All recordings')), findsNothing);
        expect(
          find.bySemanticsLabel('Default can’t be renamed or deleted. Tap Done when you’re finished.'),
          findsOneWidget,
        );

        await tester.tap(find.bySemanticsLabel('Done editing folders'));
        await _frames(tester, 6);
        for (var i = 0; i < watched.length; i++) {
          expect(tester.getRect(watched[i]), before[i]);
        }
        expect(find.bySemanticsLabel('Edit folders'), findsOneWidget);
        sem.dispose();
      });
    }

    testWidgets('a tap on a row in edit mode renames it; the page reopens out of edit mode', (tester) async {
      await _phone(tester, scale: 1);
      await _pump(tester, HoloThemeId.light);
      await _openLibrary(tester);
      await tester.tap(find.bySemanticsLabel('Edit folders'));
      await _frames(tester, 6);
      await tester.tap(find.text('Study'));
      await _frames(tester);
      expect(find.text('Rename folder'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Close'));
      await _frames(tester);

      await tester.tap(find.bySemanticsLabel('Back'));
      await _frames(tester);
      await _openLibrary(tester);
      expect(find.bySemanticsLabel('Edit folders'), findsOneWidget);
      expect(find.bySemanticsLabel('Delete Work'), findsNothing);
    });

    // A2: a tap on Default in edit mode used to open Rename (renaming it
    // split it in two).
    testWidgets('a tap on Default in edit mode does not open Rename', (tester) async {
      await _phone(tester, scale: 1);
      await _pump(tester, HoloThemeId.light);
      await _openLibrary(tester);
      await tester.tap(find.bySemanticsLabel('Edit folders'));
      await _frames(tester, 6);
      await tester.tap(find.text('Default'));
      await _frames(tester);
      expect(find.text('Rename folder'), findsNothing);
    });

    testWidgets('the rename tray never opens for Default', (tester) async {
      await _phone(tester, scale: 1);
      await _pump(tester, HoloThemeId.light, open: (c, ref) => showRenameFolderTray(c, ref, 'Default'));
      await tester.tap(find.text('open'));
      await _frames(tester);
      expect(find.text('Folder name'), findsNothing);
    });

    testWidgets('Default can never be deleted: the delete flow does nothing for it', (tester) async {
      await _phone(tester, scale: 1);
      final container = await _pump(
        tester,
        HoloThemeId.light,
        open: (c, ref) => deleteFolderFlow(c, ref, folder: 'Default', count: 3),
      );
      await tester.tap(find.text('open'));
      await _frames(tester);
      expect(find.textContaining('Delete “Default”'), findsNothing, reason: 'no confirm, no choice dialog');
      expect(find.text('Move recordings to Default'), findsNothing);
      expect(container.read(folderProvider).folders, contains('Default'));
    });
  });

  group('folder sheet (hold a row)', () {
    testWidgets('a folder: Rename · Delete · Select all in folder; Default: Rename off', (tester) async {
      await _phone(tester, scale: 1);
      await _pump(tester, HoloThemeId.light);
      await _openLibrary(tester);

      await tester.longPress(find.text('Work'));
      await _frames(tester);
      expect(find.text('Rename folder'), findsOneWidget);
      expect(find.text('Delete folder'), findsOneWidget);
      expect(find.text('Select all in folder'), findsOneWidget);
      await tester.tapAt(const Offset(_w / 2, 40)); // the scrim
      await _frames(tester);

      // Default: Rename shown but off, with the reason (A2).
      await tester.longPress(find.text('Default'));
      await _frames(tester);
      expect(find.text('Rename folder'), findsOneWidget);
      expect(find.text('Default can’t be renamed or deleted'), findsOneWidget);
      expect(find.text('Delete folder'), findsNothing);
      expect(find.text('Select all in folder'), findsOneWidget);
      await tester.tap(find.text('Rename folder'));
      await _frames(tester);
      expect(find.text('Folder name'), findsNothing, reason: 'the disabled Rename opens nothing');
      expect(find.text('Rename folder'), findsOneWidget, reason: 'the sheet stays open');
      await tester.tapAt(const Offset(_w / 2, 40));
      await _frames(tester);

      // An empty folder has nothing to select.
      await tester.longPress(find.text('Study'));
      await _frames(tester);
      expect(find.text('Delete folder'), findsOneWidget);
      expect(find.text('Select all in folder'), findsNothing);
    });

    testWidgets('Select all in folder from the Library page asks Home and goes back', (tester) async {
      await _phone(tester, scale: 1);
      final container = await _pump(tester, HoloThemeId.light);
      await _openLibrary(tester);
      await tester.longPress(find.text('Work'));
      await _frames(tester);
      await tester.tap(find.text('Select all in folder'));
      await _frames(tester);
      expect(find.byType(LibraryScreen), findsNothing);
      expect(container.read(folderSelectAllRequestProvider)?.folder, 'Work');
    });

    testWidgets('Select all in folder from All folders asks Home and goes back to it', (tester) async {
      await _phone(tester, scale: 1);
      final container = await _pump(tester, HoloThemeId.light, open: (c, _) => showAllFoldersOverlay(c));
      await tester.tap(find.text('open'));
      await _frames(tester);
      await tester.longPress(find.text('Work'));
      await _frames(tester);
      await tester.tap(find.text('Select all in folder'));
      await _frames(tester);
      expect(find.text('All folders'), findsNothing);
      expect(container.read(folderSelectAllRequestProvider)?.folder, 'Work');
    });
  });

  group('Tags row', () {
    testWidgets('opens with a 180 ms fade from 4 dp above, closes at once', (tester) async {
      await _phone(tester, scale: 1);
      await _pump(tester, HoloThemeId.light);
      await _openLibrary(tester);
      await tester.scrollUntilVisible(find.bySemanticsLabel(RegExp(r'^3 tags')), 200);
      await tester.tap(find.bySemanticsLabel(RegExp(r'^3 tags')));
      await tester.pump();
      Opacity fade() => tester.widget<Opacity>(
            find.ancestor(of: find.byType(TagCountChip).first, matching: find.byType(Opacity)).first,
          );
      expect(fade().opacity, lessThan(.2));
      await tester.pump(const Duration(milliseconds: 90));
      expect(fade().opacity, inExclusiveRange(.2, 1));
      await tester.pump(const Duration(milliseconds: 120));
      expect(fade().opacity, 1);
      expect(find.byType(TagCountChip), findsNWidgets(3));

      await tester.tap(find.text('3 tags'));
      await tester.pump();
      expect(find.byType(TagCountChip), findsNothing);
    });

    testWidgets('reduced motion: the chips just appear', (tester) async {
      await _phone(tester, scale: 1);
      await _pump(tester, HoloThemeId.light, reduceMotion: true);
      await _openLibrary(tester);
      await tester.scrollUntilVisible(find.bySemanticsLabel(RegExp(r'^3 tags')), 200);
      await tester.tap(find.bySemanticsLabel(RegExp(r'^3 tags')));
      await tester.pump();
      await tester.pump();
      final o = tester.widget<Opacity>(
        find.ancestor(of: find.byType(TagCountChip).first, matching: find.byType(Opacity)).first,
      );
      expect(o.opacity, 1);
    });
  });

  group('See all N folders: Edit ⇄ Done', () {
    for (final theme in _themes) {
      testWidgets('rows and hint keep their place; Default locked (${theme.name}, 320 dp, 2.0x)', (tester) async {
        await _phone(tester);
        final sem = tester.ensureSemantics();
        await _pump(tester, theme, open: (c, _) => showAllFoldersOverlay(c));
        await tester.tap(find.text('open'));
        await _frames(tester);
        expect(tester.takeException(), isNull);

        final watched = [for (final f in _folders) find.text(f), find.byType(FolderEditHint)];
        final before = [for (final f in watched) tester.getRect(f)];
        await tester.tap(find.bySemanticsLabel('Edit folders'));
        await _frames(tester, 6);
        expect(tester.takeException(), isNull);
        for (var i = 0; i < watched.length; i++) {
          expect(tester.getRect(watched[i]), before[i], reason: '${watched[i]} must not move');
        }
        expect(find.bySemanticsLabel('Delete Work'), findsOneWidget);
        expect(find.bySemanticsLabel('Rename Default'), findsNothing);
        expect(find.bySemanticsLabel('Delete Default'), findsNothing);
        expect(find.bySemanticsLabel('Default can’t be renamed or deleted.'), findsOneWidget);
        expect(find.byTooltip('Default can’t be renamed or deleted'), findsOneWidget);
        sem.dispose();
      });
    }
  });

  group('on Home (real app)', () {
    Future<void> run(WidgetTester tester, Future<void> Function() body) async {
      await loadAppFonts();
      try {
        await body();
      } finally {
        await ScreenHarness.finish(tester);
      }
    }

    testWidgets('"+ New folder" chip opens the New folder tray', (tester) async {
      await run(tester, () async {
        final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light);
        await tester.dragUntilVisible(find.byType(NewFolderChip), find.byType(FolderChipRail), const Offset(-200, 0));
        await h.settle(300);
        await h.tap(find.byType(NewFolderChip));
        expect(find.byType(HoloPanelSurface), findsWidgets);
        expect(find.text('New folder'), findsWidgets);
        expect(find.text('Folder name'), findsOneWidget);
        expect(find.widgetWithText(TrayButton, 'Create'), findsOneWidget);
      });
    });

    testWidgets('Library › hold Work › Select all in folder: Home in select mode with Work ticked', (tester) async {
      await run(tester, () async {
        final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light);
        final work = h.set.recordings.where((r) => r.folder == 'Work').length;
        expect(work, greaterThan(0));
        h.router.push(HoloRoutes.library);
        await h.settle(900);
        await tester.longPress(find.text('Work').first);
        await h.settle(700);
        await h.tapText('Select all in folder', settleMs: 1200);
        expect(find.byType(LibraryScreen), findsNothing);
        expect(find.text('$work selected'), findsOneWidget);
        expect(h.container.read(libraryFilterProvider).folder, 'Work');
      });
    });
  });
}
