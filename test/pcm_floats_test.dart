// The phone's speech stages read 16-bit PCM in blocks (a whole recording for
// speaker detection): the samples must be the ones a single read gives.
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/local_ai/local_speech_engine.dart';

/// The samples as one read of the whole range gives them.
List<double> _whole(Uint8List bytes, int start, int count) {
  final data = ByteData.sublistView(bytes);
  final end = min(start + count, bytes.length ~/ 2);
  return [for (var i = start; i < end; i++) data.getInt16(i * 2, Endian.little) / 32768.0];
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('pcm_floats_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  // Two and a half read blocks (10 s each), and half a sample at the end.
  const samples = localSampleRate * 25;
  final random = Random(7);
  final bytes = Uint8List.fromList([for (var i = 0; i < samples * 2 + 1; i++) random.nextInt(256)]);
  // The loudest values, on the first block's edge.
  ByteData.sublistView(bytes)
    ..setInt16((localSampleRate * 10 - 1) * 2, -32768, Endian.little)
    ..setInt16(localSampleRate * 10 * 2, 32767, Endian.little);

  void check(String what, int start, int count, int length) {
    test(what, () {
      final raf = (File('${tmp.path}/a.pcm')..writeAsBytesSync(bytes)).openSync();
      addTearDown(raf.closeSync);
      final got = readPcmFloats(raf, start, count);
      expect(got.length, length);
      final want = _whole(bytes, start, count);
      expect(want.length, length);
      for (var i = 0; i < length; i++) {
        if (got[i] != want[i]) fail('sample $i: ${got[i]}, not ${want[i]}');
      }
    });
  }

  check('the whole file, over several blocks', 0, samples, samples);
  check('exactly one block', 0, localSampleRate * 10, localSampleRate * 10);
  check('a piece across a block edge', 12345, localSampleRate * 11, localSampleRate * 11);
  check('the file ends first, past a block edge: only what is there', localSampleRate, samples, samples - localSampleRate);
  check('the file ends within the first block', samples - 100, 500, 100);
  check('past the end: nothing', samples + 10, 100, 0);
  check('no samples asked for', 0, 0, 0);
}
