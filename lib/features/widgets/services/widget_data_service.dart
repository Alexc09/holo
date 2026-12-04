import 'dart:convert';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:home_widget/home_widget.dart';
import '../../../core/database/app_database.dart';
import '../../home/providers/recordings_provider.dart';

class WidgetDataService {
  final AppDatabase _db;

  WidgetDataService(this._db);

  /// iPhone: the App Group holo shares with its widgets (ios/HoloWidgets;
  /// both targets' entitlements). main.dart's setAppGroupId is Android's
  /// prefs name, so the iPhone sets its group before the first save.
  static const iosAppGroup = 'group.com.holo.assistant';

  /// iPhone: the widgets' WidgetKit kinds (ios/HoloWidgets/HoloWidgets.swift).
  static const iosRecordWidget = 'HoloRecordWidget';
  static const iosRecentWidget = 'HoloRecentRecordingsWidget';

  static Future<void>? _iosGroup;

  /// A failed widget update must never stop a recording (it did once on
  /// iOS, when updateWidget threw); Android is unchanged.
  static Future<void> _ios(Future<void> Function() sync) async {
    try {
      await (_iosGroup ??= HomeWidget.setAppGroupId(iosAppGroup).then((_) {}));
      await sync();
    } catch (e) {
      _iosGroup = null;
      debugPrint('Widgets: $e');
    }
  }

  Future<void> syncRecordingState(bool isRecording) async {
    if (Platform.isIOS) {
      return _ios(() async {
        await HomeWidget.saveWidgetData('widget_is_recording', isRecording);
        await HomeWidget.updateWidget(iOSName: iosRecordWidget);
        await HomeWidget.updateWidget(iOSName: iosRecentWidget);
      });
    }
    await HomeWidget.saveWidgetData('widget_is_recording', isRecording);
    await HomeWidget.updateWidget(
      androidName: 'RecordWidgetProvider',
    );
    await HomeWidget.updateWidget(
      androidName: 'RecentRecordingsWidgetProvider',
    );
  }

  Future<void> syncRecentRecordings() async {
    if (Platform.isIOS) return _ios(_syncRecentRecordings);
    return _syncRecentRecordings();
  }

  Future<void> _syncRecentRecordings() async {
    final recent = await _db.getRecentRecordings(5);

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
      iOSName: iosRecentWidget,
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
