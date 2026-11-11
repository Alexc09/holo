// Startup sweep of shared-audio copies: share_plus copies every shared file
// into cache/share_plus and only clears it on the next share, so a shared
// recording could stay there for good. cache/share_audio holds holo's
// title-named links.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:holo/features/transcription/services/audio_share.dart';

void main() {
  late Directory cache;
  late Future<Directory> Function() realTemp;

  setUp(() async {
    cache = await Directory.systemTemp.createTemp('share_sweep_');
    realTemp = AudioShare.tempDir;
    AudioShare.tempDir = () async => cache;
  });

  tearDown(() async {
    AudioShare.tempDir = realTemp;
    await cache.delete(recursive: true);
  });

  test('old share copies go, a fresh one (maybe still being read) stays, links go but not their recordings', () async {
    final old = File(p.join(cache.path, 'share_plus', 'Weekly sync.m4a'))..createSync(recursive: true);
    old.setLastModifiedSync(DateTime.now().subtract(const Duration(hours: 2)));
    final fresh = File(p.join(cache.path, 'share_plus', 'Standup.m4a'))..createSync();
    final recording = File(p.join(cache.path, 'recordings', 'a.m4a'))
      ..createSync(recursive: true)
      ..writeAsBytesSync([1, 2, 3]);
    final link = Link(p.join(cache.path, 'share_audio', 'Weekly sync.m4a'))..createSync(recording.path, recursive: true);
    final other = File(p.join(cache.path, 'chunk_0.m4a'))..createSync();

    await sweepShareCaches();
    expect(old.existsSync(), isFalse);
    expect(fresh.existsSync(), isTrue);
    expect(link.parent.existsSync(), isFalse);
    expect(recording.readAsBytesSync(), [1, 2, 3], reason: 'the link is deleted, never its target');
    expect(other.existsSync(), isTrue);
    await sweepShareCaches(); // nothing left to do: quiet
  });

  test('runs at app start without holding it up', () {
    expect(File('lib/main.dart').readAsStringSync(), contains('unawaited(sweepShareCaches())'));
  });
}
