// fix-tagging (2026-11-11): "Let AI suggest new tags" defaults on, the switch
// picks the default tag prompt (a custom prompt overrides both), Retag
// reports what changed and never wipes tags when nothing new comes back,
// the strict-mode empty-list toast links to Settings › Tags, and Enter in
// the Add tag field keeps the keyboard up.
import 'dart:async';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/settings/providers/retag_provider.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/transcription/services/tag_service.dart';
import 'package:holo/features/transcription/widgets/tag_chips.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _theme = AppTheme.fromMode(HoloThemeId.pastel);

class _FakeChat extends ChatService {
  _FakeChat(this.reply);
  final String reply;
  String? prompt;

  @override
  Future<ChatReply> sendMessage(
    String message,
    String transcriptContext,
    List<Map<String, String>> history, {
    required String model,
    ProviderKeys? keys,
    String? openaiKey,
    String? bedrockApiKey,
    String? bedrockRegion,
    String? summary,
    bool citations = false,
  }) async {
    prompt = message;
    return (text: reply, inputTokens: 1, outputTokens: 1, billedModel: model);
  }
}

/// Returns [reply] and records the prompt each call was given.
class _FakeTagService extends TagService {
  _FakeTagService(this.reply);
  final List<String> reply;
  final prompts = <String?>[];

  @override
  Future<TagSuggestion> suggestTags(
    String transcriptText, {
    required String model,
    ProviderKeys? keys,
    String? openaiKey,
    String? bedrockApiKey,
    String? bedrockRegion,
    List<String>? allowedTags,
    String? customPrompt,
    bool allowAiSuggestedTags = false,
    String? summary,
  }) async {
    prompts.add(customPrompt);
    return TagSuggestion(tags: reply, inputTokens: 1, outputTokens: 1, billedModel: model);
  }
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  group('"Let AI suggest new tags" default', () {
    test('a new install starts with the switch on', () async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect((await c.read(settingsProvider.future)).allowAiSuggestedTags, isTrue);
      expect(const SettingsState().allowAiSuggestedTags, isTrue);
    });

    test('a user who turned it off keeps it off', () async {
      SharedPreferences.setMockInitialValues({'allow_ai_suggested_tags': false});
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect((await c.read(settingsProvider.future)).allowAiSuggestedTags, isFalse);
    });

    test('toggling from the default stores an explicit off', () async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      await c.read(settingsProvider.future);
      await c.read(settingsProvider.notifier).toggleAllowAiSuggestedTags();
      expect((await SharedPreferences.getInstance()).getBool('allow_ai_suggested_tags'), isFalse);
    });
  });

  group('the tagging prompt follows the switch', () {
    test('a stored default follows the switch, both ways', () {
      for (final stored in ['', SettingsState.defaultTagPrompt, SettingsState.defaultTagPromptWithSuggestions]) {
        expect(SettingsState(tagPrompt: stored, allowAiSuggestedTags: true).effectiveTagPrompt,
            SettingsState.defaultTagPromptWithSuggestions);
        expect(SettingsState(tagPrompt: stored, allowAiSuggestedTags: false).effectiveTagPrompt,
            SettingsState.defaultTagPrompt);
      }
    });

    test('a custom prompt overrides both defaults and is never replaced', () {
      const mine = 'My own tags for {{transcript}}';
      expect(const SettingsState(tagPrompt: mine, allowAiSuggestedTags: true).effectiveTagPrompt, mine);
      expect(const SettingsState(tagPrompt: mine, allowAiSuggestedTags: false).effectiveTagPrompt, mine);
    });

    test('install with the strict default saved, switch on: the AI is told it may suggest new tags', () async {
      SharedPreferences.setMockInitialValues({'configured_tags': ['work']});
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final s = await c.read(settingsProvider.future);
      // loadSettings saves the strict default for exports (the QA bug).
      expect((await SharedPreferences.getInstance()).getString('tag_prompt'), SettingsState.defaultTagPrompt);
      final chat = _FakeChat('["work", "budget"]');
      final r = await TagService(chatService: chat).generateTags('words',
          model: 'm',
          allowedTags: s.configuredTags,
          customPrompt: s.effectiveTagPrompt,
          allowAiSuggestedTags: s.allowAiSuggestedTags);
      expect(chat.prompt, contains('Prefer tags from this list: [work], but you may also suggest'));
      expect(r.tags, ['work', 'budget']);
    });

    test('switch off: strict prompt and only allowed tags come back', () async {
      SharedPreferences.setMockInitialValues({
        'configured_tags': ['work'],
        'allow_ai_suggested_tags': false,
      });
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final s = await c.read(settingsProvider.future);
      final chat = _FakeChat('["work", "budget"]');
      final r = await TagService(chatService: chat).generateTags('words',
          model: 'm',
          allowedTags: s.configuredTags,
          customPrompt: s.effectiveTagPrompt,
          allowAiSuggestedTags: s.allowAiSuggestedTags);
      expect(chat.prompt, contains('Return ONLY a JSON array of strings from the provided list'));
      expect(r.tags, ['work']);
    });

    test('no allowed tags, switch on: the AI invents fitting tags', () async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final s = await c.read(settingsProvider.future);
      final chat = _FakeChat('["meeting", "budget", "q3-planning"]');
      final r = await TagService(chatService: chat).generateTags('words',
          model: 'm', customPrompt: s.effectiveTagPrompt, allowAiSuggestedTags: s.allowAiSuggestedTags);
      expect(chat.prompt, contains('generate 0-5 short tags'));
      expect(r.tags, ['meeting', 'budget', 'q3-planning']);
    });
  });

  group('applyAutoTags change count and no-wipe', () {
    late AppDatabase db;
    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      await db.insertRecording(RecordingsCompanion.insert(id: 'r', title: 'R', audioFilePath: '/r.m4a'));
    });
    tearDown(() => db.close());

    Future<Map<String, bool>> tags() async =>
        {for (final t in await db.getTagsForRecording('r')) t.tag: t.isAutoGenerated};

    test('the QA case: only an existing manual tag comes back, so nothing changes', () async {
      await db.insertTagsForRecording('r', ['project update', 'payment bug', 'marketing copy', 'product launch']);
      await db.insertTagsForRecording('r', ['qamanual'], isAutoGenerated: false);
      final change = await TagService.applyAutoTags(db, 'r', ['qamanual']);
      expect(change, (added: 0, removed: 0));
      expect(await tags(), {
        'project update': true,
        'payment bug': true,
        'marketing copy': true,
        'product launch': true,
        'qamanual': false,
      });
    });

    test('an empty reply keeps the AI tags', () async {
      await db.insertTagsForRecording('r', ['ai']);
      expect(await TagService.applyAutoTags(db, 'r', const []), (added: 0, removed: 0));
      expect(await tags(), {'ai': true});
    });

    test('clearWhenNone (auto-tag after a new transcript) still clears stale AI tags', () async {
      await db.insertTagsForRecording('r', ['ai']);
      await db.insertTagsForRecording('r', ['mine'], isAutoGenerated: false);
      expect(await TagService.applyAutoTags(db, 'r', const [], clearWhenNone: true), (added: 0, removed: 1));
      expect(await tags(), {'mine': false});
    });

    test('counts only real changes; kept AI tags and manual tags are not counted', () async {
      await db.insertTagsForRecording('r', ['a', 'b', 'c']);
      await db.insertTagsForRecording('r', ['mine'], isAutoGenerated: false);
      final change = await TagService.applyAutoTags(db, 'r', ['a', 'mine', 'd']);
      expect(change, (added: 1, removed: 2));
      expect(await tags(), {'a': true, 'mine': false, 'd': true});
    });
  });

  group('Retag toast text', () {
    test('says what actually changed', () {
      expect(tagRunToast((added: 1, removed: 0), hasTags: true), ('Added 1 tag', 'Your own tags always stay'));
      expect(tagRunToast((added: 3, removed: 2), hasTags: true), ('Added 3 tags, removed 2', 'Your own tags always stay'));
      expect(tagRunToast((added: 0, removed: 1), hasTags: true), ('Removed 1 tag', 'Your own tags always stay'));
      expect(tagRunToast((added: 0, removed: 0), hasTags: true), ('No new tags', 'Your tags didn’t change'));
      expect(tagRunToast((added: 0, removed: 0), hasTags: false), ('No tags suggested', null));
    });
  });

  group('recording page', () {
    late GoRouter router;

    Future<(_FakeTagService, GlassToasts)> pump(WidgetTester tester, AppDatabase db, List<String> reply) async {
      final fake = _FakeTagService(reply);
      final toasts = GlassToasts();
      router = GoRouter(routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => GlassToastsScope(
            controller: toasts,
            child: const Scaffold(body: TagChips(recordingId: 'r1', hasTranscript: true)),
          ),
        ),
        GoRoute(path: '/settings/:page', builder: (_, s) => Text('settings ${s.pathParameters['page']}')),
      ]);
      await tester.pumpWidget(ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db), tagServiceProvider.overrideWithValue(fake)],
        child: MaterialApp.router(theme: _theme, routerConfig: router),
      ));
      await _settle(tester);
      return (fake, toasts);
    }

    Future<AppDatabase> seed(WidgetTester tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await tester.runAsync(() async {
        await db.insertRecording(RecordingsCompanion.insert(id: 'r1', title: 'Launch', audioFilePath: '/r1.m4a'));
        await db.insertTranscript(TranscriptsCompanion.insert(id: 't1', recordingId: 'r1', fullText: 'We launch Friday.'));
      });
      return db;
    }

    Future<void> teardown(WidgetTester tester, AppDatabase db) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      await tester.runAsync(db.close);
    }

    testWidgets('Retag sends the suggestions prompt when the switch is on and the default is saved', (tester) async {
      SharedPreferences.setMockInitialValues({
        'data_use_consent': true,
        'configured_tags': ['work'],
        'tag_prompt': SettingsState.defaultTagPrompt,
      });
      final db = await seed(tester);
      final (fake, _) = await pump(tester, db, const ['work']);
      unawaited(tester.state<TagChipsState>(find.byType(TagChips)).runAutoTag());
      await _settle(tester);
      expect(fake.prompts, [SettingsState.defaultTagPromptWithSuggestions]);
      await teardown(tester, db);
    });

    testWidgets('QA bug: Retag returning only the manual tag keeps the AI tags and says "No new tags"', (tester) async {
      SharedPreferences.setMockInitialValues({
        'data_use_consent': true,
        'configured_tags': ['qamanual'],
        'allow_ai_suggested_tags': false,
      });
      final db = await seed(tester);
      await tester.runAsync(() async {
        await db.insertTagsForRecording('r1', ['project update', 'payment bug', 'marketing copy', 'product launch']);
        await db.insertTagsForRecording('r1', ['qamanual'], isAutoGenerated: false);
      });
      final (_, toasts) = await pump(tester, db, const ['qamanual']);
      unawaited(tester.state<TagChipsState>(find.byType(TagChips)).runAutoTag());
      await _settle(tester);
      final left = await tester.runAsync(() => db.getTagsForRecording('r1'));
      expect(left!.map((t) => t.tag).toSet(),
          {'project update', 'payment bug', 'marketing copy', 'product launch', 'qamanual'});
      expect(toasts.toasts.map((t) => (t.message, t.sub)), [('No new tags', 'Your tags didn’t change')]);
      await teardown(tester, db);
    });

    testWidgets('strict mode with no allowed tags: the toast opens Settings › Tags', (tester) async {
      SharedPreferences.setMockInitialValues({'data_use_consent': true, 'allow_ai_suggested_tags': false});
      final db = await seed(tester);
      final (fake, toasts) = await pump(tester, db, const []);
      unawaited(tester.state<TagChipsState>(find.byType(TagChips)).runAutoTag());
      await _settle(tester);
      expect(fake.prompts, isEmpty);
      final toast = toasts.toasts.single;
      expect((toast.message, toast.sub), noTagsAllowedMessage);
      expect(toast.action?.label, 'Tag settings');
      toast.action!.onPressed();
      await _settle(tester);
      expect(router.state.uri.toString(), HoloRoutes.settingsPage(SettingsPage.tags));
      await teardown(tester, db);
    });

    testWidgets('Add tag: Enter adds the tag and keeps the keyboard up for the next one', (tester) async {
      final db = await seed(tester);
      await pump(tester, db, const []);
      unawaited(tester.state<TagChipsState>(find.byType(TagChips)).showAddTags());
      await _settle(tester);
      final field = find.byType(TextField);
      expect(field, findsOneWidget);
      await tester.showKeyboard(field);
      await tester.enterText(field, 'urgent');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(find.text('Add 1 tag'), findsOneWidget);
      expect(tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus, isTrue);
      await tester.enterText(field, 'client');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(find.text('Add 2 tags'), findsOneWidget);
      await teardown(tester, db);
    });
  });
}
