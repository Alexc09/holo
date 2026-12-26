// QA 1b-B3: type "QA1B draft" on a recording's Chat, Back, Back, open the
// recording's Chat again, and the box was empty. FEATURES A1 says the typed
// text is kept. Each composer now keeps its unsent text in memory
// (ChatDrafts, per recording id; one for Ask across recordings) until it is
// sent. Nothing goes to disk.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/chat/providers/chat_drafts_provider.dart';
import 'package:holo/features/chat/widgets/chat_composer.dart';
import 'package:holo/features/settings/providers/custom_models_provider.dart';
import 'package:holo/features/transcription/screens/transcript_viewer_screen.dart';

import 'screens/harness.dart';
import 'support/app_harness.dart';

Finder get _box => find.descendant(of: find.byType(ChatComposer), matching: find.byType(TextField));

String _boxText(WidgetTester tester) => tester.widget<TextField>(_box).controller!.text;

void main() {
  group('ChatComposer with a draft key', () {
    Widget composer({String? initialText, ValueChanged<String>? onSend}) => testApp(
          Column(children: [
            const Spacer(),
            ChatComposer(
              isSending: false,
              enabled: true,
              onSend: onSend ?? (_) {},
              onStop: () {},
              model: AppConstants.availableModels.first,
              onModelChanged: (_) {},
              transcriptChars: 4000,
              initialText: initialText,
              draftKey: ChatDrafts.recordingKey('r1'),
            ),
          ]),
          overrides: [allModelsProvider.overrideWithValue(AppConstants.availableModels)],
        );

    ChatDrafts drafts(WidgetTester tester) =>
        ProviderScope.containerOf(tester.element(find.byType(ChatComposer))).read(chatDraftsProvider);

    testWidgets('typed text is kept; Send clears it', (tester) async {
      String? sent;
      await tester.pumpWidget(composer(onSend: (t) => sent = t));
      await tester.enterText(_box, 'QA1B draft');
      await tester.pump();
      expect(drafts(tester).read(ChatDrafts.recordingKey('r1')), 'QA1B draft');
      expect(drafts(tester).read(ChatDrafts.recordingKey('r2')), isNull, reason: 'per recording');

      await tester.tap(find.bySemanticsLabel('Send'));
      await tester.pump();
      expect(sent, 'QA1B draft');
      expect(_boxText(tester), isEmpty);
      expect(drafts(tester).read(ChatDrafts.recordingKey('r1')), isNull, reason: 'a sent question is no draft');
    });

    testWidgets('a double tap on Send sends once and doesn’t stop the question; a later tap stops it', (tester) async {
      final sent = <String>[];
      var stops = 0;
      await tester.pumpWidget(testApp(
        StatefulBuilder(
          builder: (context, setState) => Column(children: [
            const Spacer(),
            ChatComposer(
              isSending: sent.isNotEmpty,
              enabled: true,
              onSend: (t) => setState(() => sent.add(t)),
              onStop: () => stops++,
              model: AppConstants.availableModels.first,
              onModelChanged: (_) {},
              transcriptChars: 4000,
            ),
          ]),
        ),
        overrides: [allModelsProvider.overrideWithValue(AppConstants.availableModels)],
      ));
      await tester.enterText(_box, 'Who owns the launch?');
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('Send'));
      await tester.pump(const Duration(milliseconds: 130));
      await tester.tap(find.bySemanticsLabel('Stop generating'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(sent, ['Who owns the launch?']);
      expect(stops, 0);

      await tester.tap(find.bySemanticsLabel('Stop generating'));
      await tester.pump();
      expect(stops, 1);
    });

    /// [composer] under a container whose drafts already hold 'old draft'
    /// (the app's one ChatDrafts: testApp's own scope inherits it).
    Future<void> pumpWithDraft(WidgetTester tester, {String? initialText}) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(chatDraftsProvider).write(ChatDrafts.recordingKey('r1'), 'old draft');
      await tester.pumpWidget(UncontrolledProviderScope(container: container, child: composer(initialText: initialText)));
    }

    testWidgets('a kept draft fills the box when it is built again', (tester) async {
      await pumpWithDraft(tester);
      expect(_boxText(tester), 'old draft');
    });

    testWidgets('a question handed in (initialText) wins over a kept draft', (tester) async {
      await pumpWithDraft(tester, initialText: 'Who owns the launch?');
      expect(_boxText(tester), 'Who owns the launch?');
      expect(drafts(tester).read(ChatDrafts.recordingKey('r1')), 'Who owns the launch?', reason: 'it is the unsent text now');
    });
  });

  testWidgets('Ask across recordings: the draft is back after leaving and reopening', (tester) async {
    await loadAppFonts();
    try {
      final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light);
      h.router.push(HoloRoutes.askAcross());
      await h.settle(1200);
      await tester.enterText(_box, 'QA1B draft');
      await h.settle(200);
      h.router.pop();
      await h.settle(900);
      expect(find.byType(ChatComposer), findsNothing, reason: 'left the page (the trigger)');

      h.router.push(HoloRoutes.askAcross());
      await h.settle(1200);
      expect(_boxText(tester), 'QA1B draft');
    } finally {
      await ScreenHarness.finish(tester);
    }
  });

  testWidgets('a recording\'s Chat: type, Back, Back, reopen › Chat: the draft is back', (tester) async {
    await loadAppFonts();
    try {
      final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light);
      h.router.push(HoloRoutes.transcript('r1', tab: RecordingTab.chat));
      await h.settle(1200);
      await tester.tap(_box);
      await h.settle(300);
      await tester.enterText(_box, 'QA1B draft');
      tester.view.viewInsets = FakeViewPadding(bottom: 300 * kDpr);
      addTearDown(tester.view.resetViewInsets);
      await h.settle(200);
      await tester.binding.handlePopRoute(); // hides the keyboard
      await h.settle(600);
      tester.view.resetViewInsets();
      await h.settle(200);
      await tester.binding.handlePopRoute(); // leaves
      await h.settle(1000);
      expect(find.byType(TranscriptViewerScreen), findsNothing, reason: 'left the page (the trigger)');

      h.router.push(HoloRoutes.transcript('r1', tab: RecordingTab.chat));
      await h.settle(1200);
      expect(_boxText(tester), 'QA1B draft');

      // Another recording's Chat has its own (empty) box.
      h.router.pop();
      await h.settle(900);
      h.router.push(HoloRoutes.transcript('r2', tab: RecordingTab.chat));
      await h.settle(1200);
      expect(_boxText(tester), isEmpty);
    } finally {
      await ScreenHarness.finish(tester);
    }
  });
}
