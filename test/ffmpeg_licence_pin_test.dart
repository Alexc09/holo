// Pins the FFmpeg entry holo adds to the licence page (main.dart's
// `_registerFfmpegLicense`): its packages and its exact text, which names
// where the FFmpeg source is (the LGPL asks for that). Written before the
// text and its links moved to assets/config/app.json, when it read the text
// out of main.dart; the fixture is the pin and stayed unchanged by the move.
// The entry is private and runs only at app start, so main.dart is checked
// to register exactly `appTuning.ffmpegLicence` under those packages.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/app_tuning.dart';

const _fixture = 'test/fixtures/ffmpeg_licence.txt';

void main() {
  test('the FFmpeg licence entry matches the fixture', () {
    expect(File('lib/main.dart').readAsStringSync(),
        contains("LicenseEntryWithLineBreaks(['FFmpeg', 'ffmpeg-kit'], appTuning.ffmpegLicence)"));
    final now = 'packages: FFmpeg, ffmpeg-kit\n\n${appTuning.ffmpegLicence}';
    final file = File(_fixture);
    if (Platform.environment['UPDATE_GOLDENS'] == '1') file.writeAsStringSync('$now\n');
    expect(now, file.readAsStringSync().trimRight());
  });
}
