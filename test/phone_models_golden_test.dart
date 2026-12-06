// Pins every phone model as the code reads it from
// assets/config/phone_models.json: each pack's files, addresses, sizes and
// SHA-256s, what it is for, its licence and credit; the speech models, the
// tags pack and the chip names. Written from holo v2's local_models.dart, so
// a phone that already holds the files never downloads them again.
//
// Regenerate (only for an intended model change):
// UPDATE_GOLDENS=1 flutter test test/phone_models_golden_test.dart

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/phone_model_facts.dart';

const _golden = 'test/fixtures/phone_models_golden.json';

Map<String, Object?> _pack(PhoneModelPack p) => {
      'id': p.id,
      'name': p.name,
      'group': p.group.name,
      'needed': p.needed,
      'optional': p.optional,
      'purpose': p.purpose,
      'about': p.about,
      'credit': p.credit,
      'licence': {'name': p.licence.name, 'url': p.licence.url},
      'modelPage': p.modelPage,
      'creature': p.creature?.name,
      'glyph': p.glyph?.name,
      'outputLanguages': p.outputLanguages,
      'newTagLanguage': p.newTagLanguage,
      'strictListPrompt': p.strictListPrompt,
      'longRecordings': p.longRecordings.name,
      if (p.archive case final a?) 'archive': {'url': a.url, 'bytes': a.bytes, 'sha256': a.sha256},
      'files': [
        for (final f in p.files)
          {
            'name': f.name,
            'url': f.url,
            'bytes': f.bytes,
            'sha256': f.sha256,
            if (f.archiveMember != null) 'archiveMember': f.archiveMember,
          },
      ],
      'downloadBytes': p.downloadBytes,
      'installedBytes': p.installedBytes,
    };

String _capture() {
  final facts = phoneModelFacts;
  final data = {
    'packs': [for (final p in facts.packs) _pack(p)],
    'speechModels': [
      for (final m in facts.speechModels) {'id': m.id, 'pack': m.packId, 'name': m.name, 'description': m.description},
    ],
    'textModels': [
      for (final m in facts.textModels)
        {
          'id': m.id,
          'pack': m.packId,
          'name': m.name,
          'description': m.description,
          'onCpu': m.onCpu,
          'onGpu': m.onGpu,
        },
    ],
    'defaultTextPack': facts.defaultTextPack?.id,
    'defaultPacks': [for (final p in facts.defaultPacks) p.id],
    'defaultDownloadBytes': facts.defaultPacks.fold<int>(0, (n, p) => n + p.downloadBytes),
    'socNames': {for (final k in facts.socNames.keys.toList()..sort()) k: facts.socNames[k]},
  };
  return const JsonEncoder.withIndent('  ').convert(data);
}

void main() {
  test('the phone models match the golden', () {
    final now = _capture();
    final file = File(_golden);
    if (Platform.environment['UPDATE_GOLDENS'] == '1') file.writeAsStringSync('$now\n');
    expect(now, file.readAsStringSync().trimRight());
  });
}
