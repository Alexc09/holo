// Phone model downloads (from holo v2): free-space check, SHA-256 check,
// resume, delete, the old speaker folder. Served by a local HTTP server;
// nothing is fetched from the internet.
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/app_tuning.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/local_ai/local_model_store.dart';

final packXasr = phonePack('xasr');
final packSegmentation = phonePack(segmentationPackId);
final packCampplus = phonePack(speakerEmbeddingPackId);

void main() {
  late HttpServer server;
  late Directory root;
  final body = Uint8List.fromList(List.generate(2 * 1024 * 1024, (i) => i % 251));
  final goodSha = sha256.convert(body).toString();
  final ranges = <String?>[];
  var cutAfter = -1; // > 0: drop the connection after this many bytes

  setUp(() async {
    ranges.clear();
    cutAfter = -1;
    root = Directory.systemTemp.createTempSync('models');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final range = req.headers.value(HttpHeaders.rangeHeader);
      ranges.add(range);
      var from = 0;
      if (range != null) {
        from = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!);
        req.response.statusCode = 206;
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
      // In small pieces, so a download can be stopped half way.
      for (var i = 0; i < part.length; i += 64 * 1024) {
        req.response.add(part.sublist(i, i + 64 * 1024 > part.length ? part.length : i + 64 * 1024));
        await req.response.flush();
      }
      await req.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    root.deleteSync(recursive: true);
  });

  PhoneModelPack pack({String? sha}) => PhoneModelPack(
        id: 'test',
        name: 'Test model',
        group: PhoneModelGroup.speech,
        needed: false,
        optional: false,
        purpose: '',
        about: '',
        credit: '',
        licence: (name: '', url: ''),
        modelPage: '',
        files: [
          PhoneModelFile(
            name: 'model.onnx',
            url: 'http://${server.address.address}:${server.port}/model.onnx',
            bytes: body.length,
            sha256: sha ?? goodSha,
          ),
        ],
      );

  void noProgress(String phase, int done, int total) {}

  test('downloads, checks SHA-256, marks ready; delete removes it', () async {
    final store = LocalModelStore(root);
    final p = pack();
    expect(store.isReady(p), isFalse);
    await store.download(p, noProgress);
    expect(store.isReady(p), isTrue);
    expect(File(store.pathOf(p, 'model.onnx')).lengthSync(), body.length);
    expect(store.partialBytes(p), 0);
    await store.delete(p);
    expect(store.isReady(p), isFalse);
    expect(store.dirOf(p).existsSync(), isFalse);
  });

  test('a damaged download is deleted and not marked ready', () async {
    final store = LocalModelStore(root);
    final p = pack(sha: 'f' * 64);
    await expectLater(
      store.download(p, noProgress),
      throwsA(isA<LocalModelException>().having((e) => e.message, 'message', 'The download was damaged. Try again.')),
    );
    expect(store.isReady(p), isFalse);
    expect(File(store.pathOf(p, 'model.onnx')).existsSync(), isFalse);
  });

  test('not enough free space: refused before anything is fetched', () async {
    final store = LocalModelStore(root, freeBytes: () async => 50 * 1000 * 1000);
    await expectLater(
      store.download(pack(), noProgress),
      throwsA(isA<LocalModelException>().having((e) => e.message, 'message', startsWith('Not enough free space.'))),
    );
    expect(ranges, isEmpty);
  });

  test('bytes needed: what is left plus room to spare (app.json phoneAi.downloads.spareMB)', () {
    final store = LocalModelStore(root);
    final spare = appTuning.phoneAi.downloads.spareBytes;
    expect(store.spareBytes, spare);
    expect(store.bytesNeeded(pack()), body.length + spare);
    expect(store.bytesNeeded(packXasr), packXasr.archive!.bytes + 2 * packXasr.installedBytes + spare);
  });

  test('the folders are holo v2\'s: <root>/<pack id>/ with a .ok marker', () async {
    final store = LocalModelStore(root);
    expect(LocalModelStore.folderName, 'local_models');
    expect(store.dirOf(packCampplus).path, '${root.path}/campplus');
    File('${root.path}/campplus/.ok').createSync(recursive: true);
    expect(store.isReady(packCampplus), isTrue);
    expect(store.onlyFileOf(packCampplus), '${root.path}/campplus/campplus_zh_en_advanced.onnx');
  });

  test('a stopped download resumes from its partial file with a Range request', () async {
    final store = LocalModelStore(root);
    final p = pack();
    var stopNow = false;
    await expectLater(
      store.download(p, (phase, done, total) => stopNow = done > 0, cancelled: () => stopNow),
      throwsA(isA<LocalDownloadCancelled>()),
    );
    final partial = store.partialBytes(p);
    expect(partial, greaterThan(0));
    expect(partial, lessThan(body.length));

    await store.download(p, noProgress);
    expect(ranges.last, 'bytes=$partial-');
    expect(store.isReady(p), isTrue);
    expect(sha256.convert(File(store.pathOf(p, 'model.onnx')).readAsBytesSync()).toString(), goodSha);
  });

  test('a dropped connection says so in plain words and keeps the partial file', () async {
    final store = LocalModelStore(root);
    final p = pack();
    cutAfter = 100 * 1024;
    await expectLater(
        store.download(p, noProgress), throwsA(isA<LocalModelException>().having((e) => e.network, 'network', isTrue)));
    expect(store.isReady(p), isFalse);
    expect(store.partialBytes(p), greaterThan(0));
  });

  test('the old two-model speaker folder: CAM++ moves to its own, both stay ready', () async {
    final store = LocalModelStore(root);
    final old = store.dirOf(packSegmentation)..createSync(recursive: true);
    File('${old.path}/segmentation.int8.onnx').writeAsStringSync('seg');
    File('${old.path}/campplus_zh_en_advanced.onnx').writeAsStringSync('cam');
    File('${old.path}/.ok').writeAsStringSync('x');
    await store.migrate();
    expect(store.isReady(packSegmentation), isTrue);
    expect(store.isReady(packCampplus), isTrue);
    expect(File(store.pathOf(packCampplus, 'campplus_zh_en_advanced.onnx')).readAsStringSync(), 'cam');
    expect(File('${old.path}/campplus_zh_en_advanced.onnx').existsSync(), isFalse);
    await store.migrate(); // nothing left to move
    expect(store.isReady(packCampplus), isTrue);
  });

  test('a partial CAM++ in the old folder moves too, not marked ready', () async {
    final store = LocalModelStore(root);
    final old = store.dirOf(packSegmentation)..createSync(recursive: true);
    File('${old.path}/campplus_zh_en_advanced.onnx.part').writeAsStringSync('ca');
    await store.migrate();
    expect(store.isReady(packCampplus), isFalse);
    expect(store.partialBytes(packCampplus), 2);
  });

  test('model sizes read like the Settings list', () {
    expect(formatModelSize(2 * 1000 * 1000), '2.0 MB');
    expect(formatModelSize(175 * 1000 * 1000), '175 MB');
    expect(formatModelSize(1500 * 1000 * 1000), '1.50 GB');
  });
}
