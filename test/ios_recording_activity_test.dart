import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/app_text.dart';
import 'package:holo/features/recording/services/ios_recording_activity.dart';
import 'package:holo/features/recording/services/recording_notification.dart';

/// The iPhone recording Live Activity (ios/Runner/RecordingActivity.swift on
/// the other side of the channel): what it is sent, and that its buttons
/// come back with Android's notification button ids, so they reach the same
/// Pause, Stop and Discard.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;

  setUp(() {
    calls = [];
    messenger.setMockMethodCallHandler(IosRecordingActivity.channel, (call) async {
      calls.add(call);
      return call.method == 'start' ? true : null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(IosRecordingActivity.channel, null);
    IosRecordingActivity.onAction = null;
  });

  Future<void> tap(String id) => messenger.handlePlatformMessage(
        IosRecordingActivity.channel.name,
        const StandardMethodCodec().encodeMethodCall(MethodCall('action', id)),
        (_) {},
      );

  test('start sends Android’s notification wording from app_en.arb', () async {
    readAppText(File('assets/text/app_en.arb').readAsStringSync());
    expect(await IosRecordingActivity.start(), isTrue);
    final args = calls.single.arguments as Map;
    expect(args['title'], 'Taking notes...');
    expect(args['stopLabel'], 'Stop');
    expect(args['deleteLabel'], 'Discard');
    expect(args['toggleLabel'], 'Pause');
    expect(args['paused'], isFalse);
    expect(args['elapsedMs'], 0);
  });

  test('paused: Resume and the Android paused line', () {
    final c = IosRecordingActivity.content(const Duration(minutes: 1, seconds: 23), true);
    expect(c['toggleLabel'], 'Resume');
    expect(c['pausedText'], 'Paused  01:23'); // Android's clock: hours only from 1 h
    expect(c['elapsedMs'], 83000);
  });

  test('buttons arrive with the notification ids; ready is sent once', () async {
    final got = <String>[];
    IosRecordingActivity.onAction = got.add;
    await tap(kRecordingToggleAction);
    await tap(kRecordingStopAction);
    await tap(kRecordingDeleteAction);
    await tap(kNotificationPressed);
    expect(got, ['rec_toggle', 'rec_stop', 'rec_delete', 'rec_notification_pressed']);
    expect(calls.where((c) => c.method == 'ready'), hasLength(lessThanOrEqualTo(1)));
  });

  test('no iPhone side: start says no activity, update and end do nothing', () async {
    messenger.setMockMethodCallHandler(IosRecordingActivity.channel, null);
    expect(await IosRecordingActivity.start(), isFalse);
    await IosRecordingActivity.update(Duration.zero, true);
    await IosRecordingActivity.end();
  });

  test('the Swift side uses the same ids and wording keys', () {
    final shared = File('ios/Shared/HoloShared.swift').readAsStringSync();
    for (final id in [kRecordingToggleAction, kRecordingStopAction, kRecordingDeleteAction]) {
      expect(shared, contains('"$id"'), reason: id);
    }
    final swift = File('ios/Runner/RecordingActivity.swift').readAsStringSync();
    expect(swift, contains('"$kNotificationPressed"'));
    final arb = jsonDecode(File('assets/text/app_en.arb').readAsStringSync()) as Map;
    for (final key in ['recordingActivityTitle', 'recordingActivityPause', 'recordingActivityResume',
        'recordingActivityStop', 'recordingActivityDelete', 'recordingActivityPaused']) {
      expect(arb[key], isA<String>(), reason: key);
    }
  });
}
