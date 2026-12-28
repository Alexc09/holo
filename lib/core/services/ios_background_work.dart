import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../config/app_tuning.dart';
import 'background_work_keeper.dart';

/// The iPhone's stand-in for Android's foreground service
/// ([BackgroundWorkKeeper.backend] on iOS): ios/Runner/BackgroundWork.swift.
///
/// A job started while holo is on screen runs inside one
/// BGContinuedProcessingTask, so iOS keeps it going after the user switches
/// apps or locks the phone and shows its progress with a stop button. Brief
/// work (an answer, [BackgroundWorkKeeper.hasOnlyBriefWork]) gets that task
/// only after [AppTuning.iosBriefWorkDelay], or as the user leaves holo. iOS's
/// stop (or iOS ending the task) calls [onSystemStop], the same path as the
/// notification's Stop on Android. For a job that starts while holo is off
/// screen, only a short UIApplication background task
/// covers it (about 30 seconds after leaving holo). A swipe from the app
/// switcher ends the task and the process; the jobs then come back as
/// "Stopped when the app closed" with Retry, as on Android after a kill.
class IosBackgroundWorkBackend implements ForegroundServiceBackend {
  IosBackgroundWorkBackend({MethodChannel? channel, VoidCallback? onSystemStop})
      : _channel = channel ?? const MethodChannel(channelName),
        _onSystemStop = onSystemStop ?? BackgroundWorkKeeper.handleSystemStop {
    _channel.setMethodCallHandler(_handle);
  }

  static const channelName = 'holo/background_work';

  final MethodChannel _channel;
  final VoidCallback _onSystemStop;

  Future<Object?> _handle(MethodCall call) async {
    if (call.method == 'stopRequested') _onSystemStop();
    return null;
  }

  @override
  Future<bool> get isRunning async => await _channel.invokeMethod<bool>('isRunning') ?? false;

  @override
  Future<bool> start({required String title, required String text, required String route}) async =>
      await _channel.invokeMethod<bool>('start', _args(title, text)) ?? false;

  @override
  Future<void> update({required String title, required String text, required String route}) =>
      _channel.invokeMethod<void>('update', _args(title, text));

  @override
  Future<void> stop() => _channel.invokeMethod<void>('stop');

  /// `delaySeconds`: how long the work may last before iOS shows it (0: at
  /// once).
  static Map<String, Object?> _args(String title, String text) => {
        'title': title,
        'subtitle': text,
        'progress': workProgressOf(text),
        'delaySeconds': BackgroundWorkKeeper.hasOnlyBriefWork ? appTuning.iosBriefWorkDelay.inSeconds : 0,
      };
}

/// How far along the job text says it is, 0 to 1, for iOS's progress bar;
/// null when it doesn't say (then iOS keeps the last value). Reads the
/// overall percent ("· 42%") first, then a count ("3/5 parts",
/// "part 2 of 4", "4 of 10"). Quoted recording titles are skipped, so
/// "“Call 3 of 4”" isn't read as progress.
@visibleForTesting
double? workProgressOf(String text) {
  final plain = text.replaceAll(RegExp(r'“[^”]*”'), '');
  final percent = RegExp(r'(\d{1,3})\s*%').firstMatch(plain);
  if (percent != null) return (int.parse(percent.group(1)!) / 100).clamp(0.0, 1.0);
  final count = RegExp(r'(\d+)\s*(?:/|of)\s*(\d+)').firstMatch(plain);
  if (count == null) return null;
  final total = int.parse(count.group(2)!);
  if (total <= 0) return null;
  return (int.parse(count.group(1)!) / total).clamp(0.0, 1.0);
}
