// A backup entry with a CJK name must be marked UTF-8 (general purpose flag
// bit 11) in its local header and in the zip's directory, or tools that
// follow the zip spec (Finder, Windows Explorer) read the name as CP437
// and show it garbled. archive 4.0.9 sets the flag; this keeps it so.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/features/backup/services/backup_zip.dart';

const _utf8Flag = 0x0800;

/// The flags and names of every local header and directory entry in [zip].
({List<(int, String)> local, List<(int, String)> central}) _headers(Uint8List zip) {
  final data = ByteData.sublistView(zip);
  final local = <(int, String)>[];
  final central = <(int, String)>[];
  String name(int at, int length) => String.fromCharCodes(zip.sublist(at, at + length));
  for (var i = 0; i + 4 <= zip.length; i++) {
    final sig = data.getUint32(i, Endian.little);
    if (sig == 0x04034b50) {
      local.add((data.getUint16(i + 6, Endian.little), name(i + 30, data.getUint16(i + 26, Endian.little))));
    } else if (sig == 0x02014b50) {
      central.add((data.getUint16(i + 8, Endian.little), name(i + 46, data.getUint16(i + 28, Endian.little))));
    }
  }
  return (local: local, central: central);
}

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('zip_utf8_'));
  tearDown(() => dir.delete(recursive: true));

  test('a CJK entry name is flagged UTF-8 and reads back the same', () async {
    const audioName = 'audio/会议记录 第一次.m4a';
    const jsonName = 'transcripts/打ち合わせ.json';
    final audio = File('${dir.path}/a.m4a')..writeAsBytesSync(List.filled(1000, 7));
    final zipPath = '${dir.path}/backup.zip';

    final writer = await BackupZipWriter.create(zipPath);
    await writer.addFile(audio.path, audioName, store: true);
    await writer.addBytes(jsonName, '{"a":1}'.codeUnits);
    await writer.close();

    final headers = _headers(File(zipPath).readAsBytesSync());
    expect(headers.local, hasLength(2));
    expect(headers.central, hasLength(2));
    for (final (flags, _) in [...headers.local, ...headers.central]) {
      expect(flags & _utf8Flag, _utf8Flag);
    }

    final reader = await BackupZipReader.open(zipPath);
    try {
      expect(reader.files.map((f) => f.name), [audioName, jsonName]);
      final out = '${dir.path}/out.m4a';
      await reader.writeEntry(reader.findFile(audioName)!, out);
      expect(File(out).readAsBytesSync(), audio.readAsBytesSync());
    } finally {
      await reader.close();
    }

    // Finder's own extractor (ditto) reads the flag. Apple's /usr/bin/unzip
    // 6.00 garbles CJK names even in a flagged zip, so it isn't a check.
    if (Platform.isMacOS && File('/usr/bin/ditto').existsSync()) {
      final out = Directory('${dir.path}/ditto')..createSync();
      final run = await Process.run('/usr/bin/ditto', ['-x', '-k', zipPath, out.path]);
      expect(run.exitCode, 0, reason: '${run.stderr}');
      expect(File('${out.path}/$audioName').existsSync(), isTrue);
      expect(File('${out.path}/$jsonName').existsSync(), isTrue);
    }
  });
}
