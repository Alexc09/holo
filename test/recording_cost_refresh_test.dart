import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/transcription/providers/recording_page_providers.dart';

/// QA 1.1.2: a recording whose transcription finished while its page was
/// closed showed "$0.00 spent" on reopen. The cached cost is now dropped when
/// the page stops watching it.
void main() {
  test('a cost logged while the page was closed shows when it reopens', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);
    addTearDown(() async {
      container.dispose();
      await db.close();
    });

    // Page open: nothing spent yet.
    final open = container.listen(recordingCostProvider('r1'), (_, _) {});
    expect((await container.read(recordingCostProvider('r1').future)).total, 0);

    // Page closed, then the transcription finishes and logs its cost.
    open.close();
    await Future<void>.delayed(Duration.zero);
    await db.insertUsageLog(UsageLogsCompanion.insert(
      operationType: 'transcription',
      model: 'm',
      provider: 'gemini',
      costUsd: 0.12,
      recordingId: const Value('r1'),
    ));

    // Page reopened.
    container.listen(recordingCostProvider('r1'), (_, _) {});
    expect((await container.read(recordingCostProvider('r1').future)).total, closeTo(0.12, 1e-9));
  });
}
