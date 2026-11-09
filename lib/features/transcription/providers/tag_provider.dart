import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/database/app_database.dart';
import '../../home/providers/recordings_provider.dart';

final tagsForRecordingProvider = StreamProvider.family<List<RecordingTag>, String>((ref, recordingId) {
  final db = ref.watch(databaseProvider);
  return db.watchTagsForRecording(recordingId);
});

final allDistinctTagsProvider = StreamProvider<List<String>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.watchAllDistinctTags();
});

final selectedTagFilterProvider = StateProvider<String?>((ref) => null);
