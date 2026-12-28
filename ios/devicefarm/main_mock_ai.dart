// Start file of the iPhone mock AI test build only (build_ipas.sh with
// MOCK_AI=1); holo itself always starts from lib/main.dart.
//
// It runs holo unchanged, but every connection Dart opens goes through
// [_MockAiOnly]: Meta's API is answered by the small server inside the UI
// test (HoloMockAI.swift, 127.0.0.1), and every other
// host is refused, so nothing leaves the phone. The test server's log also
// gets each refused host, the piece length this build runs with, and every few
// seconds a sign of life, which shows whether iOS kept holo running, with the
// size of each later piece of a running recording.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:holo/features/recording/services/recording_pieces.dart';
import 'package:holo/main.dart' as holo;
import 'package:path/path.dart' as p;

/// Printed at the start, and searched for in a build to tell the two apart.
const _marker = 'HOLO_MOCK_AI_BUILD';

/// The provider the test server plays (assets/config/providers.json, meta).
const _mockedHost = 'api.meta.ai';

/// The same port as HoloMockAI.port.
const _port = 48713;

const _signOfLifeEvery = Duration(seconds: 3);

Future<void> main() async {
  print(_marker); // ignore: avoid_print
  HttpOverrides.global = _MockAiOnly();
  holo.main();
  final app = jsonDecode(await rootBundle.loadString('assets/config/app.json')) as Map<String, dynamic>;
  final recording = app['recording'] as Map<String, dynamic>;
  _tellServer('hello', '${recording['pieceMinutes']}');
  Timer.periodic(_signOfLifeEvery, (_) async {
    _tellServer('alive', WidgetsBinding.instance.lifecycleState?.name ?? 'unknown');
    final pieces = await _laterPieces();
    if (pieces.isNotEmpty) _tellServer('pieces', pieces);
  });
}

/// "piece_0002.m4a:81920,piece_0003.m4a:28": the running recording's pieces
/// after the first, with their sizes.
Future<String> _laterPieces() async {
  try {
    final root = Directory(await recordingPiecesRoot());
    if (!root.existsSync()) return '';
    return [
      for (final folder in root.listSync().whereType<Directory>())
        for (final piece in piecesIn(folder.path)) '${p.basename(piece)}:${File(piece).lengthSync()}',
    ].join(',');
  } on FileSystemException {
    return ''; // Joined and deleted while it was being listed.
  }
}

/// holo's real HttpClient, timeouts and aborts included; only where it
/// connects to differs. The socket is a plain one, so nothing needs a
/// certificate and holo's own https addresses stay as they are.
class _MockAiOnly extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)..connectionFactory = (url, proxyHost, proxyPort) => _connect(url);

  static Future<ConnectionTask<Socket>> _connect(Uri url) async {
    if (url.host == _mockedHost) return Socket.startConnect(InternetAddress.loopbackIPv4, _port);
    _tellServer('refused', url.host);
    throw SocketException('Refused by the test build: ${url.host}');
  }
}

/// One line for the test server's log. Without a server (the test has ended)
/// there is nobody to tell.
Future<void> _tellServer(String what, String value) async {
  try {
    final socket = await Socket.connect(InternetAddress.loopbackIPv4, _port, timeout: const Duration(seconds: 2));
    socket.write('POST /mock/$what/${Uri.encodeComponent(value)} HTTP/1.1\r\nHost: mock\r\nContent-Length: 0\r\n\r\n');
    await socket.flush();
    await socket.drain<void>().timeout(const Duration(seconds: 2));
    socket.destroy();
  } on Exception {
    return;
  }
}
