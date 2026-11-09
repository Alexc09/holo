import 'package:flutter/services.dart';

/// Bridge for the home-screen widgets: they launch MainActivity with a toggle
/// intent, which is relayed here. The channel and method names are the native
/// side's wire contract and are kept as-is.
class WidgetToggleService {
  static const _channel = MethodChannel('vesper/hotkey');

  void Function(String recordingId)? _onOpenRecording;

  void registerToggleHandler(VoidCallback onToggle) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onHotkeyToggle') {
        onToggle();
      } else if (call.method == 'onOpenRecording') {
        final id = call.arguments as String?;
        if (id != null) _onOpenRecording?.call(id);
      }
      return null;
    });
    _channel.invokeMethod('dartReady', null);
  }

  void registerOpenRecordingHandler(void Function(String recordingId) handler) {
    _onOpenRecording = handler;
  }

  Future<void> moveToBackground() async {
    await _channel.invokeMethod('moveToBackground');
  }
}
