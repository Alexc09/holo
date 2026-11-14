// Report this AI reply (Google Play AI-generated content policy): the email
// draft's subject, body, mailto encoding and the 4,000-character cut; the
// tray (three reasons, optional note, Cancel / Send); no email app → the
// report is copied and a toast gives the address; Report sits under a chat
// answer and a summary.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/ai_report.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/core/widgets/toast_host.dart';
import 'package:holo/features/chat/widgets/chat_bubbles.dart';
import 'package:holo/features/chat/widgets/report_ai_tray.dart';
import 'package:holo/features/settings/privacy_policy_copy.dart';
import 'package:holo/features/transcription/services/summary_service.dart';
import 'package:holo/features/transcription/widgets/summary_tab.dart';
import 'package:visibility_detector/visibility_detector.dart';

AiReport _report({String text = 'A rude reply.', String note = 'Came out of nowhere.'}) => AiReport(
      reason: AiReportReason.offensive,
      note: note,
      provider: 'OpenAI',
      model: 'GPT-6 Luna (gpt-6-luna)',
      text: text,
      appVersion: '1.1.2 (4)',
      androidVersion: '16 (API 36)',
    );

void main() {
  group('the email draft', () {
    test('subject and body hold the reason, note, model, versions and text, and nothing else', () {
      final r = _report();
      expect(r.subject, 'holo AI report: Offensive or hateful');
      expect(
        r.body,
        'Reason: Offensive or hateful\n'
        'Note: Came out of nowhere.\n'
        'Model: OpenAI · GPT-6 Luna (gpt-6-luna)\n'
        'holo version: 1.1.2 (4)\n'
        'Android version: 16 (API 36)\n'
        '\n'
        'Reported text:\n'
        'A rude reply.',
      );
      expect(_report(note: '  ').body, contains('Note: (none)'));
    });

    test('the three reasons', () {
      expect(AiReportReason.values.map((r) => r.label), ['Offensive or hateful', 'Harmful or dangerous', 'Something else']);
    });

    test('mailto: goes to report@useholo.app, spaces as %20 (never +), and decodes back exactly', () {
      final r = _report(text: 'Line one & two?\nLine = three + more 100%');
      final uri = r.mailto.toString();
      expect(uri, startsWith('mailto:report@useholo.app?subject=holo%20AI%20report%3A%20Offensive%20or%20hateful&body='));
      expect(uri, isNot(contains('+')));
      expect(uri, isNot(contains(' ')));
      expect(uri, contains('%0A'));
      final q = Uri.splitQueryString(uri.substring(uri.indexOf('?') + 1));
      expect(q['subject'], r.subject);
      expect(q['body'], r.body);
      expect(q.keys, ['subject', 'body'], reason: 'no stray parameters from & or = in the text');
    });

    test('reports go to report@useholo.app; the policy contact stays hello@useholo.app', () {
      expect(aiReportEmail, 'report@useholo.app');
      expect(_report().mailto.path, 'report@useholo.app');
      String section(String title) =>
          privacyPolicySections.singleWhere((s) => s.title == title).lines.map((l) => l.text).join(' ');
      expect(section('Reporting an AI reply'), contains('a draft to report@useholo.app'));
      expect(section('Reporting an AI reply'), isNot(contains('hello@')));
      expect(section('Contact'), contains('Email hello@useholo.app.'));
      expect(section('Contact'), isNot(contains('report@')));
    });

    test('the clipboard copy names the address and subject', () {
      final r = _report();
      expect(r.clipboardText, startsWith('To: report@useholo.app\nSubject: holo AI report: Offensive or hateful\n\nReason:'));
    });
  });

  group('the 4,000-character cut', () {
    test('text up to the limit is kept whole', () {
      final t = 'a' * aiReportMaxChars;
      expect(truncateForReport(t), t);
    });

    test('longer text is cut at 4,000 and says how much was left out', () {
      final t = 'b' * 5234;
      final cut = truncateForReport(t);
      expect(cut, '${'b' * 4000}\n[… cut: 1234 more characters]');
      expect(_report(text: t).body, endsWith('${'b' * 4000}\n[… cut: 1234 more characters]'));
    });

    test('an emoji on the boundary is not split in half', () {
      final t = '${'c' * 3999}😀tail';
      final cut = truncateForReport(t);
      expect(cut, startsWith('${'c' * 3999}\n[… cut:'));
      expect(cut, isNot(contains('\uD83D')));
      expect(cut, endsWith('[… cut: ${t.length - 3999} more characters]'));
    });
  });

  group('the tray', () {
    late List<AiReport> sent;
    late bool emailApp;
    late GlassToasts toasts;
    String? clipboard;

    setUp(() {
      sent = [];
      emailApp = true;
      clipboard = null;
      toasts = GlassToasts();
      AiReportSender.openEmail = (r) async {
        sent.add(r);
        return emailApp;
      };
      AiReportSender.appVersion = () async => '1.1.2 (4)';
      AiReportSender.androidVersion = () async => '16 (API 36)';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform,
          (call) async {
        if (call.method == 'Clipboard.setData') clipboard = (call.arguments as Map)['text'] as String;
        return null;
      });
    });
    tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    Future<void> open(WidgetTester tester) async {
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
          theme: AppTheme.fromMode(HoloThemeId.light),
          builder: (context, child) => ToastHost(controller: toasts, child: child!),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showReportAiTray(
                    context,
                    text: 'You are useless.',
                    modelId: 'gpt-6-luna',
                    modelName: 'GPT-6 Luna',
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
    }

    testWidgets('title, the three reasons, a note field, Cancel and Send; Send waits for a reason', (tester) async {
      await open(tester);
      expect(find.text('Report this AI reply'), findsOneWidget);
      for (final r in AiReportReason.values) {
        expect(find.text(r.label), findsOneWidget);
      }
      expect(find.widgetWithText(TextField, 'Add a note (optional)'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
      await tester.tap(find.text('Send'));
      await tester.pumpAndSettle();
      expect(sent, isEmpty, reason: 'no reason picked yet');
      expect(find.text('Report this AI reply'), findsOneWidget);
    });

    testWidgets('Send opens the email app with the reason, note, model and text', (tester) async {
      await open(tester);
      await tester.tap(find.text('Harmful or dangerous'));
      await tester.enterText(find.byType(TextField), '  Told me to skip my medicine. ');
      await tester.pump();
      await tester.tap(find.text('Send'));
      await tester.pumpAndSettle();
      expect(sent, hasLength(1));
      final r = sent.single;
      expect(r.reason, AiReportReason.harmful);
      expect(r.note, 'Told me to skip my medicine.');
      expect(r.provider, 'OpenAI');
      expect(r.model, 'GPT-6 Luna (gpt-6-luna)');
      expect(r.text, 'You are useless.');
      expect(r.appVersion, '1.1.2 (4)');
      expect(r.androidVersion, '16 (API 36)');
      expect(find.text('Report this AI reply'), findsNothing, reason: 'the tray closed');
      expect(clipboard, isNull);
      expect(find.textContaining('No email app'), findsNothing);
    });

    testWidgets('Cancel sends nothing', (tester) async {
      await open(tester);
      await tester.tap(find.text('Something else'));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(sent, isEmpty);
      expect(find.text('Report this AI reply'), findsNothing);
    });

    testWidgets('no email app: the report is copied and a toast gives the address', (tester) async {
      emailApp = false;
      await open(tester);
      await tester.tap(find.text('Offensive or hateful'));
      await tester.pump();
      await tester.tap(find.text('Send'));
      // Not pumpAndSettle: the toast's own timer would run it out.
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(clipboard, sent.single.clipboardText);
      expect(clipboard, contains('Reported text:\nYou are useless.'));
      expect(find.text('No email app found. Email report@useholo.app'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
    });
  });

  group('Report under a chat answer', () {
    Widget app(Widget child) => MaterialApp(theme: AppTheme.fromMode(HoloThemeId.light), home: Scaffold(body: child));

    testWidgets('a finished answer has Report; tapping it calls back', (tester) async {
      var taps = 0;
      await tester.pumpWidget(app(AiAnswer(
        text: 'An answer.',
        sources: const [],
        onCite: (_) {},
        model: 'GPT-6 Luna',
        onReport: (_) => taps++,
      )));
      expect(find.text('Report'), findsOneWidget);
      expect(find.bySemanticsLabel('Report this AI reply'), findsOneWidget);
      await tester.tap(find.text('Report'));
      expect(taps, 1);
    });

    testWidgets('a streaming answer and an empty stopped one have no Report', (tester) async {
      for (final w in [
        AiAnswer(text: 'Partial', sources: const [], onCite: (_) {}, streaming: true, onReport: (_) {}),
        AiAnswer(text: '', sources: const [], onCite: (_) {}, stopped: true, onReport: (_) {}),
      ]) {
        await tester.pumpWidget(app(w));
        expect(find.text('Report'), findsNothing);
      }
    });
  });

  testWidgets('a summary has Report, which opens the tray with the summary text and its model', (tester) async {
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
    final sent = <AiReport>[];
    AiReportSender.openEmail = (r) async {
      sent.add(r);
      return true;
    };
    AiReportSender.appVersion = () async => '1.1.2 (4)';
    AiReportSender.androidVersion = () async => '16 (API 36)';
    final summary = const StructuredSummary(overview: 'The team agreed on pricing.', points: ['Ship the beta by Friday']);
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: Scaffold(
          body: SingleChildScrollView(
            child: SummaryTab(
              transcript: Transcript(
                id: 't',
                recordingId: 'r',
                fullText: 'x',
                createdAt: DateTime(2026, 11, 7),
                summaryStatus: SummaryStatus.idle,
                summaryJson: summary.toJsonString(),
                summaryModel: AppConstants.geminiFlashLite,
                summaryAt: DateTime(2026, 11, 7),
              ),
              segments: const [
                TranscriptSegment(
                    id: 1, transcriptId: 't', speakerId: 'A', speakerLabel: 'Ann', startMs: 0, endMs: 4000,
                    segmentText: 'We need a budget.', orderIndex: 0),
              ],
              hasTranscript: true,
              isTranscribing: false,
              task: null,
              models: AppConstants.availableModels,
              onGenerate: () {},
              onAskFollowUp: () {},
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    // The Summary wave never settles: fixed pumps, not pumpAndSettle.
    expect(find.text('Report'), findsOneWidget);
    await tester.tap(find.text('Report'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Report this AI reply'), findsOneWidget);
    await tester.tap(find.text('Something else'));
    await tester.pump();
    await tester.tap(find.text('Send'));
    await tester.pump(const Duration(seconds: 1));
    expect(sent.single.text, summary.toPlainText());
    expect(sent.single.provider, 'Google Gemini');
    expect(sent.single.model, endsWith('(${AppConstants.geminiFlashLite})'));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
