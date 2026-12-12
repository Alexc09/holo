<h1 align="center">holo</h1>

<h3 align="center">Be there. holo remembers.</h3>

<p align="center">
  You talk. holo takes the notes. No account. Use your own AI keys or AI on your phone.
</p>

<p align="center">
  Android 7.0 or newer · Open source (MIT) · <a href="https://github.com/Alexc09/holo/releases/latest">Download the APK</a> or <a href="#build-it-yourself">build it yourself</a>
</p>

<p align="center">
  Website: <a href="https://www.useholo.app">useholo.app</a>
</p>

<p align="center">
  <img src="docs/images/hero.webp" alt="Three holo screens: Home with this week's recordings and the Record button, the transcript of Weekly product sync with lines from Emma and Daniel, and the same recording's summary with its key points.">
</p>

## Subtitles for real life.

Every recording gets a transcript with timestamps and a name for each speaker. Recording keeps going with the screen off, and you can pause or stop it from the notification.

In the cloud, holo uses your own key for OpenAI GPT-4o Transcribe, Gemini 3.5 Transcribe, Meta Muse Voice Transcribe 1.0 or Deepgram Nova-3. Long recordings are cut with FFmpeg into parts that are sent at the same time, and the speakers are linked across the parts.

On the phone, holo uses [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx): Silero VAD finds the speech, X-ASR (Mandarin and English) or SenseVoice writes it down, and pyannote segmentation 3.0 with 3D-Speaker CAM++ tells the speakers apart.

<img src="docs/images/transcript.webp" alt="The recorder at 12:48 with Pause and Stop & save buttons, and a transcript with lines from Emma, Daniel and Sarah, each with its time.">

## Set voice profiles.

Save someone's voice once, and new recordings recognize them. In the cloud, holo sends short clips of each saved voice ahead of the audio. On the phone, it compares CAM++ voiceprints.

<img src="docs/images/voices.webp" alt="The same transcript twice: first with Speaker A and Speaker B, then with Emma and Daniel matched from voice profiles. Next to it, Settings, Voice profiles with Emma, Daniel and Sarah.">

## Get the TL;DR.

Each summary has the key points, decisions and action items. Every recording gets a one-line gist under its title, and tags from your own list plus ones the AI suggests.

On the phone, a [Qwen3.5 0.8B model fine-tuned for holo](https://huggingface.co/alexc09/Qwen3.5-0.8B-Tags-Gist-Summary-LiteRT) writes the tags, gists and summaries. It runs with [LiteRT-LM](https://github.com/google-ai-edge/LiteRT-LM) on the phone's CPU or GPU. LFM2.5 1.2B is a second choice. A long recording is tagged in parts of about 15 minutes, and the parts' tags are combined.

<img src="docs/images/summary.webp" alt="The summary of Weekly product sync with key points and decisions, and Home with the menu that opens when you hold a recording: Select, Rename, Move to folder, Tags, Share and Delete.">

## Find the exact words said.

Search every transcript and summary at once. Narrow it down by folder, tag or speaker, and tap a result to open the recording at that line.

<img src="docs/images/find.webp" alt="Search for offline with Folder, Speaker and Tag filters and the matching lines, and a transcript opened at the line that was tapped.">

## Ask across all your recordings.

Ask a question about many recordings at once. Every answer lists its sources, and a tap on a source opens the recording at that line.

When the transcripts are short enough (about 80,000 tokens in total), holo sends them all. Otherwise the chat model first picks up to 5 recordings from a list of their titles, gists and tags, and then answers from those.

<img src="docs/images/ask.webp" alt="Ask across recordings: the answer to What did we decide on the budget? with two sources. Next to it, a chat about one recording with its sources, and the transcript opened at a cited line.">

## See what every recording costs.

holo logs every request with its cost. See your spend by provider or by task, for 7 days, 30 days or all time. The prices are in one config file, [assets/config/models.json](assets/config/models.json).

<img src="docs/images/costs.webp" alt="API usage: 10 h 14 min recorded this week for $0.33 across 13 recordings, minutes per day, and the cost per provider.">

## Use what you already have.

Paste in a key from any of these providers, or run models on your phone. You pay the provider directly, and holo takes no cut.

| Provider | Models |
|---|---|
| OpenAI | GPT-4o Transcribe; GPT-6.2 Astra, GPT-6.2 Sol, GPT-6.1 Terra, GPT-6 Luna |
| Google Gemini | Gemini 3.5 Transcribe; Gemini 4 Carbon, Gemini 4 Argon, Gemini 4 Neon, Gemini 4 Hydrogen, Gemini 3.8 Flash, Gemini 3.5 Flash-Lite, Gemini 3.1 Flash-Lite |
| Meta | Muse Voice Transcribe 1.0; Meta Muse Wonder (preview), Meta Muse Spark 1.3, Meta Muse Ember |
| Anthropic | Claude Fable 5.2, Claude Opus 5.5, Claude Sonnet 5.5, Claude Haiku 5.5 |
| OpenRouter | Mistral Large 4, DeepSeek V4.1 Flash, plus any model you add |
| AWS Bedrock | Claude Fable 5.2, Claude Opus 5.5, Claude Sonnet 5.5, Claude Haiku 5.5, plus any model you add |
| Deepgram | Deepgram Nova-3 |

<img src="docs/images/providers.webp" alt="Settings, API keys with Google Gemini connected and Add key for the other providers. Next to it, one recording's summary written by Gemini 3.5 Flash-Lite and the same summary written on the phone by Qwen3.5 0.8B.">

### AI on your phone

Transcripts, tags, gists and summaries can also run on the phone, free and offline. The models are about 1.06 GB to download, and they need Android 8.0 or newer on a 64-bit ARM phone. Chat and Ask still need a cloud key. In Settings › Local inference, "Tags, gists and summaries run on" picks the CPU or the GPU.

<img src="docs/images/phone-ai.webp" alt="Settings, Local inference with the downloaded speech models, and the same page further down: Tags, gists and summaries run on CPU, Snapdragon 8 Gen 2, the GPU check that found an Adreno 740, and CPU cores set to 4.">

## There is no holo server.

Your recordings stay on your phone. They leave only when you use cloud AI, and then they go straight to the provider you picked. API keys are stored encrypted with the Android Keystore, and each key is only sent to its own provider. There is no account, no analytics, no crash reporting and no ads. The full policy is in [docs/PRIVACY.md](docs/PRIVACY.md).

## Also in there

- **Works in the background.** Transcripts and summaries keep running when you lock the phone, and a notification tells you when they are done.
- **Export anywhere.** Plain text, subtitles (.srt, .vtt), a PDF with the summary, or the audio.
- **Import audio.** Bring in recordings you already have: m4a, mp3, wav and more.
- **Easy backup.** One .zip with your settings, recordings, transcripts, summaries and voice profiles. API keys are never included.
- **Edit the transcript.** Fix words, split or merge lines, and copy lines with speaker names.
- **A proper player.** Skip 10 seconds, play at 0.1× to 3×, and scrub along the waveform.
- **Recording quality.** Standard mono (about 28 MB an hour) or High stereo.
- **Custom models.** Add any Bedrock or OpenRouter model with its prices, so costs stay tracked.
- **Seven themes.** Light, Pastel Sky, Pastel Candy, Iris, Dark, Midnight and Opal.
- **Help with live demos.** Settings › How to use holo shows every gesture on the app's real screens.

<img src="docs/images/themes.webp" alt="Settings, Appearance in the Midnight theme, with a preview card for Light, Pastel Sky, Pastel Candy, Iris, Dark and Midnight.">

## Others

| | |
| --- | --- |
| Internet | Used to reach the AI providers you set up, and to download phone models when you choose to. |
| Storage | Recordings, transcripts, summaries, chats, tags and settings are stored on the phone. Phone models are downloaded only when you choose them. |
| Android version | 7.0 or newer. Phone AI needs 8.0 or newer on a 64-bit ARM phone. |
| App language | English. |
| Download | An [APK](https://github.com/Alexc09/holo/releases/latest) of about 210 MB. |
| Package | com.holo.assistant |

---

# Build it yourself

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

The phone models are not in this repository. The app downloads them when you choose them.

## Install

Download the APK from the [Releases](../../releases) page and install it with adb:

```bash
adb install -r holo-1.1.9.1.apk
```

The package name is `com.holo.assistant`. You can also copy the APK to the phone and open it from a file manager, after allowing installs from unknown sources.

On first launch, a short setup asks for microphone and notification permissions, lets you choose which AI does transcripts and which does summaries and chat, and asks for the keys.

### Permissions

| Permission | Why |
|---|---|
| Microphone | Recording. Used only while a recording you started is running. |
| Notifications | The recording notification, and telling you when a transcript or summary is ready. |
| Foreground service | Keeps recording and transcription going with the screen off. |
| Internet | Reaching the AI providers you set up, and downloading phone models. |
| Audio files and storage | Importing audio you pick, and saving to a folder you choose. |

## Licence

MIT for the code. See [LICENSE](LICENSE).

Phone models keep their own licences:

- **Silero VAD**: [MIT](https://github.com/snakers4/silero-vad/blob/master/LICENSE)
- **X-ASR**: [Apache-2.0](https://github.com/Gilgamesh-J/X-ASR/blob/main/LICENSE)
- **SenseVoice**: [FunASR Model Licence 1.1](https://github.com/modelscope/FunASR/blob/main/MODEL_LICENSE)
- **pyannote segmentation 3.0**: [MIT](https://huggingface.co/csukuangfj/sherpa-onnx-pyannote-segmentation-3-0/blob/9403a6902bb58e3d5ae8c7e77c3422de279db2e0/LICENSE)
- **3D-Speaker CAM++**: [Apache-2.0](https://github.com/modelscope/3D-Speaker/blob/main/LICENSE)
- **Qwen3.5 0.8B (fine-tuned)**: [Apache-2.0](https://huggingface.co/alexc09/Qwen3.5-0.8B-Tags-Gist-Summary-LiteRT/blob/faac48326a7a36375f8f39ccc90149c7ecab87d5/LICENSE)
- **LFM2.5 1.2B**: [LFM Open License v1.0](https://huggingface.co/litert-community/LFM2.5-1.2B-Instruct/blob/9319c661d4924d27f0289315da786b29ceefe685/LICENSE)

The bundled Inter and Figtree fonts are under the SIL Open Font License, FFmpeg under LGPL-3.0 and the Lucide icon under ISC.

---

<sub>The people and recordings in the pictures are made up.</sub>
