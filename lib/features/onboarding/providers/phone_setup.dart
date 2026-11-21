// What setup needs from phone AI (1.1.8, HANDOFF 6.1 "three branches"):
// where AI runs, the model downloads and the GPU check.
//
// STAND-IN (P6, 2026-11-22): P3's providers (lib/features/local_ai/providers/
// ai_place.dart, local_models_provider.dart + local_models_state.dart,
// local_gpu.dart, local_ai_settings_provider.dart) weren't committed when
// setup was built. [AiPlace], [LocalModelPhase], [LocalModelStatus] and
// [GpuCheckPhase] below have P3's names and shapes. When P3's files land:
// replace these four with `export '…' show …` of P3's, make
// [phoneSetupProvider] call `aiPlaceProvider.notifier.set` / `loadAiPlace`
// and `localModelsProvider.notifier`, `localGpuCheckProvider.notifier
// .checkForSetup()`, and make [phoneSetupViewProvider] watch
// `localModelsProvider`, `localGpuCheckProvider` and
// `localAiSettingsProvider` (NOTES.md "1.1.8 onboarding (P6)"). Until then
// the stand-in saves only the answer (PrefKeys.aiPlace) and the Download
// step's buttons stay off (nothing can download yet).

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/config/pref_keys.dart';

/// Where AI runs (setup's first question on a phone that can run phone AI).
enum AiPlace {
  /// Transcripts, speakers, tags and gist on the phone; no key, no
  /// data-use agreement.
  phone,

  /// Everything in the cloud with the user's own key (1.1.7). Setup's
  /// default (user decision 2026-11-21).
  cloud,

  /// The phone for transcripts and tags, the cloud for summaries and Ask.
  both;

  /// Speech to text and tags may run on the phone.
  bool get usesPhone => this != AiPlace.cloud;
}

/// Where one model's download stands.
enum LocalModelPhase { notDownloaded, downloading, checking, waitingForWifi, paused, ready, failed }

@immutable
class LocalModelStatus {
  const LocalModelStatus({
    this.phase = LocalModelPhase.notDownloaded,
    this.doneBytes = 0,
    this.totalBytes = 0,
    this.onMobileData = false,
    this.error,
  });

  final LocalModelPhase phase;
  final int doneBytes;
  final int totalBytes;

  /// Downloading over mobile data (the user allowed it).
  final bool onMobileData;

  /// Why it failed, worded for the user.
  final String? error;

  double get fraction => totalBytes <= 0 ? 0 : (doneBytes / totalBytes).clamp(0.0, 1.0);
  bool get ready => phase == LocalModelPhase.ready;
  bool get active =>
      phase == LocalModelPhase.downloading ||
      phase == LocalModelPhase.checking ||
      phase == LocalModelPhase.waitingForWifi;
  bool get started => active || phase == LocalModelPhase.paused;

  @override
  bool operator ==(Object other) =>
      other is LocalModelStatus &&
      other.phase == phase &&
      other.doneBytes == doneBytes &&
      other.totalBytes == totalBytes &&
      other.onMobileData == onMobileData &&
      other.error == error;

  @override
  int get hashCode => Object.hash(phase, doneBytes, totalBytes, onMobileData, error);
}

/// The GPU check (runs once on the Download step).
enum GpuCheckPhase { unknown, checking, ok, failed }

/// The GPU check as setup shows it: the phase and what the check found.
typedef SetupGpu = ({GpuCheckPhase phase, String? renderer, String? openClVersion, bool noGpu});

/// What the Download step shows.
@immutable
class PhoneSetupView {
  const PhoneSetupView({
    required this.status,
    this.loaded = false,
    this.useMobileData = false,
    this.tagsOnGpu = false,
    this.gpu = noGpuCheck,
  });

  static const SetupGpu noGpuCheck = (phase: GpuCheckPhase.unknown, renderer: null, openClVersion: null, noGpu: false);

  /// Until the model folder is read: nothing on the phone yet, and the
  /// Download buttons wait.
  static final notLoaded = PhoneSetupView(status: (_) => const LocalModelStatus());

  final LocalModelStatus Function(PhoneModelPack) status;

  /// The model folder was read (the buttons wait for it).
  final bool loaded;
  final bool useMobileData;

  /// Tags run on the GPU (Settings › Local inference); the CPU by default.
  final bool tagsOnGpu;
  final SetupGpu gpu;
}

/// What setup asks phone AI to do.
abstract class PhoneSetup {
  /// Where AI runs now (a replay starts there).
  Future<AiPlace> loadPlace();

  /// Saves where AI runs (and moves the speech and tag picks with it).
  Future<void> savePlace(AiPlace place);

  /// Starts [packs] (tap-only; Wi-Fi only unless mobile data is allowed).
  Future<void> download(List<PhoneModelPack> packs);
  void pause(PhoneModelPack pack);
  void resume(PhoneModelPack pack);
  Future<void> setUseMobileData(bool on);

  /// The GPU check, once per app run however often the step opens.
  Future<void> checkGpuForSetup();
}

/// Stand-in until P3's providers land (see the top of this file): saves
/// the answer only.
class _SavedPlaceOnly implements PhoneSetup {
  const _SavedPlaceOnly();

  @override
  Future<AiPlace> loadPlace() async {
    final prefs = await SharedPreferences.getInstance();
    return AiPlace.values.asNameMap()[prefs.getString(PrefKeys.aiPlace)] ?? AiPlace.cloud;
  }

  @override
  Future<void> savePlace(AiPlace place) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(PrefKeys.aiPlace, place.name);
  }

  // The Download step keeps its buttons off while [PhoneSetupView.loaded]
  // is false, so these can't be reached from setup yet.
  @override
  Future<void> download(List<PhoneModelPack> packs) =>
      throw UnsupportedError('Phone model downloads aren’t wired into setup yet (P3).');
  @override
  void pause(PhoneModelPack pack) => throw UnsupportedError('Phone model downloads aren’t wired into setup yet (P3).');
  @override
  void resume(PhoneModelPack pack) => throw UnsupportedError('Phone model downloads aren’t wired into setup yet (P3).');
  @override
  Future<void> setUseMobileData(bool on) =>
      throw UnsupportedError('Phone model downloads aren’t wired into setup yet (P3).');

  /// No GPU check yet: the step shows no GPU line.
  @override
  Future<void> checkGpuForSetup() async {}
}

final phoneSetupProvider = Provider<PhoneSetup>((ref) => const _SavedPlaceOnly());

final phoneSetupViewProvider = Provider<PhoneSetupView>((ref) => PhoneSetupView.notLoaded);

/// "0.6 MB", "28 MB", "1.21 GB": under 10 MB one decimal, from a GB two.
String formatModelSize(int bytes) {
  const mb = 1000 * 1000, gb = 1000 * mb;
  if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(2)} GB';
  final inMb = bytes / mb;
  return inMb < 10 ? '${inMb.toStringAsFixed(1)} MB' : '${inMb.round()} MB';
}

/// Bytes on the phone once [packs] are installed (each counted once).
int installedBytesOf(Iterable<PhoneModelPack> packs) => {...packs}.fold(0, (sum, p) => sum + p.installedBytes);
