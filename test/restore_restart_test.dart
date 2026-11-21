// After a restore the dialog offers "Restart holo": it asks MainActivity
// `restartApp` (a fresh process loads the restored database) and only closes
// holo (SystemNavigator.pop) when that is refused or missing.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/backup/providers/backup_provider.dart';
import 'package:holo/features/backup/widgets/backup_progress_dialog.dart';
import 'package:holo/features/settings/widgets/settings_kit.dart';

const _done = BackupState(progress: 1, label: 'Restore complete', requiresRestart: true);
const _hotkey = MethodChannel('holo/hotkey');

Widget _app({BackupState state = _done}) => MaterialApp(
      theme: AppTheme.fromMode(HoloThemeId.light),
      home: Scaffold(body: BackupProgressDialog(state: state, restoring: true)),
    );

void main() {
  late List<String> hotkeyCalls;
  late int pops;

  void mock({required Object? restartAnswer}) {
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(_hotkey, (call) async {
      hotkeyCalls.add(call.method);
      if (restartAnswer is Exception) throw restartAnswer;
      return restartAnswer;
    });
    m.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.pop') pops++;
      return null;
    });
  }

  setUp(() {
    hotkeyCalls = [];
    pops = 0;
  });

  tearDown(() {
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(_hotkey, null);
    m.setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets('Restore complete: exact text, one Restart holo button', (tester) async {
    await tester.pumpWidget(_app());
    expect(find.text('Restore complete'), findsOneWidget);
    expect(find.text('holo restarts to load your backup.'), findsOneWidget);
    expect(tester.widgetList<HoloButton>(find.byType(HoloButton)).map((b) => b.label).toList(), ['Restart holo']);
    expect(find.text('Close holo'), findsNothing);
    expect(find.textContaining('Voice profiles'), findsNothing);
  });

  testWidgets('voice profiles kept: Restore complete says so, Restart holo as before', (tester) async {
    await tester.pumpWidget(_app(
      state: const BackupState(progress: 1, label: 'Restore complete', requiresRestart: true, voicesNotRestored: true),
    ));
    expect(find.text('Restore complete'), findsOneWidget);
    expect(find.text('holo restarts to load your backup.'), findsOneWidget);
    expect(find.text('Voice profiles weren’t restored: the backup’s voice file couldn’t be read.'), findsOneWidget);
    expect(tester.widgetList<HoloButton>(find.byType(HoloButton)).map((b) => b.label).toList(), ['Restart holo']);
  });

  testWidgets('Restart holo asks Android to restart and does not close holo itself', (tester) async {
    mock(restartAnswer: true);
    await tester.pumpWidget(_app());
    await tester.tap(find.text('Restart holo'));
    await tester.pump();
    expect(hotkeyCalls, ['restartApp']);
    expect(pops, 0);
  });

  testWidgets('refused (recording) or failed restart: holo closes as before', (tester) async {
    mock(restartAnswer: false);
    await tester.pumpWidget(_app());
    await tester.tap(find.text('Restart holo'));
    await tester.pump();
    expect(hotkeyCalls, ['restartApp']);
    expect(pops, 1);

    mock(restartAnswer: PlatformException(code: 'X'));
    await tester.tap(find.text('Restart holo'));
    await tester.pump();
    expect(pops, 2);
  });

  testWidgets('Back cannot close Restore complete (holo must restart on the restored data)', (tester) async {
    await tester.pumpWidget(_app());
    final scope = tester.widget<PopScope>(find.byType(PopScope));
    expect(scope.canPop, isFalse);
  });
}
