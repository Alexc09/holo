import 'package:flutter/services.dart';

import '../../../core/services/document_picker.dart';

/// Bridge for the home-screen widgets: they launch MainActivity with a toggle
/// intent, which is relayed here. The channel and method names are the native
/// side's wire contract and are kept as-is.
class WidgetToggleService {
  static const _channel = MethodChannel('holo/hotkey');

  void Function(String recordingId)? _onOpenRecording;
  VoidCallback? _onOpenAsk;

  void registerToggleHandler(VoidCallback onToggle) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onHotkeyToggle') {
        onToggle();
      } else if (call.method == 'onOpenRecording') {
        final id = call.arguments as String?;
        if (id != null) _onOpenRecording?.call(id);
      } else if (call.method == 'onOpenAsk') {
        _onOpenAsk?.call();
      } else {
        DocumentPicker.handleNativeCall(call); // a picked file's copy
      }
      return null;
    });
    _channel.invokeMethod('dartReady', null);
  }

  void registerOpenRecordingHandler(void Function(String recordingId) handler) {
    _onOpenRecording = handler;
  }

  /// A tap on the notification while Ask across recordings answers.
  void registerOpenAskHandler(VoidCallback handler) {
    _onOpenAsk = handler;
  }

  Future<void> moveToBackground() async {
    await _channel.invokeMethod('moveToBackground');
  }

  /// Ends a widget toggle. MainActivity keeps holo in front until this
  /// arrives (or, after ~3 s, only if the foreground service is running):
  /// [hide] sends it to the background, false leaves it visible.
  Future<void> toggleDone({required bool hide}) async {
    await _channel.invokeMethod('toggleDone', hide);
  }

  /// Widget tap with nothing recording: runs [start] while holo is still in
  /// front (Android only allows the microphone service from the foreground),
  /// then hides holo only if the recording started.
  Future<bool> startThenHide(Future<bool> Function() start) async {
    var started = false;
    try {
      started = await start();
    } finally {
      await toggleDone(hide: started);
    }
    return started;
  }
}
