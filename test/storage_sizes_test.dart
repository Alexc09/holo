// QA 2026-12-14: Settings › Storage & backup said "audio 1 MB · transcripts
// and summaries 1 MB" under "1 MB used": each small part was rounded up to
// 1 MB, so the parts added up to more than the total.
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/settings/screens/storage_page.dart';

void main() {
  test('parts under a megabyte say so, and never add up to more than the total', () {
    const kb = 1000;
    const stats = StorageStats(recordingCount: 2, audioBytes: 300 * kb, databaseBytes: 900 * kb);
    expect(storageBytes(stats.totalBytes), '1 MB');
    expect(storageHelper(stats, null),
        '2 recordings · audio under 1 MB · transcripts and summaries under 1 MB');
  });

  test('the AI models on the phone are counted too, and only named when there are any', () {
    const stats = StorageStats(recordingCount: 1, audioBytes: 40 * 1000 * 1000, databaseBytes: 2 * 1000 * 1000);
    expect(storageHelper(stats, null, modelBytes: 2070 * 1000 * 1000).replaceAll('\u00A0', ' '),
        '1 recording · audio 40 MB · transcripts and summaries 2 MB · AI models 2.07 GB');
    expect(storageHelper(stats, null), isNot(contains('AI models')));
  });

  test('nothing is 0 MB; a megabyte and more is rounded as before', () {
    expect(storageBytes(0), '0 MB');
    expect(storageBytes(1), 'under 1 MB');
    expect(storageBytes(5 * 1000 * 1000 + 1), '5 MB');
  });
}
