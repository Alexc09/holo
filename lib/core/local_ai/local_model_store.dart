// The store of the models AI on the phone runs (1.1.8, from holo v2): one
// folder per pack, `<app support>/local_models/<pack id>/`, marked ready by
// a `.ok` file once every file's SHA-256 matched. The marker names each
// file's SHA-256 and size, so a file that isn't the one phone_models.json
// pins now (an older Qwen) is found ([LocalModelStore.isOutdated]) and can
// be updated by a Download while the old one keeps working. The same paths as holo v2,
// so models already on a phone are found. What each pack holds (addresses,
// sizes, SHA-256s) is assets/config/phone_models.json (phoneModelFacts).
//
// Downloads go to app-private storage, resume a partial file with an HTTP
// Range request, check the free space first and every file's SHA-256 after.
// One download() is one attempt: the caller decides about retries
// (`phoneAi.downloads.quietRetries`).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path_provider/path_provider.dart';

import '../config/app_tuning.dart';
import '../config/phone_model_facts.dart';
import '../services/device_storage.dart';
import 'background_model_downloads.dart';
import 'local_ai_settings.dart' show LocalAsrModel;

/// The packs the code itself needs by name. Folder names: never change them
/// (phoneModelPackIds pins them), or every phone downloads the model again.
const vadPackId = 'vad';

/// Speaker turns (pyannote segmentation). Its folder is the old two-model
/// speaker pack's, 'diar' ([LocalModelStore.migrate] moves CAM++ out of it).
const segmentationPackId = 'diar';

/// Voiceprints (CAM++): grouping speaker turns, and naming saved people.
const speakerEmbeddingPackId = 'campplus';

/// Speaker detection's packs: pyannote segmentation and CAM++.
const phoneSpeakerPackIds = [segmentationPackId, speakerEmbeddingPackId];

/// The pack ids phone transcription with [model] needs:
/// Silero VAD, that speech model and both speaker packs, so a transcript
/// made on the phone always has its speakers found, never silently one
/// speaker. Null when [facts] (phone_models.json) names no pack for [model].
List<String>? phoneSpeechPackIds(LocalAsrModel model, {PhoneModelFacts? facts}) {
  final speech = (facts ?? phoneModelFacts).speechModels.where((m) => m.id == model.name).firstOrNull?.packId;
  return speech == null ? null : [vadPackId, speech, ...phoneSpeakerPackIds];
}

/// The pack [id] in phone_models.json; throws when the file doesn't list it
/// (a broken edit: nothing can run without it).
PhoneModelPack phonePack(String id) =>
    phoneModelFacts.pack(id) ?? (throw StateError('phone_models.json has no "$id" pack'));

/// The pack the speech model [model] needs (phone_models.json
/// `speechModels`).
PhoneModelPack phoneAsrPack(LocalAsrModel model) {
  final packId = phoneModelFacts.speechModels.where((m) => m.id == model.name).firstOrNull?.packId;
  if (packId == null) throw StateError('phone_models.json has no speech model "${model.name}"');
  return phonePack(packId);
}

/// A download or model problem, worded for the user.
class LocalModelException implements Exception {
  const LocalModelException(this.message, {this.network = false});
  final String message;

  /// The connection broke or stalled (not a damaged file or a full phone).
  final bool network;

  @override
  String toString() => message;
}

/// Thrown when a download was cancelled. The partial file stays for a resume.
class LocalDownloadCancelled implements Exception {
  const LocalDownloadCancelled();

  @override
  String toString() => 'LocalDownloadCancelled';
}

/// (phase, bytes done, bytes total). Phases: 'Downloading', 'Checking',
/// 'Unpacking'.
typedef LocalDownloadProgress = void Function(String phase, int done, int total);

/// Fetches one file like [fetchUrl], by another route (iPhone: iOS
/// background downloads, [BackgroundModelDownloads.fetch]).
typedef ModelFileFetch = Future<void> Function(String url, File out, int expectedBytes, void Function(int done) onBytes,
    {bool Function()? cancelled, required Duration idleTimeout, required String userAgent, required bool allowCellular});

const _bytesPerMB = 1000 * 1000;
const _bytesPerGB = 1000 * _bytesPerMB;

/// Under this many MB a size shows a tenth ("0.6 MB").
const _tenthsBelowMB = 10;

/// "175 MB", "0.6 MB", "1.18 GB" (decimal, like Android's storage screen).
String formatModelSize(int bytes) {
  if (bytes >= _bytesPerGB) return '${(bytes / _bytesPerGB).toStringAsFixed(2)} GB';
  final mb = bytes / _bytesPerMB;
  return mb < _tenthsBelowMB ? '${mb.toStringAsFixed(1)} MB' : '${mb.round()} MB';
}

class LocalModelStore {
  LocalModelStore(
    this.root, {
    this._freeBytes,
    this.userAgent = defaultUserAgent,
    Duration? idleTimeout,
    int? spareBytes,
    this.backgroundFetch,
  })  : idleTimeout = idleTimeout ?? appTuning.phoneAi.downloads.idleTimeout,
        spareBytes = spareBytes ?? appTuning.phoneAi.downloads.spareBytes;

  /// The folder under app support that holds every pack (holo v2's).
  static const folderName = 'local_models';

  static const defaultUserAgent = 'holo';

  /// `<app support>/local_models`, with the phone's free space for the
  /// space check. A new object each time (it holds no state but the path).
  static Future<LocalModelStore> open() async {
    final support = await getApplicationSupportDirectory();
    return LocalModelStore(
      Directory('${support.path}/$folderName'),
      freeBytes: () async => (await DeviceStorage.query())?.freeBytes,
      backgroundFetch: Platform.isIOS ? BackgroundModelDownloads.instance.fetch : null,
    );
  }

  /// `<app support>/local_models`.
  final Directory root;
  final String userAgent;

  /// How long a download waits to connect, for the reply or for the next
  /// bytes before it fails as "Download interrupted".
  final Duration idleTimeout;

  /// Kept free on top of what a download needs.
  final int spareBytes;
  final Future<int?> Function()? _freeBytes;

  /// Fetches each file instead of [fetchUrl] when set: on iPhone, iOS's
  /// background downloads, so a download keeps going after holo leaves the
  /// screen. Null on Android.
  final ModelFileFetch? backgroundFetch;

  Directory dirOf(PhoneModelPack p) => Directory('${root.path}/${p.id}');
  String pathOf(PhoneModelPack p, String name) => '${dirOf(p).path}/$name';

  /// The one file of a single-file pack (VAD, segmentation, CAM++, LFM).
  String onlyFileOf(PhoneModelPack p) => pathOf(p, p.files.single.name);
  File _okFile(PhoneModelPack p) => File('${dirOf(p).path}/.ok');

  /// Downloaded and checked (maybe an older file: [isOutdated]).
  bool isReady(PhoneModelPack p) => _okFile(p).existsSync();

  /// Ready, but a file isn't the one phone_models.json pins now: offer the
  /// update. Until it is downloaded and checked the old file stays in use.
  bool isOutdated(PhoneModelPack p) => isReady(p) && staleFiles(p).isNotEmpty;

  /// The files of ready [p] that differ from the pinned ones: by SHA-256
  /// when the marker names them, else (a marker from before 2026-12-14,
  /// which held only a time) by size, so no 1 GB file is hashed again.
  Set<String> staleFiles(PhoneModelPack p) {
    final pinned = _markedShas(p);
    final dir = dirOf(p);
    return {
      for (final f in p.files)
        if (_lengthOf(File('${dir.path}/${f.name}')) != f.bytes || (pinned != null && pinned[f.name] != f.sha256))
          f.name,
    };
  }

  static int _lengthOf(File f) => f.existsSync() ? f.lengthSync() : -1;

  /// File name → SHA-256 from the marker, or null for an older marker.
  Map<String, String>? _markedShas(PhoneModelPack p) {
    try {
      final raw = jsonDecode(_okFile(p).readAsStringSync());
      if (raw is! Map || raw['files'] is! Map) return null;
      return {
        for (final MapEntry(:key, :value) in (raw['files'] as Map).entries)
          if (value is Map && value['sha256'] is String) '$key': value['sha256'] as String,
      };
    } on FormatException {
      // A marker from before 2026-12-14: only a time.
      return null;
    } on FileSystemException {
      // Gone meanwhile: nothing pinned.
      return null;
    }
  }

  /// Bytes on disk for [p], partial downloads included.
  int diskBytes(PhoneModelPack p) {
    final dir = dirOf(p);
    if (!dir.existsSync()) return 0;
    var n = 0;
    for (final e in dir.listSync(recursive: true)) {
      if (e is File) n += e.lengthSync();
    }
    return n;
  }

  /// Bytes of a stopped download waiting to resume (0 when none); for an
  /// update, what its new files hold so far.
  int partialBytes(PhoneModelPack p) {
    if (!isReady(p)) return diskBytes(p);
    var n = 0;
    for (final name in staleFiles(p)) {
      final f = File('${dirOf(p).path}/$name$_updateSuffix');
      final part = File('${f.path}.part');
      n += f.existsSync() ? f.lengthSync() : (part.existsSync() ? part.lengthSync() : 0);
    }
    return n;
  }

  /// Phones that downloaded holo v2's old two-model speaker pack ('diar'
  /// with CAM++ in it): CAM++ (or its partial file) moves to its own folder,
  /// so nothing is downloaded again. Safe to run every time.
  Future<void> migrate() async {
    final segmentation = phonePack(segmentationPackId);
    final campplus = phonePack(speakerEmbeddingPackId);
    final old = dirOf(segmentation);
    final cam = campplus.files.single.name;
    final src = File('${old.path}/$cam');
    final srcPart = File('${old.path}/$cam.part');
    if (!src.existsSync() && !srcPart.existsSync()) return;
    final dir = dirOf(campplus);
    await dir.create(recursive: true);
    final wasReady = isReady(segmentation);
    if (src.existsSync()) await src.rename('${dir.path}/$cam');
    if (srcPart.existsSync()) await srcPart.rename('${dir.path}/$cam.part');
    // The old pack was only marked ready with both files checked.
    if (wasReady && File('${dir.path}/$cam').existsSync()) await _markReady(campplus);
  }

  Future<void> delete(PhoneModelPack p) async {
    final dir = dirOf(p);
    if (dir.existsSync()) await dir.delete(recursive: true);
  }

  /// Bytes [download] still needs on disk: what is left to fetch, plus room
  /// to unpack an archive (the temporary .tar and the files), plus
  /// [spareBytes].
  int bytesNeeded(PhoneModelPack p) {
    final dir = dirOf(p);
    // An update fetches its stale files again (only a partial one counts).
    final stale = isReady(p) ? staleFiles(p) : const <String>{};
    int have(String name) {
      // An update fetches to [_updateSuffix] files beside the old one.
      final target = stale.contains(name) ? '$name$_updateSuffix' : name;
      final f = File('${dir.path}/$target');
      final part = File('${dir.path}/$target.part');
      if (f.existsSync()) return f.lengthSync();
      return part.existsSync() ? part.lengthSync() : 0;
    }

    final archive = p.archive;
    if (archive != null) {
      final left = archive.bytes - have(_archiveName);
      return (left < 0 ? 0 : left) + 2 * p.installedBytes + spareBytes;
    }
    var left = 0;
    for (final f in p.files) {
      final l = f.bytes - have(f.name);
      if (l > 0) left += l;
    }
    return left + spareBytes;
  }

  /// [bytesNeeded] of every pack in [packs] not downloaded yet, with one
  /// [spareBytes].
  int bytesNeededForAll(Iterable<PhoneModelPack> packs) {
    var n = 0;
    for (final p in {...packs}) {
      if (!isReady(p) || isOutdated(p)) n += bytesNeeded(p) - spareBytes;
    }
    return n + spareBytes;
  }

  /// Why [packs] (the ones not downloaded yet) don't fit in the free space,
  /// for the user ("Not enough free space. Needs 1.18 GB free; 640 MB
  /// free."), or null when they fit or the free space is unknown.
  Future<String?> spaceProblem(Iterable<PhoneModelPack> packs) async {
    final free = await _freeBytes?.call();
    final need = bytesNeededForAll(packs);
    if (free == null || free >= need) return null;
    return 'Not enough free space. Needs ${formatModelSize(need)} free; ${formatModelSize(free)} free.';
  }

  /// Throws [LocalModelException] when [packs] don't fit in the free space
  /// (unknown free space passes).
  Future<void> checkSpace(String label, Iterable<PhoneModelPack> packs) async {
    final free = await _freeBytes?.call();
    final need = bytesNeededForAll(packs);
    if (free != null && free < need) {
      throw LocalModelException(
          'Not enough free space. $label needs ${formatModelSize(need)} free; this phone has ${formatModelSize(free)}.');
    }
  }

  static const _archiveName = 'download.tar.bz2';

  /// An update's new file, beside the old one until it is checked.
  static const _updateSuffix = '.new';

  /// The marker: each file's pinned SHA-256 and size (for [staleFiles]) and
  /// when it was written. Its presence means ready.
  Future<void> _markReady(PhoneModelPack p) => _okFile(p).writeAsString(jsonEncode({
        'files': {
          for (final f in p.files) f.name: {'sha256': f.sha256, 'bytes': f.bytes},
        },
        'at': DateTime.now().toIso8601String(),
      }));

  /// Downloads [p] (files already there at their size are only checked),
  /// checks SHA-256 and marks it ready. An outdated pack ([isOutdated]) is
  /// updated: its stale files are fetched to `.part` files next to the old
  /// ones, which stay in use (marker and all) until each new one is checked
  /// and renamed over it. One attempt. Throws
  /// [LocalModelException] with a sentence for the user (`network` for a
  /// dropped or stalled connection; the .part stays for a resume), or
  /// [LocalDownloadCancelled]. [onClient] gets each file's [HttpClient], so a
  /// pause can close it at once (not with [backgroundFetch], which checks
  /// [cancelled] itself). [allowCellular]: [backgroundFetch] may use mobile
  /// data ([fetchUrl] leaves that to the caller's Wi-Fi watch).
  Future<void> download(PhoneModelPack p, LocalDownloadProgress onProgress,
      {bool Function()? cancelled, void Function(HttpClient client)? onClient, bool allowCellular = false}) async {
    final stale = isReady(p) ? staleFiles(p) : const <String>{};
    if (isReady(p) && stale.isEmpty) return;
    await checkSpace(p.name, [p]);
    final dir = dirOf(p);
    await dir.create(recursive: true);
    try {
      final archive = p.archive;
      if (archive != null) {
        await _downloadArchive(p, archive, dir, onProgress,
            cancelled: cancelled, onClient: onClient, allowCellular: allowCellular);
      } else {
        await _downloadFiles(p, dir, onProgress,
            stale: stale, cancelled: cancelled, onClient: onClient, allowCellular: allowCellular);
      }
    } on FileSystemException catch (e) {
      // ENOSPC while writing: the space check above can be beaten by another
      // app filling the disk meanwhile.
      if (e.osError?.errorCode == _noSpaceErrno) {
        throw const LocalModelException('The phone ran out of space. Free some space and try again.');
      }
      throw LocalModelException('Couldn’t save the model: ${e.message}.');
    } on SocketException {
      throw const LocalModelException(_interrupted, network: true);
    } on HttpException catch (e) {
      throw LocalModelException('Download failed (${e.message}). Try again later.', network: true);
    } on TlsException {
      throw const LocalModelException(_interrupted, network: true);
    } on TimeoutException {
      // No byte for [fetchUrl]'s idle timeout: a stalled connection.
      throw const LocalModelException(_interrupted, network: true);
    }
    await _markReady(p);
  }

  static const _interrupted = 'Download interrupted. Check your connection and try again.';

  /// Linux's "No space left on device".
  static const _noSpaceErrno = 28;

  Future<void> _downloadArchive(
    PhoneModelPack p,
    PhoneModelArchive archive,
    Directory dir,
    LocalDownloadProgress onProgress, {
    bool Function()? cancelled,
    void Function(HttpClient client)? onClient,
    required bool allowCellular,
  }) async {
    final file = File('${dir.path}/$_archiveName');
    if (!file.existsSync() || file.lengthSync() != archive.bytes) {
      await _fetch(archive.url, file, archive.bytes, (d) => onProgress('Downloading', d, archive.bytes),
          cancelled: cancelled, onClient: onClient, allowCellular: allowCellular);
    }
    onProgress('Checking', 0, 1);
    if (await sha256OfFile(file.path) != archive.sha256) {
      await file.delete();
      throw const LocalModelException(_damaged);
    }
    onProgress('Unpacking', 0, 1);
    await extractTarBz2InBackground(file.path, {for (final f in p.files) f.archiveMember!: '${dir.path}/${f.name}'});
    await file.delete();
    for (final f in p.files) {
      onProgress('Checking', 0, 1);
      await _verify(File('${dir.path}/${f.name}'), f);
    }
  }

  Future<void> _downloadFiles(
    PhoneModelPack p,
    Directory dir,
    LocalDownloadProgress onProgress, {
    Set<String> stale = const {},
    bool Function()? cancelled,
    void Function(HttpClient client)? onClient,
    required bool allowCellular,
  }) async {
    final total = p.downloadBytes;
    var before = 0;
    for (final f in p.files) {
      final out = File('${dir.path}/${f.name}');
      final base = before;
      // An update: the new file is fetched and checked beside the old one,
      // which stays in use until the new one replaces it in one rename.
      final update = stale.contains(f.name);
      final target = update ? File('${out.path}$_updateSuffix') : out;
      if (!target.existsSync() || target.lengthSync() != f.bytes) {
        await _fetch(f.url, target, f.bytes, (d) => onProgress('Downloading', base + d, total),
            cancelled: cancelled, onClient: onClient, allowCellular: allowCellular);
      }
      onProgress('Checking', base + f.bytes, total);
      await _verify(target, f);
      if (update) await target.rename(out.path);
      before += f.bytes;
    }
  }

  static const _damaged = 'The download was damaged. Try again.';

  /// One file through [backgroundFetch] when set, else [fetchUrl].
  Future<void> _fetch(String url, File out, int expectedBytes, void Function(int done) onBytes,
      {bool Function()? cancelled, void Function(HttpClient client)? onClient, required bool allowCellular}) {
    final background = backgroundFetch;
    if (background == null) {
      return fetchUrl(url, out, expectedBytes, onBytes,
          cancelled: cancelled, onClient: onClient, idleTimeout: idleTimeout, userAgent: userAgent);
    }
    return background(url, out, expectedBytes, onBytes,
        cancelled: cancelled, idleTimeout: idleTimeout, userAgent: userAgent, allowCellular: allowCellular);
  }

  Future<void> _verify(File file, PhoneModelFile f) async {
    if (!file.existsSync() || file.lengthSync() != f.bytes || await sha256OfFile(file.path) != f.sha256) {
      if (file.existsSync()) await file.delete();
      throw const LocalModelException(_damaged);
    }
  }
}

/// Bytes between two progress reports of [fetchUrl].
const _reportEveryBytes = 256 * 1024;

/// GET [url] into [out] via `<out>.part`, resuming a partial file with a
/// Range request. Throws [HttpException] on an HTTP error or a size mismatch,
/// [TimeoutException] when connecting, the reply or the next bytes take
/// longer than [idleTimeout], [LocalDownloadCancelled] when [cancelled] says
/// so (the .part stays). [onClient] gets the [HttpClient]: closing it with
/// `force: true` stops the download at once (a pause doesn't wait for the
/// next bytes).
Future<void> fetchUrl(String url, File out, int expectedBytes, void Function(int done) onBytes,
    {bool Function()? cancelled,
    void Function(HttpClient client)? onClient,
    required Duration idleTimeout,
    String userAgent = LocalModelStore.defaultUserAgent}) async {
  final part = File('${out.path}.part');
  var have = part.existsSync() ? part.lengthSync() : 0;
  if (have >= expectedBytes) {
    await part.delete();
    have = 0;
  }
  final client = HttpClient()
    ..userAgent = userAgent
    ..connectionTimeout = idleTimeout;
  onClient?.call(client);
  try {
    final req = await client.getUrl(Uri.parse(url));
    if (have > 0) req.headers.set(HttpHeaders.rangeHeader, 'bytes=$have-');
    final res = await req.close().timeout(idleTimeout);
    final IOSink sink;
    if (res.statusCode == HttpStatus.partialContent && have > 0) {
      sink = part.openWrite(mode: FileMode.append);
    } else if (res.statusCode == HttpStatus.ok) {
      have = 0;
      sink = part.openWrite();
    } else {
      throw HttpException('HTTP ${res.statusCode}');
    }
    var got = have;
    var lastReport = 0;
    try {
      await for (final chunk in res.timeout(idleTimeout)) {
        if (cancelled?.call() ?? false) throw const LocalDownloadCancelled();
        sink.add(chunk);
        got += chunk.length;
        if (got - lastReport > _reportEveryBytes) {
          lastReport = got;
          onBytes(got);
        }
      }
    } finally {
      await sink.close();
    }
    onBytes(got);
    if (got != expectedBytes) throw HttpException('got $got of $expectedBytes bytes');
    if (out.existsSync()) await out.delete();
    await part.rename(out.path);
  } on LocalDownloadCancelled {
    rethrow;
  } catch (e) {
    // Closed by a pause or delete: whatever broke, it was cancelled.
    if (cancelled?.call() ?? false) throw const LocalDownloadCancelled();
    debugPrint('[LocalModelStore] download of $url failed: $e');
    rethrow;
  } finally {
    client.close(force: true);
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

/// SHA-256 is read in pieces this big.
const _shaChunkBytes = 1 << 20;

/// SHA-256 of a file, read in 1 MB chunks on a background isolate.
Future<String> sha256OfFile(String path) => Isolate.run(() => _sha256OfFileSync(path));

String _sha256OfFileSync(String path) {
  final sink = _DigestSink();
  final input = sha256.startChunkedConversion(sink);
  final raf = File(path).openSync();
  final buf = Uint8List(_shaChunkBytes);
  try {
    while (true) {
      final n = raf.readIntoSync(buf);
      if (n == 0) break;
      input.add(Uint8List.fromList(Uint8List.sublistView(buf, 0, n)));
    }
  } finally {
    raf.closeSync();
  }
  input.close();
  return sink.value.toString();
}

/// [extractTarBz2] on a background isolate. Top-level on purpose: a closure
/// made inside a method captures that method's whole context, which can't
/// always be sent to an isolate.
Future<void> extractTarBz2InBackground(String archivePath, Map<String, String> members) =>
    Isolate.run(() => extractTarBz2(archivePath, members));

/// Decompresses [archivePath] (.tar.bz2) to a temporary .tar next to it,
/// then writes each wanted member (tar path → output path), disk to disk.
/// Throws if a member is missing.
void extractTarBz2(String archivePath, Map<String, String> members) {
  final tarPath = '$archivePath.tar';
  final found = <String>{};
  try {
    final bzIn = InputFileStream(archivePath);
    final tarOut = OutputFileStream(tarPath);
    try {
      BZip2Decoder().decodeStream(bzIn, tarOut);
    } finally {
      bzIn.closeSync();
      tarOut.closeSync();
    }
    final tarIn = InputFileStream(tarPath);
    try {
      final archive = TarDecoder().decodeStream(tarIn);
      for (final f in archive.files) {
        final target = members[f.name];
        if (target == null || !f.isFile) continue;
        final out = OutputFileStream(target);
        try {
          f.writeContent(out);
        } finally {
          out.closeSync();
        }
        found.add(f.name);
      }
    } finally {
      tarIn.closeSync();
    }
  } finally {
    final tar = File(tarPath);
    if (tar.existsSync()) tar.deleteSync();
  }
  final missing = members.keys.where((m) => !found.contains(m)).toList();
  if (missing.isNotEmpty) throw LocalModelException('The download is missing ${missing.join(', ')}.');
}
