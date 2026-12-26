// What the phone model downloads look like to the screens (1.1.8): one
// status per model, a status line over a set, the state the download
// notifier (local_models_provider.dart) keeps, and the notification line.
// Pure values, no side effects.
import 'package:flutter/foundation.dart' show immutable;

import '../../../core/config/phone_model_facts.dart';
import '../../../core/local_ai/local_ai_settings.dart' show LocalAsrModel;
import '../../../core/local_ai/local_model_store.dart'
    show formatModelSize, phoneSpeakerPackIds, phoneSpeechPackIds;

export '../../../core/local_ai/local_model_store.dart' show phoneSpeakerPackIds, phoneSpeechPackIds;

/// What one model's row shows.
enum LocalModelPhase {
  /// Not on the phone (maybe a partial file from before: [LocalModelStatus.doneBytes]).
  notDownloaded,

  /// Tapped, off Wi-Fi with mobile data not allowed.
  waitingForWifi,
  downloading,

  /// Stopped by the user; Resume carries on from [LocalModelStatus.doneBytes].
  paused,

  /// Checking the SHA-256 (and unpacking an archive).
  checking,
  ready,

  /// The last download failed ([LocalModelStatus.error]); Download starts it
  /// again.
  failed,
}

@immutable
class LocalModelStatus {
  const LocalModelStatus({
    this.phase = LocalModelPhase.notDownloaded,
    this.doneBytes = 0,
    this.totalBytes = 0,
    this.onMobileData = false,
    this.error,
    this.diskBytes = 0,
    this.updateAvailable = false,
  });

  final LocalModelPhase phase;

  /// Bytes fetched so far (downloading, paused, a partial file).
  final int doneBytes;

  /// Bytes fetched over the network in all ([PhoneModelPack.downloadBytes]).
  final int totalBytes;

  /// Downloading off Wi-Fi ("Downloading 42% on mobile data").
  final bool onMobileData;

  /// Why the last download failed, worded for the user.
  final String? error;

  /// Bytes a ready model's files really take on the phone, read from its
  /// folder (0: not read; the catalog size stands in). An older file can
  /// differ from today's catalog size.
  final int diskBytes;

  /// Ready, but its file isn't the one phone_models.json pins now (an older
  /// version): the row offers Update. The old file works until then.
  /// [error]: why the last update failed.
  final bool updateAvailable;

  /// 0..1 of the download.
  double get fraction => totalBytes <= 0 ? 0 : (doneBytes / totalBytes).clamp(0.0, 1.0);

  bool get ready => phase == LocalModelPhase.ready;

  /// Tapped and not finished or paused: waiting for Wi-Fi or running.
  bool get active =>
      phase == LocalModelPhase.waitingForWifi ||
      phase == LocalModelPhase.downloading ||
      phase == LocalModelPhase.checking;

  /// [active] or paused.
  bool get started => active || phase == LocalModelPhase.paused;

  @override
  bool operator ==(Object other) =>
      other is LocalModelStatus &&
      other.phase == phase &&
      other.doneBytes == doneBytes &&
      other.totalBytes == totalBytes &&
      other.onMobileData == onMobileData &&
      other.error == error &&
      other.diskBytes == diskBytes &&
      other.updateAvailable == updateAvailable;

  @override
  int get hashCode => Object.hash(phase, doneBytes, totalBytes, onMobileData, error, diskBytes, updateAvailable);
}

/// Where a set of models stands, for one status line (setup's Download
/// step, the Home notice).
enum LocalProgressPhase {
  /// Nothing asked for, nothing running.
  none,

  /// At least one is downloading or being checked.
  downloading,

  /// Nothing downloading; at least one waits for Wi-Fi.
  waitingForWifi,

  /// Nothing downloading or waiting; at least one failed.
  failed,

  /// Nothing downloading, waiting or failed; at least one paused.
  paused,

  /// Every model of the set is on the phone.
  ready,
}

@immutable
class LocalModelsProgress {
  const LocalModelsProgress({
    required this.phase,
    required this.doneBytes,
    required this.totalBytes,
    this.downloading = const [],
    this.waitingForWifi = const [],
    this.paused = const [],
    this.failed = const [],
  });

  final LocalProgressPhase phase;

  /// Bytes fetched over the set (ready models count whole).
  final int doneBytes;
  final int totalBytes;

  /// The models of the set downloading or being checked now (all at once).
  final List<PhoneModelPack> downloading;
  final List<PhoneModelPack> waitingForWifi;
  final List<PhoneModelPack> paused;
  final List<PhoneModelPack> failed;

  int get leftBytes => totalBytes - doneBytes < 0 ? 0 : totalBytes - doneBytes;
  double get fraction => totalBytes <= 0 ? 1 : (doneBytes / totalBytes).clamp(0.0, 1.0);
  bool get allReady => phase == LocalProgressPhase.ready;
}

/// The pack of the phone speech model [model] (phone_models.json
/// `speechModels`), or null when the file has none for it.
String? speechPackIdOf(LocalAsrModel model, {PhoneModelFacts? facts}) {
  for (final m in (facts ?? phoneModelFacts).speechModels) {
    if (m.id == model.name) return m.packId;
  }
  return null;
}

/// The packs phone transcription with [model] needs ([phoneSpeechPackIds]:
/// Silero VAD, that speech model and both speaker packs); a pack the file
/// lacks is left out.
List<PhoneModelPack> phoneSpeechPacks(LocalAsrModel model, {PhoneModelFacts? facts}) {
  final f = facts ?? phoneModelFacts;
  return [for (final id in phoneSpeechPackIds(model, facts: f) ?? const <String>[]) ?f.pack(id)];
}

/// [requested], plus both speaker packs of [catalog] when one of [requested]
/// is a phone speech model (phone_models.json `speechModels`): one Download
/// tap fetches what transcription on the phone needs.
/// Packs already on the phone stay in; the download skips them.
List<PhoneModelPack> withSpeakerPacks(Iterable<PhoneModelPack> requested, List<PhoneModelPack> catalog,
    {PhoneModelFacts? facts}) {
  final speechPackIds = {for (final m in (facts ?? phoneModelFacts).speechModels) m.packId};
  final asked = requested.toList();
  if (!asked.any((p) => speechPackIds.contains(p.id))) return asked;
  final ids = {for (final p in asked) p.id};
  return [
    ...asked,
    for (final p in catalog)
      if (phoneSpeakerPackIds.contains(p.id) && !ids.contains(p.id)) p,
  ];
}

@immutable
class LocalModelsState {
  const LocalModelsState({
    required this.catalog,
    this.loaded = false,
    this.useMobileData = false,
    this.onWifi = true,
    this.readyPacks = const {},
    this.outdatedPacks = const {},
    this.partialBytes = const {},
    this.diskBytes = const {},
    this.jobs = const {},
    this.paused = const {},
    this.errors = const {},
    this.pendingDelete = const {},
    this.batch = const {},
  });

  /// Every model there is (phone_models.json; tests use their own).
  final List<PhoneModelPack> catalog;

  /// False until the store was read once.
  final bool loaded;

  /// The lasting "Use mobile data" switch.
  final bool useMobileData;

  /// The phone is on Wi-Fi now.
  final bool onWifi;

  /// Ids of models downloaded and checked (a pending delete still counts
  /// here; [isReady] doesn't).
  final Set<String> readyPacks;

  /// Ids of ready models whose file isn't the pinned one
  /// ([LocalModelStore.isOutdated]): Update is offered; they keep working.
  final Set<String> outdatedPacks;

  /// Pack id → bytes of a stopped download.
  final Map<String, int> partialBytes;

  /// Pack id → bytes a ready model's folder takes on the phone (read with
  /// [readyPacks]).
  final Map<String, int> diskBytes;

  /// Pack id → its waiting or running download.
  final Map<String, LocalModelStatus> jobs;

  /// Ids of models the user paused.
  final Set<String> paused;

  /// Pack id → its last failure.
  final Map<String, String> errors;

  /// Ids of models deleted inside the Undo window (files still there).
  final Set<String> pendingDelete;

  /// Ids of models started since nothing was downloading; one that is done
  /// stays in until every download ended, so a % over them (they download
  /// at once) only goes up.
  final Set<String> batch;

  /// A model is downloading or being checked now (one that is paused or
  /// waits for Wi-Fi isn't).
  bool get isFetching =>
      jobs.values.any((j) => j.phase == LocalModelPhase.downloading || j.phase == LocalModelPhase.checking);

  LocalModelStatus status(PhoneModelPack p) {
    final total = p.downloadBytes;
    if (pendingDelete.contains(p.id)) return LocalModelStatus(totalBytes: total);
    final job = jobs[p.id];
    if (job != null) return job;
    if (readyPacks.contains(p.id)) {
      final update = outdatedPacks.contains(p.id);
      return LocalModelStatus(
          phase: LocalModelPhase.ready,
          doneBytes: total,
          totalBytes: total,
          diskBytes: diskBytes[p.id] ?? 0,
          updateAvailable: update,
          error: update ? errors[p.id] : null);
    }
    final part = partialBytes[p.id] ?? 0;
    final error = errors[p.id];
    if (error != null) {
      return LocalModelStatus(phase: LocalModelPhase.failed, doneBytes: part, totalBytes: total, error: error);
    }
    return LocalModelStatus(
      phase: paused.contains(p.id) ? LocalModelPhase.paused : LocalModelPhase.notDownloaded,
      doneBytes: part,
      totalBytes: total,
    );
  }

  /// On the phone and checked (not inside a delete's Undo window).
  bool isReady(PhoneModelPack p) => isReadyId(p.id);

  /// [isReady] by pack id.
  bool isReadyId(String? packId) =>
      packId != null && readyPacks.contains(packId) && !pendingDelete.contains(packId);

  /// Ready with an older file: a Download updates it ([outdatedPacks]).
  bool isOutdated(PhoneModelPack p) => isReady(p) && outdatedPacks.contains(p.id);

  /// [isReady] and nothing to update: a Download has nothing to do.
  bool isCurrent(PhoneModelPack p) => isReady(p) && !outdatedPacks.contains(p.id);

  /// Speech to text can run on the phone with [model]: every pack of
  /// [phoneSpeechPackIds] is ready (Silero VAD, that model and both speaker
  /// packs; user, 2026-11-22).
  bool speechReady(LocalAsrModel model) => phoneSpeechPackIds(model)?.every(isReadyId) ?? false;

  /// The speaker packs a Download of [p] also fetches ([withSpeakerPacks]):
  /// none unless [p] is a phone speech model; only those not on the phone
  /// and not already downloading. For the size on [p]'s Download.
  List<PhoneModelPack> speakerPacksAddedTo(PhoneModelPack p, {PhoneModelFacts? facts}) => [
        for (final s in withSpeakerPacks([p], catalog, facts: facts))
          if (s.id != p.id && !isReady(s) && !status(s).active) s,
      ];

  /// Speaker detection can run: pyannote segmentation and CAM++ are ready.
  bool get speakersReady => phoneSpeakerPackIds.every(isReadyId);

  /// A local text job with the pick [modelId] (a tags or summary id; null:
  /// the default local text model) can run: its model is ready.
  bool textReady(String? modelId) => isReadyId(phoneModelFacts.textPackForPickOrDefault(modelId)?.id);

  /// Tags and gist can run on the default local text model.
  bool get tagsReady => textReady(null);

  /// Bytes the ready models take on the phone ("Using 942 MB on this phone"):
  /// what their folders hold, else the catalog size.
  int get usedBytes => catalog.where(isReady).fold(0, (sum, p) => sum + (diskBytes[p.id] ?? p.installedBytes));

  /// [usedBytes] for the screens ("942 MB").
  String get usedSize => formatModelSize(usedBytes);

  /// Models asked for and not on the phone yet: downloading, waiting,
  /// paused or failed. The Home notice shows while this isn't empty.
  Set<PhoneModelPack> get requested => {
        for (final p in catalog)
          if (!isReady(p) && (jobs.containsKey(p.id) || paused.contains(p.id) || errors.containsKey(p.id))) p,
      };

  /// [progress] over [requested] and the [batch] models already done (none
  /// when nothing was asked for).
  LocalModelsProgress get requestedProgress => progress({
        ...requested,
        for (final p in catalog)
          if (batch.contains(p.id) && isReady(p)) p,
      });

  /// [progress] over the models downloading or being checked, and the
  /// [batch] ones already done: the "Downloading 42%" of several downloads
  /// at once.
  LocalModelsProgress get downloadProgress => progress([
        for (final p in catalog)
          if ((batch.contains(p.id) && isReady(p)) ||
              const {LocalModelPhase.downloading, LocalModelPhase.checking}.contains(status(p).phase))
            p,
      ]);

  /// Where [packs] stand, as one line.
  LocalModelsProgress progress(Iterable<PhoneModelPack> packs) {
    final ids = {for (final p in packs) p.id};
    var done = 0, total = 0;
    final downloading = <PhoneModelPack>[];
    final waiting = <PhoneModelPack>[], pausedList = <PhoneModelPack>[], failed = <PhoneModelPack>[];
    var allReady = ids.isNotEmpty;
    for (final p in catalog.where((p) => ids.contains(p.id))) {
      final s = status(p);
      total += s.totalBytes;
      done += s.ready ? s.totalBytes : s.doneBytes;
      if (!s.ready) allReady = false;
      switch (s.phase) {
        case LocalModelPhase.downloading || LocalModelPhase.checking:
          downloading.add(p);
        case LocalModelPhase.waitingForWifi:
          waiting.add(p);
        case LocalModelPhase.paused:
          pausedList.add(p);
        case LocalModelPhase.failed:
          failed.add(p);
        case LocalModelPhase.notDownloaded || LocalModelPhase.ready:
          break;
      }
    }
    final phase = allReady
        ? LocalProgressPhase.ready
        : downloading.isNotEmpty
            ? LocalProgressPhase.downloading
            : waiting.isNotEmpty
                ? LocalProgressPhase.waitingForWifi
                : failed.isNotEmpty
                    ? LocalProgressPhase.failed
                    : pausedList.isNotEmpty
                        ? LocalProgressPhase.paused
                        : LocalProgressPhase.none;
    return LocalModelsProgress(
      phase: phase,
      doneBytes: done,
      totalBytes: total,
      downloading: downloading,
      waitingForWifi: waiting,
      paused: pausedList,
      failed: failed,
    );
  }

  /// Any download tapped and not finished.
  bool get busy => jobs.isNotEmpty;

  LocalModelsState copyWith({
    bool? loaded,
    bool? useMobileData,
    bool? onWifi,
    Set<String>? readyPacks,
    Set<String>? outdatedPacks,
    Map<String, int>? partialBytes,
    Map<String, int>? diskBytes,
    Map<String, LocalModelStatus>? jobs,
    Set<String>? paused,
    Map<String, String>? errors,
    Set<String>? pendingDelete,
    Set<String>? batch,
  }) =>
      LocalModelsState(
        catalog: catalog,
        loaded: loaded ?? this.loaded,
        useMobileData: useMobileData ?? this.useMobileData,
        onWifi: onWifi ?? this.onWifi,
        readyPacks: readyPacks ?? this.readyPacks,
        outdatedPacks: outdatedPacks ?? this.outdatedPacks,
        partialBytes: partialBytes ?? this.partialBytes,
        diskBytes: diskBytes ?? this.diskBytes,
        jobs: jobs ?? this.jobs,
        paused: paused ?? this.paused,
        errors: errors ?? this.errors,
        pendingDelete: pendingDelete ?? this.pendingDelete,
        batch: batch ?? this.batch,
      );
}

/// Below this a speed reads in KB/s; at or above [_wholeMegabytesPerSecond]
/// in whole MB/s.
const _bytesPerMegabyte = 1e6;
const _bytesPerKilobyte = 1e3;
const _wholeMegabytesPerSecond = 100;

/// "8.4 MB/s", "120 MB/s", "850 KB/s" (decimal, like [formatModelSize]).
String formatDownloadSpeed(double bytesPerSecond) {
  if (bytesPerSecond < _bytesPerMegabyte) return '${(bytesPerSecond / _bytesPerKilobyte).round()} KB/s';
  final mb = bytesPerSecond / _bytesPerMegabyte;
  return mb < _wholeMegabytesPerSecond ? '${mb.toStringAsFixed(1)} MB/s' : '${mb.round()} MB/s';
}

/// The download notification's line: "Downloading LFM2.5 1.2B · 42% · 309
/// MB of 736 MB · 8.4 MB/s" for one model, "Downloading 3 models · 42% ·
/// 396 MB of 942 MB · 8.4 MB/s" for several ([doneBytes] of [totalBytes]
/// over them), "Checking X-ASR…" while the only one is being checked. The
/// speed only once known ([bytesPerSecond] null: left out).
String localDownloadNotice({
  required List<String> names,
  required int doneBytes,
  required int totalBytes,
  bool checking = false,
  double? bytesPerSecond,
}) {
  if (names.length == 1 && checking) return 'Checking ${names.single}…';
  final what = names.length == 1 ? names.single : '${names.length} models';
  final done = doneBytes.clamp(0, totalBytes < 0 ? 0 : totalBytes);
  final percent = totalBytes <= 0 ? 0 : done * 100 ~/ totalBytes;
  return 'Downloading $what · $percent% · ${formatModelSize(done)} of ${formatModelSize(totalBytes)}'
      '${bytesPerSecond == null ? '' : ' · ${formatDownloadSpeed(bytesPerSecond)}'}';
}

/// Download speed over every running download, smoothed over [window]:
/// [add] the bytes fetched so far (all downloads together, only ever
/// growing) as they come; [bytesPerSecond] is the rate over the last
/// [window], or null until a second of it is known.
class DownloadSpeedMeter {
  DownloadSpeedMeter({this.window = const Duration(seconds: 5)});

  final Duration window;
  final _samples = <(DateTime, int)>[];

  void add(DateTime at, int fetchedBytes) {
    _samples.add((at, fetchedBytes));
    // Keep one sample older than the window, so the rate spans all of it.
    while (_samples.length > 2 && at.difference(_samples[1].$1) >= window) {
      _samples.removeAt(0);
    }
  }

  double? bytesPerSecond(DateTime now) {
    if (_samples.length < 2) return null;
    final (firstAt, firstBytes) = _samples.first;
    final (_, lastBytes) = _samples.last;
    final span = now.difference(firstAt);
    if (span < const Duration(seconds: 1)) return null;
    // Nothing new for a whole window: stalled.
    if (now.difference(_samples.last.$1) >= window) return 0;
    return (lastBytes - firstBytes) * Duration.microsecondsPerSecond / span.inMicroseconds;
  }

  void reset() => _samples.clear();
}
