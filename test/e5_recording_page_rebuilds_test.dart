// E5: a streaming chat answer rebuilds only the chat, not the whole
// recording page and every opened tab. The page watches just the chat
// fields it shows (message count, sending, model), and parses the summary
// once per stored value. What the page shows must not change.
import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/chat/screens/chat_screen.dart';
import 'package:holo/features/chat/view_models/chat_view_model.dart';
import 'package:holo/features/transcription/screens/transcript_viewer_screen.dart';
import 'package:holo/features/transcription/services/summary_service.dart';
import 'package:holo/features/transcription/widgets/summary_tab.dart';
import 'package:holo/features/transcription/widgets/transcript_tab.dart';

import 'screens/harness.dart';

/// The real chat loaded from the database, whose state the test then sets
/// by hand, the way the view model does for each streamed chunk.
class _FakeChat extends ChatViewModel {
  static _FakeChat? last;

  @override
  Future<ChatState> build(String recordingId) {
    last = this;
    return super.build(recordingId);
  }

  ChatState get now => state.value!;
  void put(ChatState s) => state = AsyncData(s);
}

Future<void> _run(WidgetTester tester, Future<void> Function() body) async {
  await loadAppFonts();
  try {
    await body();
  } finally {
    debugOnRebuildDirtyWidget = null;
    await ScreenHarness.finish(tester);
  }
}

Future<ScreenHarness> _open(WidgetTester tester, RecordingTab tab) => ScreenHarness.pump(
      tester,
      theme: HoloThemeId.light,
      route: HoloRoutes.transcript('r1', tab: tab),
      overrides: [chatViewModelProvider.overrideWith(_FakeChat.new)],
    );

/// Counts builds of the page and of each tab while [during] runs.
Future<Map<Type, int>> _countBuilds(Future<void> Function() during) async {
  final counts = <Type, int>{};
  const watched = {TranscriptViewerScreen, SummaryTab, TranscriptTab, ChatTab};
  debugOnRebuildDirtyWidget = (e, _) {
    final t = e.widget.runtimeType;
    if (watched.contains(t)) counts[t] = (counts[t] ?? 0) + 1;
  };
  try {
    await during();
  } finally {
    debugOnRebuildDirtyWidget = null;
  }
  return counts;
}

Finder _inChat(Finder f) => find.descendant(of: find.byType(ChatTab), matching: f);

ChatMessage _msg(ChatState base, String id, String role, String text) => ChatMessage(
      id: id,
      recordingId: 'r1',
      role: role,
      content: text,
      model: base.selectedModel.id,
      createdAt: DateTime(2026, 11, 8),
      stopped: false,
    );

const _words = [
  'Daniel ', 'said ', 'offline ', 'mode ', 'reaches ', 'the ', 'beta ', 'group ', 'by ', 'November ',
  '20, ', 'behind ', 'a ', 'feature ', 'flag, ', 'once ', 'QA ', 'starts ', 'on ', 'Monday.',
];

void main() {
  testWidgets('streamed chunks rebuild the chat only; the page shows the same things', (tester) async {
    await _run(tester, () async {
      final h = await _open(tester, RecordingTab.summary);
      // Open every tab, so the IndexedStack holds all three.
      await h.tap(find.text('Transcript').first, settleMs: 900);
      await h.tap(find.text('Chat').first, settleMs: 900);
      final chat = _FakeChat.last!;
      final base = chat.now;
      expect(base.messages.length, 4, reason: 'r1 has two questions and two answers');

      // The question goes out: one page rebuild is expected (count, sending).
      chat.put(base.copyWith(
        messages: [...base.messages, _msg(base, 'q3', 'user', 'When does offline mode reach beta?')],
        isSending: true,
        streamingText: () => '',
      ));
      await h.settle(300);
      expect(find.bySemanticsLabel('Stop generating'), findsOneWidget);

      // The answer streams in, one state per chunk.
      final buffer = StringBuffer();
      final counts = await _countBuilds(() async {
        for (final w in _words) {
          buffer.write(w);
          chat.put(chat.now.copyWith(streamingText: () => buffer.toString()));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.pump(const Duration(milliseconds: 50));
      });
      // Before E5: 20 builds each of the page and all three tabs.
      expect(counts[ChatTab] ?? 0, greaterThanOrEqualTo(_words.length ~/ 2), reason: 'the chat still follows the stream');
      expect(counts[TranscriptViewerScreen] ?? 0, lessThanOrEqualTo(2), reason: 'the page rebuilt per chunk: $counts');
      expect(counts[SummaryTab] ?? 0, lessThanOrEqualTo(2), reason: 'the Summary tab rebuilt per chunk: $counts');
      expect(counts[TranscriptTab] ?? 0, lessThanOrEqualTo(2), reason: 'the Transcript tab rebuilt per chunk: $counts');

      // Still shown: the streaming text, Stop, and the other tabs' content.
      expect(_inChat(find.textContaining('once QA starts on Monday', findRichText: true)), findsWidgets);
      expect(find.bySemanticsLabel('Stop generating'), findsOneWidget);
      expect(find.textContaining('ship offline mode behind a feature flag', skipOffstage: false), findsWidgets);

      // The answer lands: Send comes back and More counts six messages.
      final done = chat.now;
      chat.put(done.copyWith(
        messages: [...done.messages, _msg(done, 'a3', 'assistant', buffer.toString())],
        isSending: false,
        streamingText: () => null,
      ));
      await h.settle(300);
      expect(find.bySemanticsLabel('Stop generating'), findsNothing);
      expect(find.bySemanticsLabel('Send'), findsOneWidget);

      // A new model shows in the composer.
      final other = AppConstants.availableModels.firstWhere((m) => m.id != chat.now.selectedModel.id);
      chat.put(chat.now.copyWith(selectedModel: other));
      await h.settle(300);
      expect(find.bySemanticsLabel('Chat model: ${other.displayName}. Tap to change'), findsOneWidget);

      await h.tap(find.bySemanticsLabel('More'), settleMs: 900);
      expect(find.text('Clear chat (6 messages)'), findsOneWidget);
    });
  });

  testWidgets('the summary renders the same, follows a new summary, and copies it', (tester) async {
    await _run(tester, () async {
      final h = await _open(tester, RecordingTab.summary);
      final tr = await tester.runAsync(() => h.db.getTranscriptForRecording('r1'));
      final parsed = SummaryParser.fromStored(summaryJson: tr!.summaryJson, summaryText: tr.summary)!;
      for (final line in [parsed.overview, ...parsed.points, ...parsed.decisions, ...parsed.actions.map((a) => a.text)]) {
        expect(find.textContaining(line, findRichText: true), findsWidgets, reason: 'missing: $line');
      }

      // Copy summary copies the stored summary's text.
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await h.tap(find.bySemanticsLabel('Export or share'), settleMs: 900);
      await h.tap(find.text('Copy summary').first, settleMs: 600);
      expect(copied, parsed.toPlainText());

      // A new stored summary replaces the old one on screen.
      const next = StructuredSummary(overview: 'The team moved the launch to March 14.', points: ['Pricing stays at 149 dollars.']);
      await tester.runAsync(() => (h.db.update(h.db.transcripts)..where((t) => t.recordingId.equals('r1')))
          .write(TranscriptsCompanion(summaryJson: Value(jsonEncode(next.toJson())), summary: Value(next.toPlainText()))));
      await h.settle(900);
      expect(find.textContaining('moved the launch to March 14', findRichText: true), findsWidgets);
      expect(find.textContaining('Pricing stays at 149 dollars', findRichText: true), findsWidgets);
      expect(find.textContaining(parsed.overview, findRichText: true), findsNothing);
    });
  });
}
