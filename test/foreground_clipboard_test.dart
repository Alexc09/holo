// logcat showed 4 "Denying clipboard access to com.holo.assistant,
// application is not in focus" lines. The reader is Flutter's own text field
// paste check (Clipboard.hasStrings), run whenever a TextField or
// SelectableText is built or rebuilt, also while holo shows without focus
// (inactive: the notification shade or the share sheet in front).
// ForegroundClipboard (HoloBinding's messenger) answers it without the phone
// until holo is in front again.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/services/foreground_clipboard.dart';

class _Phone implements BinaryMessenger {
  final calls = <String>[];

  @override
  Future<ByteData?>? send(String channel, ByteData? message) {
    final call = SystemChannels.platform.codec.decodeMethodCall(message);
    calls.add(call.method);
    final answer = switch (call.method) {
      'Clipboard.hasStrings' => const {'value': true},
      'Clipboard.getData' => const {'text': 'Sarah’s number'},
      _ => null,
    };
    return Future.value(SystemChannels.platform.codec.encodeSuccessEnvelope(answer));
  }

  @override
  void setMessageHandler(String channel, MessageHandler? handler) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<Object?> ask(BinaryMessenger m, String method) async {
    final reply = await m.send(SystemChannels.platform.name, SystemChannels.platform.codec.encodeMethodCall(MethodCall(method)));
    return SystemChannels.platform.codec.decodeEnvelope(reply!);
  }

  test('not in front: the paste checks never reach the phone; other messages do', () async {
    final phone = _Phone();
    var inFront = false;
    final m = ForegroundClipboard(phone, inFront: () => inFront);

    expect(await ask(m, 'Clipboard.hasStrings'), {'value': false});
    expect(await ask(m, 'Clipboard.getData'), isNull);
    await ask(m, 'SystemChrome.setApplicationSwitcherDescription');
    expect(phone.calls, ['SystemChrome.setApplicationSwitcherDescription']);

    inFront = true;
    expect(await ask(m, 'Clipboard.hasStrings'), {'value': true});
    expect(await ask(m, 'Clipboard.getData'), {'text': 'Sarah’s number'});
    expect(phone.calls, ['SystemChrome.setApplicationSwitcherDescription', 'Clipboard.hasStrings', 'Clipboard.getData']);
  });

  // The cause: a text field built while the app shows without focus asks
  // the clipboard on its own (frames still run while inactive). Through ForegroundClipboard that ask stays in
  // the app.
  testWidgets('a text field built without focus asks the clipboard; the wrapper keeps it in the app', (tester) async {
    final phone = _Phone();
    final m = ForegroundClipboard(phone, inFront: () => tester.binding.lifecycleState == AppLifecycleState.resumed);
    final asked = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      asked.add(call.method);
      // What HoloBinding's messenger does with it.
      final reply = await m.send(SystemChannels.platform.name, SystemChannels.platform.codec.encodeMethodCall(call));
      return reply == null ? null : SystemChannels.platform.codec.decodeEnvelope(reply);
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: TextField())));
    await tester.pump();
    expect(asked.where((c) => c == 'Clipboard.hasStrings'), isNotEmpty, reason: 'Flutter’s field asks without focus');
    expect(phone.calls.where((c) => c.startsWith('Clipboard.')), isEmpty, reason: 'nothing reached the phone');

    // Back in front: the field asks again, and now the phone answers.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(phone.calls, contains('Clipboard.hasStrings'));
  });
}
