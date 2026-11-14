// Q3 worst-case findings owned by C3: large text on narrow phones must not
// truncate short labels or push controls off-screen. The test font gives
// every glyph a square box, so these widths are harsher than Inter's.
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/widgets/full_screen_overlay.dart';
import 'package:holo/core/widgets/holo_icon.dart';
import 'package:holo/core/widgets/quiet_tabs.dart';
import 'package:holo/core/widgets/rich_select.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/home/widgets/home_formatting.dart' show SortOrder;
import 'package:holo/features/home/widgets/home_search.dart';
import 'package:holo/features/home/widgets/list_header.dart';

import 'c3_helpers.dart';

/// A [width] dp phone at text scale [scale]; c3App adds 16 dp padding.
Future<void> _pump(WidgetTester tester, Widget child, {double width = 320, double scale = 2.0, List<dynamic> overrides = const []}) async {
  tester.view.physicalSize = Size(width * 3, 800 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  // App-wide, so menus in their own route get it too.
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(c3App(child, overrides: [...overrides.cast()]));
  await tester.pump();
}

bool _cut(WidgetTester tester, Finder f) => tester.renderObject<RenderParagraph>(f).didExceedMaxLines;

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    RecentSearches.debugResetSession();
  });

  group('#1 QuietTabs never truncate', () {
    for (final (width, scale) in [(360.0, 1.3), (320.0, 2.0)]) {
      testWidgets('${width.toInt()} dp at ${scale}x: every label whole, row inside the bar', (tester) async {
        final tabs = TabController(length: 3, vsync: const TestVSync());
        addTearDown(tabs.dispose);
        await _pump(tester, QuietTabs(controller: tabs, labels: const ['Summary', 'Transcript', 'Chat']), width: width, scale: scale);
        for (final l in ['Summary', 'Transcript', 'Chat']) {
          expect(_cut(tester, find.text(l)), isFalse, reason: '"$l" is not ellipsized');
        }
        expect(tester.getRect(find.text('Chat')).right, lessThanOrEqualTo(width - 16 + 0.5), reason: 'scaled down to fit, not clipped');
      });
    }
  });

  group('#2 Home list header', () {
    Widget header({int tags = 5, Set<String> active = const {'a', 'b'}}) => Material(
      type: MaterialType.transparency,
      child: ListHeader(
        label: 'This week',
        sort: SortOrder.newest,
        onSortChanged: (_) {},
        onMore: () {},
        tagCount: tags,
        activeTags: active,
        onTags: () {},
        onRemoveTag: (_) {},
        onClearTags: () {},
        tagsButtonKey: GlobalKey(),
      ),
    );

    testWidgets('320 dp at 2.0x: no overflow, ⋮ stays on screen at full size', (tester) async {
      await _pump(tester, header());
      final more = tester.getRect(find.bySemanticsLabel('More list options'));
      expect(more.right, lessThanOrEqualTo(320 - 16 + 0.5));
      expect(more.width, greaterThanOrEqualTo(48));
      expect(find.text('THIS WEEK'), findsOneWidget);
      expect(tester.getRect(find.text('THIS WEEK')).center.dy, closeTo(more.center.dy, 1), reason: 'label shares its line with ⋮');
      expect(tester.getRect(find.text('Newest first')).top, greaterThanOrEqualTo(more.bottom - 0.5), reason: 'Tags/Sort on the line below');
    });

    testWidgets('normal text keeps the one-line header', (tester) async {
      await _pump(tester, header(tags: 0, active: const {}), width: 600, scale: 1.0);
      final more = tester.getRect(find.bySemanticsLabel('More list options'));
      final label = tester.getRect(find.text('THIS WEEK'));
      expect(label.center.dy, closeTo(more.center.dy, 1), reason: 'label and controls share a row');
    });
  });

  testWidgets('#8 model menu: the price moves under the name before the name truncates', (tester) async {
    await _pump(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: RichSelect<int>(
          title: 'Chat model',
          items: const [
            RichSelectItem(value: 0, label: 'Claude Haiku', sub: 'Fast', meta: r'$1 / $5'),
            RichSelectItem(value: 1, label: 'Luna', sub: 'Fast', meta: r'$1'),
          ],
          value: 1,
          onChanged: (_) {},
        ),
      ),
    );
    await tester.tap(find.byType(RichSelect<int>));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final name = find.text('Claude Haiku').last;
    expect(_cut(tester, name), isFalse, reason: 'the name reads in full (wraps to 2 lines if needed)');
    expect(tester.getRect(find.text(r'$1 / $5')).top, greaterThanOrEqualTo(tester.getRect(name).bottom - 0.5), reason: 'price stacked under the name');
    final luna = find.text('Luna').last;
    expect(tester.getRect(find.text(r'$1')).top, greaterThanOrEqualTo(tester.getRect(luna).bottom - 0.5), reason: 'the whole menu stacks, so prices line up');
  });

  testWidgets('#8 at normal text the price stays on the right of the name', (tester) async {
    await _pump(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: RichSelect<int>(
          title: 'Chat model',
          items: const [RichSelectItem(value: 0, label: 'A very long model name here', sub: 'Fast', meta: r'$1 / $5')],
          value: 0,
          onChanged: (_) {},
        ),
      ),
      width: 412,
      scale: 1.0,
    );
    await tester.tap(find.byType(RichSelect<int>));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final name = tester.getRect(find.text('A very long model name here').last);
    final price = tester.getRect(find.text(r'$1 / $5'));
    expect(price.left, greaterThan(name.right), reason: 'price right, name ellipsizes');
  });

  testWidgets('#13 "Ask holo" row: only the query ellipsizes', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(() => tester.runAsync(db.close));
    const q = 'what did we decide about the quarterly budget';
    await _pump(
      tester,
      HomeSearchBody(
        query: q,
        recordings: const [],
        onPickRecent: (_) {},
        onOpenRecording: (_) {},
        onOpenLine: (_, _, _) {},
        onAsk: (_, _) {},
        onAskAcross: (_, _) {},
      ),
      width: 412,
      scale: 1.3, // the square test glyphs make "Ask holo: " alone too wide at 320/2.0; the Inter render covers that
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(_cut(tester, find.text('Ask holo: ')), isFalse);
    expect(_cut(tester, find.text('“$q')), isTrue, reason: 'the long query is the part that gives way');
    expect(tester.getRect(find.text('”')).right, lessThanOrEqualTo(412 - 16), reason: 'closing quote still on screen');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1)); // drift's stream-cancel timers
  });

  testWidgets('#16 overlay action labels wrap to 2 lines instead of "Copy full tr…"', (tester) async {
    await _pump(
      tester,
      OverlayActionRow(
        action: const OverlayAction(label: 'Copy full transcript', sub: 'With speaker names', icon: HoloIcons.copy),
        onTap: () {},
      ),
      width: 360,
      scale: 1.3,
    );
    expect(_cut(tester, find.text('Copy full transcript')), isFalse);
    expect(_cut(tester, find.text('With speaker names')), isFalse);
  });

  testWidgets('#16 at normal text the overlay rows stay one line (design .ovm-t nowrap)', (tester) async {
    await _pump(
      tester,
      OverlayActionRow(
        action: const OverlayAction(label: 'Share as text', sub: 'Transcript and summary. The audio stays on this phone'),
        onTap: () {},
      ),
      width: 412,
      scale: 1.0,
    );
    expect(tester.widget<Text>(find.text('Transcript and summary. The audio stays on this phone')).maxLines, 1);
  });
}
