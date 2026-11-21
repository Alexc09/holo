// Pins the FFmpeg entry holo adds to the licence page (main.dart's
// `_registerFfmpegLicense`): its packages and its exact text, which names
// where the FFmpeg source is (the LGPL asks for that). Written before the
// text and its links moved to assets/config/app.json. The function is
// private and runs only at app start, so this reads the text from main.dart
// today; the fixture is the pin and must stay unchanged by the move.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _fixture = 'test/fixtures/ffmpeg_licence.txt';

/// The text of the first licence entry in lib/main.dart: its adjacent
/// single-quoted literals joined, with `\n` read as a line break.
String _licenceInMain() {
  final source = File('lib/main.dart').readAsStringSync();
  final start = source.indexOf("['FFmpeg', 'ffmpeg-kit'],");
  final end = source.indexOf(');', start);
  expect(start, greaterThan(0), reason: 'FFmpeg licence entry not found in lib/main.dart');
  final literals = RegExp(r"'((?:[^'\\]|\\.)*)'").allMatches(source.substring(start, end)).skip(2);
  return literals.map((m) => m.group(1)!.replaceAll(r'\n', '\n').replaceAll(r"\'", "'")).join();
}

void main() {
  test('the FFmpeg licence entry matches the fixture', () {
    final now = 'packages: FFmpeg, ffmpeg-kit\n\n${_licenceInMain()}';
    final file = File(_fixture);
    if (Platform.environment['UPDATE_GOLDENS'] == '1') file.writeAsStringSync('$now\n');
    expect(now, file.readAsStringSync().trimRight());
  });
}
