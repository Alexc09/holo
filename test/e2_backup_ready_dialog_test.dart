// E2: the finished-backup dialog has exactly Share and Save to phone (no
// "Done", no "Discard"), the real file name and size, a "Saving backup…"
// state with bytes, and Back / the scrim close it once it is ready but never
// while a backup is being made or saved.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/backup/providers/backup_provider.dart';
import 'package:holo/features/backup/widgets/backup_progress_dialog.dart';
import 'package:holo/features/settings/widgets/holo_dialog.dart';
import 'package:holo/features/settings/widgets/settings_kit.dart';

const _ready = BackupState(
  progress: 1,
  label: 'Export complete',
  resultPath: '/data/user/0/com.holo.assistant/cache/holo_backup_20261110.zip',
  resultBytes: 439085486,
);

Widget _app(Widget child) => MaterialApp(theme: AppTheme.fromMode(HoloThemeId.light), home: Scaffold(body: child));

/// Opens the dialog the way the Storage page does (a dismissible route).
Future<void> _open(WidgetTester tester, BackupState state) async {
  late BuildContext ctx;
  await tester.pumpWidget(_app(Builder(builder: (c) {
    ctx = c;
    return const SizedBox.expand();
  })));
  showHoloDialog<void>(ctx, builder: (_) => BackupProgressDialog(state: state, restoring: false, onCancel: () {}));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Backup ready: exact text, exactly Share and Save to phone', (tester) async {
    var shared = 0, saved = 0;
    await tester.pumpWidget(_app(BackupProgressDialog(
      state: _ready,
      restoring: false,
      onShare: () => shared++,
      onSave: () => saved++,
    )));

    expect(find.text('Backup ready'), findsOneWidget);
    expect(find.text('Keep holo_backup_20261110.zip (419 MB) by saving or sharing it.'), findsOneWidget);
    expect(find.textContaining('temporary storage'), findsNothing);
    final labels = tester.widgetList<HoloButton>(find.byType(HoloButton)).map((b) => b.label).toList();
    expect(labels, ['Share', 'Save to phone']);
    expect(find.text('Done'), findsNothing);
    expect(find.text('Discard'), findsNothing);

    await tester.tap(find.text('Share'));
    await tester.tap(find.text('Save to phone'));
    expect((shared, saved), (1, 1));
  });

  testWidgets('Settings file ready: same panel, exactly Share and Save to phone, no size', (tester) async {
    await tester.pumpWidget(_app(const BackupProgressDialog(
      state: BackupState(
        resultPath: '/data/user/0/com.holo.assistant/cache/holo_settings_20261110.json',
        resultBytes: 1357,
        settingsOnly: true,
      ),
      restoring: false,
    )));
    expect(find.text('Settings file ready'), findsOneWidget);
    expect(find.text('Keep holo_settings_20261110.json by saving or sharing it.'), findsOneWidget);
    expect(tester.widgetList<HoloButton>(find.byType(HoloButton)).map((b) => b.label), ['Share', 'Save to phone']);
    expect(find.text('Done'), findsNothing);
  });

  testWidgets('Back closes "Settings file ready"', (tester) async {
    await _open(tester, const BackupState(resultPath: '/c/holo_settings_20261110.json', resultBytes: 1357, settingsOnly: true));
    expect(find.text('Settings file ready'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Settings file ready'), findsNothing);
  });

  testWidgets('a failed settings save says why, buttons unchanged', (tester) async {
    const reason = 'That folder doesn’t allow holo to save files. Pick another folder, or use Share.';
    await tester.pumpWidget(_app(const BackupProgressDialog(
      state: BackupState(resultPath: '/c/holo_settings_20261110.json', settingsOnly: true, saveError: reason),
      restoring: false,
    )));
    expect(find.text(reason), findsOneWidget);
    expect(tester.widgetList<HoloButton>(find.byType(HoloButton)).map((b) => b.label), ['Share', 'Save to phone']);
  });

  testWidgets('a failed save says why on "Backup ready", buttons unchanged', (tester) async {
    const reason = 'That folder doesn’t allow holo to save files. Pick another folder, or use Share.';
    await tester.pumpWidget(_app(const BackupProgressDialog(
      state: BackupState(resultPath: '/cache/holo_backup_20261110.zip', resultBytes: 439085486, saveError: reason),
      restoring: false,
    )));
    expect(find.text('Backup ready'), findsOneWidget);
    expect(find.text(reason), findsOneWidget);
    expect(tester.widgetList<HoloButton>(find.byType(HoloButton)).map((b) => b.label), ['Share', 'Save to phone']);
  });

  testWidgets('Saving: "Saving backup…" with bytes copied and no Cancel', (tester) async {
    await tester.pumpWidget(_app(BackupProgressDialog(
      state: const BackupState(
        operation: BackupOperation.saving,
        progress: 0.5,
        label: 'Saved 209 MB of 419 MB',
        resultPath: '/cache/holo_backup_20261110.zip',
        resultBytes: 439085486,
      ),
      restoring: false,
      onCancel: () {},
    )));
    expect(find.text('Saving backup…'), findsOneWidget);
    expect(find.text('Copying holo_backup_20261110.zip to the folder you picked. Keep holo open.'), findsOneWidget);
    expect(find.text('Saved 209 MB of 419 MB'), findsOneWidget);
    expect(find.text('50%'), findsOneWidget);
    expect(find.text('Cancel'), findsNothing);
  });

  testWidgets('Back closes "Backup ready"', (tester) async {
    await _open(tester, _ready);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Backup ready'), findsNothing);
  });

  testWidgets('a tap on the scrim closes "Backup ready"', (tester) async {
    await _open(tester, _ready);
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(find.text('Backup ready'), findsNothing);
  });

  testWidgets('Back and the scrim do nothing while the backup is being made or saved', (tester) async {
    for (final op in [BackupOperation.exporting, BackupOperation.saving]) {
      await _open(tester, BackupState(operation: op, progress: 0.4, label: 'x', resultPath: '/c/holo_backup_1.zip'));
      final title = op == BackupOperation.saving ? 'Saving backup…' : 'Creating backup…';
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget, reason: '$op');
    }
  });
}
