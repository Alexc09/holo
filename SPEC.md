# holo — Project Specification

## 1. Objective

**What:** A privacy-first Android audio recording app with AI transcription, speaker diarization, summarization, and conversational chat about recordings.

**Who:** Single user (Alex), personal use. All data stays on-device; AI processing uses user-provided API keys to call OpenAI and AWS Bedrock directly.

**Core value prop:** Record anything (meetings, notes, lectures) and get a searchable, speaker-labeled transcript with AI summary and chat — without any cloud account or subscription service.

---

## 2. Tech Stack & Constraints

| Layer | Choice | Notes |
|-------|--------|-------|
| Framework | Flutter 3.44.1 / Dart 3.12.1 | Android, plus an iPhone build in progress (ios/, iOS 26+) |
| State | Riverpod (flutter_riverpod + riverpod_annotation + riverpod_generator) | |
| Database | Drift (SQLite), schema v4 | `holo.sqlite` in app documents |
| Audio record | `record` ^5.x | AAC-LC, 44.1kHz, 128kbps |
| Audio play | `just_audio` | |
| Audio split | `ffmpeg_kit_flutter_new` ^4.2.1 | Chunked parallel transcription |
| Foreground svc | `flutter_foreground_task` ^9.2.2 | Recording notification |
| HTTP | `dio` | |
| Navigation | `go_router` | |
| Secure storage | `flutter_secure_storage` (Android Keystore) | API keys only |
| Preferences | `shared_preferences` | All non-secret config |
| Native (Kotlin) | AccessibilityService hotkey, home widgets, per-plugin registration | |
| Package manager | pnpm (JS tooling if any), uv (Python if any) | Per user preference |

**Build target:** Android (minSdk inherited from Flutter defaults, compileSdk 36). iPhone (iOS 26 and later) in progress: same Dart code, iPhone-only parts in ios/ and behind `Platform.isIOS`. No web, no desktop.

**Package name:** `com.holo.assistant`

---

## 3. Architecture

### 3.1 Project Structure

```
lib/
├── main.dart                          Entry point, edge-to-edge, foreground task init
├── app.dart                           MaterialApp + GoRouter + ProviderScope
├── core/
│   ├── api/                           OpenAI + Bedrock HTTP clients
│   ├── config/                        pref_keys.dart (SharedPrefs keys), api_config.dart (endpoints/timeouts)
│   ├── database/                      Drift schema, queries, migrations
│   ├── router/                        GoRouter route definitions
│   ├── theme/                         4 switchable themes, Material 3
│   ├── utils/                         constants, pricing, duration_formatter, filename_sanitizer
│   └── widgets/                       Shared UI (GlassCard)
├── features/
│   ├── home/                          Recording list, folders, search, import
│   ├── recording/                     Record screen, waveform, headless controller, hotkey, notification
│   ├── transcription/                 Transcript viewer, editing, export, background transcription/summary
│   ├── chat/                          AI chat per recording
│   ├── settings/                      Settings screen, usage stats, retag
│   ├── onboarding/                    First-launch wizard (5 pages)
│   ├── backup/                        Export/import zip (DB + audio + transcript JSONs)
│   ├── tutorial/                      In-app usage guide
│   └── widgets/                       Android home screen widget data sync
android/app/src/main/kotlin/com/holo/assistant/
├── MainActivity.kt                    Per-plugin registration, hotkey channel, show-when-locked flags
├── RecordingHotkeyService.kt          AccessibilityService for volume-key gestures
├── HotkeyBootService.kt              Restart hotkey on device boot
├── RecordWidgetProvider.kt            Quick-record 1x1 widget
└── RecentRecordingsWidgetProvider.kt  Recent recordings 4x3 widget
```

### 3.2 Feature Pattern

Each feature follows:
```
features/<name>/
├── screens/          Screen widgets (StatefulWidget)
├── providers/        Riverpod providers (StateNotifier, AsyncNotifier, StreamProvider)
├── services/         Business logic (plain Dart classes, no UI dependency)
└── widgets/          Feature-specific reusable widgets
```

Not all features have all four — only what's needed.

### 3.3 Data Flow

```
UI (Screen) → Provider (Riverpod) → Service → [API Client | Database | File System]
```

- Providers own state and orchestrate services.
- Services are stateless or hold transient operation state (e.g., transcription progress).
- Database is the single source of truth for recordings, transcripts, chat history, usage logs, and tags.
- SharedPreferences stores user config (models, folder order, hotkey settings, theme, etc.).
- flutter_secure_storage stores API keys only.

### 3.4 Database Schema (v4)

Six tables: `recordings`, `transcripts`, `transcript_segments`, `chat_messages`, `usage_logs`, `recording_tags`. All foreign keys indexed. Cascade delete on recording removal. Migrations are additive and idempotent.

### 3.5 API Integration

| Provider | Use | Auth |
|----------|-----|------|
| OpenAI | Transcription (gpt-4o-transcribe-diarize), Chat (gpt-5.6-terra/luna, gpt-5-nano), Summary | Bearer API key |
| AWS Bedrock | Chat (Claude Opus/Sonnet 5), Summary | Bearer API key, Converse endpoint, non-streaming |

Cost tracking: actual token counts from API responses, stored per-operation in `usage_logs`.

---

## 4. Key Behaviors & Contracts

### 4.1 Recording
- Fresh `AudioRecorder` instance per session (never reuse after stop).
- Foreground service notification with Pause/Resume, Stop, Delete buttons.
- Hotkey via AccessibilityService (volume keys, configurable gesture/delay/action).
- Headless mode: hotkey recordings have zero UI — no screen wake, no Activity visible.
- `dartReady` handshake ensures cold-start hotkey toggles aren't dropped.

### 4.2 Transcription
- Model: `gpt-4o-transcribe-diarize` with `response_format: "diarized_json"` and `chunking_strategy: auto`.
- Long recordings (>5.5min) split via FFmpeg, transcribed in parallel (configurable 1–15 chunks).
- Runs in background (continues when navigating away).
- Auto-transcribe after recording (if enabled in settings).
- Long-press Transcribe (or Transcribe again) on a recording opens "Transcribe with…": every speech model, cloud and the phone model (which can't be picked until it's on the phone); one without a key is greyed, "Needs a key", with Add key. The pick also becomes the Speech to text default in Settings, then the recording is transcribed with it.
- ⋮ › Transcribe again uses today's Speech to text pick; it no longer asks where it runs. A phone pick whose models aren't on the phone shows a toast saying so, with Download.
- Stop transcribing: while a recording is transcribed its Transcribe button becomes "Stop transcribing" ("Stopping…" after a tap), and the background-work notification has a "Stop transcribing" button. Nothing more is sent and nothing half-made is saved. A stopped Transcribe again keeps the old transcript, summary and tags; a stopped first transcription leaves the recording "Not transcribed". Parts already answered were paid for, so their cost is logged.

### 4.3 Summarization & Tagging
- Settings › Models & defaults › **Tags and gists** picks the model for tags and each recording's one-line gist: one request writes both (auto-tag after each transcription, Re-tag all recordings, Prepare older recordings). A summary, cloud or phone, only fills a gist that is missing (user, 2026-11-25). Transcribe again starts a new transcript with no gist.
- Settings › Models & defaults › **Language for AI notes** ("Same as the recording" or one of 18 languages) sets the language of new summaries, gists and NEW tags (ones the model makes up). Tags from the user's list stay as written, and list-only tagging ("Let AI suggest new tags" off) is unchanged. A phone model writes only the languages in its pack's `outputLanguages` (phone_models.json; Qwen3.5 0.8B (fine-tuned): English, Chinese (Simplified), Korean, Japanese, Spanish, French (user, 2026-11-25); LFM2.5 1.2B: English, Arabic, Chinese (Simplified), French, German, Japanese, Korean, Spanish, from Liquid AI's model card). While a phone model is picked for summaries or tags, the other languages are greyed out in the menu; a saved one stays saved, the phone jobs follow each recording's language and a line under the menu says so (user, 2026-11-25). A phone tag model asks for new tags in the language only when its pack has `newTagLanguage: true`; Qwen3.5 0.8B (fine-tuned) does (1.1.9); LFM2.5 1.2B doesn't (it translated list tags in tests), so its new tags get no language line and the menu says "LFM2.5 1.2B doesn’t follow this for new tags yet." Its gists still follow the setting (user, 2026-11-25).
- Runs after transcription completes, in background.
- Model and prompt are user-configurable.
- Summary prompt must output plain text only (no markdown, no headings).
- Tags are constrained to user's configured list (or free-form if unconstrained).

### 4.4 Chat
- Full transcript injected as system context.
- Streaming for OpenAI, non-streaming (with simulated word-by-word yield) for Bedrock.
- Cost tracked per message exchange.

### 4.5 Backup
- Export: zip containing `holo.sqlite` + `audio/` folder + `transcripts/*.json`.
- Import: close DB → delete WAL/SHM → write new sqlite → reopen → restore audio to configured folder with title-based filenames → update DB paths. User must restart app.
- Transcript JSONs follow the contract in `transcript_json.dart`.

### 4.6 Storage
- Custom folder via SAF directory picker. Write-test on every use; fallback to internal dir.
- Audio filenames = sanitized recording title (not UUID).
- On rename, audio file is renamed on disk.
- Scoped storage rules: delete-before-write, `withData: true` for file picker results.

### 4.7 Persistence Keys
- `pref_keys.dart` string values ARE the on-disk contract — changing them silently abandons existing user data.
- `backup_service.dart` uses literal strings (they double as JSON export schema) — intentional, do not consolidate.

### 4.8 Where AI runs (1.1.8)
- Settings has three choices: In the cloud, On this phone (nothing leaves the phone, so no chat or Ask), and Both.
- In Both every job (speech to text, summaries, tags) has its own pick, phone or cloud, and one pick never changes another.
- Switching to Both (Settings, Local inference's Use Both, a setup replay) keeps every pick as it is. Only a first setup into Both starts speech to text and tags on the phone, since its next steps download the phone models and ask a key only for summaries and Ask. On this phone moves speech to text and tags to the phone models even before they are downloaded; a transcription then offers Download.
- Picking a model the current choice doesn't allow first asks "Switch to Both?"; only Switch to Both widens it and saves the pick, Cancel changes nothing. A lock card's "Switch to Both" widens it at once, with the toast "AI mode is now Both, so local or cloud models can be used" and Undo. The choice never narrows by itself.
- Chat and Ask across recordings lock only in On this phone ("Local models don’t support chat.", Switch to Both). In the cloud or Both they always show the normal screen and model menu; models without a key are greyed with Add key, and a picked model without a key shows "No <provider> key yet" + Add key above the menu (the pick is never changed).
- Summaries and tags in Both whose cloud pick has no key work the same way, whatever the other picks are (the Speech to text pick never matters). The Summary tab shows "Summarize on this phone" ("No <provider> key yet, so the phone can write the summary…") with Generate summary and Add key. Suggest tags / Retag checks the key before the data-use question: with a local text model downloaded, a dialog "No <provider> key yet" offers Add key or Tag on this phone (that recording only, with the local model; the Tags and gists pick stays); without one, or in the cloud, a toast with Add key. Nothing is sent and no data-use question is asked before the key is there; a phone job never asks it.
- Phone speech to text needs speaker detection: voice detection, the speech model and both speaker models (pyannote segmentation, 3D-Speaker CAM++) must be on the phone. Downloading a phone speech model also downloads the speaker models. If speaker detection fails during a run, the transcript says so ("Speakers couldn’t be told apart on this phone…") instead of passing as one speaker.
- A summary written on the phone is a normal Summary, with one small line "Written on this phone · <its model>", e.g. "Written on this phone · Qwen3.5 0.8B (fine-tuned)" (it was called "Rough notes").
- Two local text models (1.1.9, phone_models.json `textModels`), for tags, gists and phone summaries: Qwen3.5 0.8B (fine-tuned), the default and described as the better one, and LFM2.5 1.2B, the second choice. Setup downloads only Qwen; LFM is optional in Settings › Local inference. Tags and gists and Summaries each pick their own model. Existing LFM picks stay (no migration).
- Long recordings on the phone: tags are made per part (~15 min each), then merged: Qwen sends one learned merge request (its gist is the merged gist); LFM takes a vote of the parts' tags, its gist from the most central part. This is Settings › Local inference › Tags on long recordings › Whole recording (the default); First 15 minutes only sends the one request a short recording gets, on the first ~15 minutes (no parts, no combining; Re-tag all's time estimate counts one request each): much faster (under a minute for a 2-hour recording, against 6–10 minutes), but tags and gists can miss later topics, most on 3 h+ recordings and Chinese. The setting is in the settings file (Export settings). The gist backfill always sends one request on the first excerpt. When a recording's summary was written on the phone, the local model tags from the transcript, not the summary; a cloud summary is still used. A tag list over ~40 is sent whole; Help says the local model is tuned for up to about 40 tags.
- Settings › Local inference › Tags, gists and summaries run on (CPU / GPU, for tags, gists and summaries made on the phone) shows each choice's memory for the model the Tags pick runs, or the Summaries pick's when tags are in the cloud (phone_models.json onCpu/onGpu: Qwen about 4.5 GB on the CPU, about 2 GB on the GPU; LFM2.5 about 2 GB on the CPU, about twice that on the GPU). A model's Ready line, "Using N on this phone" and the delete toast use its size on disk; Download buttons use the catalog size. Settings › Models & defaults shows a failed or paused phone-model download with its reason and Resume, as Local inference does.
- A phone tag run (Suggest tags, Retag, auto-tag, Re-tag all) or phone summary that holo was closed in (Android freeing memory, a crash) is told at the next start: under the tags "Tagging stopped because holo was closed while it worked. Your tags didn’t change." plus a hint (the GPU when tags run on the CPU, the GPU check passed and the model uses less memory there; else a cloud model), with Retag and Dismiss; a phone summary shows as a failed summary with Retry. Old tags stay.
- Local prompts are separate from cloud prompts: the phone reads frozen copies (assets/config/prompts/phone/), locked to the fine-tune's training data by a test. Settings › Prompts has 4 boxes: Summary prompt and Tagging prompt ("Used by cloud models only."), Local tagging prompt and Local summary prompt (was "Phone summary prompt"); the local boxes show only on a phone that can run local AI. Editing a local box away from its default shows a warning while that job's local model (its pick, or the default local model when a cloud model is picked) is Qwen3.5 0.8B (fine-tuned) (`strictListPrompt` packs). Merge, overview, gist and language wording stay fixed.

---

## 5. Code Style & Conventions

- **State management:** Riverpod only. No `setState` except for screen-local ephemeral UI state (animations, timers, text controllers).
- **Async:** `await` Riverpod async providers before reading; never `.valueOrNull` without checking null.
- **TextEditingControllers:** Never dispose in the same method that awaits a dialog/sheet. Always use a dedicated StatefulWidget for dialogs containing TextFields.
- **Gesture handling:** Use `Listener` (pointer-level) to bypass gesture arena when `SelectableText` steals tap/long-press events. Pattern documented in NOTES.md.
- **Lists:** Always `growable: true` when using `removeAt`/`add` patterns.
- **Theme:** Match existing theme structure. Animation durations stay local in widget files.
- **Naming:** Dart conventions. DB columns use Drift's `.named()` when SQL name differs from Dart name.
- **Imports:** Relative within feature, package imports for cross-feature and core.
- **No tests:** This project has no test suite. Verification is manual on-device via `adb install`.
- **No CI/CD:** Local builds only.

---

## 6. Commands

```bash
# Code generation (after schema/freezed changes)
dart run build_runner build --delete-conflicting-outputs

# Debug build + deploy
flutter build apk --debug
adb install -r build/app/outputs/flutter-apk/app-debug.apk
adb shell am start -n com.holo.assistant/.MainActivity

# Release build
flutter build apk --release
adb install -r build/app/outputs/flutter-apk/app-release.apk

# Logs
adb logcat -s flutter

# Check connection
adb devices
```

---

## 7. Boundaries

### Always Do
- Read NOTES.md before starting work (contains learnings, workarounds, known issues).
- Check FEATURES.md before making changes (ensure no regressions).
- Update NOTES.md with new findings.
- Move completed TODOs from TODOS.md to FEATURES.md (with fix summary) after user confirms.
- Use `adb` to deploy changes to the phone.
- Use agent teams for parallelizable work.
- Work in main branch (never worktrees unless explicitly told).

### Ask First
- Database schema changes (migration complexity, data loss risk).
- Removing or changing SharedPreferences key strings (breaks existing user data).
- Changing backup JSON field names (breaks import of existing backups).
- Adding new permissions to AndroidManifest.
- Upgrading packages that have known patches in `~/.pub-cache`.

### Never Do
- Don't verify changes yourself — user tests manually and reports back.
- Don't add Co-Authored-By lines to git commits.
- Don't use worktrees unless explicitly told.
- Don't change `pref_keys.dart` string values or `backup_service.dart` literal strings without explicit approval.
- Don't add tests (no test infrastructure, manual testing only).
- Don't target web/desktop. iPhone changes must leave Android unchanged.
- Don't introduce new state management patterns (stick to Riverpod).
- Don't call `FFprobeKit.getMediaInformation()` (crashes on API 36 — use just_audio for duration).
- Don't reuse `AudioRecorder` instances across recording sessions.
- Don't use `GeneratedPluginRegistrant.registerWith()` directly (per-plugin try-catch in MainActivity instead).

---

## 8. Routes

| Path | Screen | Notes |
|------|--------|-------|
| `/` | HomeScreen | Recording list, folders, search, import |
| `/onboarding` | OnboardingScreen | First-launch only |
| `/record` | RecordingScreen | Returns recording ID on pop |
| `/transcript/:recordingId` | TranscriptViewerScreen | Viewer, editor, player, export |
| `/chat/:recordingId` | ChatScreen | AI conversation about recording |
| `/settings` | SettingsScreen | API keys, models, prompts, hotkey, theme |
| `/usage` | UsageStatsScreen | Cost breakdowns |
| `/tutorial` | TutorialScreen | In-app help |

---

## 9. Models & Pricing

| Model | Provider | Input ($/1M tok) | Output ($/1M tok) |
|-------|----------|-------------------|---------------------|
| gpt-5.6-terra | OpenAI | $2.00 | $12.00 |
| gpt-5.6-luna | OpenAI | $0.20 | $1.20 |
| gpt-5-nano | OpenAI | $0.05 | $0.40 |
| Claude Opus 5 | Bedrock | $5.00 | $25.00 |
| Claude Sonnet 5 | Bedrock | $3.00 | $15.00 |
| gpt-4o-transcribe-diarize | OpenAI | $0.006/min audio | — |

Defaults: Chat = GPT-5 Nano, Summary = GPT-5 Nano, Tags = GPT-5 Nano.

---

## 10. Known Platform Workarounds

These are load-bearing hacks that must not be "cleaned up":

1. **Per-plugin registration** in `MainActivity.kt` — FFmpegKit JNI crash would kill all plugins otherwise.
2. **Patched pub-cache packages** — `record_linux` (missing methods) and `file_picker` (compileSdk). Lost on cache clear.
3. **Gradle memory** — `-Xmx8G -XX:MaxMetaspaceSize=4G` in `gradle.properties`. Required for builds.
4. **Bedrock non-streaming** — ConverseStream requires AWS Event Stream binary parser we don't have. Simulated streaming via word-by-word yield from non-streaming response.
5. **Show-when-locked flags** — Only set dynamically on hotkey launch, cleared on normal launch and moveToBackground. Never in manifest.

---

## Appendix: features and screens (from RUNDOWN.md, written 2026-11-07 for the UI redesign; some details predate later releases, so check the code)

### A1. What the app is

Holo is an Android voice recorder (Flutter, Material 3) for meetings, interviews, lectures and personal notes. You record (or import) audio, then send it to a transcription provider that labels each speaker, and use AI models to summarize, tag and chat about the transcript. There is no Holo server: the user brings their own API keys (OpenAI, AWS Bedrock, Meta), everything is stored on the phone in SQLite, and there is no analytics. The typical user is one technical person who is comfortable pasting API keys and cares about cost (the app shows the API cost of each action).

---

### 2. Features by area

| Area | What the user can do |
|---|---|
| **Recording** | One tap to start. Pause/resume, stop (saves), discard. Live waveform and timer. Set title and folder while recording. Recording keeps going in the background and with the screen off, shown by an ongoing notification that has Pause/Resume, Stop and Delete buttons. |
| **Quick record (outside app)** | 1x1 home-screen widget toggles recording. A 4x3 "Recent Recordings" widget lists the last 5 recordings and has its own record button. |
| **Import** | Import existing audio files (.m4a, .mp3, .wav, .aac, .ogg, .flac) from the home overflow menu. |
| **Transcription** | Speaker-labelled transcript with timestamps. Runs in the background, several at once. Long recordings are split into chunks and sent in parallel (1–15 chunks, a Settings slider). Progress shows phase, upload %, elapsed time and "X/Y chunks done". Optional auto-transcribe when a recording ends. Choice of transcription provider (OpenAI or Meta). |
| **Transcript viewer** | Tap a segment to jump the audio there. Search inside the transcript with highlights. Rename speakers (each speaker has a colour). Edit mode: edit segment text, merge two adjacent segments, split a segment, rename the recording. Long-press to multi-select segments and copy them. "Copy All" in the text selection menu. |
| **Audio playback** | Seek bar, skip back/forward 15 s, speed 0.5x–2x (cycles through 0.5, 0.75, 1, 1.25, 1.5, 2). The player shrinks to a compact bar when you scroll down the transcript. |
| **AI summary** | Pick a model in a bottom sheet and generate a summary. Runs in the background. Summary is collapsible (collapsed by default), selectable, copyable. Prompt is editable in Settings. Speaker names appear in the summary. |
| **AI chat** | Chat about one recording's transcript. Model picker in the app bar. Replies stream in. Shows session cost. |
| **Tags** | AI tags after transcription (optional auto-tag), or tag/retag a recording on demand. Add tags manually (multi-select sheet, or create new). Filter the home list by tag. Settings: maintain a list of allowed tags, allow free-form AI tags, re-tag every recording in the background with progress, edit the tag prompt. |
| **Organisation** | Folders (create, rename, delete with "Move to Default" or "Delete all", collapse/expand, drag to reorder). Sort by newest/oldest/name A–Z/Z–A/longest/shortest (saved). Multi-select recordings (long-press), drag-select across a list, select all in a folder, batch move/rename/delete, drag selected recordings onto another folder. |
| **Search (home)** | Searches titles (instant) and transcript text (after 250 ms pause). Results in two groups: "Recordings" and "In Transcripts (N)" with highlighted snippets; tapping a snippet opens the transcript scrolled to that segment. |
| **Export** | Transcript as TXT, SRT, VTT or PDF, either saved to a chosen folder or shared to other apps. |
| **Backup** | Full backup to a zip (database + audio + per-recording transcript JSON), restore from a zip (then the app asks to restart; on iPhone, which can't relaunch an app, "Reload holo" rebuilds the app state in place on the restored data and opens Home, refused while recording). Separate settings export/import as JSON (never includes API keys). |
| **Cost tracking** | Cost bar at top of transcript viewer and chat. "API Usage" screen: total, by provider, by operation, last 50 operations. |
| **AI models** | Selectable chat/summary/tag/transcription models from OpenAI and AWS Bedrock (transcription: OpenAI or Meta), plus user-added custom Bedrock models (ID, display name, price per 1M tokens in/out). |
| **Appearance** | Four themes: Dark Glass, Light, Pastel (the default for new installs), Midnight. |
| **Help** | "How to Use Holo" page listing every gesture. First-launch onboarding wizard (5 pages). |
| **Security** | API keys stored encrypted (Android Keystore). ADB backup disabled. Key validation in onboarding. |

---

### 3. Screens

#### 3.1 Navigation map

Routing uses `go_router`, defined in `lib/core/router/app_router.dart`.

```
First launch ──► /onboarding (5-page wizard) ──"Get Started"──► /
                                                                │
/  Home ─┬─ FAB (mic) ─────────────────────► /record   (slide-up transition)
         ├─ tap recording ─────────────────► /transcript/:id ─┬─ "Chat" ───► /chat/:id
         ├─ tap search snippet ────────────► /transcript/:id?segment=N
         ├─ gear icon ─────────────────────► /settings ──"View API Usage"──► /usage
         └─ ⋮ menu ─ "How to use" ──────────► /tutorial

Outside the app:
  Notification body tap ─────────────► /record   (only while recording)
  Recent-recordings widget row tap ──► /transcript/:id
  Widget record button ──────────────► starts/stops recording, then sends the app back to background
  "Holo" background-work notification tap ► /
```

Transitions:
- **Detail screens** (onboarding, transcript, chat, settings, usage, tutorial): "shared axis" — fade in + slide from 12% right over 460 ms (`easeOutQuint`); the screen underneath slides 3% left and fades to 0.9. Back: 320 ms.
- **Recording**: slide up from 6% + scale 0.95→1 using the soft spring over 520 ms; fade finishes in the first 45%. Back: 340 ms.
- **Home** uses the default builder (no custom transition).

#### 3.2 Home — `lib/features/home/screens/home_screen.dart`
Tile: `lib/features/home/widgets/recording_list_tile.dart`

Purpose: list of all recordings, grouped by folder.

**Top bar (custom row, not an AppBar)**
- Normal: "Holo" (28 px, w700) + icons: search, sort, settings (gear), ⋮ overflow.
- Overflow menu: "New folder", "Import audio", "Filter by tag" (filled filter icon in primary colour when a filter is active), divider, "How to use".
- Search mode: full-width text field "Search recordings..." + close (X).
- Selection mode: X, "N selected", "Select all" text button (toggles to deselect all).

**Body**
- List of folder sections. Folder header row: chevron (expand/collapse), folder icon, name, "(count)", then icon buttons: select all in folder, rename (pencil), delete (bin; hidden for "Default").
- Recording tile (GlassCard): 44×44 rounded-square icon (mic on primary-muted when not transcribed; document icon on secondary-muted when transcribed), title (16 px w500, 1 line), "MMM d, yyyy · h:mm a · Xm Ys" (12 px muted), up to 3 tag chips plus "+N"/"less". Trailing: spinner in primary (transcribing), spinner in secondary (summarizing), or green-teal check (transcribed). In selection mode: animated circle/check on the left and a drag handle on the right.
- FAB: circular, primary colour, mic icon 28 px. Hidden in selection mode.
- Selection mode bottom bar: Move, Rename (only when exactly 1 selected), Delete (red).

**States**
| State | What shows |
|---|---|
| Loading | Centered primary spinner |
| Error | "Error: …" in red |
| Empty | Large faded `mic_none` icon, "No recordings yet", "Tap the mic button to start recording" |
| Searching, no hits | `search_off` icon, `No results for "query"` |
| Searching, hits | "Recordings" group (normal tiles) + "In Transcripts (N)" group (GlassCards: recording title, speaker name with a quote icon, 3-line snippet with the match highlighted on a primary background) |
| Tag filter active | Only matching recordings; empty custom folders still show with (0) |
| Folder being dragged | All folders collapse to headers; dragged folder floats as a full-width primary-tinted bar with a shadow; its original row fades to 30%; a 3 px primary line shows where it will drop; medium haptic on pick-up |
| Recording dragged over a folder | That folder gets a primary 10% fill and 1.5 px primary border; folder icon/text turn primary |

**Gestures**
- Tap tile → transcript. Long-press (150 ms) a tile → selects it and starts a drag (drop on a folder to move).
- In selection mode: tap toggles; long-press-and-drag down the list selects, dragging up deselects (selection-click haptic each item); long-press a selected tile drags all selected ones ("N items" badge).
- Tap folder header → collapse/expand. Long-press header → reorder.
- **Tapping a tag chip on a tile removes that tag immediately** (no confirmation; chips show a small ×).
- Back: leaves selection mode, then search mode, before leaving the app.

**Dialogs and sheets from Home**: Sort by (bottom sheet, 6 options with icons, check on current), Filter by tag (sheet with "All recordings" + each tag), New Folder, Rename, Rename Folder, Move to folder (list of folders + "New folder name" field), Delete N recordings, Delete folder ("Cancel / Move to Default / Delete all"). Import shows snackbars "Importing N files..." then "Imported N files" / "Imported N, failed M".

#### 3.3 Recording — `lib/features/recording/screens/recording_screen.dart`
Waveform: `lib/features/recording/widgets/waveform_visualizer.dart`

Purpose: capture audio. Starts recording immediately on open (asks for mic permission first). If a recording is already running (started from a widget), the screen attaches to it instead.

Layout, top to bottom:
- AppBar: X on the left (discard), title "New Recording" centred (18 px w600).
- GlassCard text field, hint "Recording title" (prefilled "Recording MMM d, yyyy HH:mm").
- GlassCard folder dropdown with a folder icon.
- Spacer.
- GlassCard, 120 px tall: waveform — 40 rounded bars in primary colour, bars over 20% amplitude get a soft glow (primary at 30% alpha, 4 px blur). Bars ease towards new values over 120 ms.
- Timer `mm:ss`, 48 px, w300, tabular figures.
- Status: "Recording" in error red, or "Paused" in warning amber (14 px w500).
- Spacer.
- Three circular buttons: Pause/Play (56 px, glass fill), **Stop** (72 px, solid error red, white stop icon), Discard X (56 px, glass fill). Press squashes to 0.92 in 180 ms and springs back over 520 ms.

States: recording, paused, permission denied (snackbar "Microphone permission is required" and the screen closes).
Actions: Stop saves and returns home (and starts transcription if auto-transcribe is on). Both X buttons discard **without confirmation**.
Known display quirk: the timer drops hours (a 1 h 05 m recording shows `05:00`).

#### 3.4 Transcript viewer — `lib/features/transcription/screens/transcript_viewer_screen.dart`
Widgets: `lib/features/transcription/widgets/audio_player_bar.dart`, `editable_segment_tile.dart`, `export_format_sheet.dart`, `transcription_progress_indicator.dart`

Purpose: listen, read, edit, and act on one recording. The main working screen.

Layout, top to bottom:
1. **AppBar** (surface colour). Title = recording title (17 px w600). Actions vary by mode (see below).
2. **Cost bar** (only if cost > 0): "Cost: $0.0123", 12 px muted on surface, bottom hairline.
3. **Audio player bar** (surface). Seek slider (3 px track, 6 px thumb, primary). Expanded: position/duration labels, then speed pill ("1.0x"), skip-back, 44 px primary circle play/pause, skip-forward. Compact (after scrolling 80 px down; returns after 60 px up): one row with "pos / dur", speed, skip, 32 px play, skip. Note: the skip icons are the Material "10" icons but they skip 15 s.
4. **Body**, depending on state:

| State | What shows |
|---|---|
| Loading | Centered spinner |
| No transcript | `transcribe` icon 64 px, "No transcript yet", primary button "Transcribe" (mic icon). If the last attempt failed: "Last attempt failed: …" in red. Missing key → snackbar "Please set your OpenAI/Meta API key in Settings". |
| Transcribing | Progress indicator: phase icon 48 px breathing between 60–100% opacity (hourglass → scissors "splitting" → cloud upload → sparkles "processing" → merge), 6 px progress bar (indeterminate while the server works), phase label, "NN%", "Elapsed: mm:ss", and "X/Y chunks done (parallel)" for long recordings. |
| Transcript ready | Speaker legend → summary block → tags row → segment list → bottom action bar (below) |

- **Speaker legend** (surface strip): coloured 10 px dot + name + small pencil per speaker; tap to rename ("Rename Speaker" dialog).
- **Summary progress** (while summarizing): card with breathing sparkles icon, indeterminate bar, "Generating summary...", elapsed time.
- **Summary card** (surfaceElevated, radius 12): header "Summary" (12 px w600) + copy icon (only when expanded) + chevron that rotates; body max 160 px tall, scrolls, selectable. Collapsed by default.
- **Tags row**: tag chips (primary 12% fill, × to delete), an action chip "Tag" / "Retag" / "Tagging..." with sparkles icon, and a "+" chip that opens the "Add Tags" sheet (tap to multi-select configured tags, or "Or create a new tag", button "Add N tags").
- **Segment tile**: 3 px × 48 px speaker-colour bar, speaker name in speaker colour (13 px w600), "mm:ss - mm:ss" (12 px muted), text 14 px / line-height 1.5. Search matches are highlighted with a primary background and white bold text.
- **Bottom action bar** (surface, top hairline): three GlassCard buttons — "Summarize" (sparkles), "Chat" (speech bubble), "Export" (share).

**Modes**
| Mode | How to enter | AppBar | Segment behaviour |
|---|---|---|---|
| Normal | default | edit (pencil), search | Tap = seek and play. Long-press (500 ms) = enter select mode. Double-tap = select a word (system menu + "Copy All"). |
| Search | search icon | text field "Search transcript...", close icon | List filters to matching segments (text or speaker name) |
| Edit | pencil (hidden while transcribing) | check icon to finish; title is underlined, tap to rename inline | Segments become outlined cards with a selection circle. Tap the text = edit inline. Long-press the text = split at the middle. Long-press the speaker name = rename speaker. Select exactly 2 → a bar appears: "Merge Segments" (enabled only if adjacent, else "Select adjacent segments") → confirm dialog. |
| Select | long-press a segment | X, "N selected", copy, select all (toggles) | Tap anywhere on a card toggles it. Bottom action bar hidden. Copy → snackbar "N segments copied". |

Back button order: leave select mode → drop keyboard focus → leave screen.

**Sheets**: "Generate Summary" (model dropdown + "Summarize" button; missing key → snackbar "Please provide your … API key in Settings"); "Export Format" (Plain Text .txt, SubRip .srt, WebVTT .vtt, PDF .pdf) then "Export as X" (Save to device / Share).

#### 3.5 Chat — `lib/features/chat/screens/chat_screen.dart`

Purpose: ask questions about one recording.
- AppBar (surface): "Chat" + a compact model dropdown in a small bordered pill on the right.
- Optional "Session cost: $…" bar.
- Messages: user bubbles on the right, solid primary, radius 16 with a 4 px bottom-right corner; AI bubbles on the left, glass fill + hairline border, 4 px bottom-left corner, with a 28 px circle avatar (robot icon in secondary colour). While streaming, the AI bubble shows "..." until the first text arrives.
- Input bar (surface): pill text field (radius 24) "Ask about this recording...", 1–4 lines; 40 px circular send button (primary, up-arrow) that turns into a spinner on primary-muted while sending.
- States: loading (spinner), error loading (red text), send error (snackbar "Error: …" for 5 s). There is **no empty-state message** for a new chat — the list is just blank.

#### 3.6 Settings — `lib/features/settings/screens/settings_screen.dart`
Dialog: `lib/features/settings/widgets/custom_model_dialog.dart`

One long scrolling page. Section headers are uppercase, 13 px w600, letter-spacing 0.5, secondary text; each section's content is a GlassCard. Every change saves immediately and flashes a 1-second floating snackbar "Settings saved".

| Section | Contents |
|---|---|
| THEME | 4 rows; each has a 32 px swatch (theme background with primary + secondary stripes), name, check on the selected one |
| API KEYS | OpenAI API Key, AWS Bedrock API Key, Meta API Key (hint: "For Muse Voice Transcribe. Get a key from dev.meta.ai"), each a hidden field with a show/hide eye; AWS Bedrock Region dropdown |
| DEFAULTS | Amber warning banner "Notification permission needed to show recording status" + "Grant" (only when not granted; rechecks when the app resumes). Default Chat Model, Default Summary Model, Transcription Model dropdowns. Toggle "Auto-transcribe after recording". "Parallel chunks" slider 1–15 with value and help text. Toggle "Auto-tag after transcription". Default Tag Model dropdown. Toggle "Allow AI-suggested tags". Configured Tags: chips with ×, "Add a tag..." field + add button, "Existing tags" chips (tap to add to config, × to delete everywhere), "Re-tag all recordings" outlined button → confirm dialog → progress bar "Re-tagging N / M..." → result box "Re-tagging complete · N / M tagged · $cost" + Dismiss |
| CUSTOM MODELS | Help text; list of custom models (name, ID, "$x in / $y out per 1M tokens", edit, delete); "Add custom model" button → dialog with AWS Bedrock model ID, Display name (optional), Input $ / 1M, Output $ / 1M, inline red error |
| TAG PROMPT | Multiline field (8–12 lines), label mentions `{{transcript}}` and `{{tags}}`, "Reset to default" with confirm |
| SUMMARIZATION | Same pattern, `{{transcript}}` placeholder |
| STORAGE | "Storage Folder" + "Change" (system folder picker); shows path or "Default location" |
| BACKUP & RESTORE | Export / Import (zip) buttons; Export Settings / Import Settings (JSON) buttons; each with explanatory text. Progress dialog: "Exporting Backup" / "Restoring Backup" with progress bar and label, then "Complete" (check) or "Error" (red icon). Restore ends with "Restore complete. Please restart the app to load your data." + "Restart App". |
| USAGE | Tappable card "View API Usage & Costs" → `/usage` |
| ABOUT | "Open source licenses" (system licence page) + FFmpeg LGPL text |

States: loading spinner, error text.

#### 3.7 API Usage — `lib/features/settings/screens/usage_stats_screen.dart`
- AppBar "API Usage".
- "Total Spend" big card (28 px w700, primary). Two cards: OpenAI (secondary), Bedrock (warning). Three cards: Transcription (info), Chat (success), Summary (error). Cards: glass fill, radius 12, border in the card's colour at 30%. Amounts shown to 4 decimals.
- "Recent Activity": up to 50 rows (icon, "operation · model", "M/D HH:MM · provider", cost in secondary).
- States: loading, "Failed to load usage data", "No API usage yet".
- Gaps today: no Meta card and no Tagging card, although both are logged.

#### 3.8 Tutorial — `lib/features/tutorial/screens/tutorial_screen.dart`
Static list. Section titles in primary (16 px w700): Recording, Home Screen, Folders, Transcript Viewer, Audio Player, Tags, AI Chat, Import & Backup, Settings & Configuration. Each item: 36 px primary-tinted rounded square with an icon, bold action line ("Long-press a recording"), muted description. Content must stay in step with the real gestures.

#### 3.9 Onboarding — `lib/features/onboarding/screens/onboarding_screen.dart`
Pages: `lib/features/onboarding/widgets/onboarding_*_page.dart`

Shown on first launch only. Swiping is disabled; navigation is by buttons. Bottom area: page dots (active dot stretches to 24×8 primary, others 8×8 border colour), "Back" outlined button (from page 2), "Next" primary button (2× wider), which becomes a green "Get Started" on the last page. Every page has a staggered entrance (fade + slight upward slide, 400 ms, delays 150–500 ms).

| # | Page | Contents | Can advance when |
|---|---|---|---|
| 1 | Welcome | 72 px mic icon (pops in with a slight overshoot), "Holo" 32 px bold, tagline "Record, transcribe, and chat with your voice notes using AI.", GlassCard with 5 feature rows | always |
| 2 | API Keys | "API Keys", data-use disclosure card (audio goes to the chosen transcription provider; transcript text to OpenAI and/or AWS; keys encrypted; "See the Privacy Policy for details." — plain text, not a link). OpenAI key card with amber "Recommended" badge, hint "sk-...", "Validate Key" button (spinner while checking), result "Key validated" (green) or red error, or "You can skip this and add it later in Settings." AWS Bedrock key card with grey "Optional" badge. No Meta key here. | key left empty, or key validated |
| 3 | Permissions | "Permissions", "Grant access so Holo can record and notify you." Tiles: Microphone (red "Required" badge) and Notifications (amber "Recommended" badge). Each tile: 44 px icon square (turns into a green check when granted), title, subtitle, "Grant" text button or green check. Rechecks when returning from system settings. | microphone granted |
| 4 | Storage | "Storage", "Choose where your recordings are saved.", folder card showing the path or "Default (internal app storage)", "Choose Folder" + reset (×), info card | always |
| 5 | Done | 88 px green circle with check, "You're all set!", "Holo is ready. Start recording your first note." | "Get Started" saves keys/folder and goes Home |

---

### 5. Surfaces outside the app UI

#### 5.1 Recording notification
Code: `lib/features/recording/services/recording_notification.dart`, actions handled in `lib/features/recording/services/headless_recording_controller.dart`.
- Foreground service, type `microphone` + `dataSync`, ongoing (the user cannot swipe it away while recording).
- Channel: id `holo_recording`, name **"Recording"**, description **"Shown while Holo is recording audio."**
- Title: **"Taking notes..."**
- Body: elapsed time `hh:mm:ss`, or `Paused  hh:mm:ss` (two spaces).
- Buttons: **Pause** / **Resume**, **Stop** (saves), **Delete** (discards the recording and file).
- Tapping the body opens the app on `/record`.

#### 5.2 Background-work notification
Code: `lib/core/services/background_work_keeper.dart`.
- The same foreground service is reused while transcription, summary or tagging runs after recording has stopped (type `dataSync`), so Android doesn't kill the work.
- Title **"Holo"**; tap opens the recording when every job is about one recording, else Home.
- One button, **"Stop transcribing"**, while the job it names is a transcription that can be stopped; it stops only that job. No buttons otherwise.
- Body: one job's text — "Transcribing <title>…", "<title>: <progress label>", "Tagging <title>…", "Generating summary…", "Preparing transcription…" — or "N tasks running".

#### 5.3 Home-screen widgets
Layouts: `android/app/src/main/res/layout/widget_record_button.xml`, `widget_recent_recordings.xml`. Logic: `android/app/src/main/kotlin/com/holo/assistant/RecordWidgetProvider.kt`, `RecentRecordingsWidgetProvider.kt`. Data sync: `lib/features/widgets/services/widget_data_service.dart`.

| Widget | Size | Look | Behaviour |
|---|---|---|---|
| **Quick Record** ("Start or stop recording with one tap") | 1x1, not resizable | Rounded rect `#DD1E1E2E` (dark navy, 87% opaque), radius 16 dp, white mic icon; turns into a red `#FF4444` square stop icon while recording | Tap toggles recording. The app briefly comes forward and then goes back to the background. Second tap always stops and saves. |
| **Recent Recordings** ("View your recent recordings") | 4x3 target (min 250×180 dp), resizable | Same background, 12 dp padding. Header: "Holo" (white, 16 sp bold) + 32 dp mic/stop button. Up to 5 rows: title (`#EEEEEE` 13 sp, 1 line), duration "Xm Ys" (`#AAAAAA` 12 sp), date "MM/DD" (`#888888` 11 sp). Unused rows hidden. | Header button toggles recording; row tap opens that transcript. |

Widgets are **hard-coded dark** and do not follow the in-app theme. They are classic `RemoteViews` layouts (only simple Android views; no blur, no custom fonts). There is no empty state — with no recordings only the header shows.

#### 5.4 Permission prompts
- Microphone: asked on onboarding page 3 and again when the Recording screen opens if missing.
- Notifications: onboarding page 3, Settings banner, and automatically when a recording starts.
- Storage folder: the system folder picker (onboarding page 4, Settings → Storage, export "Save to device").
- Manifest permissions: RECORD_AUDIO, INTERNET, READ_MEDIA_AUDIO (and legacy storage up to API 32), POST_NOTIFICATIONS, FOREGROUND_SERVICE, FOREGROUND_SERVICE_MICROPHONE, FOREGROUND_SERVICE_DATA_SYNC, WAKE_LOCK.

---


## How it's built

Added 2026-11-22. A short map of how the app works inside. The code is the truth; check it before relying on a detail.

### Stack
- Flutter / Dart. Android, and an iPhone build in progress (iOS 26+). The iPhone re-implements the Android pieces in Swift (ios/Runner): Import, Mail report, job notifications, saving to a Files folder, free space, background work (BGContinuedProcessingTask with iOS's own progress and stop button). Differences on iPhone: Restore reloads holo in place ("Reload holo"); recordings always stay in holo's own storage; jobs stop when holo is swiped away (open holo and tap Retry); home-screen widgets, lock-screen recording controls and phone AI are not built yet.
- State: Riverpod 2.6. Database: drift (SQLite, file `holo.sqlite`). Routing: go_router. HTTP: dio.
- Recording: `record` (AAC-LC 44.1 kHz). Recording quality setting: Standard = mono 64 kbps (default), High = stereo 128 kbps.
- Playback: just_audio. Audio processing: `ffmpeg_kit_flutter_new_audio` (LGPL build, audio-only; FFmpeg stays as separate dynamically linked .so files and the app's licence page names FFmpeg, LGPL-3.0 and where to get the source).
- Recording notification and background work: `flutter_foreground_task` (foreground service of type microphone while recording, a separate one while jobs run).
- Phone AI (opt-in, 1.1.8): sherpa_onnx (pinned 2.0.1) for voice activity detection, speech recognition and speaker detection; LiteRT-LM for the small language model.

### Editable data, not code
- `assets/config/`: what the app runs on: `models.json` (models, prices, input limits, retired ids and their replacements), `providers.json` (provider facts), `app.json` (tuning numbers and limits), `prompts/*.md` (one file per AI prompt).
- `assets/text/`: words people read: `help_en.json` (How to use holo) and `app_en.arb` (on-screen wording, via gen_l10n).
- One loader (`lib/config_files.dart`) reads every file at startup; content tests and goldens pin them. A bad file never stops the app starting.

### Code layout
- `lib/core/`: api (one client per provider behind `TranscriptionClient` / text-model interfaces, `ProviderRegistry`), config, database (tables in `app_database.dart`, queries as extensions in `*_queries.dart`, migrations in `app_database_migrations.dart`), router, services, theme, motion, audio (`AudioTools`), local_ai (phone AI engines), utils, shared widgets.
- `lib/features/<area>/` with `screens/`, `widgets/`, `providers/`, `services/`: home, recording, transcription, chat, library (Ask across recordings), settings, onboarding, backup, tutorial (Help pages and their live demos), local_ai (phone AI), voices (voice profiles), widgets (home-screen widget sync).
- Native Android in `android/app/src/main/kotlin/com/holo/assistant/` (MainActivity, widgets, restart activity, intent token). Plugins are registered by hand in MainActivity.

### Routes
`/` Home · `/onboarding` · `/record` · `/transcript/:recordingId` · `/chat/:recordingId` · `/ask?q=&scope=&view=past` (Ask across recordings) · `/settings` (and its sub-pages) · `/usage` · `/tutorial` (How to use holo).

### Data
- Tables: recordings, transcripts, transcript_segments, chat_messages, usage_logs, recording_tags, library_threads, library_messages, plus tables for voice profiles and transcripts held during Transcribe again. Schema is at v13 (1.1.8).
- Recording rows are written at Stop; a journal of in-progress file paths lets the next start recover a recording cut off by a process kill as "(recovered)".
- usage_logs keeps each AI call's model, provider and cost; deleting a recording removes its transcript, segments, chat and usage rows.
- API keys live in Android secure storage and never go into settings exports or backups.
- Backups are a zip with `holo.sqlite`, the audio (stored, not compressed), a manifest and the voice profiles; zip work runs in a background isolate.

### Transcription
- Long recordings are split with FFmpeg (`-c copy`, no re-encode) into parts sized per provider (`maxChunkSeconds`, `maxConcurrentRequests`, `maxUploadBytes`), sent in parallel, then merged. Each part is converted to the provider's format just before upload and deleted after.
- Providers: Gemini (default), OpenAI (gpt-4o-transcribe-diarize), Meta Muse Voice Transcribe (WAV only, at most 6 parallel requests), Deepgram Nova-3 (`language=multi`), and the phone.
- Providers label speakers per request, so labels are linked across parts (OpenAI known-speaker references from the first part, else a text-model linker). Saved voice profiles are matched by sending reference clips ahead of the audio, or on the phone by speaker embeddings.
- Retries honour `Retry-After`, else back off 5/10/20 s. Every AI send needs the user's data-use consent.

### Text AI
- Native providers first: OpenAI, Anthropic, Gemini, Meta, AWS Bedrock (Converse API, global inference ids, regional host), OpenRouter (Mistral, DeepSeek), and user-added OpenAI-compatible custom models.
- Only chat uses prompt caching; one-off requests (summaries, tags, gists, Ask's pick step) ask providers not to cache.
- An unknown model id is never routed; it fails with a clear error.
- Ask across recordings first picks recordings from a short index line each, then reads up to 5 picks whole within a token budget (the smaller of Ask's own cap and the model's input limit), and says on screen when some picks didn't fit.
- Prepare older recordings (the card in Ask across recordings) has Stop preparing while it runs, on the phone or in the cloud: no recording starts after it, and prepared ones keep their gists. On the phone the request running is cancelled, but the model finishes reading it first, so the card and notification say "Stopping… the model finishes reading this recording first" until it ends (cloud: "Stopping… recordings already sent finish first"); then a toast says "Stopped. 3 of 10 prepared; the rest can be prepared later." The notification has no Stop button.

### Platform details
- While a recording, model download or background job runs, MainActivity keeps the Flutter engine alive when the activity closes (Back or swipe from Recents).
- Widget and notification intents carry a per-install random token; MainActivity ignores toggles without it. Deep linking is off; only `/`, `/record` and `/transcript/<id>` are accepted as start routes.
- The foreground service starts before the microphone; if Android refuses it, nothing records.
- Restart after restore uses a small activity in its own process that relaunches the app.
- The privacy policy is shown in the app from one Dart source; docs/PRIVACY.md is generated from it and a test fails if they drift.
