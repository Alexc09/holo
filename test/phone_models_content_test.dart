// assets/config/phone_models.json: the shipped file reads with no problem,
// keeps the pack ids a phone may already hold files under, and a bad edit is
// named and left out instead of stopping holo (an unknown key, a bad
// address or SHA-256, a duplicate id, a speech or text model that names no
// pack of its group, a bad longRecordings).

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/phone_model_facts.dart';

final _text = File(phoneModelsAsset).readAsStringSync();

List<String> _problems(String json) {
  final out = <String>[];
  parsePhoneModelFacts(json, problem: out.add);
  return out;
}

/// The shipped file with [edit] applied to its JSON.
String _edited(void Function(Map<String, dynamic> root) edit) {
  final root = jsonDecode(_text) as Map<String, dynamic>;
  edit(root);
  return jsonEncode(root);
}

Map<String, dynamic> _pack(Map<String, dynamic> root, String id) =>
    (root['packs'] as List).cast<Map<String, dynamic>>().firstWhere((p) => p['id'] == id);

void main() {
  group('the shipped file', () {
    test('reads with no problem', () => expect(_problems(_text), isEmpty));

    test('keeps every pack id a phone may already hold files under, in order', () {
      expect([for (final p in parsePhoneModelFacts(_text).packs) p.id], phoneModelPackIds);
    });

    test('every file has an https address, a size and a SHA-256', () {
      for (final pack in parsePhoneModelFacts(_text).packs) {
        expect(pack.licence.url, startsWith('https://'), reason: pack.id);
        expect(pack.modelPage, startsWith('https://'), reason: pack.id);
        expect(pack.credit, isNotEmpty, reason: pack.id);
        for (final f in pack.files) {
          expect(f.url, startsWith('https://'), reason: '${pack.id}/${f.name}');
          expect(f.bytes, greaterThan(0), reason: '${pack.id}/${f.name}');
          expect(f.sha256, matches(RegExp(r'^[0-9a-f]{64}$')), reason: '${pack.id}/${f.name}');
          expect(f.archiveMember != null, pack.archive != null, reason: '${pack.id}/${f.name}');
        }
      }
    });

    test('X-ASR is the default speech model, SenseVoice is optional; Qwen is the default text model, LFM2.5 the optional second', () {
      final facts = parsePhoneModelFacts(_text);
      expect(facts.speechModels.first.id, 'xasr');
      expect(facts.speechModels.map((m) => m.packId), ['xasr', 'sensevoice_2024']);
      expect(facts.pack('sensevoice_2024')!.optional, isTrue);
      expect([for (final m in facts.textModels) (m.id, m.packId)], [('qwen', 'qwen35_08b_ft'), ('lfm', 'lfm25_12b')]);
      expect(facts.defaultTextModel!.id, 'qwen');
      expect(facts.defaultTextPack!.id, 'qwen35_08b_ft');
      expect(facts.pack('lfm25_12b')!.optional, isTrue);
      expect([for (final p in facts.packs.where((p) => p.needed)) p.id], ['vad', 'xasr', 'diar', 'campplus']);
    });

    test('every text model says what the CPU and the GPU cost (Tags, gists and summaries run on)', () {
      for (final m in parsePhoneModelFacts(_text).textModels) {
        expect(m.onCpu, isNotEmpty, reason: m.id);
        expect(m.onGpu, isNotEmpty, reason: m.id);
      }
    });

    test('the GPU is offered as the memory saver only for a model that uses less there (measured)', () {
      final models = {for (final m in parsePhoneModelFacts(_text).textModels) m.id: m};
      expect(models['qwen']!.gpuSavesMemory, isTrue, reason: 'S23 Ultra: about 1.8 GB GPU vs 4.6 GB CPU');
      expect(models['lfm']!.gpuSavesMemory, isFalse, reason: 'S23 Ultra benchmark: 4.1 GB GPU vs 2.1 GB CPU');
    });

    test('both local text packs parse with their own behaviour', () {
      final facts = parsePhoneModelFacts(_text);
      final qwen = facts.pack('qwen35_08b_ft')!;
      expect(qwen.name, 'Qwen3.5 0.8B (fine-tuned)');
      expect(qwen.group, PhoneModelGroup.tags);
      expect(qwen.outputLanguages, ['English', 'Chinese (Simplified)', 'Korean', 'Japanese', 'Spanish', 'French']);
      expect(qwen.newTagLanguage, isTrue);
      expect(qwen.strictListPrompt, isTrue);
      expect(qwen.longRecordings, LongRecordingMerge.learned);
      expect(qwen.licence.name, 'Apache-2.0');
      expect(qwen.files.single.bytes, 890245584);
      expect(qwen.files.single.sha256, '3a06241e0b1fcd040f866b0a5f5073b9785a882fd6cf26e5ac1e4e73a6003a6f');
      final lfm = facts.pack('lfm25_12b')!;
      expect(lfm.outputLanguages, hasLength(8));
      expect(lfm.newTagLanguage, isFalse);
      expect(lfm.strictListPrompt, isFalse);
      expect(lfm.longRecordings, LongRecordingMerge.vote);
    });

    test('the default set downloads about 1.06 GB (Qwen, not LFM2.5)', () {
      final facts = parsePhoneModelFacts(_text);
      expect(facts.defaultPacks.fold<int>(0, (n, p) => n + p.downloadBytes), 1057107847);
    });

    test('names the Galaxy S23 chip', () {
      expect(parsePhoneModelFacts(_text).socName('sm8550'), 'Snapdragon 8 Gen 2');
      expect(parsePhoneModelFacts(_text).socName('XYZ1'), 'XYZ1');
      expect(parsePhoneModelFacts(_text).socName(' '), isNull);
    });

    test('the README explains every key', () {
      final readme = File('assets/config/README.md').readAsStringSync();
      for (final key in [
        'phone_models.json',
        'packs',
        'speechModels',
        'textModels',
        'socNames',
        'archiveMember',
        'sha256',
        'strictListPrompt',
        'longRecordings',
      ]) {
        expect(readme, contains(key), reason: key);
      }
    });
  });

  group('a bad edit is named and left out', () {
    test('an unknown key', () {
      final json = _edited((r) {
        r['mirror'] = 'https://example.com';
        _pack(r, 'vad')['size'] = 1;
      });
      expect(_problems(json), [
        'phone_models.json: unknown key "mirror"',
        'phone_models.json.packs[0]: unknown key "size"',
      ]);
    });

    test('a non-https address or a bad SHA-256', () {
      final json = _edited((r) {
        final file = (_pack(r, 'diar')['files'] as List).first as Map;
        file['url'] = 'http://example.com/model.onnx';
        file['sha256'] = 'ABC';
      });
      final problems = _problems(json);
      expect(problems, hasLength(2));
      expect(problems.first, contains('"url" must be an https:// address'));
      expect(problems.last, contains('"sha256" must be 64 lower-case hex digits'));
    });

    test('a duplicate id', () {
      final json = _edited((r) => (r['packs'] as List).add(_pack(r, 'vad')));
      expect(_problems(json), ['phone_models.json.packs[7]: the id "vad" is already used; left out']);
      expect(parsePhoneModelFacts(json).packs, hasLength(7));
    });

    test('a speech or text model that names no pack of its group', () {
      final json = _edited((r) {
        ((r['speechModels'] as List)[1] as Map)['pack'] = 'diar';
        ((r['textModels'] as List)[0] as Map)['pack'] = 'xasr';
      });
      expect(_problems(json), [
        'phone_models.json.speechModels[1]: "pack" must name a speech pack, not "diar"; left out',
        'phone_models.json.textModels[0]: "pack" must name a tags pack, not "xasr"; left out',
      ]);
      final facts = parsePhoneModelFacts(json);
      expect(facts.speechModels.map((m) => m.id), ['xasr']);
      // The first text model left: it becomes the default.
      expect(facts.textModels.map((m) => m.id), ['lfm']);
      expect(facts.defaultTextPack!.id, 'lfm25_12b');
    });

    test('no text models, a duplicate text model id, or a bad longRecordings', () {
      expect(
        _problems(_edited((r) => r['textModels'] = [])),
        ['phone_models.json: "textModels" needs at least one model'],
      );
      expect(
        _problems(_edited((r) => (r['textModels'] as List).add((r['textModels'] as List).first))),
        ['phone_models.json.textModels[2]: the id "qwen" is already used; left out'],
      );
      final json = _edited((r) => _pack(r, 'qwen35_08b_ft')['longRecordings'] = 'learned');
      expect(_problems(json), ['phone_models.json.packs[5]: "longRecordings" must be "merge" or "vote", not "learned"; vote used']);
      expect(parsePhoneModelFacts(json).pack('qwen35_08b_ft')!.longRecordings, LongRecordingMerge.vote);
    });

    test('an unknown group, or both a creature and a glyph', () {
      final json = _edited((r) {
        _pack(r, 'campplus')['group'] = 'voices';
        _pack(r, 'vad')['creature'] = 'parrot';
      });
      expect(_problems(json), [
        'phone_models.json.packs[0]: give exactly one of "creature" and "glyph"',
        'phone_models.json.packs[4]: unknown group "voices" (one of speech, speakers, tags); left out',
      ]);
      expect(parsePhoneModelFacts(json).pack('campplus'), isNull);
    });

    test('a file that is not a JSON object keeps the facts as they were', () {
      final before = phoneModelFacts;
      readPhoneModelFacts('"text"');
      readPhoneModelFacts('{');
      expect(identical(phoneModelFacts, before), isTrue);
      expect(phoneModelFacts.packs, isNotEmpty);
    });
  });
}
