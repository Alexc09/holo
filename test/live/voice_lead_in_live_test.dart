// Live check of the voice-profile lead-in on Gemini: one person's clip is
// played in front of a short meeting (VoiceLeadIn's exact WAV layout), sent
// to gemini-3.5-transcribe, and mapped back with LeadInMapper. (A text hint
// next to the audio was tried on 2026-11-21: billed, no effect; removed.)
// Opt-in and costs a fraction of a cent:
//   flutter test --no-pub --tags live --dart-define=HOLO_LIVE=1 test/live/voice_lead_in_live_test.dart
// Needs GEMINI_API_KEY in .env, and macOS `say` + `ffmpeg` (FFmpegKit is a
// device plugin, so the computer's ffmpeg stands in for prependTo).
@Tags(['live'])
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/api/gemini_client.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/features/transcription/services/voice_lead_in_client.dart';
import 'package:holo/features/voices/services/lead_in_mapper.dart';
import 'package:holo/features/voices/services/voice_labels.dart';
import 'package:holo/features/voices/services/voice_lead_in.dart';

const _enabled = String.fromEnvironment('HOLO_LIVE') != '';

Map<String, String> _readEnv() {
  final file = File('.env');
  if (!file.existsSync()) return const {};
  final out = <String, String>{};
  for (final raw in file.readAsLinesSync()) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final eq = line.indexOf('=');
    if (eq <= 0) continue;
    var v = line.substring(eq + 1).trim();
    if (v.length >= 2 && (v.startsWith('"') && v.endsWith('"') || v.startsWith("'") && v.endsWith("'"))) {
      v = v.substring(1, v.length - 1);
    }
    out[line.substring(0, eq).trim()] = v;
  }
  return out;
}

final _key = _readEnv()['GEMINI_API_KEY'] ?? '';

String _redact(Object? o) {
  var s = '$o';
  if (_key.length >= 8) s = s.replaceAll(_key, '<redacted>');
  return s;
}

/// Profiles: Sarah = Samantha, Dan = Daniel. Karen is in no profile.
const _sarahClip = 'Hi, this is Sarah. I look after the budget and the vendor contracts, '
    'and I send the monthly numbers to finance.';
const _danClip = 'Hello, Dan here. I mostly plan the travel and keep the shared calendar up to date.';
const _meeting = [
  ('Samantha', 'Good morning everyone. Let us start with the venue for the spring offsite.'),
  ('Daniel', 'I called three hotels yesterday. The one by the lake is the cheapest option.'),
  ('Samantha', 'How much cheaper is it compared with the hotel downtown?'),
  ('Karen', 'About four hundred dollars, but it is an hour further to drive.'),
  ('Daniel', 'We could rent a minibus so nobody has to drive themselves.'),
  ('Samantha', 'Fine, book the lake hotel and the minibus, and send me the invoice.'),
];

Future<void> _run(String exe, List<String> args) async {
  final r = await Process.run(exe, args);
  if (r.exitCode != 0) throw StateError('$exe failed: ${r.stderr}');
}

Future<String> _say(String voice, String text, String dir, String name) async {
  final aiff = '$dir/$name.aiff';
  final m4a = '$dir/$name.m4a';
  await _run('say', ['-v', voice, '-o', aiff, text]);
  await _run('ffmpeg', ['-y', '-loglevel', 'error', '-i', aiff, '-ac', '1', '-ar', '24000', '-c:a', 'aac', '-b:a', '64k', m4a]);
  return m4a;
}

Future<Uint8List> _pcm(String path) async {
  final r = await Process.run('ffmpeg', ['-loglevel', 'error', '-i', path, '-ac', '1', '-ar', '24000', '-f', 's16le', '-'],
      stdoutEncoding: null);
  if (r.exitCode != 0) throw StateError('decode failed: ${r.stderr}');
  return Uint8List.fromList(r.stdout as List<int>);
}

void main() {
  final skip = !_enabled
      ? 'live: pass --dart-define=HOLO_LIVE=1'
      : _key.isEmpty
          ? 'live: no GEMINI_API_KEY in .env'
          : null;

  late Directory dir;
  late String withLeadIn;
  late VoiceLeadIn leadIn;

  setUpAll(() async {
    if (skip != null) return;
    SharedPreferences.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('holo_voice_live_');
    final sarahClip = await _say('Samantha', _sarahClip, dir.path, 'sarah_clip');
    final danClip = await _say('Daniel', _danClip, dir.path, 'dan_clip');
    final parts = <String>[];
    for (var i = 0; i < _meeting.length; i++) {
      parts.add(await _say(_meeting[i].$1, _meeting[i].$2, dir.path, 'turn_$i'));
    }
    // Meeting: the turns with 0.6 s between them.
    final meeting = '${dir.path}/meeting.m4a';
    final inputs = [for (final p in parts) ...['-i', p]];
    final filter = StringBuffer();
    for (var i = 0; i < parts.length; i++) {
      filter.write('[$i:a]apad=pad_dur=0.6[p$i];');
    }
    filter.write('${[for (var i = 0; i < parts.length; i++) '[p$i]'].join()}concat=n=${parts.length}:v=0:a=1[out]');
    await _run('ffmpeg', ['-y', '-loglevel', 'error', ...inputs, '-filter_complex', '$filter', '-map', '[out]', '-ac', '1', '-ar', '24000', '-c:a', 'aac', '-b:a', '64k', meeting]);

    // The lead-in exactly as VoiceLeadIn.build lays it out.
    final sarah = await _pcm(sarahClip);
    final dan = await _pcm(danClip);
    final plan = LeadInPlan.compute([
      (profileId: 'sarah', clipSamples: [sarah.length ~/ 2]),
      (profileId: 'dan', clipSamples: [dan.length ~/ 2]),
    ]);
    final wav = '${dir.path}/lead_in.wav';
    await File(wav).writeAsBytes(VoiceLeadIn.wavBytes(plan, {'sarah': [sarah], 'dan': [dan]}));
    leadIn = VoiceLeadIn(wavPath: wav, plan: plan, names: const {'sarah': 'Sarah', 'dan': 'Dan'});

    // prependTo's filter, run with the computer's ffmpeg.
    withLeadIn = '${dir.path}/with_lead_in.m4a';
    const fmt = 'aresample=24000,aformat=sample_fmts=s16:channel_layouts=mono';
    await _run('ffmpeg', ['-y', '-loglevel', 'error', '-i', wav, '-i', meeting, '-filter_complex',
      '[0:a]$fmt[l];[1:a]$fmt[r];[l][r]concat=n=2:v=0:a=1[out]', '-map', '[out]', '-vn', '-ac', '1', '-ar', '24000',
      '-c:a', 'aac', '-b:a', '64k', withLeadIn]);
  });

  tearDownAll(() async {
    if (skip == null) await dir.delete(recursive: true);
  });

  void show(String title, TranscriptionResult raw, TranscriptionResult mapped) {
    // ignore: avoid_print
    print('--- $title\nraw:\n${raw.segments.map((s) => '  ${s.speaker} ${s.start.toStringAsFixed(1)}-${s.end.toStringAsFixed(1)} ${s.text}').join('\n')}'
        '\nmapped:\n${mapped.segments.map((s) => '  ${s.speaker} ${s.start.toStringAsFixed(1)}-${s.end.toStringAsFixed(1)} ${s.text}').join('\n')}');
  }

  Future<(TranscriptionResult, TranscriptionResult)> transcribe() async {
    try {
      final raw = await GeminiClient(apiKey: _key, turnBreaks: VoiceLeadInClient.turnBreaks(leadIn.plan))
          .transcribe(withLeadIn);
      return (raw, LeadInMapper.apply(raw, leadIn.plan));
    } catch (e) {
      fail('Gemini refused: ${_redact(e)}');
    }
  }

  /// Checks the plumbing (the reply maps back onto the meeting alone, every
  /// meeting line kept, clip speech gone, someone named) and prints how many
  /// lines carry the right person. Whether a provider names people
  /// reliably is a separate experiment: on 2026-11-21 gemini-3.5-transcribe
  /// named Dan right but gave Sarah's sample's label to Karen.
  void expectMapped(TranscriptionResult mapped) {
    final who = {
      for (final (voice, text) in _meeting)
        text.split(' ').take(3).join(' ').toLowerCase(): switch (voice) {
          'Samantha' => VoiceLabels.person('sarah'),
          'Daniel' => VoiceLabels.person('dan'),
          _ => null,
        },
    };
    var right = 0;
    for (final s in mapped.segments) {
      final key = who.keys.firstWhere((k) => s.text.toLowerCase().startsWith(k), orElse: () => '');
      final want = who[key];
      if (key.isNotEmpty && (want == null ? !VoiceLabels.isPinned(s.speaker) : s.speaker == want)) right++;
    }
    // ignore: avoid_print
    print('right person on $right of ${_meeting.length} meeting lines');
    expect(mapped.segments.length, _meeting.length, reason: 'every meeting line kept, none merged across the cut');
    expect(mapped.segments.first.start, lessThan(1.0), reason: 'times start at the meeting');
    expect(mapped.segments.any((s) => VoiceLabels.isPinned(s.speaker)), isTrue, reason: 'someone was named');
    expect(mapped.fullText.toLowerCase(), isNot(anyOf(contains('monthly numbers'), contains('shared calendar'))));
  }

  test('the lead-in maps back', () async {
    final (raw, mapped) = await transcribe();
    show('lead-in', raw, mapped);
    expectMapped(mapped);
  }, skip: skip, timeout: const Timeout(Duration(minutes: 5)));
}
