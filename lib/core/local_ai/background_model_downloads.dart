// Phone AI model files fetched by iOS's background downloads (iPhone only;
// Android fetches with fetchUrl in local_model_store.dart). The native side
// (ios/Runner/ModelDownloads.swift) keeps each file's download going after
// holo leaves the screen or is closed, with the same `<file>.part` + Range
// resume and rename-at-full-size discipline as fetchUrl. After a restart a
// new [BackgroundModelDownloads.fetch] for the same file attaches to the
// download still running, or finds the file already in place.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../config/app_tuning.dart';
import 'local_model_store.dart' show LocalDownloadCancelled;

/// How often a running fetch asks its `cancelled` (a pause, a delete or
/// leaving Wi-Fi) while it waits on the native download.
const _defaultCancelPoll = Duration(milliseconds: 200);

class BackgroundModelDownloads {
  BackgroundModelDownloads({MethodChannel? channel, Duration? cancelPoll, int? offScreenRetries})
      : _channel = channel ?? const MethodChannel('holo/model_downloads'),
        _cancelPoll = cancelPoll ?? _defaultCancelPoll,
        _offScreenRetries = offScreenRetries ?? appTuning.phoneAi.downloads.quietRetries {
    _channel.setMethodCallHandler(_onCall);
  }

  /// The app's one instance (it owns the channel's handler).
  static final instance = BackgroundModelDownloads();

  final MethodChannel _channel;
  final Duration _cancelPoll;

  /// Quiet retries the native side makes on its own while holo is off screen
  /// (on screen the caller's retries decide).
  final int _offScreenRetries;
  final _waiting = <String, _Waiter>{};

  /// Same contract as fetchUrl: [out] appears only complete, [onBytes] gets
  /// the bytes done (the .part's included), [LocalDownloadCancelled] when
  /// [cancelled] says so (the partial download stays for a resume),
  /// [HttpException] / [SocketException] / [FileSystemException] for an HTTP
  /// error or wrong size, a broken connection, or a file problem.
  /// [allowCellular]: may use mobile data ("Use mobile data"); else Wi-Fi only.
  Future<void> fetch(String url, File out, int expectedBytes, void Function(int done) onBytes,
      {bool Function()? cancelled,
      required Duration idleTimeout,
      required String userAgent,
      required bool allowCellular}) async {
    if (cancelled?.call() ?? false) throw const LocalDownloadCancelled();
    final path = out.path;
    final waiter = _Waiter(onBytes);
    _waiting[path] = waiter;
    Timer? poll;
    try {
      final String? how;
      try {
        how = await _channel.invokeMethod<String>('start', {
          'url': url,
          'path': path,
          'expected': expectedBytes,
          'allowCellular': allowCellular,
          'userAgent': userAgent,
          'idleSeconds': idleTimeout.inSeconds,
          'retries': _offScreenRetries,
        });
      } on PlatformException catch (e) {
        throw HttpException(e.message ?? e.code);
      }
      if (how == 'done') {
        onBytes(expectedBytes);
        return;
      }
      poll = Timer.periodic(_cancelPoll, (_) {
        if (cancelled?.call() ?? false) waiter.fail(const LocalDownloadCancelled());
      });
      await waiter.done.future;
      onBytes(expectedBytes);
    } on LocalDownloadCancelled {
      // Stops the native download; its resume data is kept for the next start.
      await _channel.invokeMethod<void>('cancel', {'path': path});
      rethrow;
    } finally {
      poll?.cancel();
      if (identical(_waiting[path], waiter)) _waiting.remove(path);
    }
  }

  Future<void> _onCall(MethodCall call) async {
    final args = (call.arguments as Map?)?.cast<String, Object?>() ?? const {};
    final waiter = _waiting[args['path']];
    if (waiter == null) return;
    switch (call.method) {
      case 'progress':
        waiter.onBytes((args['done'] as num?)?.toInt() ?? 0);
      case 'finished':
        waiter.finish();
      case 'failed':
        waiter.fail(_failure(args));
    }
  }

  /// The exception fetchUrl would have thrown for the same failure.
  static Object _failure(Map<String, Object?> args) {
    final message = args['message'] as String? ?? 'download failed';
    return switch (args['kind']) {
      'http' || 'size' => HttpException(message),
      'noSpace' => FileSystemException(message, args['path'] as String?, const OSError('No space left on device', 28)),
      'file' => FileSystemException(message, args['path'] as String?),
      // The folder was deleted under the download: it was stopped.
      'gone' => const LocalDownloadCancelled(),
      _ => SocketException(message),
    };
  }
}

class _Waiter {
  _Waiter(this.onBytes);
  final void Function(int done) onBytes;
  final done = Completer<void>();

  void finish() {
    if (!done.isCompleted) done.complete();
  }

  void fail(Object error) {
    if (!done.isCompleted) done.completeError(error);
  }
}
