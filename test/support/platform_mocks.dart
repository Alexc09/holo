// Test kit: stand-ins for the platform plugins a test run has no phone for
// (preferences, secure storage, path_provider, just_audio, the foreground
// service, permissions, package info, holo's own hotkey channel).
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/features/recording/services/recording_notification.dart';

TestDefaultBinaryMessenger get _messenger => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

/// Fresh settings ([prefs]), stored API keys ([keys]) and key-health cache
/// (KeyHealth caches what it read from the settings, so it is reset with them).
void mockStorage({Map<String, Object> prefs = const {}, Map<String, String> keys = const {}}) {
  SharedPreferences.setMockInitialValues(prefs);
  FlutterSecureStorage.setMockInitialValues(keys);
  KeyHealth.resetForTest();
}

/// A fresh temp folder (`root`) with `docs/` and `cache/` inside, which
/// path_provider hands out as the app's documents and temporary directories
/// (any other directory: none). Delete `root` after the test.
Future<(Directory root, Directory docs, Directory cache)> mockAppDirs(String prefix) async {
  final root = await Directory.systemTemp.createTemp(prefix);
  final docs = await Directory(p.join(root.path, 'docs')).create();
  final cache = await Directory(p.join(root.path, 'cache')).create();
  _messenger.setMockMethodCallHandler(
    const MethodChannel('plugins.flutter.io/path_provider'),
    (call) async => switch (call.method) {
      'getApplicationDocumentsDirectory' => docs.path,
      'getTemporaryDirectory' => cache.path,
      _ => null,
    },
  );
  return (root, docs, cache);
}

const justAudioChannel = MethodChannel('com.ryanheise.just_audio.methods');

/// just_audio: an inert player (no file is ever decoded) whose every load
/// reports [duration].
void mockJustAudio({Duration duration = Duration.zero}) {
  _messenger.setMockMethodCallHandler(justAudioChannel, (call) async {
    if (call.method == 'init') {
      final id = (call.arguments as Map)['id'] as String;
      _messenger.setMockMethodCallHandler(MethodChannel('com.ryanheise.just_audio.methods.$id'), (c) async {
        if (c.method == 'load') return {'duration': duration.inMicroseconds};
        return <String, dynamic>{};
      });
      for (final ch in ['com.ryanheise.just_audio.events.$id', 'com.ryanheise.just_audio.data.$id']) {
        _messenger.setMockStreamHandler(EventChannel(ch), MockStreamHandler.inline(onListen: (_, _) {}));
      }
    }
    // init / disposePlayer / disposeAllPlayers all expect a map back.
    return <String, dynamic>{};
  });
}

/// flutter_foreground_task without Android, set up the way the recorder
/// starts it. [running] is the service's state; [onStart] runs on each
/// start and may throw (a PlatformException there is what the plugin reports
/// when Android refuses startForeground).
class FakeForegroundTask {
  static const channel = MethodChannel('flutter_foreground_task/methods');

  bool running = false;
  final calls = <MethodCall>[];
  void Function()? onStart;

  void install() {
    FlutterForegroundTask.resetStatic();
    initRecordingForegroundTask();
    FlutterForegroundTask.skipServiceResponseCheck = true;
    _messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'isRunningService':
          return running;
        case 'checkNotificationPermission':
          return NotificationPermission.granted.index;
        case 'startService':
          onStart?.call();
          running = true;
        case 'stopService':
          running = false;
      }
      return null;
    });
  }

  void uninstall() => _messenger.setMockMethodCallHandler(channel, null);
}

/// The plugins the whole app touches while it runs: permission_handler
/// (everything granted), package_info_plus, just_audio (inert) and holo's own
/// hotkey channel (free space).
void installChannelMocks() {
  // permission_handler: everything granted.
  _messenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'), (call) async {
    switch (call.method) {
      case 'checkPermissionStatus':
        return 1;
      case 'requestPermissions':
        final list = (call.arguments as List).cast<int>();
        return {for (final p in list) p: 1};
      case 'shouldShowRequestPermissionRationale':
        return false;
      case 'openAppSettings':
        return true;
    }
    return null;
  });

  // package_info_plus
  PackageInfo.setMockInitialValues(
    appName: 'holo',
    packageName: 'com.holo.assistant',
    version: '2.0.0',
    buildNumber: '41',
    buildSignature: '',
    installerStore: null,
  );

  mockJustAudio();

  // holo/hotkey (free space): the app's own channel; the fake answers the
  // storage query the same way Android would.
  _messenger.setMockMethodCallHandler(const MethodChannel('holo/hotkey'), (call) async {
    if (call.method == 'getFreeSpace') return {'free': 38400000000, 'total': 128000000000};
    return null;
  });
}
