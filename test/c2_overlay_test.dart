import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/core/widgets/confirm_dialog.dart';
import 'package:vesper/core/widgets/full_screen_overlay.dart';
import 'package:vesper/core/widgets/grow_from.dart';
import 'package:vesper/core/widgets/holo_icon.dart';

/// Home stand-in with a button that opens whatever [onOpen] does.
Widget _app(void Function(BuildContext) onOpen) => MaterialApp(
  theme: AppTheme.fromMode(HoloThemeId.pastel),
  home: Builder(
    builder: (context) => Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Home page'),
            TextButton(onPressed: () => onOpen(context), child: const Text('Open')),
          ],
        ),
      ),
    ),
  ),
);

List<OverlaySection> _sections(List<String> log) => [
  OverlaySection(
    id: 'share',
    label: 'Share',
    actions: [
      OverlayAction(label: 'Copy transcript', icon: HoloIcons.copy, onSelected: () => log.add('copy')),
      OverlayAction(
        label: 'Export',
        sub: 'TXT, SRT, JSON',
        icon: HoloIcons.download,
        onSelected: () => log.add('export'),
      ),
    ],
  ),
  OverlaySection(
    id: 'organize',
    label: 'Organize',
    actions: [OverlayAction(label: 'Rename', icon: HoloIcons.rename, onSelected: () => log.add('rename'))],
  ),
  OverlaySection(
    id: 'actions',
    label: 'Actions',
    actions: [OverlayAction(label: 'Transcribe again', icon: HoloIcons.refresh, onSelected: () => log.add('again'))],
  ),
];

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('opens with segments, switches section, a row closes then runs its action', (tester) async {
    final log = <String>[];
    var closed = false;
    await tester.pumpWidget(
      _app((c) => FullScreenOverlay.show(c, sections: _sections(log)).then((_) => closed = true)),
    );
    await _open(tester);

    expect(find.text('SHARE'), findsOneWidget);
    expect(find.text('Copy transcript'), findsOneWidget);
    // Resting: the page underneath is frozen offstage behind the snapshot.
    expect(find.text('Home page'), findsNothing);

    await tester.tap(find.text('ORGANIZE'));
    await tester.pumpAndSettle();
    expect(find.text('Rename'), findsOneWidget);
    expect(find.text('Copy transcript'), findsNothing);

    await tester.tap(find.text('Rename'));
    await tester.pump();
    expect(log, ['rename']); // runs as the close starts
    await tester.pumpAndSettle();
    expect(closed, isTrue);
    expect(find.text('Rename'), findsNothing);
    expect(find.text('Home page'), findsOneWidget);
  });

  testWidgets('Android back closes the overlay', (tester) async {
    var closed = false;
    await tester.pumpWidget(
      _app(
        (c) => FullScreenOverlay.show(
          c,
          title: 'holo',
          actions: [const OverlayAction(label: 'Settings', icon: HoloIcons.gear)],
        ).then((_) => closed = true),
      ),
    );
    await _open(tester);
    expect(find.text('holo'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(closed, isTrue);
    expect(find.text('Settings'), findsNothing);
  });

  testWidgets('a short header drag springs back; a long one closes', (tester) async {
    var closed = false;
    await tester.pumpWidget(
      _app(
        (c) => FullScreenOverlay.show(
          c,
          title: 'Menu',
          actions: [const OverlayAction(label: 'Row')],
        ).then((_) => closed = true),
      ),
    );
    await _open(tester);
    final restY = tester.getTopLeft(find.text('Menu')).dy;

    await tester.drag(find.text('Menu'), const Offset(0, 60));
    await tester.pumpAndSettle();
    expect(closed, isFalse);
    expect(tester.getTopLeft(find.text('Menu')).dy, moreOrLessEquals(restY, epsilon: 0.5));

    await tester.drag(find.text('Menu'), const Offset(0, 260));
    await tester.pumpAndSettle();
    expect(closed, isTrue);
  });

  testWidgets('a flick closes even when short', (tester) async {
    var closed = false;
    await tester.pumpWidget(
      _app(
        (c) => FullScreenOverlay.show(
          c,
          title: 'Menu',
          actions: [const OverlayAction(label: 'Row')],
        ).then((_) => closed = true),
      ),
    );
    await _open(tester);
    await tester.fling(find.text('Menu'), const Offset(0, 50), 1500);
    await tester.pumpAndSettle();
    expect(closed, isTrue);
  });

  testWidgets('tabs and rows announce their position ("n of N")', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(_app((c) => FullScreenOverlay.show(c, sections: _sections([]))));
    await _open(tester);

    final tab = tester.getSemantics(find.text('SHARE'));
    expect(tab.label, 'Share');
    expect(tab.value, '1 of 3');
    expect(tab.flagsCollection.isSelected, Tristate.isTrue);
    final row = tester.getSemantics(find.text('Export'));
    expect(row.label, 'Export, TXT, SRT, JSON');
    expect(row.value, '2 of 2');
    // The app behind is out of the semantics tree.
    expect(find.bySemanticsLabel('Home page'), findsNothing);
    handle.dispose();
  });

  testWidgets('delete closes the overlay, then the caller confirms (solid dialog, Cancel focused)', (tester) async {
    bool? confirmed;
    late BuildContext home;
    await tester.pumpWidget(
      _app((c) {
        home = c;
        FullScreenOverlay.show(
          c,
          sections: _sections([]),
          onDelete: () async {
            confirmed = await showConfirmDialog(
              home,
              title: 'Delete this recording?',
              confirmLabel: 'Delete',
              destructive: true,
            );
          },
        );
      }),
    );
    await _open(tester);
    await tester.tap(find.bySemanticsLabel('Delete'));
    await tester.pumpAndSettle();

    expect(find.text('Delete this recording?'), findsOneWidget);
    expect(find.text('SHARE'), findsNothing); // the overlay is gone underneath
    final focused = FocusManager.instance.primaryFocus!.context!;
    expect(
      find.descendant(of: find.byElementPredicate((e) => e == focused), matching: find.text('Cancel')),
      findsOneWidget,
    );

    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(confirmed, isTrue);
  });

  testWidgets('grows from its origin and closes back into it', (tester) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.darkGlass),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: Builder(
              builder: (c) => IconButton(
                key: key,
                onPressed: () => FullScreenOverlay.show(
                  c,
                  title: 'More',
                  origin: key.currentContext,
                  actions: const [OverlayAction(label: 'Rename')],
                ),
                icon: const Icon(Icons.more_vert),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(key));
    await tester.pump(); // snapshot frame
    await tester.pump(); // route built (measuring)
    await tester.pump(const Duration(milliseconds: 16));
    final grow = tester.renderObject<RenderGrowFrom>(find.byType(GrowFrom));
    expect(grow, isNotNull);
    await tester.pumpAndSettle();
    expect(find.text('Rename'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Rename'), findsNothing);
  });

  test('content fades in between 16 % and 60 % of the grow', () {
    expect(GrowFrom.contentOpacity(0), 0);
    expect(GrowFrom.contentOpacity(0.16), 0);
    expect(GrowFrom.contentOpacity(0.38), closeTo(0.5, 1e-9));
    expect(GrowFrom.contentOpacity(0.6), 1);
    expect(GrowFrom.contentOpacity(1.05), 1);
  });

  testWidgets('reduced motion still opens and closes (fades only)', (tester) async {
    var closed = false;
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData.fromView(tester.view).copyWith(disableAnimations: true),
        child: _app(
          (c) => FullScreenOverlay.show(
            c,
            title: 'Menu',
            actions: const [OverlayAction(label: 'Row')],
          ).then((_) => closed = true),
        ),
      ),
    );
    await _open(tester);
    expect(find.text('Row'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(closed, isTrue);
  });

  testWidgets('worst case: 40 long rows, long segment labels, narrow phone, big text: no overflow, scrolls', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final rows = [
      for (var i = 0; i < 40; i++)
        OverlayAction(
          label: 'Move to “Interviews with the extended product leadership team $i”',
          sub: 'mariana.rodriguez-villanueva@extraordinarily-long-domain.example',
          trailing: '1,234,567 recordings',
          icon: HoloIcons.folderMove,
        ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.opal),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.6)),
          child: child!,
        ),
        home: Builder(
          builder: (c) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => FullScreenOverlay.show(
                  c,
                  onDelete: () {},
                  onConfirm: (_) {},
                  sections: [
                    OverlaySection(id: 'a', label: 'Organization', actions: rows),
                    const OverlaySection(id: 'b', label: 'Sharing & export'),
                    const OverlaySection(id: 'c', label: 'Intelligence'),
                  ],
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final card = tester.getRect(find.byType(HoloPanelSurface));
    expect(card.top, greaterThanOrEqualTo(0));
    expect(card.bottom, lessThanOrEqualTo(640));
    await tester.drag(find.textContaining('team 3”'), const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(find.textContaining('team 39”'), findsOneWidget);
    expect(find.text('ORGANIZATION'), findsOneWidget); // header stays put
  });

  testWidgets('pinned content stays put under the header while the body scrolls', (tester) async {
    await tester.pumpWidget(
      _app(
        (c) => FullScreenOverlay.show(
          c,
          title: 'All folders',
          pinned: (_) => const SizedBox(height: 52, child: Text('Pinned field')),
          builder: (_) => Column(children: [for (var i = 0; i < 60; i++) SizedBox(height: 48, child: Text('Row $i'))]),
        ),
      ),
    );
    await _open(tester);
    final pinnedY = tester.getTopLeft(find.text('Pinned field')).dy;
    final rowY = tester.getTopLeft(find.text('Row 0')).dy;
    expect(rowY, greaterThan(pinnedY));
    await tester.drag(find.text('Row 3'), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Pinned field')).dy, pinnedY);
    expect(tester.getTopLeft(find.text('Row 0')).dy, lessThan(rowY - 200));
  });
}
