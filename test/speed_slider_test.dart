import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/transcription/widgets/audio_player_bar.dart';
import 'package:holo/features/transcription/widgets/recording_player.dart';
import 'package:holo/features/transcription/widgets/speed_slider.dart';
import 'package:holo/features/transcription/widgets/waveform_scrubber.dart';

/// Haptics sent to the platform ("HapticFeedbackType.selectionClick", …).
List<String> _haptics(WidgetTester tester) {
  final out = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
    if (c.method == 'HapticFeedback.vibrate') out.add(c.arguments as String);
    return null;
  });
  return out;
}

/// A player card whose speed follows the slider (as [PlayerCard] does
/// through the player's speed stream). [set] logs every slider speed.
/// [top]: the card's distance from the screen top (the chip ~140 dp lower).
Future<({List<double> set, List<int> taps})> _pump(WidgetTester tester, {double speed = 1, double top = 400}) async {
  tester.view.physicalSize = const Size(412 * 3, 900 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final set = <double>[];
  final taps = <int>[];
  var now = speed;
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.fromMode(HoloThemeId.light),
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => Padding(
            padding: EdgeInsets.only(left: 16, right: 16, top: top),
            child: PlayerCardView(
              bars: waveformBars('r1'),
              playing: true,
              position: ValueNotifier(Duration.zero),
              duration: const Duration(minutes: 3),
              speed: now,
              onToggle: () {},
              onSeek: (_) {},
              onSkip: (_) {},
              onSpeed: () => setState(() {
                taps.add(1);
                now = RecordingPlayer.nextInCycle(now);
              }),
              onSpeedSet: (v) => setState(() {
                set.add(v);
                now = v;
              }),
            ),
          ),
        ),
      ),
    ),
  );
  return (set: set, taps: taps);
}

Finder _chip(String label) => find.text(label).first;

/// Holds the chip past the hold delay; the gesture is still down.
Future<TestGesture> _hold(WidgetTester tester, String label) async {
  final g = await tester.startGesture(tester.getCenter(_chip(label)));
  await tester.pump(SpeedSliderSpec.holdDelay + const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 200));
  return g;
}

/// dp along the track for [speeds] (a full-length track: the test screen is
/// 900 dp tall).
double _dp(double speeds) => speeds / (SpeedScale.max - SpeedScale.min) * SpeedSliderSpec.trackLength;

/// The open card's track box (global).
Rect _trackBox(WidgetTester tester) {
  final card = tester.getRect(find.byType(SpeedSliderCard));
  final top = card.top + SpeedSliderSpec.trackTop(title: true);
  return Rect.fromLTWH(card.left + SpeedSliderSpec.padding, top, 40, SpeedSliderSpec.trackLength + SpeedSliderSpec.thumb);
}

/// The thumb's centre at speed [v] (global).
Offset _thumbAt(WidgetTester tester, double v) {
  final box = _trackBox(tester);
  return Offset(box.left + SpeedSliderSpec.thumb / 2, box.top + SpeedSliderSpec.thumbY(v, SpeedSliderSpec.trackLength));
}

void main() {
  group('SpeedScale', () {
    test('labels trim trailing zeros', () {
      expect(SpeedScale.label(1), '1×');
      expect(SpeedScale.label(2), '2×');
      expect(SpeedScale.label(1.5), '1.5×');
      expect(SpeedScale.label(0.75), '0.75×');
      expect(SpeedScale.label(1.35), '1.35×');
      expect(SpeedScale.label(0.1), '0.1×');
      expect(SpeedScale.label(3), '3×');
      // The platform's float comes back a hair off.
      expect(SpeedScale.label(1.350000023841858), '1.35×');
      expect(SpeedScale.label(0.7500000000000001), '0.75×');
    });

    test('0.1 steps from 0.1× (ExoPlayer\'s floor) to 3×, plus 0.75× and 1.25×', () {
      expect(SpeedScale.min, 0.1);
      expect(SpeedScale.max, 3.0);
      expect(SpeedScale.step, 0.1);
      expect(SpeedScale.values, hasLength(32));
      expect(SpeedScale.values.first, 0.1);
      expect(SpeedScale.values.last, 3.0);
      expect(SpeedScale.values.sublist(5, 10), [0.6, 0.7, 0.75, 0.8, 0.9]);
      expect(SpeedScale.values.sublist(10, 15), [1.0, 1.1, 1.2, 1.25, 1.3]);
      // Every value is exact to the hundredth and labelled without trailing zeros.
      for (final v in SpeedScale.values) {
        expect(v, SpeedScale.round(v));
        expect(SpeedScale.label(v), isNot(contains(RegExp(r'\.\d*0×'))));
      }
      expect(SpeedScale.quantize(1.33), 1.3);
      expect(SpeedScale.quantize(1.36), 1.4);
      expect(SpeedScale.quantize(0.74), 0.75);
      expect(SpeedScale.quantize(1.22), 1.2);
      expect(SpeedScale.quantize(0.05), 0.1);
      expect(SpeedScale.quantize(-2), 0.1);
      expect(SpeedScale.quantize(3.02), 3.0);
      expect(SpeedScale.quantize(9), 3.0);
      expect(SpeedScale.label(1.3), '1.3×');
    });

    test('a screen reader steps to the next value, stopping at the ends', () {
      expect(SpeedScale.next(1, 1), 1.1);
      expect(SpeedScale.next(1, -1), 0.9);
      expect(SpeedScale.next(0.7, 1), 0.75);
      expect(SpeedScale.next(0.75, 1), 0.8);
      expect(SpeedScale.next(1.3, -1), 1.25);
      expect(SpeedScale.next(1.25, -1), 1.2);
      expect(SpeedScale.next(3, 1), 3.0);
      expect(SpeedScale.next(0.1, -1), 0.1);
    });

    test('snaps onto the tap-cycle speeds within 0.05', () {
      expect(SpeedScale.snap(0.96), 1.0);
      expect(SpeedScale.snap(1.04), 1.0);
      expect(SpeedScale.snap(0.72), 0.75);
      expect(SpeedScale.snap(0.78), 0.75);
      expect(SpeedScale.snap(0.53), 0.5);
      expect(SpeedScale.snap(1.97), 2.0);
      expect(SpeedScale.snap(1.28), 1.25);
      expect(SpeedScale.snap(1.46), 1.5);
      // Outside the pull: the nearest value.
      expect(SpeedScale.snap(0.68), 0.7);
      expect(SpeedScale.snap(0.81), 0.8);
      expect(SpeedScale.snap(1.12), 1.1);
      expect(SpeedScale.snap(1.36), 1.4);
      expect(SpeedScale.snap(1.9), 1.9);
      expect(SpeedScale.snap(2.5), 2.5);
      expect(SpeedScale.snap(0.02), 0.1);
      expect(SpeedScale.snap(4), 3.0);
    });
  });

  group('tap cycle', () {
    test('unchanged on the cycle speeds', () {
      expect(RecordingPlayer.speeds, [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]);
      expect(RecordingPlayer.nextInCycle(0.5), 0.75);
      expect(RecordingPlayer.nextInCycle(0.75), 1.0);
      expect(RecordingPlayer.nextInCycle(1.0), 1.25);
      expect(RecordingPlayer.nextInCycle(1.25), 1.5);
      expect(RecordingPlayer.nextInCycle(1.5), 2.0);
      expect(RecordingPlayer.nextInCycle(2.0), 0.5);
    });

    test('from a slider speed: the next cycle speed above it', () {
      expect(RecordingPlayer.nextInCycle(1.3), 1.5);
      expect(RecordingPlayer.nextInCycle(1.2999999523162842), 1.5);
      expect(RecordingPlayer.nextInCycle(0.1), 0.5);
      expect(RecordingPlayer.nextInCycle(0.8), 1.0);
      expect(RecordingPlayer.nextInCycle(1.5000000238418579), 2.0);
      expect(RecordingPlayer.nextInCycle(2.5), 0.5);
      expect(RecordingPlayer.nextInCycle(3), 0.5);
    });
  });

  group('speed chip', () {
    testWidgets('a tap still cycles; no slider', (tester) async {
      final log = await _pump(tester);
      await tester.tap(_chip('1×'));
      await tester.pumpAndSettle();
      expect(log.taps, hasLength(1));
      expect(find.text('1.25×'), findsOneWidget);
      expect(SpeedSlider.current, isNull);
      expect(log.set, isEmpty);
    });

    testWidgets('the hold opens an upright card beside the chip, its thumb level with the finger', (tester) async {
      final haptics = _haptics(tester);
      await _pump(tester);
      final chip = tester.getRect(_chip('1×'));
      final g = await _hold(tester, '1×');
      expect(SpeedSlider.current?.isOpen, isTrue);
      expect(haptics, ['HapticFeedbackType.lightImpact']);
      final card = tester.getRect(find.byType(SpeedSliderCard));
      expect(card.height, greaterThan(card.width * 3), reason: 'upright');
      expect(card.left, greaterThan(chip.right), reason: 'beside the chip, clear of the finger');
      expect(SpeedSlider.current!.length, SpeedSliderSpec.trackLength);
      expect(_thumbAt(tester, 1).dy, moreOrLessEquals(chip.center.dy, epsilon: 0.5));
      // 3× on top, 0.1× at the bottom.
      expect(tester.getCenter(find.text('3×')).dy, lessThan(tester.getCenter(find.text('0.1×')).dy));
      expect(find.text('Speed'), findsOneWidget);
      await g.up();
      await tester.tapAt(const Offset(400, 20));
      await tester.pumpAndSettle();
    });

    testWidgets('press and slide up: the speed rises while dragging, the value rides beside the thumb, snaps with a tick, closes on release', (tester) async {
      final haptics = _haptics(tester);
      final log = await _pump(tester);
      final g = await _hold(tester, '1×');
      expect(log.taps, isEmpty, reason: 'the hold must not also cycle');

      // Up in small moves: each new step reaches the player at once.
      for (var i = 0; i < 8; i++) {
        await g.moveBy(Offset(0, -_dp(0.05)));
        await tester.pump();
      }
      expect(log.set.length, greaterThanOrEqualTo(4), reason: 'live, not only on release');
      expect(log.set.last, 1.4);
      for (final v in log.set) {
        expect(v, SpeedScale.quantize(v));
      }
      // The value sits beside the thumb, right of the track (once its number
      // has rolled in).
      await tester.pump(const Duration(milliseconds: 300));
      final value = tester.getRect(find.descendant(of: find.byType(SpeedSliderCard), matching: find.text('1.4×')));
      final thumb = _thumbAt(tester, 1.4);
      expect(value.center.dy, moreOrLessEquals(thumb.dy, epsilon: 1));
      expect(value.left, greaterThan(thumb.dx + SpeedSliderSpec.thumb / 2));

      // Back down near 1.25×: it snaps there, with a selection tick.
      haptics.clear();
      await g.moveBy(Offset(0, _dp(0.13)));
      await tester.pump();
      expect(log.set.last, 1.25);
      expect(haptics, contains('HapticFeedbackType.selectionClick'));

      await g.up();
      await tester.pumpAndSettle();
      expect(SpeedSlider.current, isNull);
      expect(find.byType(SpeedSliderCard), findsNothing);
      expect(find.text('1.25×'), findsOneWidget);
      expect(log.taps, isEmpty);
    });

    testWidgets('ticks only on the six usual speeds: 1× → 1.3× ticks at 1.25×, not at 1.1×, 1.2× or 1.3×', (tester) async {
      final haptics = _haptics(tester);
      final log = await _pump(tester);
      final g = await _hold(tester, '1×');
      haptics.clear();
      final ticked = <double, bool>{};
      // Up in small moves, noting whether each new speed ticked.
      for (var i = 0; i < 40 && (log.set.isEmpty || log.set.last < 1.3); i++) {
        final before = log.set.length;
        await g.moveBy(Offset(0, -_dp(0.01)));
        await tester.pump();
        if (log.set.length > before) {
          ticked[log.set.last] = haptics.contains('HapticFeedbackType.selectionClick');
          haptics.clear();
        }
      }
      expect(ticked, {1.1: false, 1.2: false, 1.25: true, 1.3: false});

      // Down to 0.4×: ticks at 0.75× and 0.5× only (and 1×, 1.25× on the way).
      haptics.clear();
      log.set.clear();
      var ticks = 0;
      final tickedAt = <double>[];
      for (var i = 0; i < 200 && (log.set.isEmpty || log.set.last > 0.4); i++) {
        final before = log.set.length;
        await g.moveBy(Offset(0, _dp(0.01)));
        await tester.pump();
        if (log.set.length > before) {
          if (haptics.contains('HapticFeedbackType.selectionClick')) tickedAt.add(log.set.last);
          ticks += haptics.length;
          haptics.clear();
        }
      }
      expect(tickedAt, [1.25, 1.0, 0.75, 0.5]);
      expect(ticks, 4, reason: 'one tick per stop, none between');
      await g.up();
      await tester.pumpAndSettle();
    });

    testWidgets('slides to the ends: 3× up, 0.1× down', (tester) async {
      final log = await _pump(tester);
      var g = await _hold(tester, '1×');
      await g.moveBy(const Offset(0, -20));
      await g.moveBy(const Offset(0, -500));
      await tester.pump();
      expect(log.set.last, 3.0);
      await g.up();
      await tester.pumpAndSettle();

      g = await _hold(tester, '3×');
      await g.moveBy(const Offset(0, 20));
      await g.moveBy(const Offset(0, 800));
      await tester.pump();
      expect(log.set.last, 0.1);
      await g.up();
      await tester.pumpAndSettle();
      expect(find.text('0.1×'), findsOneWidget);
    });

    testWidgets('near the top of the screen, a slide still reaches 3× (and the card stays on screen)', (tester) async {
      final log = await _pump(tester, top: 20);
      final chip = tester.getCenter(_chip('1×'));
      expect(chip.dy - SpeedSliderSpec.edge, lessThan(_dp(2.0)), reason: 'less room above than the track needs');
      final g = await _hold(tester, '1×');
      final card = tester.getRect(find.byType(SpeedSliderCard));
      expect(card.top, greaterThanOrEqualTo(SpeedSliderSpec.topGap));
      await g.moveBy(const Offset(0, -10));
      await g.moveTo(Offset(chip.dx, SpeedSliderSpec.edge));
      await tester.pump();
      expect(log.set.last, 3.0);
      await g.up();
      await tester.pumpAndSettle();
    });

    test('the track fits the screen: full length on a phone, shorter in landscape, no title when very short', () {
      expect(SpeedSliderSpec.fit(860), (length: SpeedSliderSpec.trackLength, title: true));
      final landscape = SpeedSliderSpec.fit(360);
      expect(landscape.title, isTrue);
      expect(landscape.length, lessThan(SpeedSliderSpec.trackLength));
      expect(SpeedSliderSpec.cardHeight(landscape.length, title: true) + SpeedSliderSpec.topGap + SpeedSliderSpec.edge, lessThanOrEqualTo(360));
      expect(SpeedSliderSpec.fit(280).title, isFalse);
    });

    testWidgets('a very short screen: a shorter track, no title, both ends reachable', (tester) async {
      tester.view.physicalSize = const Size(900 * 3, 280 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final set = <double>[];
      var now = 1.0;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.fromMode(HoloThemeId.light),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Padding(
                padding: const EdgeInsets.only(left: 16, right: 16, top: 20),
                child: PlayerCardView(
                  bars: waveformBars('r1'),
                  playing: false,
                  position: ValueNotifier(Duration.zero),
                  duration: const Duration(minutes: 3),
                  speed: now,
                  onToggle: () {},
                  onSeek: (_) {},
                  onSkip: (_) {},
                  onSpeed: () {},
                  onSpeedSet: (v) => setState(() {
                    set.add(v);
                    now = v;
                  }),
                ),
              ),
            ),
          ),
        ),
      );
      var g = await _hold(tester, '1×');
      final slider = SpeedSlider.current!;
      expect(slider.length, lessThan(SpeedSliderSpec.trackLength));
      expect(slider.title, isFalse);
      expect(find.text('Speed'), findsNothing);
      final card = tester.getRect(find.byType(SpeedSliderCard));
      expect(card.top, greaterThanOrEqualTo(0));
      expect(card.bottom, lessThanOrEqualTo(280));
      await g.moveBy(const Offset(0, -10));
      await g.moveTo(Offset(tester.getCenter(_chip('1×')).dx, SpeedSliderSpec.edge));
      await tester.pump();
      expect(set.last, 3.0);
      await g.up();
      await tester.pumpAndSettle();
      g = await _hold(tester, '3×');
      await g.moveBy(const Offset(0, 10));
      await g.moveTo(Offset(tester.getCenter(_chip('3×')).dx, 280 - SpeedSliderSpec.edge));
      await tester.pump();
      expect(set.last, 0.1);
      await g.up();
      await tester.pumpAndSettle();
    });

    testWidgets('let go without sliding: stays open for taps and drags on the track, closes after the idle', (tester) async {
      final log = await _pump(tester);
      final g = await _hold(tester, '1×');
      await g.up();
      await tester.pumpAndSettle();
      expect(SpeedSlider.current?.isOpen, isTrue);

      // Tap the track's top end: 3×.
      await tester.tapAt(_thumbAt(tester, 3.0));
      await tester.pump();
      expect(log.set.last, 3.0);

      // Drag along the track down to about 1×.
      await tester.dragFrom(_thumbAt(tester, 3.0), Offset(0, _thumbAt(tester, 1.02).dy - _thumbAt(tester, 3.0).dy));
      await tester.pump();
      expect(log.set.last, 1.0);
      expect(SpeedSlider.current?.isOpen, isTrue);

      // Untouched for the idle: it closes.
      await tester.pump(SpeedSliderSpec.idle - const Duration(milliseconds: 100));
      expect(SpeedSlider.current?.isOpen, isTrue);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(SpeedSlider.current, isNull);
    });

    testWidgets('a tap outside closes it, and the speed stays', (tester) async {
      final log = await _pump(tester);
      final g = await _hold(tester, '1×');
      await g.up();
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(400, 20));
      await tester.pumpAndSettle();
      expect(SpeedSlider.current, isNull);
      expect(log.set, isEmpty);
      expect(find.text('1×'), findsOneWidget);
    });

    testWidgets('the slider closes with the page', (tester) async {
      await _pump(tester);
      final g = await _hold(tester, '1×');
      await g.up();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      expect(SpeedSlider.current, isNull);
    });

    testWidgets('semantics: the chip says hold for a slider; the slider steps to the next speed', (tester) async {
      final handle = tester.ensureSemantics();
      final log = await _pump(tester);
      expect(
        tester.getSemantics(find.bySemanticsLabel('Playback speed 1×')),
        matchesSemantics(
          label: 'Playback speed 1×',
          hint: 'Tap to change. Press and hold for a speed slider',
          isButton: true,
          hasTapAction: true,
          hasLongPressAction: true,
        ),
      );
      final g = await _hold(tester, '1×');
      await g.up();
      await tester.pumpAndSettle();
      final node = tester.getSemantics(find.bySemanticsLabel('Playback speed').last);
      expect(node.value, '1×');
      expect(node.increasedValue, '1.1×');
      expect(node.decreasedValue, '0.9×');
      node.owner!.performAction(node.id, SemanticsAction.increase);
      await tester.pump();
      expect(log.set.last, 1.1);
      handle.dispose();
      await tester.tapAt(const Offset(400, 20));
      await tester.pumpAndSettle();
    });

    testWidgets('no slider where nothing sets the speed (the Help demo)', (tester) async {
      tester.view.physicalSize = const Size(412 * 3, 900 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.fromMode(HoloThemeId.light),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.only(top: 400, left: 16, right: 16),
              child: PlayerCardView(
                bars: waveformBars('r1'),
                playing: false,
                position: ValueNotifier(Duration.zero),
                duration: const Duration(minutes: 3),
                speed: 1,
                onToggle: () {},
                onSeek: (_) {},
                onSkip: (_) {},
                onSpeed: () {},
              ),
            ),
          ),
        ),
      );
      final g = await _hold(tester, '1×');
      await g.up();
      await tester.pumpAndSettle();
      expect(SpeedSlider.current, isNull);
    });
  });
}
