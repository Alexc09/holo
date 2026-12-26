// Where AI runs (1.1.8): one setting (phone / cloud / both)
// that says which per-job model picks are allowed.
//
// Job routing keeps reading the per-job model ids (speech, tags, summaries,
// chat); the place only bounds them:
// - phone: nothing leaves the phone. Speech is "On this phone"
//   (AppConstants.transcriptionModelLocal), tags a local text model (the
//   picked one, else the default: Qwen3.5 0.8B fine-tuned); summaries run
//   only with a local summary pick; chat and Ask are off
//   ([cloudAiLockProvider]).
// - cloud: every pick is a cloud model.
// - both: every job has its own pick, phone or cloud, and one pick never
//   changes another. A phone pick whose models aren't on the phone waits
//   for them and says so, with Download; it never quietly runs on a cloud
//   model ([phoneSpeechMissing], [resolveTagModel]; LESSONS rules 3 and 6).
// Going to phone or cloud by hand moves the speech and tag picks, and On
// this phone the Summaries pick too ([AiPlaceNotifier.set]; the cloud picks
// they replace are remembered in PrefKeys.cloudTranscriptionModel /
// cloudTagModel / cloudSummaryModel); entering Both from
// Settings keeps every pick. A pick the place doesn't allow widens it to
// Both (features/settings/services/model_pick.dart); the place never
// narrows by itself.
// Cloud stays the default: someone upgrading from 1.1.7
// has no saved place, so [loadAiPlace] says cloud and holo behaves exactly
// as 1.1.7 until they opt in. A phone that can't run phone AI
// (PhoneAiSupport) is always cloud.
// local_ai must not import features/settings (test/architecture_layering_
// test.dart), so Settings passes in what this needs: [aiModelPicksProvider],
// [cloudKeyReadyProvider] and [summaryKeyReadyProvider] (aiPlaceSettingsOverrides in
// features/settings/providers/ai_place_settings.dart, added in main.dart).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/app_text.dart';
import '../../../core/config/custom_models.dart';
import '../../../core/config/pref_keys.dart';
import '../../../core/local_ai/phone_ai_support.dart';
import '../../../core/services/key_health.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/pricing.dart';
import '../services/local_ai.dart';
import 'local_ai_settings_provider.dart';
import 'local_models_provider.dart';

/// Where AI runs (setup's first question, Settings › Local inference).
enum AiPlace {
  /// Transcripts, speakers, tags, gist and phone summaries; nothing leaves
  /// the phone: no key, no data-use agreement, no chat or Ask.
  phone,

  /// Everything in the cloud with the user's own key (holo up to 1.1.7, and
  /// the default).
  cloud,

  /// Each job on its own pick, phone or cloud (chat and Ask: the cloud).
  both;

  /// "On this phone" · "In the cloud" · "Both".
  String get label => switch (this) {
        AiPlace.phone => 'On this phone',
        AiPlace.cloud => 'In the cloud',
        AiPlace.both => AppText.aiPlaceBoth,
      };

  /// Speech to text and tags may run on the phone.
  bool get usesPhone => this != AiPlace.cloud;
}

/// Where one kind of job runs now.
enum JobPlace {
  phone,
  cloud,

  /// Can't run: a phone pick with its models not downloaded (speech, tags;
  /// On this phone or Both), or summaries / chat / Ask while AI runs on
  /// this phone only.
  none,
}

/// Why summaries, chat and Ask are locked.
enum CloudAiLock {
  /// They can run.
  open,

  /// No key for the job's own model (chat and Ask: the chat model;
  /// summaries: the summary model) in Both, whatever the other picks are
  /// (one pick never moves another): "… needs a cloud key", and the
  /// Summary tab offers the phone.
  needsKey,

  /// AI runs on this phone only, key or not: "AI runs on this phone only"
  /// with Switch to Both (never "needs a cloud key": a key alone wouldn't
  /// help; after Switch to Both a missing key shows as [needsKey]).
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

  /// Summaries: the phone with the phone summary pick, else the cloud (none
  /// on this phone only). Chat and Ask: [lock].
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

/// [place]'s rule for a job picked on the phone: the cloud when AI runs
/// there; the phone when its models are [ready]; else it can't run yet
/// (Both too: nothing goes to a cloud model in its place).
JobPlace localJobPlace(AiPlace place, {required bool ready}) => switch (place) {
      AiPlace.cloud => JobPlace.cloud,
      _ when ready => JobPlace.phone,
      _ => JobPlace.none,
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
  final text = ApiProvider.fromId(prefs.getString(PrefKeys.textProvider)) ?? ApiProvider.gemini;
  // Also when that provider has ended its model: the job then says so. holo
  // never moves speech to another provider by itself.
  final fallback = AppConstants.defaultTranscriptionModelFor(text.speech ? text : ApiProvider.gemini);
  if (saved == null || isLocalTranscriptionModel(saved)) return fallback;
  return _offeredModel(saved, fallback, {for (final m in AppConstants.transcriptionModels) m.id});
}

/// A remembered pick [saved] while it is one of the [offered] ids; else its
/// replacement (it was retired since), or [fallback] (a deleted custom
/// model), as Settings does with its own picks.
String _offeredModel(String saved, String fallback, Set<String> offered) {
  if (offered.contains(saved)) return saved;
  final replacement = AppConstants.replacementModelId(saved, fallback);
  return offered.contains(replacement) ? replacement : fallback;
}

/// [_offeredModel] for a text model: built in or one of the user's own.
String _offeredTextModel(String saved, String fallback) => _offeredModel(saved, fallback, {
      for (final m in AppConstants.availableModels) m.id,
      for (final m in CustomModelStore.models) m.id,
    });

/// The cloud tag model, picked last or the text provider's default.
Future<String> cloudTagModel() async {
  final prefs = await SharedPreferences.getInstance();
  final saved = prefs.getString(PrefKeys.cloudTagModel);
  final text = ApiProvider.fromId(prefs.getString(PrefKeys.textProvider)) ?? ApiProvider.gemini;
  final fallback = AppConstants.defaultTagModelFor(text);
  return saved == null || isLocalTagModel(saved) ? fallback : _offeredTextModel(saved, fallback);
}

/// The tag model a job runs with for the pick [picked]: a local text model
/// whenever AI runs on this phone only ([picked] when it is one, else the
/// default local text model's: a restored backup, a kill mid-switch); else
/// [picked]. In Both a phone pick stays the phone's while its model isn't on
/// the phone: each tag job then says the tags model isn't downloaded, with
/// Download, and sends nothing (never a quiet cloud run).
Future<String> resolveTagModel(String picked) async =>
    await loadAiPlace() == AiPlace.phone && !isLocalTagModel(picked) ? defaultLocalTagModel() : picked;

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
/// tag picks, but Where AI runs stays as it was on this phone: in the cloud
/// or on this phone only the picks move back in line with it, as
/// [AiPlaceNotifier.set] does. Both allows every pick, so nothing moves
/// there (a start-up must never undo a cloud pick made in Both). In the
/// cloud with cloud picks (every 1.1.7 user) nothing is written.
Future<void> alignPicksToAiPlace({AiPlace? place}) async {
  final where = place ?? await loadAiPlace();
  if (where == AiPlace.both) return;
  await _movePicks(where, const PrefsAiModelPicks());
}

/// Puts the speech and tag picks in line with [where]: the phone models in
/// phone / both (the cloud picks they replace are remembered; Both only
/// from a first setup), the
/// remembered cloud models in the cloud. On this phone only the Summaries
/// pick becomes the phone summary model too (no cloud summary runs there;
/// QA 1.1.8 N1), its cloud pick remembered for the way back. Writes nothing
/// when they already match.
Future<void> _movePicks(AiPlace where, AiModelPicks picks) async {
  final prefs = await SharedPreferences.getInstance();
  final (:speech, :tags, :summary) = await picks.read();
  if (where.usesPhone) {
    if (!isLocalTranscriptionModel(speech)) {
      if (speech != null) await prefs.setString(PrefKeys.cloudTranscriptionModel, speech);
      await picks.setSpeech(ApiProvider.local, AppConstants.transcriptionModelLocal);
    }
    if (!isLocalTagModel(tags)) {
      if (tags != null) await prefs.setString(PrefKeys.cloudTagModel, tags);
      await picks.setTags(defaultLocalTagModel());
    }
    if (where == AiPlace.phone && !isLocalSummaryModel(summary)) {
      if (summary != null) await prefs.setString(PrefKeys.cloudSummaryModel, summary);
      await picks.setSummary(defaultLocalSummaryModel());
    }
    return;
  }
  if (isLocalTranscriptionModel(speech)) {
    final cloud = await cloudTranscriptionModel();
    await picks.setSpeech(_providerOf(cloud), cloud);
  }
  if (isLocalTagModel(tags)) await picks.setTags(await cloudTagModel());
  // The phone summary model has no place in the cloud: the cloud summary
  // pick made last comes back, else the text provider's model (onboarding's
  // default for summaries).
  if (isLocalSummaryModel(summary)) await picks.setSummary(await _cloudSummaryModel());
}

Future<String> _cloudSummaryModel() async {
  final prefs = await SharedPreferences.getInstance();
  final saved = prefs.getString(PrefKeys.cloudSummaryModel);
  final text = ApiProvider.fromId(prefs.getString(PrefKeys.textProvider)) ?? ApiProvider.gemini;
  final fallback = AppConstants.defaultTextModelFor(text);
  return saved == null || isLocalSummaryModel(saved) ? fallback : _offeredTextModel(saved, fallback);
}

/// The speech-to-text and tag picks Where AI runs moves (and a phone
/// summary pick, on the way to the cloud). Settings' own
/// (SettingsAiModelPicks) also updates its screens; [PrefsAiModelPicks]
/// writes the saved values only (before the first frame, and in tests).
abstract class AiModelPicks {
  /// The picks now (null: none saved).
  Future<({String? speech, String? tags, String? summary})> read();

  /// Speech to text runs with [modelId] from [provider].
  Future<void> setSpeech(ApiProvider provider, String modelId);

  /// Tags and the gist run with [modelId].
  Future<void> setTags(String modelId);

  /// Summaries run with [modelId].
  Future<void> setSummary(String modelId);
}

/// The picks as saved (PrefKeys), the same keys Settings reads.
class PrefsAiModelPicks implements AiModelPicks {
  const PrefsAiModelPicks();

  @override
  Future<({String? speech, String? tags, String? summary})> read() async {
    final prefs = await SharedPreferences.getInstance();
    return (
      speech: prefs.getString(PrefKeys.defaultTranscriptionModel),
      tags: prefs.getString(PrefKeys.defaultTagModel),
      summary: prefs.getString(PrefKeys.defaultSummaryModel),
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

  @override
  Future<void> setSummary(String modelId) async =>
      (await SharedPreferences.getInstance()).setString(PrefKeys.defaultSummaryModel, modelId);
}

/// The picks [AiPlaceNotifier] moves: Settings' in the app (main.dart),
/// else the saved values only.
final aiModelPicksProvider = Provider<AiModelPicks>((ref) => const PrefsAiModelPicks());

/// The chat model (chat and Ask) has its key (Settings works it out, from
/// its pick, the custom models and the saved keys; main.dart). Only the
/// chat pick counts (QA 1.1.8 B1: a summary key opened chat, and a keyless
/// summary pick hid it). Null until Settings has loaded, or without it:
/// open.
final cloudKeyReadyProvider = Provider<bool?>((ref) => null);

/// The Summaries pick has its key (Settings answers, main.dart; the phone
/// summary model needs none). Without Settings: as [cloudKeyReadyProvider].
final summaryKeyReadyProvider = Provider<bool?>((ref) => ref.watch(cloudKeyReadyProvider));

/// The Summaries pick is a local summary model (Qwen's or LFM's,
/// isLocalSummaryModel; Settings answers, main.dart). False without
/// Settings.
final summaryOnPhoneProvider = Provider<bool>((ref) => false);

/// The Tags and gists pick (Settings answers, main.dart), so the tags job's
/// place follows the picked local text model's download. Null without
/// Settings: the default local text model.
final tagModelPickProvider = Provider<String?>((ref) => null);

/// The Speech to text pick is the phone's ("On this phone"; Settings
/// answers, main.dart). Null without Settings: counted as the phone's.
final speechPickOnPhoneProvider = Provider<bool?>((ref) => null);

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

  /// Saves [place]. Going to phone or cloud moves the speech and tag picks
  /// with it; so does Both from a first setup. [movePicks] false keeps every
  /// pick as it is, and every other way into Both passes it (Both never
  /// changes the picks you have): Settings' Where AI runs, Local inference's
  /// Use Both, a setup replay, a widen to Both and its Undo (model_pick.dart). Never moves to the phone where phone AI can't run.
  Future<void> set(AiPlace place, {bool movePicks = true}) async {
    final ref = _ref;
    if (place.usesPhone && ref != null && !await PhoneAiSupport.instance.isAvailable()) {
      throw StateError('Phone AI was offered on a phone that can\'t run it (PhoneAiSupport is false)');
    }
    _touched = true;
    if (mounted) state = place;
    if (ref == null) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(PrefKeys.aiPlace, place.name);
    if (movePicks) await _movePicks(place, ref.read(aiModelPicksProvider));
  }
}

final aiPlaceProvider = StateNotifierProvider<AiPlaceNotifier, AiPlace>(
    (ref) => AiPlaceNotifier(ref, primed: ref.read(primedAiPlaceProvider)));

/// Speech to text's place now ([aiRoutingProvider]). In the
/// cloud it never looks at the phone's models, so a 1.1.7 user never even
/// starts the download notifier.
final _speechPlaceProvider = Provider<JobPlace>((ref) {
  final place = ref.watch(aiPlaceProvider);
  if (place == AiPlace.cloud) return JobPlace.cloud;
  // Both with a cloud speech pick: the cloud, whatever is on the phone.
  if (place == AiPlace.both && ref.watch(speechPickOnPhoneProvider) == false) return JobPlace.cloud;
  final models = ref.watch(localModelsProvider);
  final asr = ref.watch(localAiSettingsProvider.select((s) => s?.asrModel)) ?? LocalAsrModel.xasr;
  // Until the store was read, count the models as there (no flash of "Add a
  // key" on start).
  return localJobPlace(place, ready: !models.loaded || models.speechReady(asr));
});

/// Whether chat and Ask can run, from the chat model's key ([cloudKeyReadyProvider]). Always
/// open in the cloud.
final cloudAiLockProvider = Provider<CloudAiLock>((ref) => _lockFor(ref, ref.watch(cloudKeyReadyProvider)));

/// Whether summaries can run: open with the phone summary pick while AI
/// may use the phone, else as for chat but from the summary model's key
/// ([summaryKeyReadyProvider]).
final summaryAiLockProvider = Provider<CloudAiLock>((ref) {
  final place = ref.watch(aiPlaceProvider);
  if (place.usesPhone && ref.watch(summaryOnPhoneProvider)) return CloudAiLock.open;
  return _lockFor(ref, ref.watch(summaryKeyReadyProvider));
});

/// A cloud job's lock where AI runs now, [hasKey] saying whether its model
/// has its key (null: not known yet, open). On this phone only it is
/// [CloudAiLock.phoneOnly] whatever the key: the mode is the cause. In Both
/// only the job's own key counts, never the Speech to text pick (one pick
/// never moves another).
CloudAiLock _lockFor(Ref ref, bool? hasKey) {
  final place = ref.watch(aiPlaceProvider);
  if (place == AiPlace.phone) return CloudAiLock.phoneOnly;
  if (place == AiPlace.cloud || hasKey == null) return CloudAiLock.open;
  return hasKey ? CloudAiLock.open : CloudAiLock.needsKey;
}

/// Where each job runs now: the one value screens read. [AiRouting.cloud]
/// in the cloud, whatever is on the phone.
final aiRoutingProvider = Provider<AiRouting>((ref) {
  final place = ref.watch(aiPlaceProvider);
  if (place == AiPlace.cloud) return AiRouting.cloud;
  final models = ref.watch(localModelsProvider);
  return AiRouting(
    place: place,
    speech: ref.watch(_speechPlaceProvider),
    tags: localJobPlace(place, ready: !models.loaded || models.textReady(ref.watch(tagModelPickProvider))),
    summaries: ref.watch(summaryOnPhoneProvider)
        ? JobPlace.phone
        : place == AiPlace.phone
            ? JobPlace.none
            : JobPlace.cloud,
    lock: ref.watch(cloudAiLockProvider),
  );
});
