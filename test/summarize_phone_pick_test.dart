// The recording page's Summarize with the phone's summary model picked
// (1.1.8, from fx-summary): nothing leaves the phone, so no data-use
// question, and no cloud key is needed. It used to do nothing: the page
// read the cloud lock ("needs a key") while the Summary tab read the
// summary lock (open), so no offer showed either. Now the tray opens on the
// phone model and Summarize · Free writes it on the phone.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/local_ai/local_model_store.dart';
import 'package:holo/core/local_ai/phone_ai_support.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/features/local_ai/providers/ai_place.dart';
import 'package:holo/features/local_ai/providers/local_models_provider.dart';
import 'package:holo/features/transcription/services/background_summary_manager.dart';
import 'package:holo/features/transcription/services/rough_notes_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visibility_detector/visibility_detector.dart';

import 'screens/harness.dart';
import 'support/phone_ai_fakes.dart' show supportedPhone, tagsPackIds;

class _FakeRough extends RoughNotesManager {
  _FakeRough(super.ref);
  final calls = <String>[];

  @override
  Future<void> start(String recordingId, {String? model}) async => calls.add('start:$recordingId');
}

class _Wifi implements WifiSource {
  @override
  Future<bool> onWifi() async => true;

  @override
  Stream<bool> get changes => const Stream.empty();
}

void main() {
  late Directory root;
  setUp(() {
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
    PhoneAiSupport.instance = supportedPhone;
    root = Directory.systemTemp.createTempSync('sum_phone');
  });
  tearDown(() {
    PhoneAiSupport.instance = const PhoneAiSupport();
    root.deleteSync(recursive: true);
  });

  testWidgets('phone summary pick, no key, no data-use agreement: Summarize writes it on the phone', (tester) async {
    await loadAppFonts();
    late _FakeRough rough;
    final store = LocalModelStore(Directory('${root.path}/m'));
    for (final id in tagsPackIds) {
      File('${store.dirOf(phoneModelFacts.pack(id)!).path}/.ok').createSync(recursive: true);
    }
    try {
      final h = await ScreenHarness.pump(
        tester,
        theme: HoloThemeId.light,
        route: HoloRoutes.transcript('r-nosummary', tab: RecordingTab.summary),
        seedExtra: (_) async {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(PrefKeys.defaultSummaryModel, AppConstants.roughNotesModelLocal);
          await prefs.remove(PrefKeys.dataUseConsent);
        },
        overrides: [
          hasKeyProvider.overrideWith((ref, p) => !p.needsKey),
          aiPlaceProvider.overrideWith((ref) => AiPlaceNotifier.fixed(AiPlace.both)),
          summaryOnPhoneProvider.overrideWithValue(true),
          localModelsProvider.overrideWith((ref) => LocalModelsNotifier(store: () async => store, wifi: _Wifi())),
          roughNotesProvider.overrideWith((ref) => rough = _FakeRough(ref)),
        ],
      );
      await tester.ensureVisible(find.text('Generate summary'));
      await h.settle(300);
      await h.tapText('Generate summary', settleMs: 1200);

      expect(find.text('How holo uses your data'), findsNothing, reason: 'nothing leaves the phone');
      expect(find.byKey(const ValueKey('summarize-phone')), findsOneWidget);
      await h.tap(find.byKey(const ValueKey('summarize-phone')), settleMs: 900);
      expect(rough.calls, ['start:r-nosummary']);
    } finally {
      await ScreenHarness.finish(tester);
    }
  });

  testWidgets('phone pick, then a cloud model picked in the same tray: the data-use agreement is asked first',
      (tester) async {
    await loadAppFonts();
    final store = LocalModelStore(Directory('${root.path}/m'));
    for (final id in tagsPackIds) {
      File('${store.dirOf(phoneModelFacts.pack(id)!).path}/.ok').createSync(recursive: true);
    }
    try {
      final h = await ScreenHarness.pump(
        tester,
        theme: HoloThemeId.light,
        route: HoloRoutes.transcript('r-nosummary', tab: RecordingTab.summary),
        seedExtra: (_) async {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(PrefKeys.defaultSummaryModel, AppConstants.roughNotesModelLocal);
          await prefs.remove(PrefKeys.dataUseConsent);
        },
        overrides: [
          aiPlaceProvider.overrideWith((ref) => AiPlaceNotifier.fixed(AiPlace.both)),
          summaryOnPhoneProvider.overrideWithValue(true),
          localModelsProvider.overrideWith((ref) => LocalModelsNotifier(store: () async => store, wifi: _Wifi())),
        ],
      );
      await tester.ensureVisible(find.text('Generate summary'));
      await h.settle(300);
      await h.tapText('Generate summary', settleMs: 1200);
      expect(find.text('How holo uses your data'), findsNothing);

      // Meta Muse Ember 1.1: the harness has a Meta key.
      await tester.ensureVisible(find.text('Meta Muse Ember 1.1'));
      await h.settle(300);
      await h.tapText('Meta Muse Ember 1.1', settleMs: 600);
      await h.tapText('Next', settleMs: 900);
      await h.tapText('Next', settleMs: 900);
      await h.tap(find.textContaining('Summarize · '), settleMs: 1200);

      expect(find.text('How holo uses your data'), findsOneWidget, reason: 'the transcript would leave the phone');
      expect(h.container.read(backgroundSummaryProvider), isEmpty, reason: 'nothing starts before the answer');
    } finally {
      await ScreenHarness.finish(tester);
    }
  });

  // QA 1.1.8 N2: in Both with a cloud Summaries pick, "How holo uses your
  // data" came before the tray, so a Decline also blocked the phone model.
  // The question now waits until a cloud model is about to run.
  testWidgets('Both, cloud Summaries pick, no data-use agreement: the tray comes first; the phone model asks nothing',
      (tester) async {
    await loadAppFonts();
    late _FakeRough rough;
    final store = LocalModelStore(Directory('${root.path}/m'));
    for (final id in tagsPackIds) {
      File('${store.dirOf(phoneModelFacts.pack(id)!).path}/.ok').createSync(recursive: true);
    }
    try {
      final h = await ScreenHarness.pump(
        tester,
        theme: HoloThemeId.light,
        route: HoloRoutes.transcript('r-nosummary', tab: RecordingTab.summary),
        seedExtra: (_) async {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(PrefKeys.defaultSummaryModel, AppConstants.metaMuseEmber);
          await prefs.remove(PrefKeys.dataUseConsent);
        },
        overrides: [
          aiPlaceProvider.overrideWith((ref) => AiPlaceNotifier.fixed(AiPlace.both)),
          summaryOnPhoneProvider.overrideWithValue(false),
          localModelsProvider.overrideWith((ref) => LocalModelsNotifier(store: () async => store, wifi: _Wifi())),
          roughNotesProvider.overrideWith((ref) => rough = _FakeRough(ref)),
        ],
      );
      await tester.ensureVisible(find.text('Generate summary'));
      await h.settle(300);
      await h.tapText('Generate summary', settleMs: 1200);
      expect(find.text('How holo uses your data'), findsNothing, reason: 'nothing is sent yet: the tray comes first');
      expect(find.text('Summarize with'), findsOneWidget);

      final phoneRow = find.textContaining('· on this phone');
      await tester.ensureVisible(phoneRow.first);
      await h.settle(300);
      await h.tap(phoneRow.first, settleMs: 600);
      await h.tap(find.byKey(const ValueKey('summarize-phone')), settleMs: 900);
      expect(find.text('How holo uses your data'), findsNothing, reason: 'the phone model sends nothing');
      expect(rough.calls, ['start:r-nosummary']);
    } finally {
      await ScreenHarness.finish(tester);
    }
  });

  // A pick Where AI runs doesn't allow asks "Switch to Both?" first (user
  // decision 2026-11-22). The tray's pick is for one run, so it used to skip
  // that: on this phone only a cloud model quietly never started, and in the
  // cloud the phone's model ran on the phone without asking.
  testWidgets('On this phone only, a cloud model picked in the tray asks Switch to Both?; Cancel changes nothing',
      (tester) async {
    await loadAppFonts();
    final store = LocalModelStore(Directory('${root.path}/m'));
    for (final id in tagsPackIds) {
      File('${store.dirOf(phoneModelFacts.pack(id)!).path}/.ok').createSync(recursive: true);
    }
    try {
      final h = await ScreenHarness.pump(
        tester,
        theme: HoloThemeId.light,
        route: HoloRoutes.transcript('r-nosummary', tab: RecordingTab.summary),
        seedExtra: (_) async {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(PrefKeys.defaultSummaryModel, AppConstants.roughNotesModelLocal);
        },
        overrides: [
          aiPlaceProvider.overrideWith((ref) => AiPlaceNotifier.fixed(AiPlace.phone)),
          summaryOnPhoneProvider.overrideWithValue(true),
          localModelsProvider.overrideWith((ref) => LocalModelsNotifier(store: () async => store, wifi: _Wifi())),
        ],
      );
      await tester.ensureVisible(find.text('Generate summary'));
      await h.settle(300);
      await h.tapText('Generate summary', settleMs: 1200);
      await tester.ensureVisible(find.text('Meta Muse Ember 1.1'));
      await h.settle(300);
      await h.tapText('Meta Muse Ember 1.1', settleMs: 600);
      await h.tapText('Next', settleMs: 900);
      await h.tapText('Next', settleMs: 900);
      await h.tap(find.textContaining('Summarize · '), settleMs: 1200);

      expect(find.text('Switch to Both?'), findsOneWidget);
      await h.tapText('Cancel', settleMs: 900);
      expect(h.container.read(aiPlaceProvider), AiPlace.phone);
      expect(h.container.read(backgroundSummaryProvider), isEmpty);
    } finally {
      await ScreenHarness.finish(tester);
    }
  });

  testWidgets('In the cloud, the phone model picked in the tray asks Switch to Both?; Switch to Both writes it',
      (tester) async {
    await loadAppFonts();
    late _FakeRough rough;
    final store = LocalModelStore(Directory('${root.path}/m'));
    for (final id in tagsPackIds) {
      File('${store.dirOf(phoneModelFacts.pack(id)!).path}/.ok').createSync(recursive: true);
    }
    try {
      final h = await ScreenHarness.pump(
        tester,
        theme: HoloThemeId.light,
        route: HoloRoutes.transcript('r-nosummary', tab: RecordingTab.summary),
        overrides: [
          aiPlaceProvider.overrideWith((ref) => AiPlaceNotifier.fixed(AiPlace.cloud)),
          localModelsProvider.overrideWith((ref) => LocalModelsNotifier(store: () async => store, wifi: _Wifi())),
          roughNotesProvider.overrideWith((ref) => rough = _FakeRough(ref)),
        ],
      );
      await tester.ensureVisible(find.text('Generate summary'));
      await h.settle(300);
      await h.tapText('Generate summary', settleMs: 1200);
      final phoneRow = find.textContaining('· on this phone');
      await tester.ensureVisible(phoneRow.first);
      await h.settle(300);
      await h.tap(phoneRow.first, settleMs: 600);
      await h.tap(find.byKey(const ValueKey('summarize-phone')), settleMs: 1200);

      expect(find.text('Switch to Both?'), findsOneWidget);
      expect(rough.calls, isEmpty, reason: 'nothing runs before the answer');
      await h.tapText('Switch to Both', settleMs: 900);
      expect(h.container.read(aiPlaceProvider), AiPlace.both);
      expect(rough.calls, ['start:r-nosummary']);
    } finally {
      await ScreenHarness.finish(tester);
    }
  });
}
