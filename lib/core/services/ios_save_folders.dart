import 'package:flutter/services.dart';

/// iPhone only: a folder picked in Files for Save to phone. iOS lets holo
/// write there only while the folder is open (a security-scoped bookmark
/// kept by AppDelegate.swift, per folder path), so a remembered folder
/// stays usable after a restart. Android writes to the path directly.
abstract class IosSaveFolders {
  /// The Files folder picker. The picked folder's path and the name Files
  /// shows for it ("On My iPhone"), or null when the user backs out.
  Future<({String path, String name})?> pick();

  /// Opens a picked folder for writing. Its current path (it may have
  /// moved), or null when it is gone or holo lost access.
  Future<String?> open(String dir);

  /// Ends the access [open] started.
  Future<void> close(String dir);
}

class MethodChannelIosSaveFolders implements IosSaveFolders {
  // Same channel AppDelegate.swift already serves.
  static const _channel = MethodChannel('holo/hotkey');

  @override
  Future<({String path, String name})?> pick() async {
    final r = await _channel.invokeMapMethod<String, String>('pickSaveFolder');
    return r == null ? null : (path: r['path']!, name: r['name']!);
  }

  @override
  Future<String?> open(String dir) => _channel.invokeMethod<String>('openSaveFolder', {'path': dir});

  @override
  Future<void> close(String dir) => _channel.invokeMethod<void>('closeSaveFolder', {'path': dir});
}
