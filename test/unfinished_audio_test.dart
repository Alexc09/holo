// 1.1.2 round 3 (F1): after Android kills holo mid-recording the m4a is
// [ftyp, free, mdat (64-bit size never written)] with no moov, so it can't be
// played or transcribed. audioNeverFinished tells it apart from a finished
// m4a and from any other file.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/services/unfinished_audio.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/transcription/widgets/transcript_states.dart';

List<int> _box(String type, List<int> body) {
  final b = ByteData(8)..setUint32(0, 8 + body.length);
  return [...b.buffer.asUint8List(0, 4), ...type.codeUnits, ...body];
}

final _ftyp = _box('ftyp', [...'M4A '.codeUnits, 0, 0, 0, 0, ...'isom'.codeUnits]);

/// mdat with size 1 and a 64-bit size: [size] or 0 = never written.
List<int> _mdat64(List<int> data, {int? size}) {
  final b = ByteData(16)
    ..setUint32(0, 1)
    ..setUint64(8, size ?? 16 + data.length);
  final h = b.buffer.asUint8List();
  h.setRange(4, 8, 'mdat'.codeUnits);
  return [...h, ...data];
}

/// What QA pulled off the emulator after kill -9 mid-recording.
List<int> unfinishedM4a() => [..._ftyp, ..._box('free', List.filled(16, 0)), ..._mdat64(List.filled(400, 7), size: 0)];

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('unfinished_audio_'));
  tearDown(() => dir.delete(recursive: true));

  Future<String> write(String name, List<int> bytes) async {
    final f = File('${dir.path}/$name');
    await f.writeAsBytes(bytes);
    return f.path;
  }

  test('cut off by a kill (no moov, mdat size never written): never finished', () async {
    expect(audioNeverFinished(await write('cut.m4a', unfinishedM4a())), isTrue);
  });

  test('mdat with a size running past the end, no moov: never finished', () async {
    final bytes = [..._ftyp, ..._mdat64(List.filled(100, 7), size: 1 << 32)];
    expect(audioNeverFinished(await write('cut2.m4a', bytes)), isTrue);
  });

  test('finished m4a: moov after mdat, or in front', () async {
    final moov = _box('moov', List.filled(32, 0));
    expect(audioNeverFinished(await write('end.m4a', [..._ftyp, ..._mdat64(List.filled(100, 7)), ...moov])), isFalse);
    expect(audioNeverFinished(await write('front.m4a', [..._ftyp, ...moov, ..._box('mdat', List.filled(100, 7))])), isFalse);
  });

  test('anything else: never flagged', () async {
    expect(audioNeverFinished(await write('song.mp3', [0x49, 0x44, 0x33, ...List.filled(100, 1)])), isFalse);
    expect(audioNeverFinished(await write('tiny.m4a', [1, 2, 3])), isFalse);
    expect(audioNeverFinished('${dir.path}/missing.m4a'), isFalse);
  });

  // Round-3 smoke test (qa_shots/qa-1.1.2-round3/s23r3_06*): the failed card
  // said "…couldn't be saved properly. · Today, 5:52 AM. Your recording is
  // safe." That last sentence is only true for other failures.
  group('the failed card', () {
    Future<String> body(WidgetTester tester, String reason) async {
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: Scaffold(
          body: SingleChildScrollView(
            child: TranscriptionFailedCard(reason: reason, onRetry: () {}, onDismiss: () {}),
          ),
        ),
      ));
      return tester.widgetList<Text>(find.byType(Text)).map((t) => t.data ?? '').firstWhere((s) => s.startsWith(reason));
    }

    testWidgets('audio holo never finished: no "Your recording is safe"', (tester) async {
      final text = await body(tester, unfinishedAudioMessage);
      expect(text, isNot(contains('safe')));
      expect(text, startsWith(unfinishedAudioMessage));
    });

    testWidgets('any other failure keeps it', (tester) async {
      expect(await body(tester, 'Gemini is busy right now'), 'Gemini is busy right now. Your recording is safe.');
    });
  });
}
