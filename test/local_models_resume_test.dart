// Phone model downloads that pick up where they stopped (from holo v2): a
// partial file an earlier run left (the app was killed, or the connection
// dropped) resumes with a Range request; a server that ignores the Range
// starts the file again. One download() is one attempt: the caller retries.
// The Wi-Fi and app-start half lives with the download notifier
// (features/local_ai). Served by a local HTTP server.
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/local_ai/local_model_store.dart';

void main() {
  late HttpServer server;
  late Directory root;
  final body = Uint8List.fromList(List.generate(512 * 1024, (i) => i % 7));
  final ranges = <String?>[];
  var honourRange = true;
  var cutAfter = -1;

  setUp(() async {
    ranges.clear();
    honourRange = true;
    cutAfter = -1;
    root = Directory.systemTemp.createTempSync('resume');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final range = req.headers.value(HttpHeaders.rangeHeader);
      ranges.add(range);
      var from = 0;
      if (range != null && honourRange) {
        from = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!);
        req.response.statusCode = HttpStatus.partialContent;
      }
      final part = body.sublist(from);
      req.response.contentLength = part.length;
      if (cutAfter > 0) {
        final socket = await req.response.detachSocket();
        socket.add(part.sublist(0, cutAfter));
        await socket.flush();
        socket.destroy();
        return;
      }
      req.response.add(part);
      await req.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    root.deleteSync(recursive: true);
  });

  PhoneModelPack pack() => PhoneModelPack(
        id: 'm',
        name: 'm.bin',
        group: PhoneModelGroup.tags,
        needed: false,
        optional: false,
        purpose: '',
        about: '',
        credit: '',
        licence: (name: '', url: ''),
        modelPage: '',
        files: [
          PhoneModelFile(
            name: 'm.bin',
            url: 'http://${server.address.address}:${server.port}/m.bin',
            bytes: body.length,
            sha256: sha256.convert(body).toString(),
          ),
        ],
      );

  void noProgress(String phase, int done, int total) {}

  test('a dropped download, then the next attempt: resumes from the partial file', () async {
    final store = LocalModelStore(root);
    final p = pack();
    cutAfter = 100 * 1024;
    await expectLater(store.download(p, noProgress), throwsA(isA<LocalModelException>()));
    final partial = store.partialBytes(p);
    expect(partial, greaterThan(0));

    cutAfter = -1;
    await store.download(p, noProgress);
    expect(ranges.last, 'bytes=$partial-');
    expect(store.isReady(p), isTrue);
    expect(sha256.convert(File(store.pathOf(p, 'm.bin')).readAsBytesSync()).toString(), sha256.convert(body).toString());
  });

  test('a partial file left by a killed app (no store object kept): a new store resumes it', () async {
    final p = pack();
    final dir = Directory('${root.path}/m')..createSync(recursive: true);
    File('${dir.path}/m.bin.part').writeAsBytesSync(body.sublist(0, 1000));
    await LocalModelStore(root).download(p, noProgress);
    expect(ranges.single, 'bytes=1000-');
    expect(LocalModelStore(root).isReady(p), isTrue);
  });

  test('a server that ignores the Range: the file starts again and is still right', () async {
    final p = pack();
    final dir = Directory('${root.path}/m')..createSync(recursive: true);
    File('${dir.path}/m.bin.part').writeAsBytesSync(body.sublist(0, 1000));
    honourRange = false;
    await LocalModelStore(root).download(p, noProgress);
    expect(File('${dir.path}/m.bin').lengthSync(), body.length);
    expect(LocalModelStore(root).isReady(p), isTrue);
  });

  test('a ready pack is not fetched again', () async {
    final store = LocalModelStore(root);
    final p = pack();
    await store.download(p, noProgress);
    ranges.clear();
    await store.download(p, noProgress);
    expect(ranges, isEmpty);
  });
}
