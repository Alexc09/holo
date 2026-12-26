// The models phone AI downloads (1.1.8), in assets/config/phone_models.json
// (how to edit it: assets/config/README.md): each pack's files with their
// pinned addresses, sizes and SHA-256s, what the pack is for, its licence
// and credit; which pack is which speech model; the local text models
// (Qwen3.5 0.8B fine-tuned, the default, and LFM2.5 1.2B; 1.1.9); and the chip
// names shown for a phone's GPU check. The code reads them through
// [phoneModelFacts]; this file only parses and checks the file.

import 'package:flutter/foundation.dart' show debugPrint, immutable;

import '../utils/constants.dart' show AppConstants, ModelCreature;
import '../utils/summary_language.dart' show kSummaryLanguages;
import '../widgets/holo_icon.dart' show HoloIcons;
import 'config_file.dart';
import 'config_reader.dart';

const phoneModelsAsset = 'assets/config/phone_models.json';

/// Every file this part reads at startup (see lib/config_files.dart).
final List<ConfigFile> phoneModelConfigFiles = [(asset: phoneModelsAsset, read: readPhoneModelFacts)];

/// The pack ids a phone may already hold files under (the folder names
/// under the model store). Changing one makes every phone download that
/// model again, so the content test pins them.
const phoneModelPackIds = ['vad', 'xasr', 'sensevoice_2024', 'diar', 'campplus', 'qwen35_08b_ft', 'lfm25_12b'];

/// The lists the packs are shown in (setup's Download step, Settings ›
/// Local inference).
enum PhoneModelGroup { speech, speakers, tags }

/// How a local text model tags a recording too long for one request
/// (phone_models.json `longRecordings`).
enum LongRecordingMerge {
  /// `"merge"`: each part is tagged, then one merge request writes the tags
  /// and gist from the part notes (the fine-tuned Qwen learned it).
  learned,

  /// `"vote"` (and when absent): each part is tagged and the tags most parts
  /// gave win; no merge request.
  vote,
}

/// One file of a pack. [archiveMember] set: the file is at that path inside
/// the pack's [PhoneModelPack.archive], and [url] is the archive's.
@immutable
class PhoneModelFile {
  const PhoneModelFile({
    required this.name,
    required this.url,
    required this.bytes,
    required this.sha256,
    this.archiveMember,
  });

  final String name;
  final String url;
  final int bytes;
  final String sha256;
  final String? archiveMember;
}

/// A .tar.bz2 a pack's files come out of.
typedef PhoneModelArchive = ({String url, int bytes, String sha256});

/// A model's licence: its short name and where to read it.
typedef PhoneModelLicence = ({String name, String url});

/// One downloadable model: a row of its own, downloaded and deleted on its
/// own.
@immutable
class PhoneModelPack {
  const PhoneModelPack({
    required this.id,
    required this.name,
    required this.group,
    required this.needed,
    required this.optional,
    required this.purpose,
    required this.about,
    required this.credit,
    required this.licence,
    required this.modelPage,
    required this.files,
    this.creature,
    this.glyph,
    this.archive,
    this.outputLanguages = const [],
    this.newTagLanguage = false,
    this.strictListPrompt = false,
    this.longRecordings = LongRecordingMerge.vote,
    this.tagSecondsWhole,
    this.tagSecondsPerPart,
    this.tagSecondsMerge,
    this.summarySecondsPerPart,
    this.summaryExtraSeconds,
  });

  /// Folder name under the model store ([phoneModelPackIds]).
  final String id;

  /// The model's name ("X-ASR", "3D-Speaker CAM++").
  final String name;
  final PhoneModelGroup group;

  /// Speech on the phone can't run without it (setup: ticked and locked).
  final bool needed;

  /// Not ticked in setup (SenseVoice).
  final bool optional;

  /// The short line under the name.
  final String purpose;

  /// What Settings › Local inference says it does: the longer text, or
  /// [purpose] when the file gives none.
  final String about;

  /// Who made it, for the Licences page ("SenseVoiceSmall by FunASR …").
  final String credit;
  final PhoneModelLicence licence;

  /// The model's own page.
  final String modelPage;
  final List<PhoneModelFile> files;

  /// The row's art: a creature for the speech and tags models, a glyph for
  /// the support models (exactly one of the two).
  final ModelCreature? creature;
  final HoloIcons? glyph;

  /// Set when the files come out of one .tar.bz2.
  final PhoneModelArchive? archive;

  /// The Settings › Language for AI notes labels ([kSummaryLanguages]) a
  /// text model can write; empty: none (it follows each recording).
  final List<String> outputLanguages;

  /// A text model that writes its new tags in the picked language and keeps
  /// list tags as written; false: holo doesn't ask it to (LFM2.5 1.2B
  /// translated list tags, 2026-11-25).
  final bool newTagLanguage;

  /// With "Let AI suggest new tags" off, the text model gets the strict
  /// list-only tag prompt, as the cloud does; false: the prefer-list prompt
  /// (LFM2.5 1.2B's 1.1.8 workaround).
  final bool strictListPrompt;

  /// How a long recording's part tags become the recording's tags.
  final LongRecordingMerge longRecordings;

  /// A text model's time estimates on a phone CPU, in seconds (measured on
  /// an S23 Ultra): a tag request that fits whole, one part of a long
  /// recording, the merge of its parts; a phone summary's part and its
  /// overview. Null: app.json's `phoneAi.llm.retagSecondsPerRecording` (tags)
  /// and `phoneAi.roughNotes` `secondsPerPart` / `extraSeconds` (summaries).
  final int? tagSecondsWhole;
  final int? tagSecondsPerPart;
  final int? tagSecondsMerge;
  final int? summarySecondsPerPart;
  final int? summaryExtraSeconds;

  /// Bytes fetched over the network.
  int get downloadBytes => archive?.bytes ?? files.fold(0, (sum, f) => sum + f.bytes);

  /// Bytes on disk once installed.
  int get installedBytes => files.fold(0, (sum, f) => sum + f.bytes);
}

/// A speech model the phone can run ("X-ASR"), the pack it needs, and its
/// line in the Speech model menu. [id] is the saved choice (`LocalAsrModel`
/// name).
typedef PhoneSpeechModel = ({String id, String packId, String name, String description});

/// A local text model (tags, gists and phone summaries; 1.1.9), the pack it
/// runs, and its line in the Tags and gists and Summaries menus. [id] keys
/// its two saved picks (AppConstants.localTextPicks: "qwen", "lfm"). The
/// first in phone_models.json `textModels` is the default for new setups.
/// [onCpu] and [onGpu]: what running it on the CPU or the GPU costs, under
/// Settings › Local inference › Tags, gists and summaries run on ("about 4.5 GB of memory"; empty:
/// nothing said). [gpuSavesMemory]: the GPU takes less memory than the CPU
/// for it, so a note may suggest the GPU when the phone closed holo.
typedef PhoneTextModel = ({String id, String packId, String name, String description, String onCpu, String onGpu, bool gpuSavesMemory});

@immutable
class PhoneModelFacts {
  const PhoneModelFacts({
    this.packs = const [],
    this.speechModels = const [],
    this.textModels = const [],
    this.socNames = const {},
  });

  /// What holo runs on before the file is read, or if it never could be:
  /// no models, so nothing offers to download one.
  static const empty = PhoneModelFacts();

  /// Every pack, in the order shown and downloaded.
  final List<PhoneModelPack> packs;
  final List<PhoneSpeechModel> speechModels;

  /// The local text models, the default first.
  final List<PhoneTextModel> textModels;

  /// Build.SOC_MODEL (upper case) → the chip's name ("SM8550" →
  /// "Snapdragon 8 Gen 2").
  final Map<String, String> socNames;

  PhoneModelPack? pack(String id) {
    for (final p in packs) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// The pack holding the file [fileName] ("model.litertlm"), or null.
  PhoneModelPack? packWithFile(String fileName) {
    for (final p in packs) {
      if (p.files.any((f) => f.name == fileName)) return p;
    }
    return null;
  }

  List<PhoneModelPack> packsIn(PhoneModelGroup group) => [
        for (final p in packs)
          if (p.group == group) p,
      ];

  /// The packs setup ticks: all but the optional ones.
  List<PhoneModelPack> get defaultPacks => [
        for (final p in packs)
          if (!p.optional) p,
      ];

  /// The default local text model (the first of [textModels]), or null.
  PhoneTextModel? get defaultTextModel => textModels.firstOrNull;

  /// The local text model [id] ("qwen", "lfm"), or null.
  PhoneTextModel? textModel(String? id) => textModels.where((m) => m.id == id).firstOrNull;

  /// The default local text model's pack, or null. Where a job's pick is
  /// known, use its own pack (local_ai.dart localTextPackFor) instead.
  PhoneModelPack? get defaultTextPack => pack(defaultTextModel?.packId ?? '');

  /// The local text model behind the saved pick [modelId] (a tags or a
  /// summary id, AppConstants.localTextPicks), or null for any other id.
  PhoneTextModel? textModelForPick(String? modelId) {
    for (final MapEntry(:key, :value) in AppConstants.localTextPicks.entries) {
      if (value.tags == modelId || value.summary == modelId) return textModel(key);
    }
    return null;
  }

  /// The phone speech model a usage row's or the menu's id names
  /// ("this-phone#xasr"), or null: also for the plain "this-phone" of older
  /// rows, which can't tell.
  PhoneSpeechModel? speechModelForId(String modelId) =>
      speechModels.where((m) => modelId == '${AppConstants.transcriptionModelLocal}#${m.id}').firstOrNull;

  /// The pack the saved pick [modelId] runs, or null.
  PhoneModelPack? textPackForPick(String? modelId) {
    final m = textModelForPick(modelId);
    return m == null ? null : pack(m.packId);
  }

  /// [textPackForPick], else (no or an unknown pick) [defaultTextPack].
  PhoneModelPack? textPackForPickOrDefault(String? modelId) => textPackForPick(modelId) ?? defaultTextPack;

  /// The chip's name for [socModel], else [socModel] as it is; null for
  /// none.
  String? socName(String? socModel) {
    final model = socModel?.trim();
    if (model == null || model.isEmpty) return null;
    return socNames[model.toUpperCase()] ?? model;
  }
}

PhoneModelFacts _facts = PhoneModelFacts.empty;

/// The models as last read by [readPhoneModelFacts] (none until then).
PhoneModelFacts get phoneModelFacts => _facts;

/// Reads [json] into [phoneModelFacts]. A file that can't be read at all
/// keeps the facts as they were, so a broken edit can't stop holo from
/// starting.
void readPhoneModelFacts(String json) {
  try {
    _facts = parsePhoneModelFacts(json, problem: (p) => debugPrint('Phone models: $p'));
  } catch (e) {
    debugPrint('Phone models: $phoneModelsAsset could not be read: $e');
  }
}

final _sha256 = RegExp(r'^[0-9a-f]{64}$');
final _packId = RegExp(r'^[a-z0-9_]+$');

/// Turns phone models JSON into facts. [problem] hears each entry that had
/// to be left out or fall back: an unknown key, group, creature or glyph, a
/// missing or bad field, a non-https address, a bad SHA-256, an
/// `outputLanguages` label the language menu doesn't have, a `longRecordings`
/// other than merge or vote, a duplicate id, a speech or text model that
/// names no pack of its group. Throws
/// only a [FormatException] when [json] is not a JSON object.
PhoneModelFacts parsePhoneModelFacts(String json, {void Function(String problem)? problem}) {
  final root = ConfigReader.root(json, 'phone_models.json', problem ?? (_) {});
  root.onlyKeys({'packs', 'speechModels', 'textModels', 'socNames'});

  final packs = <PhoneModelPack>[];
  for (final r in root.objects('packs')) {
    final pack = _pack(r);
    if (pack == null) continue;
    if (packs.any((p) => p.id == pack.id)) {
      r.report('${r.where}: the id "${pack.id}" is already used; left out');
      continue;
    }
    packs.add(pack);
  }
  PhoneModelPack? packOf(String id) => packs.where((p) => p.id == id).firstOrNull;

  final speech = <PhoneSpeechModel>[];
  for (final r in root.objects('speechModels')) {
    r.onlyKeys({'id', 'pack', 'name', 'description'});
    final packId = r.text('pack', fallback: '');
    if (packOf(packId)?.group != PhoneModelGroup.speech) {
      r.report('${r.where}: "pack" must name a speech pack, not "$packId"; left out');
      continue;
    }
    speech.add((
      id: r.text('id', fallback: packId),
      packId: packId,
      name: r.text('name', fallback: packId),
      description: r.text('description', fallback: ''),
    ));
  }
  if (speech.isEmpty) root.report('phone_models.json: "speechModels" needs at least one model');

  final text = <PhoneTextModel>[];
  for (final r in root.objects('textModels')) {
    r.onlyKeys({'id', 'pack', 'name', 'description', 'onCpu', 'onGpu', 'gpuSavesMemory'});
    final packId = r.text('pack', fallback: '');
    final id = r.text('id', fallback: packId);
    if (packOf(packId)?.group != PhoneModelGroup.tags) {
      r.report('${r.where}: "pack" must name a tags pack, not "$packId"; left out');
      continue;
    }
    if (text.any((m) => m.id == id)) {
      r.report('${r.where}: the id "$id" is already used; left out');
      continue;
    }
    text.add((
      id: id,
      packId: packId,
      name: r.text('name', fallback: packOf(packId)!.name),
      description: r.text('description', fallback: ''),
      onCpu: r.text('onCpu', fallback: '', optional: true),
      onGpu: r.text('onGpu', fallback: '', optional: true),
      gpuSavesMemory: r.has('gpuSavesMemory') && r.flag('gpuSavesMemory', fallback: false),
    ));
  }
  if (text.isEmpty) root.report('phone_models.json: "textModels" needs at least one model');

  final socNames = {
    for (final e in root.textMap('socNames').entries) e.key.toUpperCase(): e.value,
  };

  return PhoneModelFacts(
    packs: List.unmodifiable(packs),
    speechModels: List.unmodifiable(speech),
    textModels: List.unmodifiable(text),
    socNames: Map.unmodifiable(socNames),
  );
}

PhoneModelPack? _pack(ConfigReader r) {
  r.onlyKeys({
    'id',
    'name',
    'group',
    'needed',
    'optional',
    'purpose',
    'about',
    'credit',
    'licence',
    'modelPage',
    'creature',
    'glyph',
    'archive',
    'files',
    'outputLanguages',
    'newTagLanguage',
    'strictListPrompt',
    'longRecordings',
    'tagSecondsWhole',
    'tagSecondsPerPart',
    'tagSecondsMerge',
    'summarySecondsPerPart',
    'summaryExtraSeconds',
  });
  final id = r.text('id', fallback: '');
  if (!_packId.hasMatch(id)) {
    r.report('${r.where}: "id" must be lower-case letters, digits and _, not "$id"; left out');
    return null;
  }
  final groupName = r.text('group', fallback: '');
  final group = PhoneModelGroup.values.asNameMap()[groupName];
  if (group == null) {
    r.report('${r.where}: unknown group "$groupName" (one of ${PhoneModelGroup.values.map((g) => g.name).join(', ')}); left out');
    return null;
  }
  final needed = r.has('needed') && r.flag('needed', fallback: false);
  final optional = r.has('optional') && r.flag('optional', fallback: false);
  if (needed && optional) r.report('${r.where}: a pack can\'t be both "needed" and "optional"');

  final creature = r.has('creature') ? ModelCreature.values.asNameMap()[r.text('creature', fallback: '')] : null;
  final glyph = r.has('glyph') ? HoloIcons.values.asNameMap()[r.text('glyph', fallback: '')] : null;
  if (r.has('creature') && creature == null) r.report('${r.where}: unknown creature');
  if (r.has('glyph') && glyph == null) r.report('${r.where}: unknown glyph');
  if ((creature == null) == (glyph == null)) r.report('${r.where}: give exactly one of "creature" and "glyph"');

  final licence = r.object('licence')..onlyKeys({'name', 'url'});
  final purpose = r.text('purpose', fallback: '');

  PhoneModelArchive? archive;
  if (r.has('archive')) {
    final a = r.object('archive')..onlyKeys({'url', 'bytes', 'sha256'});
    archive = (url: a.url('url', fallback: ''), bytes: a.whole('bytes', fallback: 0, min: 1), sha256: _sha(a));
  }

  final files = <PhoneModelFile>[];
  for (final f in r.objects('files')) {
    f.onlyKeys({'name', 'url', 'bytes', 'sha256', if (archive != null) 'archiveMember'});
    final member = archive == null ? null : f.text('archiveMember', fallback: '');
    files.add(PhoneModelFile(
      name: f.text('name', fallback: ''),
      // A file out of the archive has no address of its own.
      url: archive?.url ?? f.url('url', fallback: ''),
      bytes: f.whole('bytes', fallback: 0, min: 1),
      sha256: _sha(f),
      archiveMember: member,
    ));
  }
  if (files.isEmpty) {
    r.report('${r.where}: "files" needs at least one file; left out');
    return null;
  }

  final languages = <String>[];
  for (final l in r.has('outputLanguages') ? r.texts('outputLanguages') : const <String>[]) {
    if (kSummaryLanguages.contains(l)) {
      languages.add(l);
    } else {
      r.report('${r.where}: "outputLanguages" has "$l", which is not a Language for AI notes label; left out');
    }
  }

  var longRecordings = LongRecordingMerge.vote;
  if (r.has('longRecordings')) {
    final v = r.text('longRecordings', fallback: '');
    if (v == 'merge') {
      longRecordings = LongRecordingMerge.learned;
    } else if (v != 'vote') {
      r.report('${r.where}: "longRecordings" must be "merge" or "vote", not "$v"; vote used');
    }
  }

  return PhoneModelPack(
    id: id,
    name: r.text('name', fallback: id),
    group: group,
    needed: needed,
    optional: optional,
    purpose: purpose,
    about: r.has('about') ? r.text('about', fallback: purpose) : purpose,
    credit: r.text('credit', fallback: ''),
    licence: (name: licence.text('name', fallback: ''), url: licence.url('url', fallback: '')),
    modelPage: r.url('modelPage', fallback: ''),
    files: List.unmodifiable(files),
    creature: creature,
    glyph: glyph,
    archive: archive,
    outputLanguages: List.unmodifiable(languages),
    newTagLanguage: r.has('newTagLanguage') && r.flag('newTagLanguage', fallback: false),
    strictListPrompt: r.has('strictListPrompt') && r.flag('strictListPrompt', fallback: false),
    longRecordings: longRecordings,
    tagSecondsWhole: r.wholeOrNull('tagSecondsWhole'),
    tagSecondsPerPart: r.wholeOrNull('tagSecondsPerPart'),
    tagSecondsMerge: r.wholeOrNull('tagSecondsMerge'),
    summarySecondsPerPart: r.wholeOrNull('summarySecondsPerPart'),
    summaryExtraSeconds: r.wholeOrNull('summaryExtraSeconds'),
  );
}

String _sha(ConfigReader r) {
  final v = r.text('sha256', fallback: '');
  if (_sha256.hasMatch(v)) return v;
  r.report('${r.where}: "sha256" must be 64 lower-case hex digits');
  return '';
}
