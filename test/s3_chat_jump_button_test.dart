// D21: Chat gets the Transcript tab's jump-to-top/bottom button (JumpToEnd,
// D16). A short chat never shows it, a long user scroll does, a streaming
// answer and the chat's own scroll-to-latest never do, a tap while an answer
// streams lands at the true end and the list stays pinned there, and it sits
// above the composer (bottom-left in RTL), with no overflow at 2.0x text.
// The tap animates the whole way there (D16), within 1 s.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/database/app_database.dart';
import 'package:vesper/core/router/holo_routes.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/core/widgets/full_screen_overlay.dart' show HoloPressable;
import 'package:vesper/core/widgets/glass_surface.dart';
import 'package:vesper/features/chat/screens/chat_screen.dart';
import 'package:vesper/features/chat/view_models/chat_view_model.dart';
import 'package:vesper/features/chat/widgets/chat_composer.dart';
import 'package:vesper/features/transcription/widgets/jump_to_end.dart';

import 'screens/harness.dart';

const _bottom = 'Jump to bottom';
const _top = 'Jump to top';

/// A chat whose state the test sets by hand (a stream in progress), on top
/// of the real one loaded from the database.
class _FakeChat extends ChatViewModel {
  static _FakeChat? last;

  @override
  Future<ChatState> build(String recordingId) {
    last = this;
    return super.build(recordingId);
  }

  void put(ChatState s) => state = AsyncData(s);
}

Future<void> _run(WidgetTester tester, Future<void> Function() body) async {
  await loadAppFonts();
  try {
    await body();
  } finally {
    await ScreenHarness.finish(tester);
  }
}

/// The harness turns reduce motion on unless [reduced] is false.
Future<ScreenHarness> _open(WidgetTester tester, String id, {TextDirection? dir, bool reduced = true}) => ScreenHarness.pump(
      tester,
      theme: HoloThemeId.light,
      reducedMotion: reduced,
      route: HoloRoutes.transcript(id, tab: RecordingTab.chat),
      overrides: [chatViewModelProvider.overrideWith(_FakeChat.new)],
      textDirection: dir,
    );

Finder get _list => find.descendant(of: find.byType(ChatTab), matching: find.byType(Scrollable)).first;

ScrollPosition _pos(WidgetTester tester) => tester.state<ScrollableState>(_list).position;

Finder get _glass => find.descendant(of: find.byType(JumpToEnd), matching: find.byType(GlassSurface)).last;

/// The button's label while it shows (takes taps), else null.
String? _shown() {
  final gate = find.ancestor(of: _glass, matching: find.byType(IgnorePointer)).evaluate().first.widget as IgnorePointer;
  if (gate.ignoring) return null;
  return (find.ancestor(of: _glass, matching: find.byType(HoloPressable)).evaluate().first.widget as HoloPressable).semanticLabel;
}

/// A slow drag of [dy] px (positive: finger down, so the list scrolls up
/// towards older messages) that stops before lifting, so no fling follows.
Future<void> _drag(WidgetTester tester, double dy, {void Function()? during}) async {
  final g = await tester.startGesture(tester.getCenter(find.byType(ChatTab)));
  final steps = (dy.abs() / 20).ceil();
  for (var i = 0; i < steps; i++) {
    await g.moveBy(Offset(0, dy.sign * 20));
    await tester.pump(const Duration(milliseconds: 16));
    during?.call();
  }
  await tester.pump(const Duration(milliseconds: 120));
  await g.up();
  await tester.pump(const Duration(milliseconds: 50));
}

ChatMessage _ask(ChatState base, String id) => ChatMessage(
      id: id,
      recordingId: 'r-longchat',
      role: 'user',
      content: 'What else came up in the review?',
      model: base.selectedModel.id,
      createdAt: DateTime(2026, 11, 8),
      stopped: false,
    );

const _sentence = 'Grace walked through the rollback plan again and Ben confirmed the crash dashboard alerts go to the whole team. ';

void main() {
  testWidgets('a short chat never shows the button', (tester) async {
    await _run(tester, () async {
      final h = await _open(tester, 'r1');
      final m = _pos(tester);
      expect(m.maxScrollExtent + m.viewportDimension, lessThan(JumpToEnd.minScreens * m.viewportDimension));
      final seen = <String?>{_shown()};
      await _drag(tester, 1600, during: () => seen.add(_shown()));
      await h.settle(400);
      await _drag(tester, -1600, during: () => seen.add(_shown()));
      seen.add(_shown());
      expect(seen, {null});
    });
  });

  testWidgets('a long scroll up shows Jump to top, a reversal Jump to bottom; a tap lands at the end', (tester) async {
    await _run(tester, () async {
      final h = await _open(tester, 'r-longchat', reduced: false);
      final p = _pos(tester);
      expect(p.maxScrollExtent + p.viewportDimension, greaterThan(JumpToEnd.minScreens * p.viewportDimension),
          reason: 'the fixture chat is long enough');
      expect(p.pixels, closeTo(p.maxScrollExtent, 1), reason: 'a chat opens at its latest message');
      expect(_shown(), isNull, reason: 'hidden at rest');
      // Less than 1.5 screens is not enough.
      await _drag(tester, 600);
      expect(_shown(), isNull);
      await _drag(tester, 1000);
      expect(_shown(), _top);
      await _drag(tester, -120);
      expect(_shown(), _bottom);
      final start = p.pixels;
      final offsets = <double>[start];
      var frames = 0;
      await tester.tap(find.bySemanticsLabel(_bottom));
      for (var i = 0; i < 90; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        offsets.add(p.pixels);
        if (p.isScrollingNotifier.value) frames = i + 1;
        if (i > 2 && !p.isScrollingNotifier.value) break;
      }
      // Animated the whole way: many offsets, a small first step, at most 1 s.
      expect(offsets.map((o) => o.round()).toSet().length, greaterThan(15), reason: '$offsets');
      expect(offsets[1] - start, lessThan(p.viewportDimension / 2));
      expect(frames * 16, inInclusiveRange(250, JumpToEnd.maxGlide.inMilliseconds + 50));
      await h.settle(200);
      expect(p.pixels, closeTo(p.maxScrollExtent, 1));
      expect(_shown(), isNull);
    });
  });

  testWidgets('a streaming answer and the auto-scroll to the latest message never show it', (tester) async {
    await _run(tester, () async {
      final h = await _open(tester, 'r-longchat');
      final vm = _FakeChat.last!;
      final base = vm.state.value!;
      final p = _pos(tester);
      final seen = <String?>{_shown()};
      var text = '';
      for (var i = 0; i < 12; i++) {
        text += _sentence;
        vm.put(base.copyWith(messages: [...base.messages, _ask(base, 'q-s')], isSending: true, streamingText: () => text));
        for (var f = 0; f < 4; f++) {
          await h.settle(50);
          seen.add(_shown());
        }
      }
      expect(p.pixels, closeTo(p.maxScrollExtent, 1), reason: 'the list followed the stream');
      // Ten more question-and-answer rounds arrive (the scroll-to-latest).
      var messages = [...base.messages];
      for (var i = 0; i < 10; i++) {
        messages = [
          ...messages,
          _ask(base, 'q$i'),
          ChatMessage(
              id: 'a$i', recordingId: 'r-longchat', role: 'assistant', content: _sentence * 3,
              model: base.selectedModel.id, createdAt: DateTime(2026, 11, 8), stopped: false),
        ];
        vm.put(base.copyWith(messages: messages, isSending: false, streamingText: () => null));
        await h.settle(100);
        seen.add(_shown());
      }
      expect(p.pixels, closeTo(p.maxScrollExtent, 1));
      expect(seen, {null});
    });
  });

  testWidgets('a tap while an answer streams lands at the true end and the list stays pinned', (tester) async {
    await _run(tester, () async {
      final h = await _open(tester, 'r-longchat', reduced: false);
      final vm = _FakeChat.last!;
      final base = vm.state.value!;
      final p = _pos(tester);
      var text = _sentence;
      void stream() =>
          vm.put(base.copyWith(messages: [...base.messages, _ask(base, 'q-s')], isSending: true, streamingText: () => text));
      stream();
      await h.settle(400);
      await _drag(tester, 1600);
      await _drag(tester, -120);
      expect(_shown(), _bottom);
      // Reading back up: the stream grows without pulling the list down.
      final reading = p.pixels;
      text += _sentence * 4;
      stream();
      await h.settle(200);
      expect(p.pixels, closeTo(reading, 1));
      expect(p.maxScrollExtent - p.pixels, greaterThan(300));

      await tester.tap(find.bySemanticsLabel(_bottom));
      // Tokens keep arriving during the glide, which passes through them.
      final passed = <int>{p.pixels.round()};
      for (var i = 0; i < 6; i++) {
        text += _sentence;
        stream();
        await h.settle(100);
        passed.add(p.pixels.round());
      }
      expect(passed.length, greaterThan(4), reason: 'animated, not jumped: $passed');
      await h.settle(400);
      expect(p.pixels, closeTo(p.maxScrollExtent, 1), reason: 'at the true end, not where the end was at the tap');
      // Pinned again: the next tokens keep the newest text in view.
      for (var i = 0; i < 4; i++) {
        final before = p.maxScrollExtent;
        text += _sentence * 2;
        stream();
        await h.settle(200);
        expect(p.maxScrollExtent, greaterThan(before));
        expect(p.pixels, closeTo(p.maxScrollExtent, 1));
      }
      expect(_shown(), isNull);
    });
  });

  testWidgets('it sits above the composer, on the right', (tester) async {
    await _run(tester, () async {
      final h = await _open(tester, 'r-longchat');
      await _drag(tester, 1600);
      await h.settle(300);
      expect(_shown(), _top);
      final button = tester.getRect(find.bySemanticsLabel(_top));
      final composer = tester.getRect(find.byType(ChatComposer));
      expect(button.bottom, lessThanOrEqualTo(composer.top), reason: 'never over the composer, send button or model chip');
      expect(button.right, closeTo(tester.getRect(find.byType(ChatTab)).right - 16, .5));
    });
  });

  testWidgets('in RTL it sits on the left, still above the composer', (tester) async {
    await _run(tester, () async {
      final h = await _open(tester, 'r-longchat', dir: TextDirection.rtl);
      await _drag(tester, 1600);
      await h.settle(300);
      expect(_shown(), _top);
      final button = tester.getRect(find.bySemanticsLabel(_top));
      final composer = tester.getRect(find.byType(ChatComposer));
      expect(button.left, closeTo(tester.getRect(find.byType(ChatTab)).left + 16, .5));
      expect(button.bottom, lessThanOrEqualTo(composer.top));
    });
  });

  testWidgets('no overflow at 2.0x text', (tester) async {
    await _run(tester, () async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final h = await _open(tester, 'r-longchat');
      await _drag(tester, 1600);
      await h.settle(300);
      expect(_shown(), _top);
      expect(tester.takeException(), isNull);
      final button = tester.getRect(find.bySemanticsLabel(_top));
      final screen = tester.getRect(find.byType(ChatTab));
      expect(screen.contains(button.topLeft) && screen.contains(button.bottomRight), isTrue);
      expect(button.bottom, lessThanOrEqualTo(tester.getRect(find.byType(ChatComposer)).top));
    });
  });
}
