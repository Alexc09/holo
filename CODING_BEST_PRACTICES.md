# holo coding best practices

These are the rules every change to holo follows, whether written by the main agent or a subagent. They come from the 1.1.7 refactor (REFACTOR_PLAN.md R1–R11) and efficiency pass (EFFICIENCY_PLAN.md E1–E14). Most of that work undid one of the mistakes below, so following them is how we avoid another refactor.

**Before writing code:** read this file. Every brief to a subagent that writes code says "Follow CODING_BEST_PRACTICES.md".
**Before committing:** go through the checklist at the end.
**If a rule doesn't fit:** don't quietly break it. Say why in the commit message and in NOTES.md, or change the rule here.
**Keep it current:** when the user names a new practice or way of working, or a change teaches a lesson (a trap, a better pattern), add it here in the same batch, and update the other dev files it touches (CLAUDE.md, NOTES.md, assets/text/README.md, FOR_DESIGN_AGENT.md).

---

## 1. Where code goes

- **Layout:** `lib/core/` holds shared building blocks (api, audio, config, database, services, theme, utils, widgets). `lib/features/<feature>/` uses `providers/`, `screens/`, `services/` and `widgets/` (plus `models/` or `view_models/` where needed).
- **`core/` never imports `features/`.** No new cycles between features either. `test/architecture_layering_test.dart` enforces both. Its allowed lists are **old debt to pay off, not a pattern to copy**: never add a line to them without a reason in the commit message, and delete a line when you remove the import. When a feature needs another feature that already imports it, pass it in: an interface and a provider with a safe default in the needing feature, overridden in `main.dart` by an adapter in the other feature (`AiModelPicks` / `aiPlaceSettingsOverrides`, 1.1.8); a small shared class moves to `core/` (`RecordingHost`).
- **Widgets only show things and pass on taps.** Database work, AI calls, file and audio work, and pricing go in a service, an actions class or a view model. Examples:
  - `RecordingActions` (transcription/screens/recording_actions.dart);
  - `HomeSelection` and `_HomeActions`;
  - `AddClipController` (voices/services/add_clip_controller.dart);
  - `TaggingAction`;
  - `DurationRepair`.
  These classes take what they need in their constructor (db, repository, AudioTools, an `invalidate` function), so a unit test can drive them without widgets.
- **No `ChangeNotifier` with business logic inside a widgets file.** add_clip_flow.dart held a 650-line one; it became `AddClipController`.
- **One job per file.** A file over about **600 lines**, or a method over about **80 lines**, is a sign it does several jobs: split it before adding more.
  - Split along jobs, as the refactor did: toast_host → queue, placement, card, painters; backup_service → writer, saver, settings transfer, restorer.
  - Use `part` files only to keep private widgets private (rich_select, add_clip_bodies), or a class's private members when the class itself is split: a mixin `on` its base class names what it uses from the class (home_actions.dart, local_models_download.dart). An `extension` can't stand in on a StateNotifier: it may not set the protected `state`.
  - Today's oversized screens (transcript_viewer_screen 1,273, home_screen 1,115) are known debt. When you change one, take your part out into its own file rather than growing it.
- **No variable data in code (user rule, 2026-11-21).** Anything that changes over time and isn't logic lives in a config file under `assets/`, read at startup: model names and ids, descriptions, prices and price changes, model replacements, limits a provider sets, Help wording (`assets/text/help_en.json`). Code holds only the logic and the schema that reads the file. Each file gets a README (how to edit, allowed values), a content test that fails on a bad entry, and a runtime fallback that never crashes. When you find a variable value in code, move it rather than editing it in place.
  - **Where (user decision, 2026-11-21):** `assets/config/` holds what the app runs on: `models.json` (models, descriptions, prices), `providers.json` (provider facts and limits), `app.json` (links, emails, tuning numbers) and `prompts/` (one Markdown file per AI prompt, `{{token}}` placeholders). `assets/text/` holds words people read: `help_en.json` (How to use holo) and `app_en.arb` (on-screen wording in Flutter's ARB format; until gen_l10n is set up, `AppText` in core/config/app_text.dart reads it at startup: add the key with its placeholders and fallback to `appTextMessages` and a getter to `AppText`; `test/app_text_content_test.dart` checks the file). Each folder has a README.md.
  - **Formats:** JSON for structured data, Markdown for long prompts (easy to read and edit), `.arb` for UI wording. Pick the format that's easiest to edit by hand, not one format for everything.
  - **Prompts:** every text sent to a model is a `PromptText` in `Prompts` (core/config/prompt_texts.dart) with its file in `assets/config/prompts/<folder>/`, the `{{tokens}}` it takes and a short fallback. Build a request with `.text` or `.fill({...})` (one pass, every token named), never a new string literal. Joins and section labels ("Transcript:") may stay in Dart. A new folder needs its own line in pubspec.yaml; `test/prompt_texts_content_test.dart` checks files, tokens and folders, and `test/prompt_texts_golden_test.dart` pins the wording.
  - **A text read at startup can't be a `const`.** When a moved value was a const default (`const SettingsState({this.summaryPrompt = defaultSummaryPrompt})`), keep the constructor const with a private nullable field and a getter that falls back to the loaded value (`String get summaryPrompt => _summaryPrompt ?? defaultSummaryPrompt`), instead of removing `const` from every caller.
- **Keep a feature's pure logic free of other features.** When a job needs several features (database, settings, a page's provider) but its method doesn't, put the method in its own feature with core-only imports and the job next to its peers. Rough notes (P5, 2026-11-22): the method in `local_ai/services/rough_notes.dart`, the job in `transcription/services/rough_notes_manager.dart`, so the Summary tab can import both without a new cycle.
- **Keep importers unchanged when moving code.** A moved public type can be re-exported from its old file (`export '...' show X;`) so callers don't change. Prefer a real import for new code.

## 2. AI providers: one place per fact

Before the refactor, adding Deepgram touched 19 files. Now each fact about a provider lives in one place.

- **Text** (chat, summary, tags): implement `TextModelClient` (core/api/text_model_client.dart) as an adapter in `core/api/providers/<name>_text.dart`, and register it in `ProviderRegistry.text`.
- **Speech:** implement `TranscriptionClient` and add a `speech()` arm in `ProviderRegistry`. The provider's speech facts (max chunk seconds, requests at once, upload size, voice strategy, max voice people, reference lengths, progress ease pace) go in its `speech` entry in `assets/config/providers.json`, read as `SpeechTraits` (`speechFactsOf`, `ProviderRegistry.speechTraits`). The client's `maxChunkSeconds`, `maxConcurrentRequests` and `maxUploadBytes` return those; never write the number in the client.
- **Provider facts:** names, key help, key-page links, key shapes and the rejection message, API addresses, paths, versions, regions, timeouts, rate-limit waits, the chat retry, key-check settings and voice clip limits live in `assets/config/providers.json` (how to edit: `assets/config/README.md`; parsed by `core/config/provider_facts.dart`, which also says in `apiNeeds` which API parts each provider must have). `ApiProvider` and `ApiConfig` keep their names as getters over it. What stays on the `ApiProvider` enum is what code needs as consts: the id, speech/text, icon, default models and key storage (and `ApiConfig.defaultBedrockRegion`, for `const SettingsState()`). A key check is one `_KeyCheck` entry in `KeyVerifier._checks`; its request shape stays there, its address comes from the file. Links, emails and tuning numbers (output caps, recording formats, storage thresholds, jobs at once, retries, keep times, voice matching) are in `assets/config/app.json` (`core/config/app_tuning.dart`).
- **HTTP:** use `AiHttp.dio`, `withRetry` / `RetryPolicy` and `readErrorBody` from core/api/ai_http.dart. Never write a new retry loop or "is this retryable" rule.
- **Errors:** throw `AiProviderException` (or `MissingKeyException`, `ModelNotAvailableException`). Users see errors only through `describeAiError` (ai_errors.dart).
- **A provider can offer both speech and text** (Meta: Muse Voice Transcribe and Muse Ember, 2026-11-21). `ProviderRegistry.text` refuses any listed speech model id, so a speech id is never sent as a chat request just because its provider now has text.
- **A provider without a key** (`ApiProvider.local`, the phone, 1.1.8) has `needsKey: false`. Ask `provider.needsKey`, never `provider == ApiProvider.local`: it keeps it out of `keyed`, `speechProviders` and `textProviders` (onboarding, Settings › API keys, the key banners), `ProviderKeys.forModel` gives it `''`, and the key checks and key health skip it. A new enum value breaks every exhaustive `switch` on purpose; give each arm a real answer (a clear `ModelNotAvailableException` until the client exists), never a quiet fallback.
- **Never fall back to another provider quietly.** An unknown or unsupported model throws `ModelNotAvailableException`. Silent fallbacks such as "Deepgram chat goes to OpenAI" hid real bugs.
- **No `switch (provider)` outside the registry, the traits and the `ApiProvider` enum.** If you need one, the fact belongs on the trait or the enum.
- **Keys:** pass them as `ProviderKeys` (`keys:`), the only way. Read them with `loadProviderKeys()` / `loadApiKeysSecure()`, which do one `secureStorage.readAll()`; custom-model keys load with it. Don't add separate key parameters or extra secure-storage reads.
- **Model lists and prices:** live in `assets/config/models.json` (how to edit: `assets/config/README.md`): every model with its name, description, creature, notice and price (`price`, `cache`, `priceChanges`, `perMinute`), the fallback, retired and unlisted models, `replacements` and `replacementPrefixes` for stale ids, the custom-model creature rules and the cost-estimate token counts. Add, re-price or retire a model there, not in Dart; `constants.dart` and `pricing.dart` only read it (`model_catalog.dart` parses it; main() and `test/flutter_test_config.dart` load it). The ids the code names (`AppConstants.geminiFlash`, the defaults, `ApiProvider` defaults) stay Dart consts because const contexts need them; `test/model_catalog_content_test.dart` fails if one leaves the file, or on any bad entry. Check prices against each provider's official page before changing them (see CLAUDE.md). A removed or renamed id moves to `retiredModels` with a `replacements` entry. After a wanted change, refresh `test/fixtures/model_catalog_golden.json` (`UPDATE_GOLDENS=1 flutter test test/model_catalog_golden_test.dart`) and check its diff.

## 3. Money and usage

- Every AI cost row is written through `UsageLogger` (core/services/usage_logger.dart). Never build a `UsageLogsCompanion` by hand.
- Prices are computed only in `ApiPricing` (pricing.dart), including the prompt-cache write and read rates.
- **A cost shown to the user must match the provider's billing.** Verify new pricing against the official page (the E10 cache-read rates are 2.5%, 5% or 10% depending on the model, not "10% everywhere").
- A pretend or offline path must price exactly like the live path.

- **Only chat caches (user decision, 2026-11-21).** A one-off request (summary and its language repair, tags, gists, the Ask-across-recordings pick step, the speaker linker, the model check) sets `TextRequest.oneOff` (`ChatService.sendMessage` and `checkModel` do it), so it never pays a cache write. Claude caches only what `TextRequest.cache` marks (chat with "Save on follow-up questions"); OpenAI's own cache is switched off per request by providers.json `noCacheFields`, only for models.json `"automatic": true` models (older OpenAI models answer 400 to the field). Never send a provider field its docs don't list: OpenAI-compatible servers get none.
- **Cache tokens are never free by accident.** Any OpenAI-shaped reply (OpenAI, OpenRouter, a custom server) can report `cached_tokens`. A model without cache rates in models.json prices them at its input rate, never $0. Automatic caches (OpenAI, `"automatic": true`) bill writes at 1.25× input; estimates shown before a job leave caching out.

## 4. State (Riverpod 2.6)

- **Per-recording data is `autoDispose`** (E7), so leaving a page frees it. Settings-wide or app-wide state may stay alive.
- **Long work that must survive leaving the page** keeps the provider alive only while it runs: `ref.keepAlive()` in a `_whileBusy` wrapper, closed in `finally`. A `_disposed` flag set in `onDispose` stops state writes after the provider is freed. Never call `keepAlive()` when `_disposed` is true (NOTES.md: the E7 trap).
- **`invalidate` re-runs `build` on the SAME notifier instance**, and `onDispose` runs at once. Anything `onDispose` cancels must also release whatever waits on it, or the waiter hangs forever. This was the chat hang: `AnswerStreamer.dispose()` now ends `collect` like a Stop.
- **Watch only what you show.** Use `ref.watch(p.select(...))` when a widget needs one field of a big state (E5). `TranscriptionStatus` and other state classes used in `select`/`==` implement `==`/`hashCode` (E2).
- **Don't watch a provider that loads big data just to count or check something.** Add a small query or provider for it (E6: `TranscriptBrief`, `libraryCountsProvider`).
- **Rebuild at most once per frame.** Streamed text is buffered and flushed at most every 16 ms (`AnswerStreamer`, E5 part 3). End, stop and error always flush at once.

## 5. Database (drift)

- **Queries live in extension files** `core/database/<area>_queries.dart`, and migrations in `app_database_migrations.dart`. Don't put new queries in `app_database.dart`.
- **No N+1 queries.** Load related rows in one grouped query, not one query per row: E3 tags, E4 search went from 124 selects to 5. A live query per list row is never OK.
- **Read only the columns you need.** Lists and counts don't load full transcript text (E6). Use `limit` when only a few rows are shown (E14: `getRecentRecordings(5)`).
- **No periodic writes of fast-changing state** such as progress. Keep it in memory and write only what must survive a restart (E1).
- **Schema changes:**
  - bump `schemaVersion`;
  - add a `from < N` step that backfills existing rows;
  - extend `test/app_database_migration_test.dart`: an old seed migrates, and the result has the same schema as a fresh install.
- **The backup format grows by optional keys only.** A missing key means the old behaviour, and an old app ignores the new key. Add a round-trip test, plus a test that a backup without the key restores as before.
- **SQLite's `TRIM(x)` takes off spaces only.** For "has words", pass the whitespace set (`TRIM(x, ?)` with `LibraryQueries._whitespace`, or `' ' || char(9, 10, 13)`), or a transcript of line breaks counts as text.
- **Don't delete user data as a side effect without asking the user.** For example, Transcribe again now keeps the chat and marks the old part.
- **Mark where data came from with a column, not by comparing timestamps.** Transcribe only (2026-11-22) keeps the old summary on the new transcript; `summaryAt < createdAt` looked like a free check, but a backup restore gives the transcript a new `createdAt` while `summaryAt` keeps its date, so every restored summary would read as old. It's `transcripts.summaryTranscriptId` (null: this transcript, like a chat row's null transcript id), cleared by every new summary. A column stored inside drift row JSON (`held_transcripts`) is best nullable: an older JSON without the key then still decodes (`fromJson` of a missing non-null key throws).
- **Hide rows during a job by moving them where no reader looks, not with a flag.** Transcribe again (2026-11-22) keeps the old transcript, segments, auto tags and chat pins as one JSON row in `held_transcripts` (drift's own `toJson`, so new columns come along) until the new transcript's save deletes it in the same transaction; a failed, stopped or killed run restores it with the same ids (citations hold). A "hidden" flag would need every one of the ~20 transcript, segment and tag readers to filter it, and `getTranscriptForRecording` (`getSingleOrNull`) throws on a second row. A held row made by this process is skipped at startup (`AppDatabase.heldThisRun`), so the launch restore can't race a run that just began.

## 6. Side effects behind seams

Code that does real work must be testable without a phone.

- **FFmpeg, ffprobe and audio length reads:** go through `AudioTools.instance` (core/audio/audio_tools.dart), or `audioToolsProvider` in widgets. Never call `FFmpegKit`, `FFprobeKit` or a just_audio `AudioPlayer` for a length read directly. Playback may use just_audio.
- **Command lines stay with their callers.** The fake records the exact commands, so tests prove the real ones.
- **Time:** new logic that depends on "now" takes a clock (`clockProvider`, `ApiPricing.now`) instead of calling `DateTime.now()` inside the logic.
- **Preferences and secure storage:** read once per load or job (E13), not once per key. New settings go in `SettingsState` with a `PrefKeys` entry, are included in `SettingsTransfer` (export/import and backup), and skip a stored value of the wrong type. Stated exception (1.1.8): per-phone settings stay out of `SettingsTransfer`, like keys: local AI settings, the GPU check, the model download and paused lists, the mobile-data switch, per-recording phone notes and speech models, and `ai_place` (a restore runs `alignPicksToAiPlace` instead).
- **Platform channels:** wrap each in a small Dart service in `core/services/` (like `AppRestart` and `DocumentPicker`) with a fallback for other platforms, so widgets never call `MethodChannel` directly.
- **Work that must outlive the screen needs two things on Android:** a `BackgroundWorkKeeper` job (the foreground service keeps the process) and MainActivity's keep-alive (`RecordingHost`; without it Back at the root or a swipe from Recents destroys the Flutter engine and the work in it). Every keeper job gets the keep-alive automatically (1.1.8 QA Bugs 1/2, 2026-11-22); long work that bypasses the keeper must call `RecordingHost.hold`.
- **Statics:** no new mutable global (static) state, except a swappable default instance for a seam, like `AudioTools.instance`. 68 statics existed before the refactor; don't add to them.

## 7. Speed and battery

- **Heavy CPU work goes off the UI thread:** `Isolate.run` for one-off work (E11 backup zip, E12 voice-name alignment). Anything that can take over about 16 ms on a phone counts.
- **Timers and streams run only while someone listens** (E9's mic-level timer, and the 1 s progress cards).
- **Upload each file once** and reuse it within a job (E8: `GeminiClient.holdUpload`).
- Lists stay lazy (`ListView.builder` / `SliverList.builder`). Painters sit in a `RepaintBoundary`. Looping animations stop off-screen and under reduced motion.
- No unused packages, fonts or assets (E14). Remove a dependency in the same change that removes its last use.

## 8. Tests

- **A bug fix comes with a test that fails on the old code and passes on the new one.** Run it on the old code to prove it (`git stash push -- <file>`, run, `git stash pop`).
- **Screen-harness tests and the database:** don't await DB writes inside `tester.runAsync` while a screen watches that table (the test can hang). Start the write, `h.settle()`, then await it; delete seeded rows in `seedExtra`.
- **Refactors pin behaviour first:**
  1. write tests on the old code;
  2. move the code;
  3. run the same tests unchanged, checked with `cmp` or `diff` on the test file;
  4. only then add new tests.
  For anything sent to a provider, pin the exact request (`test/text_golden_requests_test.dart` and its `.golden.json`). For FFmpeg, pin the exact arguments (`test/r8_ffmpeg_commands_test.dart`).
- **Use the shared kit in `test/support/`:**
  - `FakeHttp` (fake_http.dart);
  - `useAudioTools(FakeAudioTools / HostAudioTools)` (audio_tools_fakes.dart);
  - `mockStorage` and `mockAppDirs` (platform_mocks.dart);
  - `memoryDb` and the app harness (app_harness.dart);
  - seed helpers (seed.dart).
  Don't copy 30–60 lines of setup into a new test file.
- **Live tests** (`test/live/`, tag `live`) replay from a cache by default and call real APIs only with `--dart-define=HOLO_LIVE=1`. They call the app's own code (e.g. `buildSpeechPipeline`), never a copy of it. A copy drifts from the app, as the old voice test did.
- **Screens:** pixel-compare shots before and after any UI-touching change: `TZ=UTC4 flutter test --no-pub --tags screens --dart-define=HOLO_SCREENS=1 --dart-define=HOLO_SHOTS_DIR=<dir>`. Explain every changed pixel. New UI gets a shot in light and midnight, and a widget test at text scale 2.0, at 320 dp and right-to-left.
- **Accessibility in widget tests:** touch targets of at least 48 dp (44 where the design says so), semantics labels, and headers announced as headers.
- **Before every commit:** `flutter analyze` is clean, and the full suite (`flutter test --no-pub --exclude-tags live`) passes. If another agent's uncommitted work breaks compilation, rerun before concluding anything.

- **Compare records holding lists through a map.** A record's `==` compares a `List` or `Set` field by identity, so `expect(recordA, recordB)` fails on equal contents; the matcher compares a `Map`'s values deeply (test/transcribe_again_keeps_old_test.dart `snapshot`).
- **Record typedefs grow by getters.** Adding a field to a record like `TextReply` means touching every literal of it; put derived values in an extension getter (`promptTokens`).
- **Tests that pick a model row tap one with a key.** A keyless row only nudges, so a test can pass by coincidence (s3_summarize_tray_rows did).
- **Width in widget tests: set `tester.view.physicalSize` and `devicePixelRatio`** (reset with `addTearDown(tester.view.reset)`). `tester.binding.setSurfaceSize` alone left a Settings page laying out about 190 dp wide, so a "420 dp" test was really a narrow one.
- **A `ProviderContainer` test with `memoryDb`: close the db (`tester.runAsync(db.close)`) before `container.dispose()`.** The other order hung the test.
- **Phone AI in tests:** overriding `phoneAiSupportProvider` covers widgets only. The `/settings/phone` redirect and the saved phone picks in settings_provider ask `PhoneAiSupport.instance`: swap it (`PhoneAiSupport(isAndroid: () => true, abi: () => Abi.androidArm64, androidSdk: () async => 34)`) and restore it in tearDown.

## 9. What the user sees

- **Copy is plain and short**, and matches the app's exact labels. Use curly apostrophes (’) like the existing strings.
- **New wording the user hasn't seen goes to them first** (CLAUDE.md, and memory "User changes override design").
- **Help wording lives in `assets/text/help_en.json`** (pages in order, each with an `id`, a `title` and `tips`; how-to in `assets/text/README.md`). The demos stay in code (`lib/features/tutorial/demos/`), picked by the page `id` in `helpDemos`; icon and trick names map to `HoloIcons` and `HelpTrick` in `help_pages.dart`. `test/help_content_test.dart` fails on an unknown id, icon, trick or placeholder, an empty title or text, or a straight quote; at runtime a bad name only falls back. The demos' screen-reader descriptions (`semantics`) stay in each demo, since they describe its animation.
- **In the same change:** Help (wording in `assets/text/help_en.json`, demos in `lib/features/tutorial/demos/`), the landing page copy and shots (holo-landing; never push without the user's OK), the privacy copy if data handling changed, and a note in FOR_DESIGN_AGENT.md.
- **No silent behaviour changes.** A change the user didn't ask for goes in the report to the user.
- **Keep what the app promises** (user rule, 2026-11-22). If the app, Help or a dialog says it will do something ("picks up to 5 to read in full", "This makes a new transcript"), the code does exactly that. When it truly can't (a model's input limit, no key, no audio), it says on screen that it didn't, and why, in the place the promise was made (e.g. "Read 2 of 12 recordings · 3 more picked were too long for …"). Never quietly do less, and never promise what a setting may stop (the old "replaces the transcript and summary" with Auto-summarize off).
- **A Help tip can show a still picture** under its text: `"picture": "<name>"` in help_en.json, mapped to a widget in `lib/features/tutorial/help_pictures.dart` (the same way page ids map to demos). The content test fails on an unknown name, and the README lists the allowed ones. Pictures use theme colours, don't scale with text size (like the demos), and carry a screen-reader label.
- **Dialogs: closing isn't always Cancel.** `showConfirmDialog` treats a scrim tap or Back as Cancel. When Cancel is an answer of its own (D3: "Keep separate" after a voice save differs from closing "Same person?"), use `showConfirmDialogAnswer`, which returns null for "closed without answering".
- **Escape in a tray only works with focus inside it.** A tray step that must close or go back on Escape gives its main button `autofocus` (D3's "Why Gemini Flash?" Back). Without focus inside the tray, the key never reaches it.
- **Reduced motion never means `Duration.zero` on `AnimatedSize`.** A zero duration throws "RenderAnimatedSize was mutated in its own performLayout" when the size changes during layout (a toast while a tray resizes). Use 1 ms, as morphing_tray.dart and toast_card.dart do.
- **Help pages fit a small phone.** Each page's first tip must stay above the footer on a 384 × 823 phone (`s6_help_demos_test`). Keep first tips short and move extra detail to a later tip. After a wording change, update the golden with `UPDATE_GOLDENS=1 flutter test --no-pub test/help_golden_test.dart` and run the Help tests listed in assets/text/README.md.

## 10. Commits and parallel agents

- **One step per commit**, with the suite passing. Pure moves (no logic change) are committed apart from logic changes.
- **Commit by path:** `git commit -m "..." -- <files>`. New files are staged by explicit path with `git add -- <file>`. Never `git add -A` or `git add .`. Before committing:
  - `git diff --cached --stat` is empty, or shows only your files;
  - check `git status --porcelain` on each of your files.
  A path-limited commit still takes anything already staged.
- **Split work as wide as it safely goes (user rule, 2026-11-21).** The main agent plans and checks; agents do the work, as many at once as the files allow. Split by file ownership: each agent owns a set of files, and nobody else edits them until its commits land. Work that only adds new files (pin tests, fixtures, new editable files, research) runs alongside anything. A move's pin tests start at once, even while its files are busy; the move itself waits until they're free. Big jobs (e.g. on-screen wording) go in waves, one agent per feature folder.
  - **But don't over-split.** Each agent does one defined, worthwhile piece of work (a whole move, a whole feature folder), not a sliver. A job a few tool calls can finish, the main agent does itself. More agents means more briefing, checking and merge risk, so add one only when it clearly saves time.
- **Part of a file in one commit.** `git commit -- <file>` takes the whole working file. To commit only part, write that version with `git hash-object -w` and `git update-index --cacheinfo`, then a plain `git commit`. To test the index alone, export it with `git checkout-index -a --prefix=<scratch>/` (copy in `.dart_tool/package_config.json` and `package_graph.json`). Never `git stash --keep-index`: it pulls other agents' unstaged edits out of the tree.
- **Parallel agents never edit the same file.** A path-limited commit takes the whole file, including another agent's unfinished edits in it. The brief names the files each agent owns, and the agent stops and asks before touching another.
- **Never leave main uncompilable for the others.** An edit that uses a field or function another agent is still adding (an uncommitted file it owns) breaks every other agent's test run. Wait until the owner commits, or keep the edit outside the repo until then (D3 Help, 2026-11-21).
- **Work in parallel with the design agent.** When a task waits on designs (FOR_DESIGN_AGENT.md, "Live loop"), split it at once. Build the design-free parts now: logic in a service with tests, data, wording files, refactors. Keep today's behaviour and UI until the new screens land; then only the UI is left. Examples: `WhoPick.overLimitTap` and `renameOfferAfterVoiceSave` (D3), built before their screens.
- **No AI attribution** in commit messages. Commit locally only when the user approved it; never push without the user's OK.
- **Notes stay out of git:** NOTES.md, RESUME.md, SCRATCHPAD.md, TODOS.md and the plans are in `.git/info/exclude`.

## 11. Naming, comments, errors, security and design

Added 2026-11-21 from three articles, checked against this codebase: ByteByteGo's "10 Good Coding Principles to Improve Code Quality", "10 Coding Practices That Make Projects Easier to Maintain" (Coding Mentor, Medium) and "10 Best Practices for Writing Clean and Maintainable Code" (Mattias Törnqvist, Medium).

- **Style:** Effective Dart, enforced by `flutter_lints` (analysis_options.yaml). `flutter analyze` stays clean; don't silence a lint project-wide.
- **Names say what a thing is, in the app's words.** Use the user's words where there are some (`WhoPick` for "Any known speakers?", `renameOfferAfterVoiceSave`). Never `data`, `res`, `tmp`, `val`, `obj`. Put units in the name (`durationMs`, `maxChunkSeconds`). Booleans read as questions (`isRunning`, `hasProfiles`, `canAskPeople`). If a name needs a comment to explain it, rename it.
- **No magic numbers or strings.** A bare value in logic gets a name that says what it is (`kVoiceGapSameMs`, `LeadInMapper.minSpeakerConfidence`). If it can change over time, it goes in an editable file (§1). Exceptions: 0, 1 and plain layout padding.
- **One source for each fact (DRY).** A value or rule written twice drifts. On 2026-11-21 the speech chunk lengths were in `provider_registry.dart` and again in four clients, and the 2 GB storage threshold was in two files. Read the one source instead, and when you find a copy, remove it.
- **Sorts that number things break ties.** Dart's `List.sort` isn't stable: two sorts of the same list can put equal keys in a different order. When the order hands out numbers or letters, add a tie-break so every sort agrees (P2b, 2026-11-22: `relabel` and `firstAppearanceIds` in local_pipeline.dart sort turns by start, then speaker id; without it a voice could land on the wrong speaker when two turns start together).
- **An animation's end is its status, not its value.** An `AnimationController` reaches its end value one frame before it reports `completed`/`dismissed` (the simulation hits the end at t == duration; it's done only at t > duration). Code that stops and restarts a controller decides "finished" with `isDismissed`/`isCompleted`, never `value <= 0`. QA 1.1.8 bug 3: `ToastCard._syncTimer` wouldn't restart a toast timer at 0, so a toast paused in that one frame stayed on screen, Undo and all, for 16 minutes (test/toast_timer_end_test.dart; fake-time pumps of the exact duration land on that frame).
- **Let the code explain itself.** A named boolean or a small function beats a comment that explains a tangled line: `final isPremium = …; if (isPremium) …`. If a line needs a comment to say what it does, rewrite it.
- **Readable beats clever.** Prefer the plain version a tired reader understands in one pass over a dense one-liner. Speed tricks need a measured reason (§7).
- **Comments explain why, not what.** Say the reason, the rule or the user decision behind the code, and point to it (a design note like D3.1, a NOTES.md entry, a provider's doc). Update or delete a comment in the same change that makes it stale.
- **Fail clearly, not quietly.** A state that should never happen (a missing transcript the caller just created, an unknown id from our own code) throws or asserts with a message that says what was expected. A quiet `return` hides the bug for hours. Expected cases (`if (!mounted) return`, the user cancelled) are fine as quiet returns.
- **Errors are handled or explained, never swallowed.**
  - Catch only what you can deal with.
  - An empty `catch (_) {}` needs a one-line comment saying why ignoring is safe (for example, best-effort cleanup).
  - What the user sees goes through `describeAiError`.
  - Editable files fall back safely: a bad file never stops holo starting.
  - Cleared 2026-11-21 (61 sites given a reason, narrowed or logged). `test/no_silent_catch_test.dart` fails the suite on any new empty catch, empty `catchError`/`onError` or `=> null` handler without a reason comment. Dart's `empty_catches` lint misses `catch (_) {}`, so the test is the guard.
- **SOLID, as holo applies it:**
  - Single responsibility: one job per file (§1).
  - Open/closed: a new provider is added through the registry, traits and enum, not by editing switches (§2).
  - Liskov: fakes behave like the real thing (`FakeAudioTools` matches `HostAudioTools`), or tests lie.
  - Interface segregation: small interfaces (`TextModelClient` apart from `TranscriptionClient`).
  - Dependency inversion: services take what they need in their constructor, and side effects sit behind seams (§6).
- **Composition over inheritance.** Build behaviour from small parts passed in (a service gets a repository, a clock, `AudioTools`), not deep class trees. `extends` is for framework bases (`ChangeNotifier`, `StatelessWidget`, `Notifier`) and test fakes of an interface.
- **Abstract only when it pays.** Add an interface or base class only for a second real implementation or a test seam. Prefer a plain function for a decision (`renameOfferAfterVoiceSave`) and a small class for state (`WhoPick`). Use a design pattern where the problem fits it, never to look tidy.
- **Few globals.** The statics rule in §6 holds. Editable files read once at startup are the one allowed exception: they're read-only afterwards. Decisions are pure functions where possible, which also makes them easy to test.
- **Quality gate before every commit:** `flutter analyze` clean; the full suite green; the layering test; the content tests of the editable files; screenshots compared for UI changes (§8). No CI runs these for us, so they are the gate.
- **Refactor as you go.** When you touch a file with known debt (oversized, empty catches, a literal that belongs in an editable file), fix the part you touch in the same batch, as a separate commit.
- **Security:**
  - API keys live only in secure storage. They're sent in headers, never in URLs, and never logged, printed or put in a crash report.
  - Nothing secret goes under `assets/`: it ships inside the app, and anyone can read it.
  - HTTPS only.
  - `.env` and `.env.testers` are never committed, bundled or printed.
  - Transcripts and audio are the user's private data: don't log their contents.

---

## Checklist before committing code

1. Is the logic in a service, actions class or view model, not a widget? Is no file now over about 600 lines, and no method over about 80?
2. No new `core → features` import or feature cycle? Does the layering test pass?
3. Provider facts are in the registry, traits or enum, with no new `switch (provider)`. HTTP goes through `AiHttp`, errors through `describeAiError`, and there is no silent fallback.
4. Costs go through `UsageLogger` and `ApiPricing`, and prices are checked against the provider's page.
5. Per-recording providers are `autoDispose`; keepAlive happens only while busy; `onDispose` releases every waiter; `select` is used for single fields.
6. Queries sit in a `*_queries.dart` extension, are grouped (no N+1), read only the needed columns, and don't write progress periodically. A schema change has a migration plus test; the backup format only gains optional keys.
7. FFmpeg and audio lengths go through `AudioTools`; time comes from a clock; secure storage is read with one `readAll`; channels sit behind a service.
8. Heavy work runs in an isolate; timers run only while listened to; no unused dependencies.
9. Tests: the failing-first test for a bug, pins before a refactor, the shared kit, live tests replaying the cache, shots compared, analyze clean, full suite green.
10. Help, landing, privacy and design notes are updated with the user-visible change, and new wording was approved by the user.
11. The commit is path-limited, has a clean index, has no AI attribution, and isn't pushed.
12. §11 holds: clear names with units, no magic values or copies of a fact, comments that say why, failures loud and no new silent catch, no secret or log of private data, composition and no abstraction without a second use.
