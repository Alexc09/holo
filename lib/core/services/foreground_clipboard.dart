// Keeps holo from reading the clipboard while it isn't the app in front.
//
// Flutter's text fields check "is there text to paste?" on their own: every
// TextField and SelectableText (each transcript line) asks
// `Clipboard.hasStrings` when it is built, when it is rebuilt, and when the
// app comes back. Frames still run while holo shows without focus (inactive:
// the notification shade pulled down over the recorder, the share sheet or
// a permission prompt in front, split screen), so a field built or rebuilt
// then reads the clipboard, which Android refuses and logs ("Denying
// clipboard access to com.holo.assistant, application is not in focus").
//
// [ForegroundClipboard] answers those checks itself while holo isn't in
// front: nothing to paste. The fields check again when holo comes back
// (`ClipboardStatusNotifier` updates on resume), so Paste works as before.

import 'dart:ui' as ui show PlatformMessageResponseCallback;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Wraps the app's [BinaryMessenger]: `Clipboard.hasStrings` and
/// `Clipboard.getData` reach the phone only while [inFront] is true;
/// otherwise they answer "nothing to paste" at once. Every other message
/// passes through unchanged.
class ForegroundClipboard implements BinaryMessenger {
  ForegroundClipboard(this._inner, {required this.inFront});

  final BinaryMessenger _inner;
  final bool Function() inFront;

  static const _reads = {'Clipboard.hasStrings', 'Clipboard.getData'};

  @override
  Future<ByteData?>? send(String channel, ByteData? message) {
    if (channel == SystemChannels.platform.name && message != null && !inFront()) {
      final MethodCall call;
      try {
        call = SystemChannels.platform.codec.decodeMethodCall(message);
      } on Object {
        return _inner.send(channel, message);
      }
      if (_reads.contains(call.method)) {
        final answer = call.method == 'Clipboard.hasStrings' ? const {'value': false} : null;
        return Future.value(SystemChannels.platform.codec.encodeSuccessEnvelope(answer));
      }
    }
    return _inner.send(channel, message);
  }

  @override
  void setMessageHandler(String channel, MessageHandler? handler) => _inner.setMessageHandler(channel, handler);

  @override
  // ignore: deprecated_member_use
  Future<void> handlePlatformMessage(String channel, ByteData? data, ui.PlatformMessageResponseCallback? callback) =>
      // ignore: deprecated_member_use
      _inner.handlePlatformMessage(channel, data, callback);
}

/// holo's binding: Flutter's own, with [ForegroundClipboard] around the
/// messenger. "In front" is the resumed state, which Android reports only
/// while holo's window has focus.
class HoloBinding extends WidgetsFlutterBinding {
  HoloBinding._();

  /// Call first in `main()`, in place of `WidgetsFlutterBinding.ensureInitialized()`.
  static WidgetsBinding ensureInitialized() {
    HoloBinding._();
    return WidgetsBinding.instance;
  }

  @override
  BinaryMessenger createBinaryMessenger() => ForegroundClipboard(
        super.createBinaryMessenger(),
        inFront: () => lifecycleState == AppLifecycleState.resumed,
      );
}
