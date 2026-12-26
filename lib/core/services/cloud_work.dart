import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

import '../config/app_text.dart';
import 'background_work_keeper.dart';

/// Keeps holo running in the background while a cloud AI works for it.
/// Android freezes an app within seconds of leaving the screen, which cuts
/// the connection of an answer still being written. Two levels:
/// - [begin]: one job the user started (a question, a recording's tags),
///   named in the notification from before its first request until its result
///   is saved, so the service never drops between its requests;
/// - [request]: any single request (ProviderRegistry puts it around every
///   cloud text client). It shows only when no job does.
///
/// Android only: on iPhone each background task is a system banner, so
/// there these do nothing and only the jobs registered with
/// [BackgroundWorkKeeper] itself run on.
class CloudWork {
  CloudWork._(this._id);

  final String? _id;

  /// Whether cloud work is held on this platform; replaced in tests.
  static bool isHeld = Platform.isAndroid;

  static int _requestCount = 0;

  /// Registers job [id]; call [end] in a `finally`. The arguments are
  /// [BackgroundWorkKeeper.begin]'s.
  static CloudWork begin(String id, String text,
      {String? recordingId, String? route, VoidCallback? onStop, String? stopLabel}) {
    if (!isHeld) return CloudWork._(null);
    unawaited(BackgroundWorkKeeper.begin(id, text,
        recordingId: recordingId, route: route, onStop: onStop, stopLabel: stopLabel));
    return CloudWork._(id);
  }

  /// Registers one request and waits until the service runs (or Android
  /// refused it), so nothing is sent before.
  static Future<CloudWork> request() async {
    if (!isHeld) return CloudWork._(null);
    final id = 'request:${++_requestCount}';
    await BackgroundWorkKeeper.beginRequest(id, AppText.cloudRequestNotice);
    return CloudWork._(id);
  }

  void end() {
    final id = _id;
    if (id != null) unawaited(BackgroundWorkKeeper.end(id));
  }
}
