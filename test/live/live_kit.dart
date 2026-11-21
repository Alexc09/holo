// Shared kit for the live API tests (test/live/*_live_test.dart): the opt-in
// switch, the keys in the project's .env (gitignored), redaction of anything
// key-shaped before it reaches the output, and the ~38 s two-voice meeting
// clip made with macOS `say` and `ffmpeg`.
import 'dart:io';

import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/database/app_database.dart';

const liveEnabled = String.fromEnvironment('HOLO_LIVE') != '';

/// Reads KEY=VALUE lines from .env. Values never leave this map except in
/// request headers built by the app's own clients.
Map<String, String> readLiveEnv() {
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
    out[line.substring(0, eq).trim().replaceFirst(RegExp(r'^export\s+'), '')] = v;
  }
  return out;
}

/// [text] with every .env value whose name ends in KEY, and anything else
/// key-shaped, replaced.
String redactKeys(Object? text, Map<String, String> env) {
  var s = '$text';
  for (final e in env.entries) {
    if (e.key.endsWith('KEY') && e.value.length >= 8) s = s.replaceAll(e.value, '<redacted>');
  }
  return s
      .replaceAll(RegExp(r'sk-[A-Za-z0-9_\-]{6,}'), 'sk-<redacted>')
      .replaceAll(RegExp(r'Bearer\s+\S+'), 'Bearer <redacted>')
      .replaceAll(RegExp(r'Token\s+\S+'), 'Token <redacted>')
      .replaceAll(RegExp(r'AIza[A-Za-z0-9_\-]{10,}'), 'AIza<redacted>')
      .replaceAll(RegExp(r'[A-Za-z0-9_\-]{40,}'), '<redacted>');
}

/// What the meeting clip says (two voices, Samantha then Daniel alternating).
const meetingScript = [
  ('A', "Hi Daniel. Let's go over the product launch for the Aurora smart speaker."),
  ('B', 'Sure, Samantha. The launch date is still March fourteenth, and marketing has the press kit ready.'),
  ('A', 'Great. What about pricing? Are we still at one hundred and forty nine dollars?'),
  ('B', "Yes, we agreed on one forty nine. I'll send the final pricing sheet to the retail partners by Friday."),
  ('A', 'Perfect. I will book the launch event venue in Seattle and confirm the guest list.'),
  ('B', 'One risk is the battery supplier. Shipments might slip by a week.'),
  ('A', "Okay, then let's decide to keep a backup supplier on standby. Thanks, Daniel."),
];

/// Words the meeting's transcript should hold.
const meetingWords = ['launch', 'pricing', 'seattle', 'supplier', 'friday', 'march'];

/// Where [makeMeetingClip] puts the WAV; meeting.m4a sits next to it.
final defaultMeetingWav = '${Directory.systemTemp.path}/holo-live/meeting.wav';

Future<void> _run(String exe, List<String> args) async {
  final r = await Process.run(exe, args);
  if (r.exitCode != 0) throw StateError('$exe failed: ${r.stderr}');
}

/// Makes the meeting clip from [meetingScript] when it isn't there yet: one
/// `say` file per turn (Samantha for A, Daniel for B), joined into
/// meeting.m4a (AAC mono 64 kbps, as the app records) and meeting.wav
/// (MetaClient's prepareUpload command: mono 24 kHz 16-bit PCM).
Future<void> makeMeetingClip(String wavPath) async {
  final wav = File(wavPath);
  final m4a = File('${wav.parent.path}/meeting.m4a');
  if (wav.existsSync() && m4a.existsSync()) return;
  final dir = wav.parent..createSync(recursive: true);
  final turns = <String>[];
  for (final (i, (speaker, text)) in meetingScript.indexed) {
    final aiff = '${dir.path}/turn_$i.aiff';
    await _run('say', ['-v', speaker == 'A' ? 'Samantha' : 'Daniel', '-o', aiff, text]);
    turns.add(aiff);
  }
  final filter = '${[for (var i = 0; i < turns.length; i++) '[$i:a]'].join()}concat=n=${turns.length}:v=0:a=1[out]';
  await _run('ffmpeg', [
    '-y', '-loglevel', 'error', for (final t in turns) ...['-i', t], //
    '-filter_complex', filter, '-map', '[out]', '-ac', '1', '-c:a', 'aac', '-b:a', '64k', m4a.path,
  ]);
  await _run('ffmpeg', ['-y', '-loglevel', 'error', '-i', m4a.path, '-ac', '1', '-ar', '24000', '-c:a', 'pcm_s16le', wav.path]);
  for (final t in turns) {
    File(t).deleteSync();
  }
}

/// Same mapping as TranscriptionService._saveToDatabase; ids stand in for
/// database row ids (100, 101, …) so citations can be resolved.
List<TranscriptSegment> toTranscriptSegments(List<TranscriptionSegment> segs) => [
      for (final (i, s) in segs.indexed)
        TranscriptSegment(
          id: 100 + i,
          transcriptId: 'live',
          speakerId: s.speaker,
          speakerLabel: s.speaker,
          startMs: (s.start * 1000).round(),
          endMs: (s.end * 1000).round(),
          segmentText: s.text,
          orderIndex: i,
        ),
    ];

/// The meeting as a transcript, straight from [meetingScript] (5 s a turn).
TranscriptionResult scriptedMeeting() => TranscriptionResult(
      fullText: meetingScript.map((l) => l.$2).join(' '),
      segments: [
        for (final (i, (spk, text)) in meetingScript.indexed)
          TranscriptionSegment(speaker: spk, start: i * 5.0, end: i * 5.0 + 5, text: text),
      ],
    );
