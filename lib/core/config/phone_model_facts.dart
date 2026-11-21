// The models phone AI downloads (1.1.8), in assets/config/phone_models.json
// (how to edit it: assets/config/README.md): each pack's files with their
// pinned addresses, sizes and SHA-256s, what the pack is for, its licence
// and credit; which pack is which speech model; the tags pack; and the chip
// names shown for a phone's GPU check. The code reads them through
// [phoneModelFacts]; this file only parses and checks the file.

import 'package:flutter/foundation.dart' show debugPrint, immutable;

import '../utils/constants.dart' show ModelCreature;
import '../widgets/holo_icon.dart' show HoloIcons;
import 'config_file.dart';
import 'config_reader.dart';

const phoneModelsAsset = 'assets/config/phone_models.json';

/// Every file this part reads at startup (see lib/config_files.dart).
final List<ConfigFile> phoneModelConfigFiles = [(asset: phoneModelsAsset, read: readPhoneModelFacts)];

/// The pack ids a phone may already hold files under (the folder names
/// under the model store). Changing one makes every phone download that
/// model again, so the content test pins them.
const phoneModelPackIds = ['vad', 'xasr', 'sensevoice_2024', 'diar', 'campplus', 'lfm25_12b'];

/// The lists the packs are shown in (setup's Download step, Settings ›
/// Local inference).
enum PhoneModelGroup { speech, speakers, tags }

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

  /// Bytes fetched over the network.
  int get downloadBytes => archive?.bytes ?? files.fold(0, (sum, f) => sum + f.bytes);

  /// Bytes on disk once installed.
  int get installedBytes => files.fold(0, (sum, f) => sum + f.bytes);
}

/// A speech model the phone can run ("X-ASR"), the pack it needs, and its
/// line in the Speech model menu. [id] is the saved choice (`LocalAsrModel`
/// name).
typedef PhoneSpeechModel = ({String id, String packId, String name, String description});

@immutable
class PhoneModelFacts {
  const PhoneModelFacts({
    this.packs = const [],
    this.speechModels = const [],
    this.tagsPackId = '',
    this.socNames = const {},
  });

  /// What holo runs on before the file is read, or if it never could be:
  /// no models, so nothing offers to download one.
  static const empty = PhoneModelFacts();

  /// Every pack, in the order shown and downloaded.
  final List<PhoneModelPack> packs;
  final List<PhoneSpeechModel> speechModels;

  /// The pack of the tags and gist model.
  final String tagsPackId;

  /// Build.SOC_MODEL (upper case) → the chip's name ("SM8550" →
  /// "Snapdragon 8 Gen 2").
  final Map<String, String> socNames;

  PhoneModelPack? pack(String id) {
    for (final p in packs) {
      if (p.id == id) return p;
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

  PhoneModelPack? get tagsPack => pack(tagsPackId);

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
/// missing or bad field, a non-https address, a bad SHA-256, a duplicate
/// id, a speech model or tags pack that names no pack of its group. Throws
/// only a [FormatException] when [json] is not a JSON object.
PhoneModelFacts parsePhoneModelFacts(String json, {void Function(String problem)? problem}) {
  final root = ConfigReader.root(json, 'phone_models.json', problem ?? (_) {});
  root.onlyKeys({'packs', 'speechModels', 'tagsPack', 'socNames'});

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

  var tagsPackId = root.text('tagsPack', fallback: '');
  if (packOf(tagsPackId)?.group != PhoneModelGroup.tags) {
    root.report('phone_models.json: "tagsPack" must name a tags pack, not "$tagsPackId"');
    tagsPackId = '';
  }

  final socNames = {
    for (final e in root.textMap('socNames').entries) e.key.toUpperCase(): e.value,
  };

  return PhoneModelFacts(
    packs: List.unmodifiable(packs),
    speechModels: List.unmodifiable(speech),
    tagsPackId: tagsPackId,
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
  );
}

String _sha(ConfigReader r) {
  final v = r.text('sha256', fallback: '');
  if (_sha256.hasMatch(v)) return v;
  r.report('${r.where}: "sha256" must be 64 lower-case hex digits');
  return '';
}
