Read ~/.claude/CODING_STANDARDS.md first; this file adds what is specific to holo.

# holo coding standards

holo is a Flutter app (Dart, Riverpod 2.6, drift). These rules come from the 1.1.7 refactor (REFACTOR_PLAN.md R1–R11) and efficiency pass (EFFICIENCY_PLAN.md E1–E14); most of that work undid one of the mistakes below. The section numbers stay as they were in the old CODING_BEST_PRACTICES.md, so `§N` in code comments still points here.

**Briefs:** every brief to a subagent that writes code says "Follow both CODING_STANDARDS.md files" and names the sections.
**Keep it current:** a holo-only lesson goes here; when it touches them, also update CLAUDE.md, NOTES.md, assets/text/README.md and FOR_DESIGN_AGENT.md.

---

## 1. Where code goes

- **Layout:** `lib/core/` holds shared building blocks (api, audio, config, database, services, theme, utils, widgets). `lib/features/<feature>/` uses `providers/`, `screens/`, `services/` and `widgets/` (plus `models/` or `view_models/` where needed).
- **`core/` never imports `features/`;** `test/architecture_layering_test.dart` enforces it and the no-cycles rule. Passing a feature in: an interface and a provider with a safe default in the needing feature, overridden in `main.dart` by an adapter in the other feature (`AiModelPicks` / `aiPlaceSettingsOverrides`, 1.1.8); a small shared class moves to `core/` (`RecordingHost`).
- **Logic classes outside widgets, as examples:** `RecordingActions` (transcription/screens/recording_actions.dart); `HomeSelection` and `_HomeActions`; `AddClipController` (voices/services/add_clip_controller.dart); `TaggingAction`; `DurationRepair`. They take db, repository, `AudioTools`, an `invalidate` function in their constructor.
- **No `ChangeNotifier` with business logic inside a widgets file.** add_clip_flow.dart held a 650-line one; it became `AddClipController`.
- **Splits the refactor made:** toast_host → queue, placement, card, painters; backup_service → writer, saver, settings transfer, restorer.
- **`part` files** only to keep private widgets private (rich_select, add_clip_bodies), or a class's private members when the class itself is split: a mixin `on` its base class names what it uses from the class (home_actions.dart, local_models_download.dart). An `extension` can't stand in on a StateNotifier: it may not set the protected `state`.
- **Known oversized screens:** transcript_viewer_screen (1,273 lines), home_screen (1,115).
- **Editable files, where (user decision, 2026-11-21):** `assets/config/` holds what the app runs on: `models.json` (models, descriptions, prices), `providers.json` (provider facts and limits), `app.json` (links, emails, tuning numbers) and `prompts/` (one Markdown file per AI prompt, `{{token}}` placeholders). `assets/text/` holds words people read: `help_en.json` (How to use holo) and `app_en.arb` (on-screen wording in ARB format). Each folder has a README.md.
  - **On-screen wording:** until gen_l10n is set up, `AppText` in core/config/app_text.dart reads app_en.arb at startup: add the key with its placeholders and fallback to `appTextMessages` and a getter to `AppText`; `test/app_text_content_test.dart` checks the file.
  - **Prompts:** every text sent to a model is a `PromptText` in `Prompts` (core/config/prompt_texts.dart) with its file in `assets/config/prompts/<folder>/`, the `{{tokens}}` it takes and a short fallback. Build a request with `.text` or `.fill({...})`. A new folder needs its own line in pubspec.yaml; `test/prompt_texts_content_test.dart` checks files, tokens and folders, and `test/prompt_texts_golden_test.dart` pins the wording.
  - **A text read at startup can't be a `const`.** When a moved value was a const default (`const SettingsState({this.summaryPrompt = defaultSummaryPrompt})`), keep the constructor const with a private nullable field and a getter that falls back to the loaded value (`String get summaryPrompt => _summaryPrompt ?? defaultSummaryPrompt`), instead of removing `const` from every caller.
- **Pure logic apart, example:** rough notes (P5, 2026-11-22): the method in `local_ai/services/rough_notes.dart`, the job in `transcription/services/rough_notes_manager.dart`, so the Summary tab imports both without a new cycle.
- **Re-export a moved type** with `export '...' show X;`.

## 2. AI providers: one place per fact

Before the refactor, adding Deepgram touched 19 files.

- **Text** (chat, summary, tags): implement `TextModelClient` (core/api/text_model_client.dart) as an adapter in `core/api/providers/<name>_text.dart`, and register it in `ProviderRegistry.text`.
- **Speech:** implement `TranscriptionClient` and add a `speech()` arm in `ProviderRegistry`. The provider's speech facts (max chunk seconds, requests at once, upload size, voice strategy, max voice people, reference lengths, progress ease pace) go in its `speech` entry in `assets/config/providers.json`, read as `SpeechTraits` (`speechFactsOf`, `ProviderRegistry.speechTraits`). The client's `maxChunkSeconds`, `maxConcurrentRequests` and `maxUploadBytes` return those; never write the number in the client.
- **Provider facts:** names, key help, key-page links, key shapes and the rejection message, API addresses, paths, versions, regions, timeouts, rate-limit waits, the chat retry, key-check settings and voice clip limits live in `assets/config/providers.json` (how to edit: `assets/config/README.md`; parsed by `core/config/provider_facts.dart`, which also says in `apiNeeds` which API parts each provider must have). `ApiProvider` and `ApiConfig` keep their names as getters over it. What stays on the `ApiProvider` enum is what code needs as consts: the id, speech/text, icon, default models and key storage (and `ApiConfig.defaultBedrockRegion`, for `const SettingsState()`). A key check is one `_KeyCheck` entry in `KeyVerifier._checks`; its request shape stays there, its address comes from the file. Links, emails and tuning numbers (output caps, recording formats, storage thresholds, jobs at once, retries, keep times, voice matching) are in `assets/config/app.json` (`core/config/app_tuning.dart`).
- **HTTP:** use `AiHttp.dio`, `withRetry` / `RetryPolicy` and `readErrorBody` from core/api/ai_http.dart.
- **Errors:** throw `AiProviderException` (or `MissingKeyException`, `ModelNotAvailableException`). Users see errors only through `describeAiError` (ai_errors.dart).
- **A provider can offer both speech and text** (Meta: Muse Voice Transcribe and Muse Ember, 2026-11-21). `ProviderRegistry.text` refuses any listed speech model id, so a speech id is never sent as a chat request just because its provider now has text.
- **A provider without a key** (`ApiProvider.local`, the phone, 1.1.8) has `needsKey: false`. Ask `provider.needsKey`, never `provider == ApiProvider.local`: it keeps it out of `keyed`, `speechProviders` and `textProviders` (onboarding, Settings › API keys, the key banners), `ProviderKeys.forModel` gives it `''`, and the key checks and key health skip it. A new enum value gets a clear `ModelNotAvailableException` in each arm until the client exists.
- **No silent fallback:** an unknown or unsupported model throws `ModelNotAvailableException`. "Deepgram chat goes to OpenAI" hid real bugs.
- **`switch (provider)`** only in the registry, the traits and the `ApiProvider` enum.
- **Keys:** pass them as `ProviderKeys` (`keys:`), the only way. Read them with `loadProviderKeys()` / `loadApiKeysSecure()`, which do one `secureStorage.readAll()`; custom-model keys load with it.
- **Model lists and prices:** live in `assets/config/models.json` (how to edit: `assets/config/README.md`): every model with its name, description, creature, notice and price (`price`, `cache`, `priceChanges`, `perMinute`), the fallback, retired and unlisted models, `replacements` and `replacementPrefixes` for stale ids, the custom-model creature rules and the cost-estimate token counts. Add, re-price or retire a model there, not in Dart; `constants.dart` and `pricing.dart` only read it (`model_catalog.dart` parses it; main() and `test/flutter_test_config.dart` load it). The ids the code names (`AppConstants.geminiFlash`, the defaults, `ApiProvider` defaults) stay Dart consts because const contexts need them; `test/model_catalog_content_test.dart` fails if one leaves the file, or on any bad entry. Check prices against each provider's official page before changing them (see CLAUDE.md). A removed or renamed id moves to `retiredModels` with a `replacements` entry. After a wanted change, refresh `test/fixtures/model_catalog_golden.json` (`UPDATE_GOLDENS=1 flutter test test/model_catalog_golden_test.dart`) and check its diff.
- **Renaming a model id:** `validModel()` fixes an invalid stored id in memory only. A rename or removal needs `AppConstants.replacementModelId` plus the old id in models.json `retiredModels` (still priced and named for old usage rows).
- **Stream decoding:** never `utf8.decode(chunk)` per network chunk; a multi-byte character split across chunks garbles. Decode the stream (`utf8.decoder`).
- **Never route an unknown model id:** `ChatService.providerOf` returns null and the send throws `ModelNotAvailableException`; no fallback to OpenAI.

## 3. Money and usage

- Every AI cost row is written through `UsageLogger` (core/services/usage_logger.dart). Never build a `UsageLogsCompanion` by hand.
- Prices are computed only in `ApiPricing` (pricing.dart), including the prompt-cache write and read rates. The E10 cache-read rates are 2.5%, 5% or 10% depending on the model, not "10% everywhere".
- **Only chat caches (user decision, 2026-11-21).** A one-off request (summary and its language repair, tags, gists, the Ask-across-recordings pick step, the speaker linker, the model check) sets `TextRequest.oneOff` (`ChatService.sendMessage` and `checkModel` do it). Claude caches only what `TextRequest.cache` marks (chat with "Save on follow-up questions"); OpenAI's own cache is switched off per request by providers.json `noCacheFields`, only for models.json `"automatic": true` models (older OpenAI models answer 400 to the field). OpenAI-compatible servers get no extra fields.
- **Cache tokens:** any OpenAI-shaped reply (OpenAI, OpenRouter, a custom server) can report `cached_tokens`; a model without cache rates in models.json prices them at its input rate. Gemini's `cachedContentTokenCount` (implicit caching) is inside `promptTokenCount`, so `GeminiClient.usageOf` subtracts it from the input. Automatic caches (OpenAI, `"automatic": true`) bill writes at 1.25× input.

## 4. State (Riverpod 2.6)

- **Per-recording data is `autoDispose`** (E7).
- **Long work:** `ref.keepAlive()` in a `_whileBusy` wrapper, closed in `finally`. A `_disposed` flag set in `onDispose` stops state writes after the provider is freed. Never call `keepAlive()` when `_disposed` is true (NOTES.md: the E7 trap).
- **`invalidate` re-runs `build` on the SAME notifier instance**, and `onDispose` runs at once. This was the chat hang: `AnswerStreamer.dispose()` now ends `collect` like a Stop.
- **Watch one field** with `ref.watch(p.select(...))` (E5). `TranscriptionStatus` and other state classes used in `select`/`==` implement `==`/`hashCode` (E2).
- **Small providers for counts** (E6: `TranscriptBrief`, `libraryCountsProvider`).
- **Streamed text** is buffered in `AnswerStreamer` (E5 part 3).
- **Riverpod reads:** never `ref.read(provider).valueOrNull` on a provider nothing watches; it is still loading and returns null. Await `.future`, read the DB, or `ref.watch` in build.
- **Never `keepAlive()` on a disposed notifier:** closing that link disposes whichever element is live for the provider now.

## 5. Database (drift)

- **Queries live in extension files** `core/database/<area>_queries.dart`, and migrations in `app_database_migrations.dart`. Don't put new queries in `app_database.dart`.
- **N+1 examples:** E3 tags; E4 search went from 124 selects to 5.
- **Columns and limits:** lists and counts don't load full transcript text (E6); `getRecentRecordings(5)` (E14). Progress is kept in memory (E1).
- **Schema changes:** bump `schemaVersion`; add a `from < N` step; extend `test/app_database_migration_test.dart`.
- **SQLite's `TRIM(x)` takes off spaces only.** For "has words", pass the whitespace set (`TRIM(x, ?)` with `LibraryQueries._whitespace`, or `' ' || char(9, 10, 13)`), or a transcript of line breaks counts as text.
- **User data:** Transcribe again keeps the chat and marks the old part.
- **Where data came from:** Transcribe only (2026-11-22) keeps the old summary on the new transcript; `summaryAt < createdAt` looked like a free check, but a backup restore gives the transcript a new `createdAt` while `summaryAt` keeps its date. It's `transcripts.summaryTranscriptId` (null: this transcript, like a chat row's null transcript id), cleared by every new summary. A column stored inside drift row JSON (`held_transcripts`) is nullable: `fromJson` of a missing non-null key throws.
- **Held rows:** Transcribe again (2026-11-22) keeps the old transcript, segments, auto tags and chat pins as one JSON row in `held_transcripts` (drift's own `toJson`, so new columns come along) until the new transcript's save deletes it in the same transaction; a failed, stopped or killed run restores it with the same ids (citations hold). A flag would need ~20 transcript, segment and tag readers to filter it, and `getTranscriptForRecording` (`getSingleOrNull`) throws on a second row. A held row made by this process is skipped at startup (`AppDatabase.heldThisRun`), so the launch restore can't race a run that just began.
- **Column added after a QA build shipped:** add it under `if (from >= N-1 && from < N)`, because the older `from < N-1` createTable already includes it.
- **Segment order:** segments sort by orderIndex only; an insert at orderIndex+1 ties with the next row. Rebuild the order in one transaction.
- **SQL vs Dart text:** SQL TRIM() strips only spaces and LENGTH() counts code points; Dart trim strips all whitespace and .length counts UTF-16 units.
- **Extension methods resolve only where imported:** callers that get the db from `databaseProvider` still need `import app_database.dart`.
- **Voice clips:** `VoiceClipStore.adopt` MOVES the source file; `nameTaken` is sync and reads the last people list loaded plus the repo's own writes.
- **Backups:** v5 detection checks backup_manifest.json first (a v5 backup also carries voices.json); voices.json is the truth for voice rows. archive 4.0.9 `decodeStream` never throws on junk or truncated zips (empty archive). Zip I/O runs in the backup isolate (`BackupZipWriter`/`BackupZipReader`).
- Before replacing a drift/SQLite file (restore), close the connection and delete its -wal and -shm files, or the old data comes back.

## 6. Side effects behind seams

- **FFmpeg, ffprobe and audio length reads:** go through `AudioTools.instance` (core/audio/audio_tools.dart), or `audioToolsProvider` in widgets. Never call `FFmpegKit`, `FFprobeKit` or a just_audio `AudioPlayer` for a length read directly. Playback may use just_audio.
- **Clock:** `clockProvider`, `ApiPricing.now`, never `DateTime.now()` inside logic.
- **Settings:** read once (E13). New settings go in `SettingsState` with a `PrefKeys` entry and are included in `SettingsTransfer`. Per-phone exceptions (1.1.8), kept out of `SettingsTransfer` like keys: local AI settings, the GPU check, the model download and paused lists, the mobile-data switch, per-recording phone notes and speech models, and `ai_place` (a restore runs `alignPicksToAiPlace` instead).
- **Platform channels:** a small Dart service in `core/services/` (like `AppRestart` and `DocumentPicker`), so widgets never call `MethodChannel` directly.
- **Work that must outlive the screen needs two things on Android:** a `BackgroundWorkKeeper` job (the foreground service keeps the process) and MainActivity's keep-alive (`RecordingHost`; without it Back at the root or a swipe from Recents destroys the Flutter engine and the work in it). Every keeper job gets the keep-alive automatically (1.1.8 QA Bugs 1/2, 2026-11-22); long work that bypasses the keeper must call `RecordingHost.hold`.
- **Statics:** the allowed seam default is like `AudioTools.instance`. 68 statics existed before the refactor; don't add to them.
- **Isolates:** `Isolate.run(() => f(a, b))` inside a method captures the method's whole closure (a Timer made it unsendable); call it from a top-level function. appTuning isn't loaded in a spawned isolate; pass every value in.
- **Dates:** never `subtract/add(Duration(days: n))` for calendar days (DST); use `DateTime(y, m, d ± n)`. Run date tests with a DST TZ too.

## 7. Speed and battery

- **Off the UI thread:** `Isolate.run` for one-off work (E11 backup zip, E12 voice-name alignment).
- **Examples:** E9's mic-level timer and the 1 s progress cards run only while listened to; E8 `GeminiClient.holdUpload` uploads once.
- **Lists:** `ListView.builder` / `SliverList.builder`. Painters sit in a `RepaintBoundary`.
- **Unused packages** were cleared in E14.

## 8. Tests

- **Prove a fix fails on the old code:** `git stash push -- <file>`, run, `git stash pop`.
- **Screen-harness tests and the database:** don't await DB writes inside `tester.runAsync` while a screen watches that table (the test can hang). Start the write, `h.settle()`, then await it; delete seeded rows in `seedExtra`.
- **Pins:** provider requests in `test/text_golden_requests_test.dart` and its `.golden.json`; FFmpeg arguments in `test/r8_ffmpeg_commands_test.dart`.
- **Shared kit in `test/support/`:** `FakeHttp` (fake_http.dart); `useAudioTools(FakeAudioTools / HostAudioTools)` (audio_tools_fakes.dart); `mockStorage` and `mockAppDirs` (platform_mocks.dart); `memoryDb` and the app harness (app_harness.dart); seed helpers (seed.dart).
- **Live tests** (`test/live/`, tag `live`) call real APIs only with `--dart-define=HOLO_LIVE=1`, and call the app's own code (e.g. `buildSpeechPipeline`). The old voice test was a copy and drifted.
- **Screens:** `TZ=UTC4 flutter test --no-pub --tags screens --dart-define=HOLO_SCREENS=1 --dart-define=HOLO_SHOTS_DIR=<dir>`. New UI gets a shot in light and midnight, and a widget test at text scale 2.0, at 320 dp and right-to-left.
- **Before every commit:** `flutter analyze` is clean, and `flutter test --no-pub --exclude-tags live` passes.
- **Compare records holding lists through a map.** A record's `==` compares a `List` or `Set` field by identity, so `expect(recordA, recordB)` fails on equal contents; the matcher compares a `Map`'s values deeply (test/transcribe_again_keeps_old_test.dart `snapshot`).
- **Record typedefs grow by getters.** Adding a field to a record like `TextReply` means touching every literal of it; put derived values in an extension getter (`promptTokens`).
- **Tests that pick a model row tap one with a key.** A keyless row only nudges, so a test can pass by coincidence (s3_summarize_tray_rows did).
- **Width in widget tests: set `tester.view.physicalSize` and `devicePixelRatio`** (reset with `addTearDown(tester.view.reset)`). `tester.binding.setSurfaceSize` alone left a Settings page laying out about 190 dp wide, so a "420 dp" test was really a narrow one.
- **A `ProviderContainer` test with `memoryDb`: close the db (`tester.runAsync(db.close)`) before `container.dispose()`.** The other order hung the test.
- **Phone AI in tests:** overriding `phoneAiSupportProvider` covers widgets only. The `/settings/phone` redirect and the saved phone picks in settings_provider ask `PhoneAiSupport.instance`: swap it (`PhoneAiSupport(isAndroid: () => true, abi: () => Abi.androidArm64, androidSdk: () async => 34)`) and restore it in tearDown.
- **ffmpeg and just_audio can't run in `flutter test`:** there is no plugin, so they hang or throw. Use `useAudioTools(HostAudioTools())` / `FakeAudioTools`; mock just_audio ready events in harness renders.
- **`KeyHealth.resetForTest` is folded into `mockStorage`.** `mockStorage()`'s default keys map is const: a test that writes secure storage needs `mockStorage(keys: {})`.
- **One `FakeHttp` per test FILE (setUpAll), never per test:** API clients cache their HttpClient (and Dio per base URL + key) under the first `HttpOverrides.global`. `TestWidgetsFlutterBinding` blocks real HTTP unless `HttpOverrides.global = null`.
- **Hangs:** `tester.runAsync` awaiting a fake-clock future (settingsProvider.future, prefs) deadlocks; `await sub.cancel()` on a broadcast subscription in testWidgets hangs later awaits; a drift delete in runAsync with a live watch() hangs. testWidgets ignores `--timeout`. A plain `test()` after ScreenHarness widget tests can hang: put plain tests first.
- **Harness quirks:** `ScreenHarness.pump` defaults to reducedMotion TRUE; `c3App(reduceMotion:)` sits under the Navigator, so menus need disableAnimations in `MaterialApp.builder`. VisibilityDetector leaves a 500 ms timer (set `updateInterval = Duration.zero`). flutter_test disables shadows. ProviderScope `overrideWith` doesn't swap on a re-pump (pump a SizedBox first).
- **Finders:** `find.text` also matches EditableText; `find.bySemanticsLabel` still finds a label hidden by ExcludeSemantics; an overlay Semantics without `container: true` merges into its parent.
- **A `tester.tap` "would not hit test" warning is a bug, not noise.** It caught the spread toast cards: a widget moved by `Transform.translate` is only tappable where it is drawn if the Transform is its outermost render object; an `IgnorePointer` (or any box) around the Transform checks its resting box first, so taps fell through (toast_card.dart, 1.1.8).
- **A job's future completes BEFORE its `finally`:** tests that check clean-up right after must wait.
- **The cached live voice run never uploads;** upload proofs need `--dart-define=HOLO_LIVE_FRESH=1`.

## 9. What the user sees

- **Apostrophes:** curly (’), like the existing strings.
- **New wording** goes to the user first (CLAUDE.md, and memory "User changes override design").
- **Help wording lives in `assets/text/help_en.json`** (pages in order, each with an `id`, a `title` and `tips`; how-to in `assets/text/README.md`). The demos stay in code (`lib/features/tutorial/demos/`), picked by the page `id` in `helpDemos`; icon and trick names map to `HoloIcons` and `HelpTrick` in `help_pages.dart`. `test/help_content_test.dart` fails on an unknown id, icon, trick or placeholder, an empty title or text, or a straight quote; at runtime a bad name only falls back. The demos' screen-reader descriptions (`semantics`) stay in each demo, since they describe its animation.
- **In the same change:** Help (wording in help_en.json, demos in `lib/features/tutorial/demos/`), the landing page copy and shots (holo-landing; never push without the user's OK), the privacy copy if data handling changed, and a note in FOR_DESIGN_AGENT.md.
- **Keep what the app promises, holo examples** (user rule, 2026-11-22): "picks up to 5 to read in full" and "This makes a new transcript" must hold; when they can't, say so where promised ("Read 2 of 12 recordings · 3 more picked were too long for …"). The old "replaces the transcript and summary" promised what Auto-summarize off stopped.
- **A Help tip can show a still picture** under its text: `"picture": "<name>"` in help_en.json, mapped to a widget in `lib/features/tutorial/help_pictures.dart` (the same way page ids map to demos). The content test fails on an unknown name, and the README lists the allowed ones. Pictures use theme colours, don't scale with text size (like the demos), and carry a screen-reader label.
- **Dialogs: closing isn't always Cancel.** `showConfirmDialog` treats a scrim tap or Back as Cancel. When Cancel is an answer of its own (D3: "Keep separate" after a voice save differs from closing "Same person?"), use `showConfirmDialogAnswer`, which returns null for "closed without answering".
- **Escape in a tray only works with focus inside it.** A tray step that must close or go back on Escape gives its main button `autofocus` (D3's "Why Gemini Flash?" Back). Without focus inside the tray, the key never reaches it.
- **Reduced motion never means `Duration.zero` on `AnimatedSize`.** A zero duration throws "RenderAnimatedSize was mutated in its own performLayout" when the size changes during layout (a toast while a tray resizes). Use 1 ms, as morphing_tray.dart and toast_card.dart do.
- **Help pages fit a small phone.** Each page's first tip must stay above the footer on a 384 × 823 phone (`s6_help_demos_test`). Keep first tips short and move extra detail to a later tip. After a wording change, update the golden with `UPDATE_GOLDENS=1 flutter test --no-pub test/help_golden_test.dart` and run the Help tests listed in assets/text/README.md.
- **Gesture arena and SelectableText:** a hold inside a scrollable must WIN the arena (custom recognizers like RichSelect `_HoldClaimRecognizer`, HoldForPrice `_HoldRecognizer`); a raw Listener lets the scroll take a drifting finger. Tapping a transcript line focuses its read-only SelectableText, so a Back handler must unfocus first only for a non-readOnly field.
- **`_dependents.isEmpty` assertions:** never dispose a `TextEditingController` in the same method that awaited `showDialog`/`showModalBottomSheet`; the keyboard-dismiss animation outlives the dialog. Put dialogs with TextFields in their own StatefulWidget. Also create AnimationControllers in initState, never as a lazy `late final` first touched in dispose.
- **SpringCurve stiffness:** the curve is normalised onto [0,1], so stiffness sets how much of the duration is used, not the speed (stiffness 180 hit 99% at t ≈ 0.38, so 380 ms looked like 145 ms). Keep t99 ≈ 0.8–0.9 (`spring` 30/0.9, `springSoft` 16/0.6); `test/motion_test.dart` asserts `t99 > 0.75`. Every `Animated*` widget gets an explicit `curve:` (the default is linear); the finder script is in plans/REFERENCE.md › Motion System.
- **Scroll layout:** never lay out a scroll view's box at a taller probe height and then at its real height; the clamped offset sticks. `Scrollable.ensureVisible` scrolls EVERY ancestor (use `position.ensureVisible` for one list).
- **Sizing:** `Container(alignment:)` with a bounded width grows to that width (use Row mainAxisSize.min). A bare Text in a pill Container with minHeight paints at the top. HoloTextButton can't take a Flexible label in an unbounded Row; use FittedBox(scaleDown).
- **Unkeyed children re-sorted** by z-order get remounted and flicker; key them. A wrapper that comes and goes with a flag rebuilds its subtree and resets scroll positions; keep it and null its callbacks.
- **Rendering on Impeller:** stacked BackdropFilter bands tear text; FlutterFragCoord is top-down but the backdrop texture bottom-up. A PopupRoute needs a transparent Material ancestor.
- **just_audio's `play()` completes only when playback PAUSES:** never await `seekTo(..., play: true)` before starting a timer.
- **A TextEditingController notifies on selection changes too:** compare the text before clearing a field note.
- **Toasts:** a toast without an action closes on any tap, so error toasts carry an action. `Duration.zero` under reduced motion asserts on toast and AnimatedSize; use 1 ms or leave it out.
- **Recorder pop:** recording_screen's `_leave` pops the TOP route, so a sheet opened after Stop waits for the recorder's dispose.
- Exceptions thrown inside async stream callbacks are swallowed (the flat-waveform bug): catch and report them there. A list from `List.filled` is fixed-length; pass `growable: true` if it will grow.
- Toasts deduplicated by their text, or closed by any tap, hide repeated failures: key them by event, not text.

## 10. Commits and parallel agents

- **Testing the index alone:** after `git checkout-index -a --prefix=<scratch>/`, copy in `.dart_tool/package_config.json` and `package_graph.json`.
- **Uncompilable main, example:** D3 Help, 2026-11-21.
- **Split wide (user rule, 2026-11-21):** e.g. on-screen wording went in waves, one agent per feature folder.
- **Work in parallel with the design agent.** When a task waits on designs (FOR_DESIGN_AGENT.md, "Live loop"), split it at once. Build the design-free parts now: logic in a service with tests, data, wording files, refactors. Keep today's behaviour and UI until the new screens land; then only the UI is left. Examples: `WhoPick.overLimitTap` and `renameOfferAfterVoiceSave` (D3), built before their screens.
- **Notes stay out of git:** NOTES.md, RESUME.md, SCRATCHPAD.md, TODOS.md and the plans are in `.git/info/exclude`.
- **Never leave a half-made edit pointing at uncommitted code** in the shared tree: it breaks every agent's compile. Park it (`git diff > patch`, checkout) until the other commit lands.
- **Patched pub cache files:** record_linux 0.7.2 (`hasPermission({bool request = true})`, a `startStream` stub, `import 'dart:typed_data'`) and file_picker 8.3.7 (`compileSdk 36` in android/build.gradle) are patched by hand in the pub cache. Clearing the cache or upgrading them loses the patches; re-apply before building.
- **Formatting:** files use different widths and the 3.12 tall style; never `dart format` existing files (transcript_viewer_screen.dart, lib/bench/*). Format only brand-new files.

## 11. Naming, comments, errors, security and design

Added 2026-11-21 from three articles, checked against this codebase: ByteByteGo's "10 Good Coding Principles to Improve Code Quality", "10 Coding Practices That Make Projects Easier to Maintain" (Coding Mentor, Medium) and "10 Best Practices for Writing Clean and Maintainable Code" (Mattias Törnqvist, Medium). The general rules are in the global file §12; holo's parts:

- **Style:** Effective Dart, enforced by `flutter_lints` (analysis_options.yaml); `flutter analyze` stays clean.
- **Name examples:** `WhoPick` for "Any known speakers?", `renameOfferAfterVoiceSave`, `canAskPeople`; named values `kVoiceGapSameMs`, `LeadInMapper.minSpeakerConfidence`.
- **DRY, example (2026-11-21):** the speech chunk lengths were in `provider_registry.dart` and again in four clients, and the 2 GB storage threshold was in two files.
- **Tie-breaks:** Dart's `List.sort` isn't stable. P2b, 2026-11-22: `relabel` and `firstAppearanceIds` in local_pipeline.dart sort turns by start, then speaker id; without it a voice could land on the wrong speaker when two turns start together.
- **An animation's end is its status, not its value.** An `AnimationController` reaches its end value one frame before it reports `completed`/`dismissed` (the simulation hits the end at t == duration; it's done only at t > duration). Code that stops and restarts a controller decides "finished" with `isDismissed`/`isCompleted`, never `value <= 0`. QA 1.1.8 bug 3: `ToastCard._syncTimer` wouldn't restart a toast timer at 0, so a toast paused in that one frame stayed on screen, Undo and all, for 16 minutes (test/toast_timer_end_test.dart; fake-time pumps of the exact duration land on that frame).
- **Comments point to** a design note like D3.1, a NOTES.md entry, or a provider's doc. Fail-loud examples: a missing transcript the caller just created, an unknown id from our own code; quiet `if (!mounted) return` is fine.
- **Errors:** what the user sees goes through `describeAiError`; a bad editable file never stops holo starting. Cleared 2026-11-21 (61 sites given a reason, narrowed or logged). `test/no_silent_catch_test.dart` fails the suite on any new empty catch, empty `catchError`/`onError` or `=> null` handler without a reason comment. Dart's `empty_catches` lint misses `catch (_) {}`, so the test is the guard.
- **SOLID in holo:** Liskov: `FakeAudioTools` matches `HostAudioTools`; interface segregation: `TextModelClient` apart from `TranscriptionClient`.
- **Composition:** a service gets a repository, a clock, `AudioTools`. `extends` is for framework bases (`ChangeNotifier`, `StatelessWidget`, `Notifier`) and test fakes of an interface.
- **Abstraction examples:** a plain function for a decision (`renameOfferAfterVoiceSave`), a small class for state (`WhoPick`).
- **Quality gate:** no CI runs it for holo.
- **Security:** `.env` and `.env.testers` are never committed, bundled or printed. Nothing secret goes under `assets/`. Transcripts and audio are the user's private data: don't log their contents.

---

## Checklist before committing holo code

(After the global checklist.)

1. No `ChangeNotifier` with logic in a widgets file.
2. `test/architecture_layering_test.dart` passes.
3. Provider facts are in `ProviderRegistry`, traits, `ApiProvider` or providers.json; HTTP goes through `AiHttp`, errors through `describeAiError`.
4. Costs go through `UsageLogger` and `ApiPricing`.
5. Per-recording providers are `autoDispose`; `keepAlive` only while busy; `select` for single fields.
6. Queries sit in a `*_queries.dart` extension; a schema change extends the migration test.
7. FFmpeg and audio lengths go through `AudioTools`; secure storage is read with one `readAll`; channels sit behind a `core/services/` service.
8. Heavy work runs in `Isolate.run`.
9. `flutter analyze` clean; `flutter test --no-pub --exclude-tags live` green; shots compared.
10. Help (help_en.json and demos), landing, privacy and FOR_DESIGN_AGENT.md are updated with the user-visible change.
11. §11 holds: no new silent catch (`no_silent_catch_test`), no log of transcripts or audio.
