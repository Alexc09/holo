// QA1 B2 (2026-11-21): after Save in the trimmer (or Add a clip › Import) the
// person page was left scrolled ~300 dp past its content: header and 30 s card
// off screen, blank below, until the first touch. The tray closes and a toast
// shows at once; the page must end up where it was.
// QA2 B2' (2026-11-21): with 3 clips the page is just tall enough for its last
// row to sit under the toast; the page still slid ~145 px down (header under
// the app bar) for as long as the toast showed.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/core/widgets/morphing_tray.dart';
import 'package:holo/core/widgets/toast_host.dart';
import 'package:holo/features/voices/models/voice_models.dart';
import 'package:holo/features/voices/providers/voice_providers.dart';
import 'package:holo/features/voices/screens/voice_profile_screen.dart';

ProfileClip _clip(String id, int ms) => ProfileClip(
  id: id,
  profileId: 'vp-eric',
  fileName: 'vp-eric/$id.m4a',
  durationMs: ms,
  source: VoiceClipSource.file,
  sourceTitle: '$id.m4a',
  orderIndex: 0,
  createdAt: DateTime(2026, 11, 20),
);

VoicePerson _eric(int clips) => VoicePerson(
  profile: VoiceProfile(id: 'vp-eric', name: 'Eric', colorIndex: 2, sortOrder: 0, createdAt: DateTime(2026, 11, 20)),
  clips: [_clip('c1', 8500), _clip('c2', 4100), _clip('c3', 9500)].take(clips).toList(),
);

void main() {
  for (final clips in [2, 3]) {
    testWidgets('closing a tray with a toast leaves the $clips-clip person page at the top', (tester) async {
      await _trimAndSave(tester, _eric(clips));
    });
  }
}

Future<void> _trimAndSave(WidgetTester tester, VoicePerson eric) async {
  {
    tester.view.physicalSize = const Size(412, 892) * 2.625;
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    final toasts = GlassToasts();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [voicePersonProvider.overrideWith((ref, id) => Stream.value(eric))],
        child: MaterialApp(
          theme: AppTheme.fromMode(HoloThemeId.light),
          builder: (context, child) => ToastHost(controller: toasts, child: child!),
          home: const VoiceProfileScreen(profileId: 'vp-eric'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final list = find.byType(Scrollable).first;
    double offset() => tester.state<ScrollableState>(list).position.pixels;
    expect(offset(), 0);

    // A tall tray (like the trimmer), opened from Trim clip 2.
    final ctx = tester.element(find.text('Delete this person'));
    MorphingTray.show<void>(
      ctx,
      step: TrayStep(
        title: 'Trim',
        builder: (c) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 420),
            TextButton(
              onPressed: () {
                MorphingTray.of(c).close();
                toasts.undo(
                  'Clip trimmed to 4.1 s',
                  () {},
                  kind: ToastKind.success,
                  sub: 'Eric · 2 clips · 13 s of 30 s',
                );
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.tap(find.text('Save'));
    final seen = <double>[];
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      seen.add(offset());
    }
    expect(find.text('Clip trimmed to 4.1 s'), findsOneWidget);
    expect(offset(), 0, reason: 'offsets seen: ${seen.map((v) => v.round()).toSet()}');
    expect(seen.reduce((a, b) => a > b ? a : b), lessThan(1), reason: 'the page never moves');
    await tester.pump(const Duration(seconds: 10));
  }
}
