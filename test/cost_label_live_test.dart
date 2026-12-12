// 1.1.5 r2 QA, two cost-label bugs:
// 1. The recording page's cost line ("<$0.01 spent") and Details & cost
//    missed a usage row written while the page was open (a background
//    auto-tag on an OpenAI-compatible model saved without prices): it only
//    said "+ unknown" after a reopen. They now follow the usage rows live.
// 2. A chat reply made while its model had no prices lost "cost unknown"
//    once prices were added (the label asked the model's prices now). It is
//    now decided from what was saved: $0 on an OpenAI-compatible model.
import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/features/chat/screens/chat_screen.dart';
import 'package:holo/features/transcription/widgets/audio_player_bar.dart';
import 'package:holo/features/transcription/widgets/recording_trays.dart';

import 'screens/fixtures.dart';
import 'screens/harness.dart';

/// Groq's gpt-oss, as the user saved it after adding prices.
const _groqPriced = CustomModel(
  id: 'openai/gpt-oss-20b',
  displayName: 'Groq gpt-oss',
  inputPricePerMillion: 0.075,
  outputPricePerMillion: 0.30,
  provider: CustomModel.providerOpenAiCompatible,
  baseUrl: 'https://api.groq.com/openai/v1',
);

const _groqUnpriced = CustomModel(
  id: 'openai/gpt-oss-20b',
  displayName: 'Groq gpt-oss',
  inputPricePerMillion: 0,
  outputPricePerMillion: 0,
  provider: CustomModel.providerOpenAiCompatible,
  baseUrl: 'https://api.groq.com/openai/v1',
  priced: false,
);

Future<void> _run(WidgetTester tester, Future<void> Function() body) async {
  await loadAppFonts();
  try {
    await body();
  } finally {
    await ScreenHarness.finish(tester);
    CustomModelStore.setForTest(const []);
  }
}

/// The recording page's cost line (the link under the player).
String _costLine(WidgetTester tester) {
  final link = tester.widget<CostLink>(find.byType(CostLink).first);
  return CostLink.label(link.total, unknown: link.unknown);
}

/// The amount on [label]'s row of the open Details & cost sheet.
String _sheetAmount(WidgetTester tester, String label) {
  final row = find.ancestor(
    of: find.descendant(of: find.byType(CostBreakdown), matching: find.text(label)),
    matching: find.byType(Row),
  ).first;
  final texts = tester.widgetList<Text>(find.descendant(of: row, matching: find.byType(Text))).toList();
  return texts.last.data!;
}

void main() {
  group('bug 1: the recording page follows usage rows while it is open', () {
    testWidgets('an unpriced auto-tag row turns the line and sheet to "+ unknown" without a reopen', (tester) async {
      await _run(tester, () async {
        final h = await ScreenHarness.pump(
          tester,
          theme: HoloThemeId.light,
          route: HoloRoutes.transcript('r1', tab: RecordingTab.summary),
        );
        // r1's seeded jobs: $0.392 in all, all priced.
        expect(_costLine(tester), '\$0.39 spent');

        // A priced job logs while the page is open: no reopen, no refresh.
        await tester.runAsync(() => h.db.insertUsageLog(UsageLogsCompanion.insert(
              operationType: 'summary',
              model: 'gemini-3.5-flash-lite',
              provider: 'gemini',
              costUsd: 0.1,
              recordingId: const Value('r1'),
            )));
        await h.settle(400);
        expect(_costLine(tester), '\$0.49 spent');

        // The background auto-tag on an unpriced OpenAI-compatible model
        // (cost logged as $0 for 'openai_compatible').
        await tester.runAsync(() => h.db.insertUsageLog(UsageLogsCompanion.insert(
              operationType: 'tagging',
              model: _groqUnpriced.id,
              provider: CustomModel.providerOpenAiCompatible,
              costUsd: 0,
              recordingId: const Value('r1'),
            )));
        await h.settle(400);
        expect(_costLine(tester), '\$0.49 + unknown spent');

        await h.tap(find.byType(CostLink).first, settleMs: 900);
        expect(find.byType(CostBreakdown), findsOneWidget);
        // r1 also has a priced $0.004 tagging row: mixed.
        expect(_sheetAmount(tester, 'Tagging'), '<\$0.01 + unknown');
        expect(_sheetAmount(tester, 'Summary'), '\$0.14');
        expect(_sheetAmount(tester, 'Total'), '\$0.49 + unknown');
      });
    });

    testWidgets('a job with only an unpriced row reads "Cost unknown" in the sheet', (tester) async {
      await _run(tester, () async {
        final h = await ScreenHarness.pump(
          tester,
          theme: HoloThemeId.light,
          route: HoloRoutes.transcript('r4', tab: RecordingTab.transcript),
        );
        // r4 has one priced job: transcription, $0.048.
        expect(_costLine(tester), '\$0.05 spent');
        await tester.runAsync(() => h.db.insertUsageLog(UsageLogsCompanion.insert(
              operationType: 'chat',
              model: _groqUnpriced.id,
              provider: CustomModel.providerOpenAiCompatible,
              costUsd: 0,
              recordingId: const Value('r-other'),
            )));
        await h.settle(300);
        // Another recording's row doesn't touch this page.
        expect(_costLine(tester), '\$0.05 spent');

        await tester.runAsync(() => h.db.insertUsageLog(UsageLogsCompanion.insert(
              operationType: 'chat',
              model: _groqUnpriced.id,
              provider: CustomModel.providerOpenAiCompatible,
              costUsd: 0,
              recordingId: const Value('r4'),
            )));
        await h.settle(400);
        expect(_costLine(tester), '\$0.05 + unknown spent');
        await h.tap(find.byType(CostLink).first, settleMs: 900);
        expect(_sheetAmount(tester, 'Chat'), ApiPricing.costUnknownLabel);
      });
    });
  });

  group('bug 2: a reply keeps the cost it was saved with', () {
    test('decided from the saved cost and the model kind, not the model’s prices now', () {
      CustomModelStore.setForTest(const [_groqPriced]);
      addTearDown(() => CustomModelStore.setForTest(const []));
      // Logged at $0 while unpriced; prices were added since.
      expect(ApiPricing.answerCostUnknown(_groqPriced.id, 0), isTrue);
      expect(ApiPricing.answerCostUnknown(_groqPriced.id, null), isTrue);
      // Logged with prices.
      expect(ApiPricing.answerCostUnknown(_groqPriced.id, 0.0002), isFalse);
      // Built-in models are never "unknown".
      expect(ApiPricing.answerCostUnknown('gemini-3.5-flash-lite', 0), isFalse);

      CustomModelStore.setForTest(const [_groqUnpriced]);
      expect(ApiPricing.answerCostUnknown(_groqUnpriced.id, 0), isTrue);
    });

    testWidgets('after prices are added: the old reply says "cost unknown", the new one its cost', (tester) async {
      await _run(tester, () async {
        await ScreenHarness.pump(
          tester,
          theme: HoloThemeId.light,
          route: HoloRoutes.transcript('r-emptychat', tab: RecordingTab.chat),
          seedExtra: (db) async {
            // The model as it is now: priced.
            final prefs = await SharedPreferences.getInstance();
            await prefs.setStringList(PrefKeys.customModels, [jsonEncode(_groqPriced.toJson())]);
            CustomModelStore.setForTest(const [_groqPriced]);
            final when = at(0, 16, 40);
            Future<void> add(String id, String role, String text, double? cost, int s) =>
                db.into(db.chatMessages).insert(ChatMessagesCompanion.insert(
                      id: id,
                      recordingId: 'r-emptychat',
                      role: role,
                      content: text,
                      model: _groqPriced.id,
                      createdAt: Value(when.add(Duration(seconds: s))),
                      costUsd: Value(cost),
                    ));
            // Asked while the model had no prices: logged at $0.
            await add('q0', 'user', 'What were the action items?', null, 0);
            await add('a0', 'assistant', 'Ben sends the lunch times today.', 0, 1);
            // Asked after the prices were added.
            await add('q1', 'user', 'Who owns the venue?', null, 2);
            await add('a1', 'assistant', 'Megan books the venue.', 0.0002, 3);
          },
        );
        final tab = find.byType(ChatTab);
        expect(find.descendant(of: tab, matching: find.text('Groq gpt-oss · cost unknown')), findsOneWidget);
        expect(find.descendant(of: tab, matching: find.text('Groq gpt-oss · <\$0.01')), findsOneWidget);
        expect(find.descendant(of: tab, matching: find.textContaining('2 questions · <\$0.01 + unknown so far')),
            findsOneWidget);
      });
    });
  });
}
