// Re-tag all's confirm counts every recording's local parts on the UI
// thread before it opens (localRetagSeconds). With twenty ~5-hour
// recordings (English about 300,000 characters, Chinese about 90,000) it
// must stay quick, and the faster cutter must cut exactly where the old
// one did (the parity cases in local_long_tags_test.dart pin the places;
// this test also checks the estimate it uses against localTokenEstimate).
// Names: common American first names only (user rule).
import 'dart:math' as math;

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/local_llm_channel.dart' show localTokenEstimate;
import 'package:holo/core/services/local_text_parts.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/settings/providers/retag_provider.dart';
import 'package:holo/features/transcription/services/tag_service.dart' show localTagText;

import 'support/app_harness.dart';

/// About [chars] characters of English talk, one turn per line.
List<String> _english(int chars) {
  final out = <String>[];
  var n = 0;
  for (var i = 0; n < chars; i++) {
    final line = '${['Sarah', 'Mike'][i % 2]}: We went over the launch budget, item $i, and agreed on the next step.';
    out.add(line);
    n += line.length + 1;
  }
  return out;
}

/// About [chars] characters of Chinese talk.
List<String> _chinese(int chars) {
  final out = <String>[];
  var n = 0;
  for (var i = 0; n < chars; i++) {
    final line = '我们讨论了发布预算的第$i项，并且同意了下一步的计划。';
    out.add(line);
    n += line.length;
  }
  return out;
}

Future<void> _recording(AppDatabase db, String id, List<String> segments) async {
  await db.insertRecording(RecordingsCompanion(
    id: Value(id),
    title: Value('Planning with Emily $id'),
    audioFilePath: Value('/nowhere/$id.m4a'),
    durationMs: const Value(5 * 3600 * 1000),
    isTranscribed: const Value(true),
  ));
  await db.insertTranscript(TranscriptsCompanion(
    id: Value('t$id'),
    recordingId: Value(id),
    fullText: Value(segments.join(' ')),
  ));
  await db.insertSegments([
    for (var i = 0; i < segments.length; i++)
      TranscriptSegmentsCompanion.insert(
        transcriptId: 't$id',
        speakerId: 'A',
        speakerLabel: 'Sarah',
        startMs: i * 1000,
        endMs: i * 1000 + 900,
        segmentText: segments[i],
        orderIndex: i,
      ),
  ]);
}

void main() {
  test('the parts cutter on one 5-hour transcript', () {
    for (final (name, text) in [('English', _english(300000).join('\n')), ('Chinese', _chinese(90000).join())]) {
      final w = Stopwatch()..start();
      final parts = splitLocalParts(text);
      final timed = localPartsWithTimes(text, 5 * 3600 * 1000);
      w.stop();
      // ignore: avoid_print
      print('$name: ${text.length} chars, ${parts.length} parts, cut + times in ${w.elapsedMilliseconds} ms');
      expect(timed.map((p) => p.text), parts);
      expect(w.elapsedMilliseconds, lessThan(200));
    }
  });

  test('cuts fall where the old cutter (an estimate per substring) put them, in every script', () {
    const mixed = 'Sarah: 我们下周开会。 Мы обсудили бюджет. हमने बजट पर चर्चा की। 회의 来週 OK!\n';
    final cases = [
      (List.generate(600, (i) => '$i $mixed').join(), 700),
      (List.generate(900, (i) => 'Mike: שלום ${'α' * (i % 7)} مرحبا item $i. ').join(), 500),
      (_english(40000).join('\n'), null),
      (_chinese(15000).join(), null),
    ];
    for (final (text, max) in cases) {
      final parts = splitLocalParts(text, maxTokens: max);
      expect(parts.length, greaterThan(2));
      expect(parts, _oldSplit(text, max ?? 3000), reason: 'max $max');
      for (final p in parts) {
        expect(localTokenEstimate(p), lessThanOrEqualTo(max ?? 3000));
      }
      expect(localPartsWithTimes(text, 3600000, maxTokens: max).map((p) => p.text), parts);
    }
  });

  test('the one-pass join equals localTagText (CJK, punctuation, empty pieces, mixed)', () {
    TranscriptSegment seg(int i, String t) => TranscriptSegment(
      id: i,
      transcriptId: 't',
      speakerId: 's',
      speakerLabel: 'S',
      startMs: i,
      endMs: i + 1,
      segmentText: t,
      orderIndex: i,
    );
    const pieces = ['', '我们开会。', '好的', 'OK then', ',', '', '…', 'Sarah', '来週', '회의', '。', 'Mike:', ' ', '！', 'ok'];
    for (var n = 0; n <= pieces.length; n++) {
      for (var shift = 0; shift < pieces.length; shift++) {
        final segs = [for (var i = 0; i < n; i++) seg(i, pieces[(i + shift) % pieces.length])];
        expect(localTagTextQuick(segs), localTagText(segs), reason: '$n from $shift');
      }
    }
  });

  test('Re-tag all\'s estimate for twenty 5-hour recordings stays quick', () async {
    final db = memoryDb();
    addTearDown(db.close);
    for (var i = 0; i < 20; i++) {
      await _recording(db, 'r$i', i.isEven ? _english(300000) : _chinese(90000));
    }
    final targets = await retagTargets(db, const {});
    expect(targets, hasLength(20));
    final segments = [for (final t in targets) await db.getSegments(t.transcript.id)];
    final joining = Stopwatch()..start();
    final joined = [for (final s in segments) localTagTextQuick(s)];
    joining.stop();
    final cutting = Stopwatch()..start();
    for (final t in joined) {
      if (needsLocalParts(t)) splitLocalParts(t);
    }
    cutting.stop();
    // ignore: avoid_print
    print('joining ${joining.elapsedMilliseconds} ms, cutting ${cutting.elapsedMilliseconds} ms');
    expect(joined.first, localTagText(segments.first));
    expect(joined[1], localTagText(segments[1]));
    final counting = Stopwatch()..start();
    for (var i = 0; i < targets.length; i++) {
      localTagRequests(targets[i].transcript, segments[i], AppConstants.tagModelQwen);
    }
    counting.stop();
    final w = Stopwatch()..start();
    final seconds = await localRetagSeconds(db, targets, AppConstants.tagModelQwen);
    w.stop();
    // ignore: avoid_print
    print('Re-tag all estimate, 20 recordings: counting parts ${counting.elapsedMilliseconds} ms; '
        'with the segment reads ${w.elapsedMilliseconds} ms ($seconds s of work)');
    expect(counting.elapsedMilliseconds, lessThan(300));
    expect(seconds, greaterThan(20 * 20));
    expect(w.elapsedMilliseconds, lessThan(1500), reason: 'includes reading 20 recordings\' segments');
  });
}

/// The cutter before the speed fix, kept as the oracle: the same steps, the
/// estimate of each substring read with localTokenEstimate.
List<String> _oldSplit(String text, int budget) {
  final runes = text.runes.toList();
  int est(int a, int b) => localTokenEstimate(String.fromCharCodes(runes, a, b));
  bool space(int r) =>
      (r >= 0x09 && r <= 0x0D) || (r >= 0x1C && r <= 0x20) || r == 0x85 || r == 0xA0 || r == 0x1680 ||
      (r >= 0x2000 && r <= 0x200A) || r == 0x2028 || r == 0x2029 || r == 0x202F || r == 0x205F || r == 0x3000;
  bool cjk(int r) =>
      (r >= 0x3040 && r <= 0x30FF) || (r >= 0x3400 && r <= 0x4DBF) || (r >= 0x4E00 && r <= 0x9FFF) ||
      (r >= 0xAC00 && r <= 0xD7AF) || (r >= 0xF900 && r <= 0xFAFF) || (r >= 0xFF00 && r <= 0xFFEF) ||
      (r >= 0x3000 && r <= 0x303F) || (r >= 0x20000 && r <= 0x2FFFF);
  String stripped(int a, int b) {
    while (a < b && space(runes[a])) {
      a++;
    }
    while (b > a && space(runes[b - 1])) {
      b--;
    }
    return String.fromCharCodes(runes, a, b);
  }

  int cut(int start, int end) {
    if (end >= runes.length) return runes.length;
    final floor = start + (end - start) ~/ 2;
    for (var k = end - 1; k >= floor; k--) {
      if (runes[k] == 0x0A) return k + 1;
    }
    const ends = {0x2E, 0x3F, 0x21, 0x3002, 0xFF1F, 0xFF01};
    for (var j = end - 1; j >= floor; j--) {
      if (ends.contains(runes[j]) &&
          (j + 1 == runes.length || runes[j + 1] == 0x20 || runes[j + 1] == 0x0A || cjk(runes[j]))) {
        return j + 1;
      }
    }
    for (var k = end - 1; k >= floor; k--) {
      if (runes[k] == 0x20) return k + 1;
    }
    return end;
  }

  if (est(0, runes.length) <= budget) return [text];
  final parts = <String>[];
  var start = 0;
  while (true) {
    final rest = est(start, runes.length);
    if (rest <= budget) {
      parts.add(stripped(start, runes.length));
      break;
    }
    final k = (rest / budget).ceil();
    final target = math.min(budget, (rest / k).ceil());
    var lo = start, hi = runes.length;
    while (lo < hi) {
      final mid = (lo + hi + 1) ~/ 2;
      if (est(start, mid) <= target) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    final c = math.max(cut(start, lo), start + 1);
    parts.add(stripped(start, c));
    start = c;
    while (start < runes.length && (runes[start] == 0x20 || runes[start] == 0x0A)) {
      start++;
    }
  }
  return parts;
}
