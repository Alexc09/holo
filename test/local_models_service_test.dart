// Phone model downloads (1.1.8, from holo v2), every model at once: nothing
// starts without a tap, Wi-Fi only unless the lasting "Use mobile data"
// switch, pauses off Wi-Fi and resumes, pause / resume, delete with an Undo
// window, remembers taps and pauses across a restart, notification only
// while downloading, progress over a set; a dropped download is retried
// quietly with a Range resume, then fails; a damaged file fails at once.
// Served by a local HTTP server through the real LocalModelStore.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/app_tuning.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/local_ai/local_model_store.dart';
import 'package:holo/core/services/background_work_keeper.dart';
import 'package:holo/features/local_ai/providers/local_ai_settings_provider.dart';
import 'package:holo/features/local_ai/providers/local_models_provider.dart';
import 'package:holo/core/services/recording_host.dart';

class _Wifi implements WifiSource {
  _Wifi(this.on);
  bool on;
  final _c = StreamController<bool>.broadcast();

  void set(bool v) {
    on = v;
    _c.add(v);
  }

  @override
  Future<bool> onWifi() async => on;

  @override
  Stream<bool> get changes => _c.stream;
}

class _Backend implements ForegroundServiceBackend {
  final texts = <String>[];
  bool running = false;

  @override
  Future<bool> get isRunning async => running;

  @override
  Future<bool> start({required String title, required String text, required String route}) async {
    running = true;
    texts.add(text);
    return true;
  }

  @override
  Future<void> update({required String title, required String text, required String route}) async => texts.add(text);

  @override
  Future<void> stop() async => running = false;
}

void main() {
  late HttpServer server;
  late Directory root;
  late _Backend backend;
  final requests = <String>[];
  final ranges = <String?>[];
  var slow = Duration.zero;
  // Bytes after which the server stops sending without closing (-1: never).
  var stallAt = -1;
  // The first [drops] requests get [dropAfter] bytes and then the
  // connection breaks (a dropped download).
  var drops = 0;
  const dropAfter = 64 * 1024;
  var stallGate = Completer<void>();
  final bodies = <String, Uint8List>{
    'shared.bin': Uint8List.fromList(List.generate(300 * 1024, (i) => i % 7)),
    'a.bin': Uint8List.fromList(List.generate(1024 * 1024, (i) => i % 11)),
    'b.bin': Uint8List.fromList(List.generate(200 * 1024, (i) => i % 13)),
    'c.bin': Uint8List.fromList(List.generate(1024 * 1024, (i) => i % 17)),
    // Its id is LFM2.5's, to resume a download an older build saved as a
    // bundle id ('lfm').
    'lfm25_12b.bin': Uint8List.fromList(List.generate(100 * 1024, (i) => i % 5)),
    // The speaker packs' ids, for a speech model's coupled download.
    'diar.bin': Uint8List.fromList(List.generate(150 * 1024, (i) => i % 19)),
    'campplus.bin': Uint8List.fromList(List.generate(250 * 1024, (i) => i % 23)),
  };

  PhoneModelPack pack(String name, {String? sha}) => testPack(
        id: name.split('.').first,
        name: name,
        file: PhoneModelFile(
          name: name,
          url: 'http://${server.address.address}:${server.port}/$name',
          bytes: bodies[name]!.length,
          sha256: sha ?? sha256.convert(bodies[name]!).toString(),
        ),
      );

  late PhoneModelPack shared, a, b, c, lfm;
  late _Wifi wifi;

  // v2's tests ran without quiet retries; the retry tests below give their
  // own count and delay.
  LocalModelsNotifier make(
          {int? freeBytes,
          Duration? idleTimeout,
          List<PhoneModelPack>? packs,
          Duration networkSettle = Duration.zero,
          int quietRetries = 0,
          Duration retryFirstDelay = Duration.zero}) =>
      LocalModelsNotifier(
        networkSettle: networkSettle,
        quietRetries: quietRetries,
        retryFirstDelay: retryFirstDelay,
        store: () async => LocalModelStore(root,
            freeBytes: freeBytes == null ? null : () async => freeBytes,
            idleTimeout: idleTimeout ?? const Duration(seconds: 30)),
        wifi: wifi,
        packs: packs ?? [shared, a, b, c, lfm],
      );

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 1000 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(done(), isTrue);
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    requests.clear();
    ranges.clear();
    slow = Duration.zero;
    stallAt = -1;
    stallGate = Completer<void>();
    drops = 0;
    RecordingHost.resetForTest();
    RecordingHost.send = (_) async {};
    root = Directory.systemTemp.createTempSync('models');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final name = req.uri.pathSegments.last;
      requests.add(name);
      final range = req.headers.value(HttpHeaders.rangeHeader);
      ranges.add(range);
      var from = 0;
      if (range != null) {
        from = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!);
        req.response.statusCode = 206;
      }
      final body = bodies[name]!.sublist(from);
      req.response.contentLength = body.length;
      if (drops > 0) {
        drops--;
        // Headers and part of the body by hand, then the socket goes.
        final socket = await req.response.detachSocket(writeHeaders: false);
        final status = range == null ? '200 OK' : '206 Partial Content';
        socket.add(utf8.encode('HTTP/1.1 $status\r\ncontent-length: ${body.length}\r\n\r\n'));
        socket.add(body.sublist(0, body.length < dropAfter ? body.length : dropAfter));
        await socket.flush();
        socket.destroy();
        return;
      }
      try {
        for (var i = 0; i < body.length; i += 32 * 1024) {
          if (stallAt >= 0 && from + i >= stallAt) await stallGate.future;
          req.response.add(body.sublist(i, i + 32 * 1024 > body.length ? body.length : i + 32 * 1024));
          await req.response.flush();
          if (slow > Duration.zero) await Future<void>.delayed(slow);
        }
        await req.response.close();
      } catch (_) {}
    });
    shared = pack('shared.bin');
    a = pack('a.bin');
    b = pack('b.bin');
    c = pack('c.bin');
    lfm = pack('lfm25_12b.bin');
    wifi = _Wifi(true);
    await BackgroundWorkKeeper.resetForTest();
    backend = _Backend();
    BackgroundWorkKeeper.backend = backend;
    BackgroundWorkKeeper.minUpdateInterval = Duration.zero;
    BackgroundWorkKeeper.stopGrace = Duration.zero;
  });

  tearDown(() async {
    if (!stallGate.isCompleted) stallGate.complete();
    await server.close(force: true);
    root.deleteSync(recursive: true);
    await BackgroundWorkKeeper.resetForTest();
    BackgroundWorkKeeper.backend = const PluginForegroundServiceBackend();
  });

  LocalModelPhase phase(LocalModelsNotifier n, PhoneModelPack p) => n.state.status(p).phase;

  test('nothing downloads without a tap', () async {
    final n = make();
    await until(() => n.state.loaded);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(requests, isEmpty);
    expect(phase(n, a), LocalModelPhase.notDownloaded);
    expect(n.state.requested, isEmpty);
    expect(n.state.requestedProgress.phase, LocalProgressPhase.none);
    n.dispose();
  });

  test('on Wi-Fi: downloads the models, all at once, progress in the notification', () async {
    final n = make();
    await n.download([shared, a]);
    expect(n.state.isReady(shared) && n.state.isReady(a), isTrue);
    expect(phase(n, a), LocalModelPhase.ready);
    expect(requests, unorderedEquals(['shared.bin', 'a.bin']));
    expect(backend.texts.any((t) => RegExp(r'^Downloading (a\.bin|2 models) · \d+% · [\d.]+ MB of [\d.]+ MB( · [\d.]+ [KM]B/s)?$').hasMatch(t)), isTrue,
        reason: '${backend.texts}');
    expect(BackgroundWorkKeeper.hasActiveJobs, isFalse);
    expect(n.state.requested, isEmpty);
    expect(n.state.progress([shared, a]).allReady, isTrue);
    n.dispose();
  });

  test('two models download at once; progress over the set counts every byte and only goes up', () async {
    slow = const Duration(milliseconds: 20);
    final n = make();
    final done = n.download([b, a, c]);
    // All three asked for before any ends.
    await until(() => requests.length == 3);
    expect(requests, unorderedEquals(['a.bin', 'b.bin', 'c.bin']));
    expect([a, b, c].any(n.state.isReady), isFalse);
    expect(n.state.requested, {a, b, c});
    await until(() => n.state.status(a).doneBytes > 0 && n.state.status(c).doneBytes > 0);
    final pr = n.state.progress([a, c]);
    expect(pr.phase, LocalProgressPhase.downloading);
    expect(pr.downloading, [a, c]);
    expect(pr.totalBytes, a.downloadBytes + c.downloadBytes);
    expect(pr.doneBytes, n.state.status(a).doneBytes + n.state.status(c).doneBytes);
    expect(pr.fraction, inExclusiveRange(0, 1));
    expect(n.state.downloadProgress.totalBytes, a.downloadBytes + b.downloadBytes + c.downloadBytes);
    expect(backend.texts.any((t) => RegExp(r'^Downloading [23] models · \d+% · [\d.]+ MB of [\d.]+ MB( · [\d.]+ [KM]B/s)?$').hasMatch(t)), isTrue,
        reason: '${backend.texts}');
    // b (5 times smaller) ends first: the % over all three doesn't drop.
    var last = 0.0;
    while ([a, c].any((p) => !n.state.isReady(p))) {
      final f = n.state.downloadProgress.fraction;
      expect(f, greaterThanOrEqualTo(last));
      last = f;
      if (n.state.isReady(b) && !n.state.isReady(a)) {
        expect(n.state.downloadProgress.totalBytes, a.downloadBytes + b.downloadBytes + c.downloadBytes);
        expect(n.state.requestedProgress.totalBytes, a.downloadBytes + b.downloadBytes + c.downloadBytes);
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await done;
    expect(n.state.batch, isEmpty, reason: 'the round ends with the last download');
    n.dispose();
  });

  test('pause one while the other carries on', () async {
    slow = const Duration(milliseconds: 20);
    final n = make();
    final done = n.download([a, c]);
    await until(() => n.state.status(a).doneBytes > 0 && n.state.status(c).doneBytes > 0);
    n.pause(a);
    await until(() => phase(n, a) == LocalModelPhase.paused);
    expect(phase(n, c), LocalModelPhase.downloading);
    final at = n.state.status(c).doneBytes;
    await until(() => n.state.status(c).doneBytes > at || n.state.isReady(c));
    await done;
    expect(n.state.isReady(c), isTrue);
    expect(phase(n, a), LocalModelPhase.paused);
    expect(n.state.status(a).doneBytes, inExclusiveRange(0, a.downloadBytes));
    // Resume carries on from a's partial file.
    slow = Duration.zero;
    n.resume(a);
    await until(() => n.state.isReady(a));
    expect(ranges.last, isNotNull);
    n.dispose();
  });

  test('pause all and resume all', () async {
    slow = const Duration(milliseconds: 20);
    final n = make();
    final done = n.download([a, c]);
    await until(() => n.state.status(a).doneBytes > 0 && n.state.status(c).doneBytes > 0);
    n.pauseAll([a, c]);
    await done.timeout(const Duration(seconds: 2));
    expect([a, c].map((p) => phase(n, p)), everyElement(LocalModelPhase.paused));
    expect(BackgroundWorkKeeper.hasActiveJobs, isFalse);
    slow = Duration.zero;
    n.resumeAll([a, c]);
    await until(() => [a, c].every(n.state.isReady));
    n.dispose();
  });

  test('leaving Wi-Fi pauses every running download; they all go on when Wi-Fi is back', () async {
    slow = const Duration(milliseconds: 20);
    final n = make();
    final done = n.download([a, c]);
    await until(() => n.state.status(a).doneBytes > 0 && n.state.status(c).doneBytes > 0);
    wifi.set(false);
    await until(() => phase(n, a) == LocalModelPhase.waitingForWifi && phase(n, c) == LocalModelPhase.waitingForWifi);
    expect(n.state.requestedProgress.phase, LocalProgressPhase.waitingForWifi);
    slow = Duration.zero;
    wifi.set(true);
    await done;
    expect({for (final p in [a, c]) p.id: n.state.status(p).phase},
        {a.id: LocalModelPhase.ready, c.id: LocalModelPhase.ready}, reason: '${n.state.errors}');
    n.dispose();
  });

  test('the connection breaks before the phone reports Wi-Fi gone: it waits for Wi-Fi, not fails', () async {
    stallAt = 512 * 1024;
    final n = make(idleTimeout: const Duration(milliseconds: 200), networkSettle: const Duration(milliseconds: 400));
    final done = n.download([a]);
    await until(() => n.state.status(a).doneBytes > 0);
    // Wi-Fi goes without an event yet; the stalled socket times out first.
    wifi.on = false;
    await until(() => phase(n, a) == LocalModelPhase.waitingForWifi);
    expect(n.state.errors, isEmpty);
    stallAt = -1;
    wifi.set(true);
    await done;
    expect(n.state.isReady(a), isTrue);
    expect(ranges.last, isNotNull, reason: 'resumed from the partial file');
    n.dispose();
  });

  test('one model failing leaves the others alone', () async {
    final bad = pack('b.bin', sha: '0' * 64);
    slow = const Duration(milliseconds: 5);
    final n = make(packs: [shared, a, bad]);
    await n.download([a, bad, shared]);
    expect(phase(n, bad), LocalModelPhase.failed);
    expect(n.state.status(bad).error, 'The download was damaged. Try again.');
    expect(n.state.isReady(a) && n.state.isReady(shared), isTrue);
    expect(LocalModelStore(root).isReady(a), isTrue);
    n.dispose();
  });

  test('off Wi-Fi: waits, fetches nothing and shows no notification, then goes when Wi-Fi is back', () async {
    wifi.on = false;
    final n = make();
    final done = n.download([a]);
    await until(() => phase(n, a) == LocalModelPhase.waitingForWifi);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(requests, isEmpty);
    expect(BackgroundWorkKeeper.hasActiveJobs, isFalse);
    expect(backend.texts, isEmpty);
    expect(n.state.requestedProgress.phase, LocalProgressPhase.waitingForWifi);
    expect(n.state.requestedProgress.leftBytes, a.downloadBytes);
    wifi.set(true);
    await done;
    expect(n.state.isReady(a), isTrue);
    expect(backend.texts.first, startsWith('Downloading a.bin'));
    n.dispose();
  });

  test('"Use mobile data" is a lasting switch: on, waiting downloads start; remembered', () async {
    wifi.on = false;
    final n = make();
    final done = n.download([a]);
    await until(() => phase(n, a) == LocalModelPhase.waitingForWifi);
    await n.setUseMobileData(true);
    await until(() => n.state.status(a).onMobileData || n.state.isReady(a));
    await done;
    expect(n.state.isReady(a), isTrue);
    n.dispose();
    expect((await SharedPreferences.getInstance()).getBool(PrefKeys.localUseMobileData), isTrue);
    final again = make();
    await until(() => again.state.loaded);
    expect(again.state.useMobileData, isTrue);
    // Off: new downloads wait for Wi-Fi again.
    await again.setUseMobileData(false);
    unawaited(again.download([b]));
    await until(() => phase(again, b) == LocalModelPhase.waitingForWifi);
    again.dispose();
  });

  test('a restart brings back every download at once; a paused one stays paused', () async {
    wifi.on = false;
    final first = make();
    unawaited(first.download([shared, a, b]));
    await until(() => [shared, a, b].every((p) => phase(first, p) == LocalModelPhase.waitingForWifi));
    first.pause(b);
    await until(() => phase(first, b) == LocalModelPhase.paused);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    first.dispose();

    final n = make();
    await until(() => phase(n, a) == LocalModelPhase.waitingForWifi && phase(n, shared) == LocalModelPhase.waitingForWifi);
    expect(phase(n, b), LocalModelPhase.paused);
    wifi.set(true);
    await until(() => n.state.isReady(a) && n.state.isReady(shared));
    expect(phase(n, b), LocalModelPhase.paused);
    expect(requests, unorderedEquals(['shared.bin', 'a.bin']));
    n.dispose();
  });

  test('the tap is remembered: after a restart it waits for Wi-Fi and resumes without a tap', () async {
    wifi.on = false;
    final first = make();
    unawaited(first.download([a]));
    await until(() => phase(first, a) == LocalModelPhase.waitingForWifi);
    first.dispose();
    expect((await SharedPreferences.getInstance()).getStringList(PrefKeys.localModelDownloads), ['a']);

    final n = make();
    await until(() => phase(n, a) == LocalModelPhase.waitingForWifi);
    expect(requests, isEmpty);
    wifi.set(true);
    await until(() => n.state.isReady(a));
    expect((await SharedPreferences.getInstance()).getStringList(PrefKeys.localModelDownloads), isEmpty);
    n.dispose();
  });

  test('a download an older build saved as a bundle id resumes as its models', () async {
    SharedPreferences.setMockInitialValues({PrefKeys.localModelDownloads: ['lfm']});
    final n = make();
    await until(() => n.state.isReady(lfm));
    expect(phase(n, a), LocalModelPhase.notDownloaded);
    n.dispose();
  });

  test('leaving Wi-Fi mid-download waits; it resumes from the partial file', () async {
    slow = const Duration(milliseconds: 20);
    final n = make();
    final done = n.download([a]);
    await until(() => requests.contains('a.bin'));
    await Future<void>.delayed(const Duration(milliseconds: 60));
    wifi.set(false);
    await until(() => phase(n, a) == LocalModelPhase.waitingForWifi);
    expect(n.state.status(a).doneBytes, greaterThan(0));
    slow = Duration.zero;
    wifi.set(true);
    await done;
    expect(n.state.isReady(a), isTrue);
    expect(ranges.last, isNotNull, reason: 'resumed with a Range request');
    n.dispose();
  });

  test('pause keeps the partial file and is remembered; resume carries on with a Range request', () async {
    slow = const Duration(milliseconds: 20);
    final n = make();
    final done = n.download([a]);
    await until(() => n.state.status(a).doneBytes > 0);
    n.pause(a);
    await done;
    expect(phase(n, a), LocalModelPhase.paused);
    final at = n.state.status(a).doneBytes;
    expect(at, inExclusiveRange(0, a.downloadBytes));
    expect(n.state.requestedProgress.phase, LocalProgressPhase.paused);
    expect(BackgroundWorkKeeper.hasActiveJobs, isFalse);
    n.dispose();

    final again = make();
    await until(() => again.state.loaded);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(phase(again, a), LocalModelPhase.paused, reason: 'a pause is not resumed by a restart');
    slow = Duration.zero;
    again.resume(a);
    await until(() => again.state.isReady(a));
    expect(ranges.last, 'bytes=$at-');
    expect(again.state.paused, isEmpty);
    again.dispose();
  });

  test('pause while waiting for Wi-Fi: nothing fetched', () async {
    wifi.on = false;
    final n = make();
    final done = n.download([a]);
    await until(() => phase(n, a) == LocalModelPhase.waitingForWifi);
    n.pause(a);
    await done;
    expect(phase(n, a), LocalModelPhase.paused);
    expect(requests, isEmpty);
    expect(BackgroundWorkKeeper.hasActiveJobs, isFalse);
    n.dispose();
  });

  test('delete: Not downloaded at once, files kept until the Undo window ends; Undo puts it back', () async {
    final n = make();
    await n.download([a]);
    final store = LocalModelStore(root);
    n.delete(a, undoWindow: const Duration(milliseconds: 80));
    expect(phase(n, a), LocalModelPhase.notDownloaded);
    expect(n.state.isReady(a), isFalse);
    expect(store.isReady(a), isTrue, reason: 'files stay inside the window');
    n.undoDelete(a);
    expect(phase(n, a), LocalModelPhase.ready);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(store.isReady(a), isTrue, reason: 'Undo cancelled the delete');

    n.delete(a, undoWindow: const Duration(milliseconds: 30));
    await until(() => !store.dirOf(a).existsSync());
    await until(() => !n.state.pendingDelete.contains(a.id));
    expect(phase(n, a), LocalModelPhase.notDownloaded);
    n.dispose();
  });

  test('delete drops the text model file\'s weight caches once the files go; a speech pack asks for none',
      () async {
    bodies['m.litertlm'] = bodies['a.bin']!;
    final m = pack('m.litertlm');
    final dropped = <String>[];
    final n = LocalModelsNotifier(
      networkSettle: Duration.zero,
      quietRetries: 0,
      retryFirstDelay: Duration.zero,
      store: () async => LocalModelStore(root, idleTimeout: const Duration(seconds: 30)),
      wifi: wifi,
      packs: [a, m],
      dropCaches: (f) async => dropped.add(f),
    );
    await n.download([a, m]);
    n.delete(m, undoWindow: const Duration(milliseconds: 30));
    expect(dropped, isEmpty, reason: 'nothing goes inside the Undo window');
    await until(() => dropped.isNotEmpty);
    expect(dropped, ['m.litertlm']);
    n.delete(a, undoWindow: const Duration(milliseconds: 10));
    await until(() => !LocalModelStore(root).dirOf(a).existsSync());
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(dropped, ['m.litertlm'], reason: 'a.bin is no text model');
    n.dispose();
  });

  test('an older file on the phone: Ready with Update available; Download updates it and it stays ready throughout',
      () async {
    final store = LocalModelStore(root);
    await store.dirOf(a).create(recursive: true);
    File(store.pathOf(a, 'a.bin')).writeAsBytesSync(bodies['a.bin']!.sublist(1));
    File('${store.dirOf(a).path}/.ok').writeAsStringSync('2026-11-28T10:00:00.000');
    final n = make();
    await until(() => n.state.loaded);
    expect(n.state.isReady(a), isTrue, reason: 'the old file keeps working');
    expect(n.state.status(a).updateAvailable, isTrue);
    expect(n.state.requested, isEmpty, reason: 'no Home notice for an update');
    final run = n.download([a]);
    expect(n.state.isReady(a), isTrue, reason: 'jobs keep using the old file while it downloads');
    await run;
    expect(phase(n, a), LocalModelPhase.ready);
    expect(n.state.status(a).updateAvailable, isFalse);
    expect(File(store.pathOf(a, 'a.bin')).readAsBytesSync(), bodies['a.bin']);
    n.dispose();
  });

  test('a stalled connection fails as "Download interrupted" after the idle timeout', () async {
    stallAt = 512 * 1024;
    final n = make(idleTimeout: const Duration(milliseconds: 200));
    await n.download([a]).timeout(const Duration(seconds: 5));
    expect(phase(n, a), LocalModelPhase.failed);
    expect(n.state.status(a).error, 'Download interrupted. Check your connection and try again.');
    expect(BackgroundWorkKeeper.hasActiveJobs, isFalse);
    n.dispose();
  });

  test('pause stops a stalled download at once; delete ends at once too', () async {
    stallAt = 512 * 1024;
    final n = make();
    final done = n.download([a]);
    await until(() => n.state.status(a).doneBytes > 0);
    n.pause(a);
    await done.timeout(const Duration(seconds: 2));
    expect(phase(n, a), LocalModelPhase.paused);

    // Delete of a running one: the files go when the window ends, without
    // waiting for the next bytes.
    n.resume(a);
    await until(() => n.state.status(a).phase == LocalModelPhase.downloading && requests.length >= 2);
    final store = LocalModelStore(root);
    n.delete(a, undoWindow: const Duration(milliseconds: 30));
    await until(() => !n.state.pendingDelete.contains(a.id));
    expect(store.dirOf(a).existsSync(), isFalse);
    expect(phase(n, a), LocalModelPhase.notDownloaded);
    n.dispose();
  });

  test('a paused download is never saved as one to resume (a kill before it ends keeps it paused)', () async {
    stallAt = 512 * 1024;
    final n = make();
    final done = n.download([a]);
    await until(() => n.state.status(a).doneBytes > 0);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList(PrefKeys.localModelDownloads), [a.id]);
    n.pause(a);
    // What a restart would read at any moment once the pause is saved.
    final seen = <List<String>?>[];
    void look() {
      if (prefs.getStringList(PrefKeys.localModelsPaused)?.contains(a.id) ?? false) {
        seen.add(prefs.getStringList(PrefKeys.localModelDownloads));
      }
    }

    while (n.state.jobs.containsKey(a.id)) {
      look();
      await Future<void>.delayed(Duration.zero);
    }
    await done;
    look();
    expect(seen, isNotEmpty);
    expect(seen.where((l) => l?.contains(a.id) ?? false), isEmpty, reason: 'saved as paused and to resume');
    expect(prefs.getStringList(PrefKeys.localModelsPaused), [a.id]);
    n.dispose();
  });

  test('Undo of a delete mid-download starts it again from the partial file', () async {
    slow = const Duration(milliseconds: 20);
    final n = make();
    unawaited(n.download([a]));
    await until(() => n.state.status(a).doneBytes > 0);
    n.delete(a, undoWindow: const Duration(seconds: 5));
    expect(phase(n, a), LocalModelPhase.notDownloaded);
    n.undoDelete(a);
    slow = Duration.zero;
    await until(() => n.state.isReady(a));
    expect(ranges.last, isNotNull, reason: 'resumed with a Range request');
    expect(n.state.pendingDelete, isEmpty);
    n.dispose();
  });

  test('Undo of a delete of a paused download keeps it paused', () async {
    slow = const Duration(milliseconds: 20);
    final n = make();
    final done = n.download([a]);
    await until(() => n.state.status(a).doneBytes > 0);
    n.pause(a);
    await done;
    final at = n.state.status(a).doneBytes;
    n.delete(a, undoWindow: const Duration(seconds: 5));
    n.undoDelete(a);
    expect(phase(n, a), LocalModelPhase.paused);
    expect(n.state.status(a).doneBytes, at);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(n.state.jobs, isEmpty, reason: 'Undo doesn\'t start a paused one');
    expect((await SharedPreferences.getInstance()).getStringList(PrefKeys.localModelsPaused), [a.id]);
    n.dispose();
  });

  test('deleting the picked speech model: moves to the other one only when it is on the phone; Undo moves it back',
      () async {
    SharedPreferences.setMockInitialValues({});
    final settings = LocalAiSettingsNotifier();
    await settings.update((s) => s.copyWith(asrModel: LocalAsrModel.senseVoice));
    final packVad = phonePack(vadPackId);
    final packXasr = phoneAsrPack(LocalAsrModel.xasr);
    final packSenseVoice = phoneAsrPack(LocalAsrModel.senseVoice);
    final n = _Settable(
        store: () async => LocalModelStore(root), wifi: wifi, packs: [packVad, packXasr, packSenseVoice], settings: () => settings);
    await until(() => n.state.loaded);

    // X-ASR isn't on the phone: the pick stays (it shows "Not downloaded").
    n.put(n.state.copyWith(readyPacks: {packVad.id, packSenseVoice.id}));
    expect(n.delete(packSenseVoice, undoWindow: const Duration(seconds: 5)), isNull);
    await Future<void>.delayed(Duration.zero);
    expect(settings.state!.asrModel, LocalAsrModel.senseVoice);
    n.undoDelete(packSenseVoice);
    await Future<void>.delayed(Duration.zero);
    expect(settings.state!.asrModel, LocalAsrModel.senseVoice);

    // X-ASR is on the phone: the pick moves there (the toast says so).
    n.put(n.state.copyWith(readyPacks: {packVad.id, packXasr.id, packSenseVoice.id}));
    expect(n.delete(packSenseVoice, undoWindow: const Duration(seconds: 5)), LocalAsrModel.xasr);
    await Future<void>.delayed(Duration.zero);
    expect(settings.state!.asrModel, LocalAsrModel.xasr);
    n.undoDelete(packSenseVoice);
    await Future<void>.delayed(Duration.zero);
    expect(settings.state!.asrModel, LocalAsrModel.senseVoice);

    // The other way round: deleting a picked X-ASR moves to SenseVoice.
    await settings.update((s) => s.copyWith(asrModel: LocalAsrModel.xasr));
    expect(n.delete(packXasr, undoWindow: const Duration(seconds: 5)), LocalAsrModel.senseVoice);
    await Future<void>.delayed(Duration.zero);
    expect(settings.state!.asrModel, LocalAsrModel.senseVoice);
    n.undoDelete(packXasr);
    await Future<void>.delayed(Duration.zero);
    expect(settings.state!.asrModel, LocalAsrModel.xasr);

    // Deleting the model that isn't picked never moves it.
    expect(n.delete(packSenseVoice, undoWindow: const Duration(seconds: 5)), isNull);
    expect(settings.state!.asrModel, LocalAsrModel.xasr);
    n.undoDelete(packSenseVoice);
    n.dispose();
    settings.dispose();
  });

  test('not enough space: failed, with the reason; asked again it starts over', () async {
    final n = make(freeBytes: 1000);
    await n.download([a]);
    final s = n.state.status(a);
    expect(s.phase, LocalModelPhase.failed);
    expect(s.error, startsWith('Not enough free space. Needs '));
    expect(n.state.requestedProgress.phase, LocalProgressPhase.failed);
    expect(requests, isEmpty);
    n.dispose();
  });

  test('the whole set is checked first: when it doesn\'t fit, nothing starts, the reason says how much', () async {
    // Room for the small models one by one, not for all of them together.
    final needAll = LocalModelStore(root).bytesNeededForAll([shared, a, b]);
    final n = make(freeBytes: needAll - 1);
    await until(() => n.state.loaded);
    await n.download([shared, a, b]);
    expect(requests, isEmpty, reason: 'nothing fetched, not even the small ones');
    for (final p in [shared, a, b]) {
      expect(phase(n, p), LocalModelPhase.failed);
      expect(n.state.status(p).error,
          'Not enough free space. Needs ${formatModelSize(needAll)} free; ${formatModelSize(needAll - 1)} free.');
    }
    expect(n.state.busy, isFalse);
    n.dispose();
    // Fits: all three download.
    final ok = make(freeBytes: needAll);
    await until(() => ok.state.loaded);
    await ok.download([shared, a, b]);
    expect([shared, a, b].every(ok.state.isReady), isTrue);
    ok.dispose();
  });

  test('free space covers the downloads already running too: a new one that doesn\'t fit with them waits', () async {
    stallAt = 64 * 1024;
    final store = LocalModelStore(root);
    // Room for a alone (checked when it starts), not for a's rest and b together.
    final free = store.bytesNeededForAll([a]);
    final n = make(freeBytes: free);
    unawaited(n.download([a]));
    await until(() => requests.contains('a.bin'));
    await n.download([b]);
    expect(phase(n, b), LocalModelPhase.failed);
    expect(n.state.status(b).error, startsWith('Not enough free space. Needs '));
    expect(requests, ['a.bin']);
    expect(phase(n, a), LocalModelPhase.downloading);
    expect(store.bytesNeededForAll([b]), lessThanOrEqualTo(free), reason: 'b alone would fit');
    n.pause(a);
    await until(() => phase(n, a) == LocalModelPhase.paused);
    n.dispose();
  });

  test('Undo of a delete while others download: it starts again, the others carry on', () async {
    slow = const Duration(milliseconds: 20);
    final n = make();
    final done = n.download([a, c]);
    await until(() => n.state.status(a).doneBytes > 0 && n.state.status(c).doneBytes > 0);
    n.delete(a, undoWindow: const Duration(seconds: 5));
    expect(phase(n, a), LocalModelPhase.notDownloaded);
    expect(phase(n, c), LocalModelPhase.downloading);
    n.undoDelete(a);
    slow = Duration.zero;
    await done;
    await until(() => n.state.isReady(a) && n.state.isReady(c));
    expect(n.state.pendingDelete, isEmpty);
    n.dispose();
  });

  group('the download notification', () {
    test('speed in KB/s below 1 MB/s, one decimal in MB/s, whole above 100', () {
      expect(formatDownloadSpeed(850e3), '850 KB/s');
      expect(formatDownloadSpeed(8.44e6), '8.4 MB/s');
      expect(formatDownloadSpeed(120.4e6), '120 MB/s');
    });

    test('one model: its name, %, MB of MB and the speed; several: how many; checking; speed unknown', () {
      expect(
          localDownloadNotice(
              names: ['LFM2.5 1.2B'], doneBytes: 309 * 1000 * 1000, totalBytes: 736 * 1000 * 1000, bytesPerSecond: 8.4e6),
          'Downloading LFM2.5 1.2B · 41% · 309 MB of 736 MB · 8.4 MB/s');
      expect(
          localDownloadNotice(
              names: ['X-ASR', 'SenseVoice', 'LFM2.5 1.2B'],
              doneBytes: 396 * 1000 * 1000,
              totalBytes: 942 * 1000 * 1000,
              bytesPerSecond: 8.4e6),
          'Downloading 3 models · 42% · 396 MB of 942 MB · 8.4 MB/s');
      expect(localDownloadNotice(names: ['X-ASR'], doneBytes: 1, totalBytes: 1, checking: true), 'Checking X-ASR…');
      expect(localDownloadNotice(names: ['X-ASR', 'LFM2.5 1.2B'], doneBytes: 0, totalBytes: 911 * 1000 * 1000),
          'Downloading 2 models · 0% · 0.0 MB of 911 MB');
      expect(localDownloadNotice(names: ['LFM2.5 1.2B'], doneBytes: 1180 * 1000 * 1000, totalBytes: 1180 * 1000 * 1000),
          'Downloading LFM2.5 1.2B · 100% · 1.18 GB of 1.18 GB');
    });

    test('the speed: unknown for the first second, smoothed over 5 s, 0 when stalled', () {
      final t0 = DateTime(2026, 11, 16, 12);
      DateTime at(double s) => t0.add(Duration(milliseconds: (s * 1000).round()));
      final m = DownloadSpeedMeter();
      expect(m.bytesPerSecond(t0), isNull);
      m.add(t0, 0);
      m.add(at(.5), 4000000);
      expect(m.bytesPerSecond(at(.5)), isNull, reason: 'less than a second known');
      // A steady 8 MB/s for 10 s, sampled 4 times a second.
      var bytes = 0;
      for (var i = 1; i <= 40; i++) {
        bytes += 2000000;
        m.add(at(i / 4), bytes);
      }
      expect(m.bytesPerSecond(at(10))! / 1e6, closeTo(8, .5));
      // A 1 s burst at 40 MB/s moves the 5 s figure, not to 40.
      for (var i = 41; i <= 44; i++) {
        bytes += 10000000;
        m.add(at(i / 4), bytes);
      }
      final burst = m.bytesPerSecond(at(11))! / 1e6;
      expect(burst, inExclusiveRange(10, 20));
      // Nothing for a whole window: 0.
      expect(m.bytesPerSecond(at(17)), 0);
      m.reset();
      expect(m.bytesPerSecond(at(17)), isNull);
    });

    test('while downloading the line carries MB and the speed; checking only, no speed', () async {
      slow = const Duration(milliseconds: 20);
      var now = DateTime(2026, 11, 16, 12);
      final n = LocalModelsNotifier(
        store: () async => LocalModelStore(root),
        wifi: wifi,
        packs: [a],
        quietRetries: 0,
        clock: () => now = now.add(const Duration(milliseconds: 300)),
      );
      await n.download([a]);
      expect(
          backend.texts.any((t) =>
              RegExp(r'^Downloading a\.bin · \d+% · [\d.]+ MB of 1\.0 MB · [\d.]+ [KM]B/s$').hasMatch(t)),
          isTrue,
          reason: '${backend.texts}');
      expect(backend.texts, contains('Checking a.bin…'));
      expect(backend.texts.where((t) => t.startsWith('Checking') && t.contains('/s')), isEmpty);
      n.dispose();
    });
  });

  test('readiness: speech = Silero VAD + the picked model + both speaker models; speakers = both; tags = the tags pack',
      () {
    final packs = phoneModelFacts.packs;
    LocalModelsState st(Set<String> ready) => LocalModelsState(catalog: packs, readyPacks: ready);
    final xasr = phoneAsrPack(LocalAsrModel.xasr).id;
    final st1 = st({vadPackId, xasr, segmentationPackId});
    // A speaker model missing: phone transcription isn't available (user,
    // 2026-11-22), and a 1.1.8 tester with only the speech pack neither.
    expect(st1.speechReady(LocalAsrModel.xasr), isFalse);
    expect(st({vadPackId, xasr}).speechReady(LocalAsrModel.xasr), isFalse);
    final st4 = st({vadPackId, xasr, segmentationPackId, speakerEmbeddingPackId});
    expect(st4.speechReady(LocalAsrModel.xasr), isTrue);
    expect(st4.speechReady(LocalAsrModel.senseVoice), isFalse);
    expect(st4.copyWith(pendingDelete: {segmentationPackId}).speechReady(LocalAsrModel.xasr), isFalse);
    expect(st1.speechReady(LocalAsrModel.senseVoice), isFalse);
    expect(st1.speakersReady, isFalse);
    expect(st1.tagsReady, isFalse);
    expect(st({xasr}).speechReady(LocalAsrModel.xasr), isFalse);
    final all = st({for (final p in packs) p.id});
    expect(all.speakersReady && all.tagsReady, isTrue);
    expect(all.usedBytes, packs.fold<int>(0, (sum, p) => sum + p.installedBytes));
    expect(all.copyWith(pendingDelete: {speakerEmbeddingPackId}).speakersReady, isFalse);
  });

  group('a speech model brings the speaker models', () {
    late PhoneModelPack diar, campplus;
    late PhoneModelFacts facts;
    setUp(() {
      diar = pack('diar.bin');
      campplus = pack('campplus.bin');
      facts = PhoneModelFacts(
        packs: [a, diar, campplus, lfm],
        speechModels: [(id: LocalAsrModel.xasr.name, packId: a.id, name: 'A', description: '')],
      );
    });
    LocalModelsNotifier coupled({int? freeBytes}) => LocalModelsNotifier(
          networkSettle: Duration.zero,
          quietRetries: 0,
          retryFirstDelay: Duration.zero,
          store: () async =>
              LocalModelStore(root, freeBytes: freeBytes == null ? null : () async => freeBytes),
          wifi: wifi,
          packs: facts.packs,
          facts: facts,
        );

    test('one Download tap fetches the speech model and both speaker models; its size counts them', () async {
      final n = coupled();
      await until(() => n.state.loaded);
      expect(n.state.speakerPacksAddedTo(a, facts: facts), [diar, campplus]);
      expect(n.state.speakerPacksAddedTo(lfm, facts: facts), isEmpty, reason: 'only a speech model brings them');
      await n.download([a]);
      expect(requests.toSet(), {'a.bin', 'diar.bin', 'campplus.bin'});
      expect([a, diar, campplus].every(n.state.isReady), isTrue);
      expect(n.state.speakerPacksAddedTo(a, facts: facts), isEmpty);
      n.dispose();
    });

    test('a speaker model already on the phone is kept; the tags model alone brings none', () async {
      final store = LocalModelStore(root);
      File('${store.dirOf(campplus).path}/.ok').createSync(recursive: true);
      // Its file too: a marker without its file is no model (it would be fetched again).
      File(store.pathOf(campplus, campplus.files.single.name)).writeAsBytesSync(bodies[campplus.files.single.name]!);
      final n = coupled();
      await until(() => n.state.loaded);
      await n.download([lfm]);
      expect(requests, ['lfm25_12b.bin']);
      requests.clear();
      await n.download([a]);
      expect(requests.toSet(), {'a.bin', 'diar.bin'});
      n.dispose();
    });

    test('the same rules: off Wi-Fi all three wait for Wi-Fi; too little space and none starts', () async {
      wifi.on = false;
      final n = coupled();
      await until(() => n.state.loaded);
      unawaited(n.download([a]));
      await until(() => n.state.jobs.length == 3);
      for (final p in [a, diar, campplus]) {
        expect(phase(n, p), LocalModelPhase.waitingForWifi, reason: p.id);
      }
      expect(requests, isEmpty);
      n.pauseAll([a, diar, campplus]);
      n.dispose();

      wifi.on = true;
      final full = coupled(freeBytes: 0);
      await until(() => full.state.loaded);
      await full.download([a]);
      expect(requests, isEmpty);
      for (final p in [a, diar, campplus]) {
        expect(phase(full, p), LocalModelPhase.failed, reason: p.id);
      }
      full.dispose();
    });
  });

  test('the catalog: seven models in three lists, real sizes (setup ticks 1.10 GB with Qwen, everything 2.07 GB)', () {
    final facts = phoneModelFacts;
    expect(facts.packs.map((p) => p.id), phoneModelPackIds);
    expect(facts.packsIn(PhoneModelGroup.speakers).map((p) => p.id), [segmentationPackId, speakerEmbeddingPackId]);
    int installed(Iterable<PhoneModelPack> packs) => packs.fold(0, (sum, p) => sum + p.installedBytes);
    expect(formatModelSize(installed(facts.defaultPacks)), '1.10 GB');
    expect(formatModelSize(installed(facts.packs)), '2.07 GB');
    expect(facts.packsIn(PhoneModelGroup.tags).map((p) => p.id), ['qwen35_08b_ft', 'lfm25_12b']);
    expect(facts.defaultPacks.any((p) => p.optional), isFalse);
  });

  test('the quiet retries come from app.json (phoneAi.downloads)', () {
    final n = LocalModelsNotifier(store: () async => LocalModelStore(root), wifi: wifi, packs: [a]);
    expect(n.quietRetries, appTuning.phoneAi.downloads.quietRetries);
    expect(n.retryFirstDelay, appTuning.phoneAi.downloads.retryFirstDelay);
    expect(n.quietRetries, 3);
    n.dispose();
  });

  group('a dropped download', () {
    test('is retried quietly, each try resuming with a Range request, and then is ready', () async {
      drops = 2;
      final n = make(quietRetries: 3, retryFirstDelay: const Duration(milliseconds: 20));
      final seen = <LocalModelPhase>{};
      n.addListener((s) => seen.add(s.status(a).phase));
      final started = DateTime.now();
      await n.download([a]).timeout(const Duration(seconds: 10));
      expect(n.state.isReady(a), isTrue, reason: '${n.state.errors}');
      expect(requests.where((r) => r == 'a.bin'), hasLength(3));
      expect(ranges.sublist(1), everyElement(isNotNull), reason: 'resumed from the partial file');
      expect(seen, isNot(contains(LocalModelPhase.failed)), reason: 'quiet: no error shown');
      // Backoff: 20 ms, then 40 ms.
      expect(DateTime.now().difference(started), greaterThanOrEqualTo(const Duration(milliseconds: 60)));
      n.dispose();
    });

    test('after the quiet retries it shows the error; Download starts it again from the partial file', () async {
      drops = 3;
      final n = make(quietRetries: 2);
      await n.download([a]).timeout(const Duration(seconds: 10));
      expect(phase(n, a), LocalModelPhase.failed);
      // The store's words for a broken connection (local_model_store.dart).
      expect(n.state.status(a).error, startsWith('Download '));
      expect(requests.where((r) => r == 'a.bin'), hasLength(3), reason: 'one try and two quiet retries');
      expect(n.state.status(a).doneBytes, greaterThan(0), reason: 'the partial file stays');
      expect(BackgroundWorkKeeper.hasActiveJobs, isFalse);
      await n.download([a]);
      expect(n.state.isReady(a), isTrue);
      expect(ranges.last, isNotNull);
      n.dispose();
    });

    test('a pause during the wait before a retry stops it at once', () async {
      drops = 1;
      final n = make(quietRetries: 3, retryFirstDelay: const Duration(seconds: 30));
      final done = n.download([a]);
      await until(() => requests.isNotEmpty);
      // Now in the 30 s wait before the first retry.
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(phase(n, a), LocalModelPhase.downloading, reason: 'quiet: still downloading');
      n.pause(a);
      await done.timeout(const Duration(seconds: 2));
      expect(phase(n, a), LocalModelPhase.paused);
      expect(requests, hasLength(1));
      n.dispose();
    });

    test('off Wi-Fi it waits for Wi-Fi instead, without using a retry', () async {
      drops = 1;
      final n = make(quietRetries: 0, networkSettle: const Duration(milliseconds: 50));
      final done = n.download([a]);
      await until(() => requests.isNotEmpty);
      wifi.on = false;
      await until(() => phase(n, a) == LocalModelPhase.waitingForWifi);
      expect(n.state.errors, isEmpty);
      wifi.set(true);
      await done;
      expect(n.state.isReady(a), isTrue);
      n.dispose();
    });
  });

  test('a file whose SHA-256 doesn\'t match fails at once as damaged, is never retried or marked ready', () async {
    final damaged = pack('a.bin', sha: 'f' * 64);
    final n = make(packs: [damaged], quietRetries: 3);
    await n.download([damaged]);
    expect(phase(n, damaged), LocalModelPhase.failed);
    expect(n.state.status(damaged).error, 'The download was damaged. Try again.');
    expect(requests, ['a.bin'], reason: 'a damaged file is not a dropped connection');
    final store = LocalModelStore(root);
    expect(store.isReady(damaged), isFalse);
    expect(File(store.pathOf(damaged, 'a.bin')).existsSync(), isFalse, reason: 'the damaged file is removed');
    n.dispose();
  });
}

/// A notifier whose ready models a test sets.
class _Settable extends LocalModelsNotifier {
  _Settable({required super.store, super.wifi, super.packs, super.settings}) : super(quietRetries: 0);
  void put(LocalModelsState s) => state = s;
}

/// A pack of one file, as phone_models.json would give it.
PhoneModelPack testPack({required String id, required String name, required PhoneModelFile file}) => PhoneModelPack(
      id: id,
      name: name,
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
