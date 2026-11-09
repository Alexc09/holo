import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_theme_ext.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/features/transcription/widgets/audio_player_bar.dart';
import 'package:vesper/features/transcription/widgets/recording_player.dart';
import 'package:vesper/features/transcription/widgets/recording_trays.dart';
import 'package:vesper/features/transcription/widgets/waveform_scrubber.dart';

import 'screens/harness.dart';

/// just_audio: an inert player (no file is ever decoded), as in the screens harness.
void _mockJustAudio() {
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(const MethodChannel('com.ryanheise.just_audio.methods'), (call) async {
    if (call.method == 'init') {
      final id = (call.arguments as Map)['id'] as String;
      messenger.setMockMethodCallHandler(MethodChannel('com.ryanheise.just_audio.methods.$id'), (c) async {
        if (c.method == 'load') return {'duration': 0};
        return <String, dynamic>{};
      });
      for (final ch in ['com.ryanheise.just_audio.events.$id', 'com.ryanheise.just_audio.data.$id']) {
        messenger.setMockStreamHandler(EventChannel(ch), MockStreamHandler.inline(onListen: (_, _) {}));
      }
    }
    return <String, dynamic>{};
  });
}

const _byOperation = {'transcription': 0.18, 'summary': 0.05, 'chat': 0.0, 'tagging': 0.0};

Future<RecordingPlayer> _pump(
  WidgetTester tester, {
  double width = 412,
  double textScale = 1,
  double cost = 0.23,
  HoloThemeId theme = HoloThemeId.light,
}) async {
  // Real fonts: the link's fit depends on the text's real width.
  await loadAppFonts();
  tester.view.physicalSize = Size(width * 3, 2400);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final player = RecordingPlayer(filePath: '/nowhere.m4a', initialDuration: const Duration(minutes: 21, seconds: 52));
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.fromMode(theme),
      home: MediaQuery(
        data: MediaQueryData(size: Size(width, 800), textScaler: TextScaler.linear(textScale)),
        child: Scaffold(
          body: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: PlayerCard(
              player: player,
              bars: waveformBars('r1'),
              cost: cost,
              // The recording page wires the link to exactly this.
              onCost: (origin) => showCostTray(origin, byOperation: _byOperation, origin: origin),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return player;
}

/// The player's position stream runs a periodic timer: let it stop before
/// the test ends.
Future<void> _unmount(WidgetTester tester, RecordingPlayer player) async {
  await tester.pumpWidget(const SizedBox());
  player.dispose();
  // just_audio's timer cancels itself on its next tick once the player is closed.
  await tester.pump(const Duration(milliseconds: 500));
}

void main() {
  setUp(_mockJustAudio);

  testWidgets('the "spent" link sits in the player card, right of +10, and opens the cost tray', (tester) async {
    final player = await _pump(tester);
    final link = find.text(r'$0.23 spent');
    expect(find.descendant(of: find.byType(PlayerCard), matching: link), findsOneWidget);
    expect(find.descendant(of: find.byType(CostLink), matching: link), findsOneWidget);

    // Right of the forward-10 button, on the same row; play stays centred.
    final fwd = tester.getRect(find.bySemanticsLabel('Forward 10 seconds'));
    final label = tester.getRect(link);
    expect(label.left, greaterThanOrEqualTo(fwd.right));
    expect(label.right, lessThanOrEqualTo(tester.getRect(find.byType(PlayerCard)).right - 16));
    expect((label.center.dy - fwd.center.dy).abs(), lessThan(4));
    final play = tester.getRect(find.bySemanticsLabel('Play'));
    final card = tester.getRect(find.byType(PlayerCard));
    expect((play.center.dx - card.center.dx).abs(), lessThan(1));

    // A 44 dp tall hit target.
    expect(tester.getSize(find.byType(CostLink)).height, greaterThanOrEqualTo(44));

    await tester.tap(link);
    await tester.pumpAndSettle();
    expect(find.text('Transcription'), findsOneWidget);
    expect(find.text('Summary'), findsOneWidget);
    await _unmount(tester, player);
  });

  testWidgets('no overflow at 320 dp with the largest text', (tester) async {
    final player = await _pump(tester, width: 320, textScale: 2);
    expect(tester.takeException(), isNull);
    expect(find.byType(CostLink), findsOneWidget);
    final card = tester.getRect(find.byType(PlayerCard));
    final label = tester.getRect(find.byType(CostLink));
    expect(label.right, lessThanOrEqualTo(card.right));
    await _unmount(tester, player);
  });

  // D36: "$X spent ›" stays right of +10 on ONE line in caption type (12,
  // tabular figures): no wrapping, no stacking, no ellipsis, "spent" never
  // dropped. Where the side of the row is too narrow it scales down to fit
  // (D32). Play stays centred.
  group('D36 the cost link is always one line, right of +10', () {
    /// The FittedBox's scale on the label (1 = full caption size).
    double scaleOf(WidgetTester tester, Finder text) =>
        tester.getRect(text).width / tester.renderObject<RenderParagraph>(text).size.width;

    Future<void> expectOneLine(WidgetTester tester, String text, double textScale) async {
      expect(tester.takeException(), isNull);
      final label = find.text(text);
      expect(label, findsOneWidget, reason: 'the full "$text" label');
      expect(find.descendant(of: find.byType(CostLink), matching: label), findsOneWidget);
      final p = tester.renderObject<RenderParagraph>(label);
      expect(p.didExceedMaxLines, isFalse);
      expect(p.maxLines, 1);
      expect(p.softWrap, isFalse);
      expect(p.overflow, isNot(TextOverflow.ellipsis));
      final style = tester.widget<Text>(label).style!;
      expect(style.fontSize, 12, reason: 'caption, the smallest step of the type scale');
      expect(style.fontFeatures, contains(const FontFeature.tabularFigures()));
      // One line: the paragraph is one caption line tall (12 × 1.5 at this text scale).
      expect(p.size.height, lessThanOrEqualTo(12 * 1.5 * textScale + 1));
      final fwd = tester.getRect(find.bySemanticsLabel('Forward 10 seconds'));
      final link = tester.getRect(find.byType(CostLink));
      final card = tester.getRect(find.byType(PlayerCard));
      expect(tester.getRect(label).left, greaterThanOrEqualTo(fwd.right - .5), reason: 'right of +10');
      expect((link.center.dy - fwd.center.dy).abs(), lessThan(4), reason: 'same row as +10');
      expect(link.right, lessThanOrEqualTo(card.right - 16 + .5), reason: 'inside the card padding');
      expect(link.height, greaterThanOrEqualTo(44));
      final play = tester.getRect(find.bySemanticsLabel('Play'));
      expect((play.center.dx - card.center.dx).abs(), lessThan(1), reason: 'play off centre');
    }

    testWidgets('411 dp, 1.0×: full size, no scaling', (tester) async {
      final player = await _pump(tester, width: 411, cost: 0.23);
      await expectOneLine(tester, r'$0.23 spent', 1);
      expect(scaleOf(tester, find.text(r'$0.23 spent')), closeTo(1, .001));
      await _unmount(tester, player);
    });

    for (final theme in [HoloThemeId.light, HoloThemeId.midnight]) {
      for (final width in [320.0, 360.0, 384.0]) {
        for (final scale in [1.0, 2.0]) {
          for (final (cost, text) in [(0.23, r'$0.23 spent'), (12.34, r'$12.34 spent')]) {
            testWidgets('${theme.name}, ${width.round()} dp, $scale×, "$text ›"', (tester) async {
              final player = await _pump(tester, width: width, textScale: scale, cost: cost, theme: theme);
              await expectOneLine(tester, text, scale);
              final k = scaleOf(tester, find.text(text));
              expect(k, lessThanOrEqualTo(1.0001));
              // ignore: avoid_print
              print('D36 ${theme.name} ${width.round()}dp ${scale}x "$text": scale ${k.toStringAsFixed(2)} '
                  '= ${(12 * scale * k).toStringAsFixed(1)} px on screen');
              await _unmount(tester, player);
            });
          }
        }
      }
    }

    testWidgets(r'large amounts too: "$1,234.56 spent" at 320 dp, 2.0×', (tester) async {
      final player = await _pump(tester, width: 320, textScale: 2, cost: 1234.56);
      await expectOneLine(tester, r'$1,234.56 spent', 2);
      await _unmount(tester, player);
    });

    testWidgets('the link uses the link colour in each theme (textSubtle)', (tester) async {
      for (final theme in [HoloThemeId.light, HoloThemeId.midnight]) {
        final player = await _pump(tester, width: 320, cost: 12.34, theme: theme);
        final style = tester.widget<Text>(find.text(r'$12.34 spent')).style!;
        final holo = AppTheme.fromMode(theme).extension<HoloTheme>()!;
        expect(style.color, holo.textSubtle);
        await _unmount(tester, player);
      }
    });
  });
}
