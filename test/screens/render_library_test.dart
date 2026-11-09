// S1 — Library page render shots.
@Tags(['screens'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/router/holo_routes.dart';

import 'harness.dart';

void main() {
  forBothThemes('library-page', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, route: HoloRoutes.library);
    await h.shot('library-page-$s');
    // The Tags row sits below the first screen: scroll it in before tapping.
    await h.jumpScroll(100000);
    await h.tap(find.bySemanticsLabel(RegExp(r'^\d+ tags')));
    await h.jumpScroll(100000);
    await h.shot('library-tags-open-$s');
  });

  forBothThemes('library-edit', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, route: HoloRoutes.library);
    await h.tapLabel('Edit folders');
    await h.shot('library-edit-$s');
    await h.tapLabel('Delete Work');
    await h.shot('library-folder-delete-$s');
  });

  forBothThemes('library-folders-many', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, scenario: 'folders', theme: theme, route: HoloRoutes.library);
    await h.shot('library-folders-many-$s');
    await h.tap(find.bySemanticsLabel(RegExp(r'^See all \d+ folders')));
    await h.shot('library-see-all-$s');
    await h.tapLabel('Edit folders');
    await h.shot('library-see-all-edit-$s');
  });
}
