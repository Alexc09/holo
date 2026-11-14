// QA-113 r3 #4: Help › Models and costs snapped back to the top while its
// demo looped. The demo's model menu centred its selected row with
// Scrollable.ensureVisible, which scrolls every ancestor, the Help page too.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/tutorial/demos/price_demo.dart';

void main() {
  testWidgets('the Help page stays where the reader scrolled it across a whole demo loop', (tester) async {
    tester.view.physicalSize = const Size(384 * 3, 800 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final page = ScrollController();
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: Scaffold(
          body: ListView(
            controller: page,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            children: const [
              SizedBox(height: 600, child: Text('Help text above the demo')),
              SizedBox(width: 344, child: PriceDemo()),
              SizedBox(height: 900, child: Text('Help text below the demo')),
            ],
          ),
        ),
      ),
    ));
    await tester.pump();
    page.jumpTo(420);
    await tester.pump();
    // 11 s loop: the menu opens at ~1 s and closes at ~4.8 s; go round twice.
    for (var t = 0; t < 230; t++) {
      await tester.pump(const Duration(milliseconds: 100));
      expect(page.offset, 420, reason: 'page moved at ${t * 100} ms');
    }
    await tester.pumpWidget(const SizedBox());
  });
}
