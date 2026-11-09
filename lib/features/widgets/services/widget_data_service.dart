import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:home_widget/home_widget.dart';
import '../../../core/database/app_database.dart';
import '../../home/providers/recordings_provider.dart';

class WidgetDataService {
  final AppDatabase _db;

  WidgetDataService(this._db);

  Future<void> syncRecordingState(bool isRecording) async {
    await HomeWidget.saveWidgetData('widget_is_recording', isRecording);
    await HomeWidget.updateWidget(
      androidName: 'RecordWidgetProvider',
    );
    await HomeWidget.updateWidget(
      androidName: 'RecentRecordingsWidgetProvider',
    );
  }

  Future<void> syncRecentRecordings() async {
    final recordings = await _db.getAllRecordings();
    final recent = recordings.take(5).toList();

    final jsonList = recent.map((r) => <String, dynamic>{
      'id': r.id,
      'title': r.title,
      'durationMs': r.durationMs,
      'createdAt': r.createdAt.toIso8601String(),
    }).toList();

    await HomeWidget.saveWidgetData(
      'widget_recent_recordings',
      jsonEncode(jsonList),
    );
    await HomeWidget.updateWidget(
      androidName: 'RecentRecordingsWidgetProvider',
    );
  }

  Future<void> syncAll(bool isRecording) async {
    await syncRecordingState(isRecording);
    await syncRecentRecordings();
  }
}

final widgetDataServiceProvider = Provider<WidgetDataService>((ref) {
  final db = ref.read(databaseProvider);
  return WidgetDataService(db);
});
