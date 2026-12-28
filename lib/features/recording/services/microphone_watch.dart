import 'dart:async';
import 'dart:io';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter/services.dart';

/// Tells while a recording runs when the phone stops giving it sound (a
/// call, another app that takes the microphone) and when the sound is back.
/// Another app that only plays sound is no interruption.
///
/// Android: MicrophoneWatch.kt. iPhone: iOS's audio interruptions. Anywhere
/// else, and when the phone can't tell: no news, the recording just runs.
class MicrophoneWatch {
  static const channel = MethodChannel('holo/microphone');

  /// True: the recording gets no sound from now on. False: it does again.
  void Function(bool lost)? onSoundLost;

  StreamSubscription<AudioInterruptionEvent>? _interruptions;

  /// Android has one watch for the whole app: only who started it stops it.
  bool _isOn = false;

  /// Before a recording's first recorder starts.
  Future<void> start() async {
    _isOn = true;
    if (Platform.isAndroid) {
      channel.setMethodCallHandler((call) async {
        if (call.method == 'soundLost') onSoundLost?.call(call.arguments == true);
      });
      await _tell('start');
    } else if (Platform.isIOS) {
      await _interruptions?.cancel();
      _interruptions = (await AudioSession.instance).interruptionEventStream.listen((e) => onSoundLost?.call(e.begin));
    }
  }

  /// Before the same recording's next recorder starts.
  Future<void> newRecorder() async {
    if (Platform.isAndroid) await _tell('newRecorder');
  }

  /// Before a recorder resumes after an interruption; throws when the phone
  /// refuses. Off screen, iOS gives the microphone back only to an app whose
  /// sound mixes with the others'. The next recording's start sets the
  /// plugin's own category again.
  Future<void> takeBack() async {
    if (!Platform.isIOS) return;
    final session = AVAudioSession();
    await session.setCategory(
      AVAudioSessionCategory.playAndRecord,
      // The last three are the plugin's own.
      AVAudioSessionCategoryOptions.mixWithOthers |
          AVAudioSessionCategoryOptions.defaultToSpeaker |
          AVAudioSessionCategoryOptions.allowBluetooth |
          AVAudioSessionCategoryOptions.allowBluetoothA2dp,
    );
    if (!await session.setActive(true)) throw StateError('iOS keeps the microphone');
  }

  Future<void> stop() async {
    if (!_isOn) return;
    _isOn = false;
    if (Platform.isAndroid) {
      await _tell('stop');
    } else {
      await _interruptions?.cancel();
      _interruptions = null;
    }
  }

  Future<void> _tell(String method) async {
    try {
      await channel.invokeMethod<void>(method);
    } on PlatformException catch (e) {
      // The recording matters more than knowing about an interruption.
      if (kDebugMode) debugPrint('[MicrophoneWatch] $method: $e');
    } on MissingPluginException {
      // No Android side (tests).
    }
  }
}
