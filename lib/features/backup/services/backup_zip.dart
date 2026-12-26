// The zip work of a full backup and its restore, done in a background isolate
// so the UI keeps painting (E11): writing the zip reads every audio file and
// computes its CRC-32, and a restore copies (and inflates) every entry, which
// blocked the UI isolate for a few hundred ms per 100 MB.
//
// Each call is one step and runs after the previous one, in call order, so
// the zip is the same entry for entry as when it was written on the UI
// isolate. Only plain data goes over: file paths, entry names and bytes.
// Errors thrown in the isolate (a FileSystemException, say) are thrown again
// here as the same objects.

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive_io.dart';

import 'backup_errors.dart';

/// Writes a zip at a path, one entry per call, in a background isolate.
class BackupZipWriter {
  BackupZipWriter._(this._worker);

  final _ZipWorker _worker;

  /// Creates the zip file at [path] (written straight to disk entry by
  /// entry: building it in memory runs out of memory for a large backup).
  static Future<BackupZipWriter> create(String path) async {
    final worker = await _ZipWorker.spawn();
    try {
      await worker.call(['create', path]);
    } catch (_) {
      worker.stop();
      rethrow;
    }
    return BackupZipWriter._(worker);
  }

  /// Adds the file at [path] as [name], read from disk in chunks. [store]
  /// skips deflate: audio is already compressed, and deflating an entry holds
  /// its whole compressed copy in memory. A file that can't be opened throws
  /// [FileSystemException] before anything of it is written.
  Future<void> addFile(String path, String name, {bool store = false}) => _worker.call(['file', path, name, store]);

  /// Adds [bytes] as [name] (deflated).
  Future<void> addBytes(String name, List<int> bytes) =>
      _worker.call(['bytes', name, bytes is Uint8List ? bytes : Uint8List.fromList(bytes)]);

  /// Writes the zip's directory and closes the file.
  Future<void> close() async {
    try {
      await _worker.call(['close']);
    } finally {
      _worker.stop();
    }
  }

  /// Closes the file without finishing the zip (the caller deletes it).
  Future<void> abort() async {
    try {
      if (_worker.running) await _worker.call(['abort']);
    } finally {
      _worker.stop();
    }
  }
}

/// One entry of a zip opened by [BackupZipReader].
class BackupZipEntry {
  const BackupZipEntry._(this.name, this.isFile, this.size, this.crc32);

  final String name;
  final bool isFile;

  /// Uncompressed size, from the zip's directory.
  final int size;
  final int? crc32;
}

/// Reads a zip in a background isolate: its directory once, then entries
/// on request. Read from disk as needed, never the whole zip at once.
class BackupZipReader {
  BackupZipReader._(this._worker);

  final _ZipWorker _worker;

  /// Every entry, in the zip's order.
  List<BackupZipEntry> get files => _files;
  late final List<BackupZipEntry> _files;
  late final Map<String, BackupZipEntry> _byName = {for (final f in _files) f.name: f};

  bool _stoppable = true;

  /// Opens the zip and reads its directory. A file that isn't a zip opens
  /// with no entries. [cancelToken]: Cancel stops the reader at once, even in
  /// the middle of a read, and the waiting call throws
  /// [BackupCancelledException]; until [keepToEnd] is called.
  static Future<BackupZipReader> open(String zipFilePath, {BackupCancelToken? cancelToken}) async {
    final worker = await _ZipWorker.spawn();
    final reader = BackupZipReader._(worker);
    cancelToken?.whenCancelled.then((_) {
      if (reader._stoppable) worker.abandon(BackupCancelledException());
    });
    try {
      final list = await worker.call(['open', zipFilePath]) as List;
      reader._files = [
        for (final e in list.cast<List>()) BackupZipEntry._(e[0] as String, e[1] as bool, e[2] as int, e[3] as int?),
      ];
      return reader;
    } catch (_) {
      worker.stop();
      rethrow;
    }
  }

  /// From now on Cancel no longer stops this reader: a restore past its last
  /// safe point reads to the end.
  void keepToEnd() => _stoppable = false;

  BackupZipEntry? findFile(String name) => _byName[name];

  /// [entry]'s bytes, decompressed. Only for small entries (JSON).
  Future<Uint8List> content(BackupZipEntry entry) async => await _worker.call(['content', entry.name]) as Uint8List;

  /// Streams [entry] to [path] without holding it in memory.
  Future<void> writeEntry(BackupZipEntry entry, String path) => _worker.call(['write', entry.name, path]);

  /// Whether the file at [path] holds exactly [entry]'s bytes: same size and
  /// the same CRC-32 (the zip stores it; the file is read once, in chunks).
  Future<bool> sameContent(String path, BackupZipEntry entry) async =>
      await _worker.call(['same', path, entry.name]) as bool;

  Future<void> close() async {
    try {
      if (_worker.running) await _worker.call(['close']);
    } finally {
      _worker.stop();
    }
  }
}

/// The isolate and its ports. Calls are answered in order; if the isolate
/// dies, every waiting call fails.
class _ZipWorker {
  _ZipWorker._(this._replies) {
    _replies.listen(_onReply);
  }

  final ReceivePort _replies;
  late final Isolate _isolate;
  late final SendPort _commands;
  final _ready = Completer<void>();
  final _waiting = <Completer<Object?>>[];
  bool running = true;
  Object? _stoppedWith;

  /// The last call asked for an entry to be written to a file.
  bool _isWriting = false;

  static Future<_ZipWorker> spawn() async {
    final replies = ReceivePort();
    final worker = _ZipWorker._(replies);
    // onExit sends null to [replies] when the isolate ends, however it ends.
    worker._isolate = await Isolate.spawn(_workerMain, replies.sendPort, onExit: replies.sendPort);
    await worker._ready.future;
    return worker;
  }

  Future<Object?> call(List<Object?> command) {
    if (!running) return Future.error(_stoppedWith ?? StateError('The zip worker has stopped'));
    final done = Completer<Object?>();
    _waiting.add(done);
    _isWriting = command[0] == 'write';
    _commands.send(command);
    return done.future;
  }

  void _onReply(Object? message) {
    if (message is SendPort) {
      _commands = message;
      _ready.complete();
      return;
    }
    if (message == null) {
      running = false;
      final error = _stoppedWith ?? StateError('The zip worker stopped');
      for (final w in _waiting) {
        w.completeError(error);
      }
      _waiting.clear();
      if (!_ready.isCompleted) _ready.completeError(StateError('The zip worker stopped'));
      _replies.close();
      return;
    }
    final reply = message as List;
    final done = _waiting.removeAt(0);
    if (reply[0] == true) {
      done.complete(reply[1]);
    } else {
      done.completeError(reply[1] as Object, StackTrace.fromString(reply[2] as String));
    }
  }

  void stop() {
    if (!running) return;
    running = false;
    _isolate.kill(priority: Isolate.beforeNextEvent);
    _replies.close();
  }

  /// Ends the isolate at once, even in the middle of a step, and fails every
  /// waiting and later call with [error]. While a file is being written they
  /// fail once the isolate has ended, so that file can be deleted for good.
  void abandon(Object error) {
    if (!running) return;
    running = false;
    _stoppedWith = error;
    _isolate.kill(priority: Isolate.immediate);
    if (_isWriting) return; // [_onReply] hears the isolate end
    _replies.close();
    for (final w in _waiting) {
      w.completeError(error);
    }
    _waiting.clear();
  }
}

/// The isolate: one zip being written or read, one command at a time.
void _workerMain(SendPort replies) {
  final commands = ReceivePort();
  replies.send(commands.sendPort);

  OutputFileStream? output;
  ZipFileEncoder? zip;
  InputFileStream? zipInput;
  Archive? archive;
  var queue = Future<void>.value();

  Future<Object?> run(List command) async {
    switch (command[0] as String) {
      case 'create':
        output = OutputFileStream(command[1] as String);
        zip = ZipFileEncoder()..createWithStream(output!);
        return null;
      case 'file':
        _addFromDisk(zip!, File(command[1] as String), command[2] as String, store: command[3] as bool);
        return null;
      case 'bytes':
        final bytes = command[2] as Uint8List;
        zip!.addArchiveFile(ArchiveFile(command[1] as String, bytes.length, bytes));
        return null;
      case 'open':
        final zipFilePath = command[1] as String;
        // Not a zip: no entries. The decoder would look for the end record
        // through the whole file, re-reading 1 MB for every 1 KB it checks,
        // so a 1 GB file that isn't a zip took hours.
        if (!_hasEndRecord(zipFilePath)) return const <List>[];
        final input = zipInput = InputFileStream(zipFilePath, bufferSize: 1 << 20);
        archive = ZipDecoder().decodeStream(input);
        return [
          for (final f in archive!.files) [f.name, f.isFile, f.size, f.crc32],
        ];
      case 'content':
        return archive!.findFile(command[1] as String)!.content;
      case 'write':
        await _writeEntry(archive!.findFile(command[1] as String)!, command[2] as String);
        return null;
      case 'same':
        return _sameContent(command[1] as String, archive!.findFile(command[2] as String)!);
      case 'close':
        // The isolate ends once this reply is sent.
        commands.close();
        if (zip != null) await zip!.close();
        await zipInput?.close();
        return null;
      case 'abort':
        commands.close();
        await output?.close();
        return null;
    }
    throw ArgumentError('Unknown zip command ${command[0]}');
  }

  commands.listen((message) {
    queue = queue.then((_) async {
      try {
        replies.send([true, await run(message as List)]);
      } catch (e, s) {
        try {
          replies.send([false, e, s.toString()]);
        } catch (_) {
          // An error object that can't be sent: its text instead.
          replies.send([false, RemoteError(e.toString(), s.toString()), s.toString()]);
        }
      }
    });
  });
}

/// Whether the file at [path] has a zip's end-of-directory record. The record
/// is the last thing in a zip: 22 bytes plus a comment of at most 65535.
bool _hasEndRecord(String path) {
  const recordSize = 22;
  final file = File(path).openSync();
  try {
    final length = file.lengthSync();
    final tail = math.min(length, recordSize + 0xFFFF);
    if (tail < recordSize) return false;
    file.setPositionSync(length - tail);
    final bytes = file.readSync(tail);
    for (var i = bytes.length - recordSize; i >= 0; i--) {
      // "PK\x05\x06", little-endian 0x06054b50.
      if (bytes[i] == 0x50 && bytes[i + 1] == 0x4b && bytes[i + 2] == 0x05 && bytes[i + 3] == 0x06) return true;
    }
    return false;
  } finally {
    file.closeSync();
  }
}

/// Adds [file] to [zip], read from disk in chunks. [store] skips deflate:
/// audio is already compressed, and deflating an entry holds its whole
/// compressed copy in memory.
void _addFromDisk(ZipFileEncoder zip, File file, String name, {bool store = false}) {
  final input = InputFileStream(file.path);
  try {
    zip.addArchiveFile(ArchiveFile.stream(name, input)..compression = store ? CompressionType.none : null);
  } finally {
    input.closeSync();
  }
}

/// Streams one zip entry to [path] without holding it in memory. Rewinds
/// first, so a retry after a failed write starts from the entry's start.
Future<void> _writeEntry(ArchiveFile entry, String path) async {
  entry.rawContent?.getStream(decompress: false).reset();
  final out = OutputFileStream(path);
  try {
    entry.writeContent(out);
  } finally {
    await out.close();
  }
}

/// Whether the file at [path] holds exactly [entry]'s bytes: same size and
/// the same CRC-32 (the zip stores it; the file is read once, in chunks).
Future<bool> _sameContent(String path, ArchiveFile entry) async {
  try {
    final file = File(path);
    if (entry.crc32 == null || !await file.exists() || await file.length() != entry.size) return false;
    var crc = 0;
    await for (final chunk in file.openRead()) {
      crc = getCrc32(chunk, crc);
    }
    return crc == entry.crc32;
  } catch (_) {
    return false;
  }
}
