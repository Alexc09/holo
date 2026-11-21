// Where AI runs (1.1.8, from holo v2): one setting (phone / cloud / both)
// that drives where speech to text and tags run, and whether summaries,
// chat and Ask can run at all (HANDOFF 6.12-6.14).
//
// How it maps onto the per-job model picks (so job routing keeps reading
// model ids, as before):
// - phone / both: the speech-to-text pick is "On this phone"
//   (AppConstants.transcriptionModelLocal) and the tag pick is LFM2.5 on the
//   phone (AppConstants.tagModelLocal). The cloud picks they replace are
//   remembered (PrefKeys.cloudTranscriptionModel / cloudTagModel).
// - cloud: the remembered cloud picks come back (or the text provider's
//   defaults).
// - In Both a job whose phone models aren't on the phone runs on the
//   remembered cloud model ([transcribesOnPhone], [resolveTagModel]); On this
//   phone never uses the cloud.
// - Summaries, chat and Ask always use the cloud picks; On this phone turns
//   them off ([cloudAiLockProvider]).
// Cloud stays the default (user, 2026-11-21): someone upgrading from 1.1.7
// has no saved place, so [loadAiPlace] says cloud and holo behaves exactly
// as 1.1.7 until they opt in. A phone that can't run phone AI
// (PhoneAiSupport) is always cloud.
// local_ai must not import features/settings (test/architecture_layering_
// test.dart), so Settings passes in what this needs: [aiModelPicksProvider]
// and [cloudKeyReadyProvider] (aiPlaceSettingsOverrides in
// features/settings/providers/ai_place_settings.dart, added in main.dart).
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/phone_model_facts.dart';
import '../../../core/config/pref_keys.dart';
import '../../../core/local_ai/local_model_store.dart';
import '../../../core/local_ai/phone_ai_support.dart';
import '../../../core/services/key_health.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/pricing.dart';
import '../services/local_ai.dart';
import 'local_ai_settings_provider.dart';
import 'local_models_provider.dart';

/// Where AI runs (setup's first question, Settings › Local inference).
enum AiPlace {
  /// Transcripts, speakers, tags and gist on the phone; no key, no data-use
  /// agreement; no summaries, chat or Ask.
  phone,

  /// Everything in the cloud with the user's own key (holo up to 1.1.7, and
  /// the default).
  cloud,

  /// The phone for transcripts and tags, the cloud for summaries and Ask.
  both;

  /// "On this phone" · "In the cloud" · "Phone and cloud".
  String get label => switch (this) {
        AiPlace.phone => 'On this phone',
        AiPlace.cloud => 'In the cloud',
        AiPlace.both => 'Phone and cloud',
      };

  /// Speech to text and tags may run on the phone.
  bool get usesPhone => this != AiPlace.cloud;
}

/// Where one kind of job runs now.
enum JobPlace {
  phone,
  cloud,

  /// Can't run: On this phone with its model not downloaded (speech, tags),
  /// or summaries / chat / Ask while AI runs on this phone only.
  none,
}

/// Why summaries, chat and Ask are locked.
enum CloudAiLock {
  /// They can run.
  open,

  /// No key for the summary or the chat model while speech runs on the
  /// phone, or AI runs on this phone only: "Summaries need a cloud key".
  needsKey,

  /// AI runs on this phone only and a key is saved: "AI is set to run on
  /// this phone only…".
  phoneOnly,
}

/// Where each job runs, from [aiPlaceProvider] and the models on the phone.
class AiRouting {
  const AiRouting({
    required this.place,
    required this.speech,
    required this.tags,
    required this.summaries,
    required this.lock,
  });

  /// Everything in the cloud: 1.1.7's behaviour.
  static const cloud = AiRouting(
    place: AiPlace.cloud,
    speech: JobPlace.cloud,
    tags: JobPlace.cloud,
    summaries: JobPlace.cloud,
    lock: CloudAiLock.open,
  );

  final AiPlace place;

  /// Speech to text (and speakers).
  final JobPlace speech;

  /// Tags and the one-line gist.
  final JobPlace tags;

  /// Summaries, chat and Ask: cloud, or none on this phone only.
  final JobPlace summaries;
  final CloudAiLock lock;

  /// Where AI runs uses the phone ("Phone AI is off" when false).
  bool get phoneAiOn => place.usesPhone;

  @override
  bool operator ==(Object other) =>
      other is AiRouting &&
      other.place == place &&
      other.speech == speech &&
      other.tags == tags &&
      other.summaries == summaries &&
      other.lock == lock;

  @override
  int get hashCode => Object.hash(place, speech, tags, summaries, lock);
}

/// [place]'s rule for a phone-capable job: the cloud when AI runs there;
/// the phone when its models are [ready]; else Both falls back to the
/// cloud and On this phone can't run it.
JobPlace localJobPlace(AiPlace place, {required bool ready}) => switch (place) {
      AiPlace.cloud => JobPlace.cloud,
      _ when ready => JobPlace.phone,
      AiPlace.both => JobPlace.cloud,
      AiPlace.phone => JobPlace.none,
    };

AiPlace? _parse(String? saved) => AiPlace.values.asNameMap()[saved];

/// The saved place. Nothing saved (a 1.1.7 user, or setup not finished):
/// worked out from the speech pick, so only a phone that already picked the
/// phone model gets phone AI (with a key = Both, without = phone); anyone
/// else is in the cloud. Always cloud where phone AI can't run.
Future<AiPlace> loadAiPlace({PhoneAiSupport? support}) async {
  if (!await (support ?? PhoneAiSupport.instance).isAvailable()) return AiPlace.cloud;
  final prefs = await SharedPreferences.getInstance();
  final saved = _parse(prefs.getString(PrefKeys.aiPlace));
  if (saved != null) return saved;
  if (!isLocalTranscriptionModel(prefs.getString(PrefKeys.defaultTranscriptionModel))) return AiPlace.cloud;
  return await _hasCloudKey() ? AiPlace.both : AiPlace.phone;
}

/// Settings' secure storage (settings_provider's secureStorage, the same
/// options as CustomModelKeys'): local_ai can't import Settings.
const _keyStorage = FlutterSecureStorage(aOptions: AndroidOptions(encryptedSharedPreferences: true));

/// A key is saved for a one-key cloud provider.
Future<bool> _hasCloudKey() async {
  final saved = await _keyStorage.readAll();
  return ApiProvider.keyed.any((p) => (saved[p.secureStorageKey] ?? '').trim().isNotEmpty);
}

/// The cloud speech-to-text model a job uses when it doesn't run on the
/// phone: the one picked last, else the text provider's default (Gemini's
/// for a provider without speech to text).
Future<String> cloudTranscriptionModel() async {
  final prefs = await SharedPreferences.getInstance();
  final saved = prefs.getString(PrefKeys.cloudTranscriptionModel);
  if (saved != null && !isLocalTranscriptionModel(saved)) return saved;
  final text = ApiProvider.fromId(prefs.getString(PrefKeys.textProvider)) ?? ApiProvider.gemini;
  return AppConstants.defaultTranscriptionModelFor(text.speech ? text : ApiProvider.gemini);
}

/// The cloud tag model, picked last or the text provider's default.
Future<String> cloudTagModel() async {
  final prefs = await SharedPreferences.getInstance();
  final saved = prefs.getString(PrefKeys.cloudTagModel);
  if (saved != null && !isLocalTagModel(saved)) return saved;
  final text = ApiProvider.fromId(prefs.getString(PrefKeys.textProvider)) ?? ApiProvider.gemini;
  return AppConstants.defaultTagModelFor(text);
}

/// The tag model a job runs with for the pick [picked]: LFM2.5 whenever AI
/// runs on this phone only (whatever the pick says: a restored backup, a
/// kill mid-switch); in Both, the cloud one while LFM2.5 isn't on the phone.
/// Else [picked].
Future<String> resolveTagModel(String picked, {Future<LocalModelStore> Function() store = LocalModelStore.open}) async {
  final place = await loadAiPlace();
  if (place == AiPlace.phone) return AppConstants.tagModelLocal;
  if (!isLocalTagModel(picked) || place != AiPlace.both) return picked;
  final tagsPack = phoneModelFacts.tagsPack;
  try {
    return tagsPack != null && (await store()).isReady(tagsPack) ? picked : await cloudTagModel();
  } catch (e) {
    // No model folder to look in: the phone job says what is missing.
    if (kDebugMode) debugPrint('[AiPlace] no model folder: $e');
    return picked;
  }
}

/// Where AI runs = On this phone: nothing goes to a cloud AI. The backstop
/// under every cloud job (summaries, chat and Ask, a cloud transcript),
/// whatever the screens offer. False for everyone in the cloud (1.1.7).
Future<bool> cloudAiOff() async => await loadAiPlace() == AiPlace.phone;

/// The place read before the first frame (main.dart overrides this with
/// [primeAiPlace]'s answer), so [AiPlaceNotifier] starts from it. Null in
/// tests and until read: the notifier starts in the cloud and reads the
/// saved place.
final primedAiPlaceProvider = Provider<AiPlace?>((ref) => null);

/// Reads Where AI runs before the app's first frame (main), and puts the
/// speech and tag picks back in line with it (a kill between saving the
/// place and the picks). Returns it for [primedAiPlaceProvider]. Cloud for
/// a 1.1.7 user: nothing changes for them.
Future<AiPlace> primeAiPlace() async {
  final place = await loadAiPlace();
  await alignPicksToAiPlace(place: place);
  return place;
}

/// A restored backup or imported settings file brings its own speech and
/// tag picks, but Where AI runs stays as it was on this phone: the picks
/// move back in line with it, as [AiPlaceNotifier.set] does. In the cloud
/// with cloud picks (every 1.1.7 user) nothing is written.
Future<void> alignPicksToAiPlace({AiPlace? place}) async =>
    _movePicks(place ?? await loadAiPlace(), const PrefsAiModelPicks());

/// Puts the speech and tag picks in line with [where]: the phone models in
/// phone / both (the cloud picks they replace are remembered), the
/// remembered cloud models in the cloud. Writes nothing when they already
/// match.
Future<void> _movePicks(AiPlace where, AiModelPicks picks) async {
  final prefs = await SharedPreferences.getInstance();
  final (:speech, :tags) = await picks.read();
  if (where.usesPhone) {
    if (!isLocalTranscriptionModel(speech)) {
      if (speech != null) await prefs.setString(PrefKeys.cloudTranscriptionModel, speech);
      await picks.setSpeech(ApiProvider.local, AppConstants.transcriptionModelLocal);
    }
    if (!isLocalTagModel(tags)) {
      if (tags != null) await prefs.setString(PrefKeys.cloudTagModel, tags);
      await picks.setTags(AppConstants.tagModelLocal);
    }
    return;
  }
  if (isLocalTranscriptionModel(speech)) {
    final cloud = await cloudTranscriptionModel();
    await picks.setSpeech(_providerOf(cloud), cloud);
  }
  if (isLocalTagModel(tags)) await picks.setTags(await cloudTagModel());
}

/// The speech-to-text and tag picks Where AI runs moves. Settings' own
/// (SettingsAiModelPicks) also updates its screens; [PrefsAiModelPicks]
/// writes the saved values only (before the first frame, and in tests).
abstract class AiModelPicks {
  /// The picks now (null: none saved).
  Future<({String? speech, String? tags})> read();

  /// Speech to text runs with [modelId] from [provider].
  Future<void> setSpeech(ApiProvider provider, String modelId);

  /// Tags and the gist run with [modelId].
  Future<void> setTags(String modelId);
}

/// The picks as saved (PrefKeys), the same keys Settings reads.
class PrefsAiModelPicks implements AiModelPicks {
  const PrefsAiModelPicks();

  @override
  Future<({String? speech, String? tags})> read() async {
    final prefs = await SharedPreferences.getInstance();
    return (
      speech: prefs.getString(PrefKeys.defaultTranscriptionModel),
      tags: prefs.getString(PrefKeys.defaultTagModel),
    );
  }

  @override
  Future<void> setSpeech(ApiProvider provider, String modelId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(PrefKeys.voiceProvider, provider.id);
    await prefs.setString(PrefKeys.defaultTranscriptionModel, modelId);
  }

  @override
  Future<void> setTags(String modelId) async =>
      (await SharedPreferences.getInstance()).setString(PrefKeys.defaultTagModel, modelId);
}

/// The picks [AiPlaceNotifier] moves: Settings' in the app (main.dart),
/// else the saved values only.
final aiModelPicksProvider = Provider<AiModelPicks>((ref) => const PrefsAiModelPicks());

/// A summary or a chat model has its key (Settings works it out, from its
/// picks, the custom models and the saved keys; main.dart). Null until
/// Settings has loaded, or without it: summaries count as open.
final cloudKeyReadyProvider = Provider<bool?>((ref) => null);

ApiProvider _providerOf(String modelId) => ApiProvider.fromId(ApiPricing.getProvider(modelId)) ?? ApiProvider.gemini;

/// Where AI runs, saved at once. [AiPlaceNotifier.set] also writes the
/// speech and tag picks (see the top of this file).
class AiPlaceNotifier extends StateNotifier<AiPlace> {
  /// Starts from the place read before the first frame
  /// ([primedAiPlaceProvider]), else in the cloud until the saved one is
  /// read.
  AiPlaceNotifier(Ref ref, {AiPlace? primed})
      : _ref = ref,
        super(primed ?? AiPlace.cloud) {
    _load();
  }

  /// Tests: stays at [place] (set / picks only change the value, nothing is
  /// saved). `aiPlaceProvider.overrideWith((ref) => AiPlaceNotifier.fixed(AiPlace.phone))`.
  AiPlaceNotifier.fixed(super.place)
      : _ref = null,
        _touched = true;

  final Ref? _ref;
  bool _touched = false;

  Future<void> _load() async {
    final place = await loadAiPlace();
    if (mounted && !_touched) state = place;
  }

  /// Saves [place] and moves the speech and tag picks with it. Never moves
  /// to the phone where phone AI can't run.
  Future<void> set(AiPlace place) async {
    final ref = _ref;
    if (place.usesPhone && ref != null && !await PhoneAiSupport.instance.isAvailable()) {
      throw StateError('Phone AI was offered on a phone that can\'t run it (PhoneAiSupport is false)');
    }
    _touched = true;
    if (mounted) state = place;
    if (ref == null) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(PrefKeys.aiPlace, place.name);
    await _movePicks(place, ref.read(aiModelPicksProvider));
  }

  /// Models & defaults › Transcription picked [modelId]. A cloud model while
  /// AI uses the phone moves AI to the cloud; the phone model while in the
  /// cloud turns on Phone and cloud. True when the place moved (the toast
  /// says so).
  Future<bool> pickSpeechModel(String modelId) => _pick(modelId, isSpeech: true);

  /// Models & defaults › Tagging picked [modelId]; as [pickSpeechModel].
  Future<bool> pickTagModel(String modelId) => _pick(modelId, isSpeech: false);

  Future<bool> _pick(String modelId, {required bool isSpeech}) async {
    final ref = _ref;
    if (ref == null) return false;
    final picks = ref.read(aiModelPicksProvider);
    final isPhoneModel = isSpeech ? isLocalTranscriptionModel(modelId) : isLocalTagModel(modelId);
    if (!isPhoneModel && state == AiPlace.cloud) {
      if (isSpeech) {
        await picks.setSpeech(_providerOf(modelId), modelId);
      } else {
        await picks.setTags(modelId);
      }
      return false;
    }
    if (isPhoneModel) {
      if (state.usesPhone) return false;
      await set(AiPlace.both);
      return true;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(isSpeech ? PrefKeys.cloudTranscriptionModel : PrefKeys.cloudTagModel, modelId);
    await set(AiPlace.cloud);
    return true;
  }
}

final aiPlaceProvider = StateNotifierProvider<AiPlaceNotifier, AiPlace>(
    (ref) => AiPlaceNotifier(ref, primed: ref.read(primedAiPlaceProvider)));

/// Speech to text's place now (also used by [cloudAiLockProvider]). In the
/// cloud it never looks at the phone's models, so a 1.1.7 user never even
/// starts the download notifier.
final _speechPlaceProvider = Provider<JobPlace>((ref) {
  final place = ref.watch(aiPlaceProvider);
  if (place == AiPlace.cloud) return JobPlace.cloud;
  final models = ref.watch(localModelsProvider);
  final asr = ref.watch(localAiSettingsProvider.select((s) => s?.asrModel)) ?? LocalAsrModel.xasr;
  // Until the store was read, count the models as there (no flash of "Add a
  // key" on start).
  return localJobPlace(place, ready: !models.loaded || models.speechReady(asr));
});

/// Whether summaries, chat and Ask can run (HANDOFF 6.13 "Summary, Chat and
/// Ask locked"). Always open in the cloud.
final cloudAiLockProvider = Provider<CloudAiLock>((ref) {
  final place = ref.watch(aiPlaceProvider);
  if (place == AiPlace.cloud) return CloudAiLock.open;
  final hasKey = ref.watch(cloudKeyReadyProvider);
  if (hasKey == null) return CloudAiLock.open;
  if (place == AiPlace.phone) return hasKey ? CloudAiLock.phoneOnly : CloudAiLock.needsKey;
  return !hasKey && ref.watch(_speechPlaceProvider) == JobPlace.phone ? CloudAiLock.needsKey : CloudAiLock.open;
});

/// Where each job runs now: the one value screens read. [AiRouting.cloud]
/// in the cloud, whatever is on the phone.
final aiRoutingProvider = Provider<AiRouting>((ref) {
  final place = ref.watch(aiPlaceProvider);
  if (place == AiPlace.cloud) return AiRouting.cloud;
  final models = ref.watch(localModelsProvider);
  return AiRouting(
    place: place,
    speech: ref.watch(_speechPlaceProvider),
    tags: localJobPlace(place, ready: !models.loaded || models.tagsReady),
    summaries: place == AiPlace.phone ? JobPlace.none : JobPlace.cloud,
    lock: ref.watch(cloudAiLockProvider),
  );
});
