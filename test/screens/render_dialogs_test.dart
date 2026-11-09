// C2 — confirm dialogs (delete an empty folder, discard a recording).
@Tags(['screens'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/router/holo_routes.dart';

import 'harness.dart';

void main() {
  forBothThemes('dialog-confirm-delete-folder', (tester, theme, s) async {
    final h = await ScreenHarness.pump(
      tester,
      theme: theme,
      route: HoloRoutes.library,
      extraFolders: const ['Interviews 2025'],
    );
    await h.tapLabel('Edit folders');
    await h.tapLabel('Delete Interviews 2025');
    await h.shot('dialog-confirm-delete-folder-$s');
  });

  forBothThemes('dialog-confirm-discard', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme);
    await h.tapLabel('Record', settleMs: 1500);
    await h.settle(2000);
    await h.tapLabel('Discard recording');
    await h.shot('dialog-confirm-discard-$s');
  });
}
