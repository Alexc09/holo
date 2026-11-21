import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/database/app_database.dart';
import '../../home/providers/recordings_provider.dart';

/// One recording's tags, live. Dropped when its page (or tray) closes.
final tagsForRecordingProvider = StreamProvider.autoDispose.family<List<RecordingTag>, String>((ref, recordingId) {
  final db = ref.watch(databaseProvider);
  return db.watchTagsForRecording(recordingId);
});

/// recordingId → its tags, every recording in one live query (search and
/// the Home tag filter). A recording with no tags is missing.
final tagsByRecordingProvider = StreamProvider<Map<String, List<String>>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.watchTagsByRecording();
});

final allDistinctTagsProvider = StreamProvider<List<String>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.watchAllDistinctTags();
});

final selectedTagFilterProvider = StateProvider<String?>((ref) => null);
