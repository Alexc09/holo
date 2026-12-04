import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/app_text.dart';
import 'package:holo/core/services/share_sheet.dart';
import 'package:holo/core/widgets/glass_toasts.dart';

// iOS refuses to open the share sheet without a non-empty anchor rectangle
// on screen (share_plus: "sharePositionOrigin: argument must be set").
void main() {
  Future<BuildContext> pumpButton(WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late BuildContext button;
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 40, top: 100),
              child: Builder(builder: (c) {
                button = c;
                return const SizedBox(width: 120, height: 48);
              }),
            ),
          ),
        ),
      ),
    ));
    return button;
  }

  testWidgets('a laid-out button gives its own on-screen box', (tester) async {
    final button = await pumpButton(tester);
    expect(shareOrigin(button), const Rect.fromLTWH(40, 100, 120, 48));
  });

  testWidgets('a widget that is gone gives a small box at the screen centre', (tester) async {
    final button = await pumpButton(tester);
    await tester.pumpWidget(const SizedBox());
    final origin = shareOrigin(button);
    expect(origin.isEmpty, isFalse);
    expect(origin.center, const Offset(200, 400));
    expect(shareOrigin(null).center, const Offset(200, 400));
  });

  testWidgets('a failed share shows an error toast, never silent', (tester) async {
    final button = await pumpButton(tester);
    final toasts = GlassToasts.of(button);
    Rect? seen;
    final result = await openShareSheet<Object>(button, (origin) async {
      seen = origin;
      throw PlatformException(code: 'error', message: 'no share sheet');
    });
    expect(result, isNull);
    expect(seen, const Rect.fromLTWH(40, 100, 120, 48));
    expect(toasts.toasts.map((t) => (t.message, t.sub, t.kind)), [(AppText.shareFailed, 'no share sheet', ToastKind.error)]);
  });
}
