<p align="center">
  <img src="docs/store/holo-icon-512.png" width="96" alt="holo app icon" />
</p>

<h1 align="center">holo</h1>

<p align="center">
  A voice recorder for Android that turns recordings into transcripts, summaries and a chat you can ask questions.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Platform-Android-3DDC84?logo=android&logoColor=white" alt="Android" />
  <img src="https://img.shields.io/badge/Flutter-3.44-02569B?logo=flutter&logoColor=white" alt="Flutter" />
  <img src="https://img.shields.io/badge/Version-1.1.0-purple" alt="Version 1.1.0" />
  <img src="https://img.shields.io/badge/License-MIT-blue" alt="License" />
</p>

<table align="center">
  <tr>
    <td align="center"><img src="assets/readme/home.jpg" width="240" alt="Home screen with the recordings list" /><br/><sub>Home</sub></td>
    <td align="center"><img src="assets/readme/hold-menu.jpg" width="240" alt="Quick menu after holding a recording" /><br/><sub>Hold a recording</sub></td>
    <td align="center"><img src="assets/readme/recorder.jpg" width="240" alt="Recorder sheet while recording" /><br/><sub>Recorder</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="assets/readme/summary.jpg" width="240" alt="A recording's summary tab" /><br/><sub>Summary</sub></td>
    <td align="center"><img src="assets/readme/transcript.jpg" width="240" alt="Transcript with lines by speaker" /><br/><sub>Transcript</sub></td>
    <td align="center"><img src="assets/readme/citations.jpg" width="240" alt="A chat answer with citation numbers and source cards" /><br/><sub>Chat</sub></td>
  </tr>
</table>

<p align="center"><sub>Screenshots from the 1.1.0 release build on an Android emulator.</sub></p>

## What it does

holo records audio on your phone. When you want a transcript, it sends the audio to a speech model you pick, using your own API key, and gets back the text split by speaker. From there you can read a summary, search the transcript, or ask questions about the recording in a chat.

There is no holo server and no account. Recordings, transcripts, summaries, chats and settings stay on the phone. Audio and text leave it only when you use an AI feature, and they go straight to the provider whose key you added.

## Features

### Recording

- Tap Record and the recorder slides up and starts at once. You can drag it up to full screen.
- Pause, resume, stop and save, or discard (discard always asks first).
- Recording keeps going in the background and with the screen off. A notification shows the time and has pause and stop buttons.
- You can also import audio files you already have (m4a, mp3, wav, aac, ogg, flac).
- Two home-screen widgets: a record button and a list of recent recordings.

Only record people who know and agree. Laws on recording vary by place.

### Home

- Pull the list down past the "Release to search" cue to search titles and the words inside transcripts.
- Swipe a recording left to delete it, with an Undo toast. Swipe it right to rename it.
- Hold a recording to open its quick menu (Select, Rename, Move to folder, Tags, Share, Delete). Keep holding, slide onto an item and let go to pick it, or let go first and tap.
- Folder chips run along the top. The "+ New folder" chip at the end makes a folder and opens it.
- Select several recordings to move, tag or delete them together, or drag a selection onto a folder chip.
- Sort by date, name or length, and filter by tag.
- The Library page lists every folder, smart lists such as "Needs a summary" and "Transcribing", and your tags.

### Inside a recording

A recording has three tabs under the player: Summary, Transcript and Chat. Tap a tab or swipe sideways.

- Transcript lines are colored by speaker. Tap a line to play from that moment; the playing line stays lit.
- Hold a speaker's name to hear five seconds of their voice. Tap a name to rename that speaker everywhere. If two speakers end up with the same name, holo offers to merge them.
- Long recordings are transcribed in parts, in parallel. holo keeps speaker labels consistent across the parts, and a Match speakers check lets you fix any it got wrong.
- Edit mode fixes text and splits or merges lines. Hold a line to select lines and copy them with speaker names.
- Search inside the transcript and step through the matches. On a long transcript or chat, a jump button takes you to the top or bottom.
- Summaries use the model you choose, and you see an estimated cost before one runs. The summary and tagging prompts can be edited in Settings.
- Chat answers questions about the recording. Answers carry numbered citations; tap one to jump to the line it came from.
- The player skips 10 seconds either way, plays at 0.5× to 2×, and can be scrubbed along the waveform.
- The ⋮ menu opens at the button: rename, move, add tags, rename speakers, regenerate the summary, transcribe again, suggest tags, see details and cost, clear the chat, or delete.
- The share icon copies the full transcript or the summary, or exports plain text, SubRip (.srt), WebVTT (.vtt) or a PDF with the summary.

### Citations

When an answer draws on the transcript, the model cites the lines it used, up to three per answer. Each number points to the moment in the recording where that was said. Tap a number or a source card to open that line in the Transcript tab, highlighted, with the player moved to the same moment. Back returns you to the chat.

<table align="center">
  <tr>
    <td align="center"><img src="assets/readme/citations.jpg" width="240" alt="A chat answer with citation numbers 1 and 2, above source cards for the lines at 1:22 and 1:42" /><br/><sub>An answer with its sources</sub></td>
    <td align="center"><img src="assets/readme/citation-jump.jpg" width="240" alt="The Transcript tab after tapping citation 1, with the line at 1:22 highlighted and the player at 1:22" /><br/><sub>After tapping 1: the line at 1:22</sub></td>
  </tr>
</table>

### Tags

After a transcript is ready, holo can tag the recording from a list of tags you set up. It can also suggest new tags if you turn that on. You can add or remove tags by hand at any time.

### Costs

Every AI request is logged on the phone with its model, size and cost, but none of your content. A "$0.23 spent" link next to the player shows what a recording has cost, job by job. Settings › API usage & costs shows totals by provider and task, and how much time you've recorded. Hold any model in a model list to see its price.

### Working in the background

Transcripts and summaries keep running when you switch apps or lock the phone. The notification shows progress, and a "Transcript ready" notification opens the recording when you tap it.

### Themes

Seven themes, picked in Settings › Appearance: Light, Pastel Sky, Pastel Candy, Iris, Dark, Midnight and Opal. With Android's "Remove animations" setting on, movement turns into short fades.

### Help

Settings › How to use holo walks through every gesture. Each page has a small live demo built from the app's real widgets, with an animated finger showing the tap, hold, swipe or pull.

### Backup

Export everything (recordings, transcripts, summaries, chats and settings) to a single .zip and restore it later. You can also export and import just your settings as a JSON file. API keys are never included in either.

## AI providers

holo uses API keys you get from each provider and paste in yourself. You need at least one speech-capable key (OpenAI, Gemini or Meta) to get transcripts. Recording works without any key.

| Provider | Used for | Models in the app |
|---|---|---|
| OpenAI | Transcripts, summaries, chat, tags | GPT-4o Transcribe; GPT-6.2 Astra, GPT-6.2 Sol, GPT-6.1 Terra, GPT-6 Luna |
| Google Gemini | Transcripts, summaries, chat, tags | Gemini 3.5 Transcribe; Gemini 4 Argon, Gemini 3.8 Flash, Gemini 3.5 Flash-Lite |
| Meta | Transcripts, summaries, chat, tags | Muse Voice Transcribe 1.0; Meta Muse Ember |
| Anthropic | Summaries, chat, tags | Claude Fable 5.1, Claude Opus 5.5, Claude Sonnet 5.5, Claude Haiku 5.5 |
| OpenRouter | Summaries, chat, tags | Mistral Large 4, DeepSeek V4.1 Flash, plus any model you add |
| AWS Bedrock | Summaries, chat, tags | The four Claude models, plus any model you add |

You can add custom models that run on AWS Bedrock or OpenRouter in Settings › Custom models.

## Privacy

- Recordings, transcripts, summaries, chats, tags, folders and settings are stored only on the phone, in holo's private storage (or a recordings folder you choose).
- API keys are stored encrypted, with a key held in the Android Keystore. Each key is sent only to the provider it belongs to.
- holo sends audio or transcript text only when you use an AI feature, and only to the provider you picked for it. Auto-transcribe is off until you turn it on.
- No analytics, no crash reporting, no ads, and no holo server.
- holo is left out of Android's cloud backup.

The full policy is in the app (Settings › About & privacy › Privacy policy) and in [docs/PRIVACY.md](docs/PRIVACY.md).

## Install

Download the APK from the [Releases](../../releases) page and install it with adb:

```bash
adb install -r holo-v1.1.0.apk
```

The package name is `com.holo.assistant`. Versions released under the app's earlier package name don't update in place; this one installs beside them.

You can also copy the APK to the phone and open it from a file manager, after allowing installs from unknown sources.

On first launch, a short setup asks for microphone and notification permissions, lets you choose which AI does transcripts and which does summaries and chat, and asks for the keys. You can skip the keys and add them later in Settings › API keys.

### Permissions

| Permission | Why |
|---|---|
| Microphone | Recording. Used only while a recording you started is running. |
| Notifications | The recording notification, and telling you when a transcript or summary is ready. |
| Foreground service | Keeps recording and transcription going with the screen off. |
| Internet | Reaching the AI providers you set up. |
| Audio files and storage | Importing audio you pick, and saving to a folder you choose. |

## Build from source

You need Flutter 3.44, Java 17 and the Android SDK. The app runs on Android 7.0 (API 24) and later.

```bash
git clone https://github.com/Alexc09/holo.git
cd holo
flutter pub get
flutter run
```

`flutter run` installs a debug build on a connected phone or emulator. To get an APK instead, run `flutter build apk --debug`, and it lands in `build/app/outputs/flutter-apk/app-debug.apk`.

Release builds need a signing key and fail without one. Put a `key.properties` file in `android/`:

```properties
storeFile=../keystore.jks
storePassword=<password>
keyAlias=<alias>
keyPassword=<password>
```

Then run `flutter build apk --release`. The APK lands in `build/app/outputs/flutter-apk/app-release.apk`.

After changing the database schema, regenerate the Drift and Riverpod code:

```bash
dart run build_runner build --delete-conflicting-outputs
```

## Tech stack

| Part | What it uses |
|---|---|
| Framework | Flutter 3.44, Dart 3.12 |
| State | Riverpod |
| Database | Drift (SQLite) |
| Recording | `record` (AAC-LC, 44.1 kHz, 128 kbps) |
| Playback | `just_audio` |
| Splitting long audio | FFmpeg (LGPL audio-only build) |
| Background work | `flutter_foreground_task` |
| Navigation | `go_router` |
| Key storage | `flutter_secure_storage` (Android Keystore) |

## License

MIT. See [LICENSE](LICENSE).

Bundled third-party parts keep their own licenses: the Inter and Figtree fonts (SIL Open Font License), FFmpeg (LGPL-3.0) and the Lucide icon (ISC).
