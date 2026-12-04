// iPhone model downloads through iOS background downloads
// (BackgroundModelDownloads + LocalModelStore.backgroundFetch), against a
// fake "holo/model_downloads" channel standing in for ModelDownloads.swift:
// progress, cancel, a failure then a retry, and a restart that finds the
// download still running or already finished.
import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/local_ai/background_model_downloads.dart';
import 'package:holo/core/local_ai/local_model_store.dart';

const _channel = MethodChannel('holo/model_downloads');

/// What the fake native side does on 'start': its answer, and what it sends
/// to Dart afterwards.
class _FakeNative {
  final starts = <Map<String, Object?>>[];
  final cancels = <String>[];
  late String Function(Map<String, Object?> args) onStart;

  Future<void> send(String method, Map<String, Object?> args) =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
          _channel.name, _channel.codec.encodeMethodCall(MethodCall(method, args)), (_) {});
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final body = Uint8List.fromList(List.generate(300 * 1024, (i) => i % 251));
  final file = PhoneModelFile(
      name: 'model.bin', url: 'https://example.test/model.bin', bytes: body.length, sha256: sha256.convert(body).toString());
  final pack = PhoneModelPack(
    id: 'bgtest',
    name: 'Test model',
    group: PhoneModelGroup.speech,
    needed: false,
    optional: false,
    purpose: '',
    about: '',
    credit: '',
    licence: (name: '', url: ''),
    modelPage: '',
    files: [file],
  );

  late Directory root;
  late _FakeNative native;
  late BackgroundModelDownloads downloads;
  late LocalModelStore store;

  setUp(() {
    root = Directory.systemTemp.createTempSync('bgmodels');
    native = _FakeNative();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      final args = (call.arguments as Map).cast<String, Object?>();
      if (call.method == 'start') {
        native.starts.add(args);
        return native.onStart(args);
      }
      if (call.method == 'cancel') native.cancels.add(args['path']! as String);
      return null;
    });
    downloads = BackgroundModelDownloads(cancelPoll: const Duration(milliseconds: 5), offScreenRetries: 3);
    store = LocalModelStore(root, backgroundFetch: downloads.fetch, idleTimeout: const Duration(seconds: 30));
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
    root.deleteSync(recursive: true);
  });

  String target() => store.pathOf(pack, file.name);

  /// The native side finishing: the file in place, then 'finished'.
  Future<void> finishNatively() async {
    File(target()).writeAsBytesSync(body);
    await native.send('finished', {'path': target()});
  }

  test('progress reaches the caller, the file is checked and the model is ready', () async {
    final seen = <int>[];
    native.onStart = (args) {
      scheduleMicrotask(() async {
        await native.send('progress', {'path': target(), 'done': 100 * 1024});
        await finishNatively();
      });
      return 'started';
    };
    await store.download(pack, (phase, done, _) {
      if (phase == 'Downloading') seen.add(done);
    }, allowCellular: true);
    expect(store.isReady(pack), isTrue);
    expect(seen, containsAllInOrder([100 * 1024, body.length]));
    final start = native.starts.single;
    expect(start['path'], target());
    expect(start['url'], file.url);
    expect(start['expected'], body.length);
    expect(start['allowCellular'], isTrue);
    expect(start['retries'], 3);
  });

  test('a pause cancels the native download and keeps nothing as ready', () async {
    native.onStart = (_) => 'started';
    var stop = false;
    final done = store.download(pack, (_, _, _) {}, cancelled: () => stop);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    stop = true;
    await expectLater(done, throwsA(isA<LocalDownloadCancelled>()));
    expect(native.cancels, [target()]);
    expect(store.isReady(pack), isFalse);
  });

  test('a dropped connection is a network error; the next try succeeds', () async {
    var tries = 0;
    native.onStart = (_) {
      tries++;
      scheduleMicrotask(() async {
        if (tries == 1) {
          await native.send('failed', {'path': target(), 'kind': 'network', 'message': 'The network connection was lost.'});
        } else {
          await finishNatively();
        }
      });
      return 'started';
    };
    await expectLater(
        store.download(pack, (_, _, _) {}),
        throwsA(isA<LocalModelException>()
            .having((e) => e.network, 'network', isTrue)
            .having((e) => e.message, 'message', 'Download interrupted. Check your connection and try again.')));
    await store.download(pack, (_, _, _) {});
    expect(store.isReady(pack), isTrue);
    expect(native.starts, hasLength(2));
  });

  test('an HTTP error reads like the Android download\'s', () async {
    native.onStart = (_) {
      scheduleMicrotask(() => native.send('failed', {'path': target(), 'kind': 'http', 'message': 'HTTP 404'}));
      return 'started';
    };
    await expectLater(
        store.download(pack, (_, _, _) {}),
        throwsA(isA<LocalModelException>()
            .having((e) => e.message, 'message', 'Download failed (HTTP 404). Try again later.')));
  });

  test('after a restart: attaches to the download still running', () async {
    native.onStart = (_) {
      scheduleMicrotask(() async {
        await native.send('progress', {'path': target(), 'done': 200 * 1024});
        await finishNatively();
      });
      return 'attached';
    };
    final seen = <int>[];
    await store.download(pack, (phase, done, _) => seen.add(done));
    expect(seen.first, 200 * 1024);
    expect(store.isReady(pack), isTrue);
  });

  test('after a restart: a download finished while holo was closed is only checked', () async {
    Directory(store.dirOf(pack).path).createSync(recursive: true);
    File(target()).writeAsBytesSync(body);
    native.onStart = (_) => fail('no download should start');
    await store.download(pack, (_, _, _) {});
    expect(store.isReady(pack), isTrue);
    expect(native.starts, isEmpty);
  });

  test('a finished file the native side reports as done needs no wait', () async {
    native.onStart = (_) {
      File(target()).writeAsBytesSync(body);
      return 'done';
    };
    await store.download(pack, (_, _, _) {});
    expect(store.isReady(pack), isTrue);
  });

  test('a damaged file fails its check and is removed', () async {
    native.onStart = (_) {
      scheduleMicrotask(() async {
        File(target()).writeAsBytesSync(Uint8List(body.length));
        await native.send('finished', {'path': target()});
      });
      return 'started';
    };
    await expectLater(store.download(pack, (_, _, _) {}),
        throwsA(isA<LocalModelException>().having((e) => e.message, 'message', 'The download was damaged. Try again.')));
    expect(File(target()).existsSync(), isFalse);
  });
}
