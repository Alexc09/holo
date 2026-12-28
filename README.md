<h1 align="center">holo</h1>

<h3 align="center">Notes from every conversation, set up your way</h3>

<p align="center">
  A highly customizable note-taking app for Android and iPhone. Record a meeting, a lecture or a call, and holo writes the transcript with speakers, a summary, tags and answers. Use your own AI keys, or run it all on your phone. No account, no holo server.
</p>

<p align="center">
  Android 7.0+ and iOS 26+ · Open source (MIT) · <a href="https://github.com/Alexc09/holo/releases/latest">Download the Android APK</a> or <a href="#build-it-yourself">build it yourself</a> · <a href="https://www.useholo.app">useholo.app</a>
</p>

<p align="center">
  <img src="docs/images/hero.webp" alt="Three holo screens: Home with this week's recordings and the Record button, the recorder at 12:48 with Pause and Stop and save, and the transcript of Weekly product sync with lines from Emma and Daniel.">
</p>

## Knows who said what.

Every recording becomes a transcript with timestamps and a label for each speaker. On Android, recording keeps going with the screen off, and you can pause or stop from the notification. Tap a line to jump the audio there.

Save someone's voice once in Voice profiles, and new recordings put their name on their lines. In the cloud, holo sends a short clip of each saved voice ahead of the audio. On the phone, it compares voiceprints from [3D-Speaker CAM++](https://github.com/modelscope/3D-Speaker).

<img width="680" src="docs/images/speakers.webp" alt="A transcript of Weekly product sync where Emma and Daniel were matched from voice profiles, and Settings, Voice profiles with Emma, Daniel and Sarah.">

## Notes you don't have to write.

Each recording gets a summary with key points, decisions and action items, a one-line gist under its title, and up to 5 tags. Tags come from your own list, plus new ones the AI suggests if you allow it. You can change the prompts in Settings.

The summary can come from a cloud model, or from a small model on your phone that was [fine-tuned for holo](#the-model-on-your-phone). On the phone, a long recording is done in parts (about 15 minutes for tags, 12 for a summary), and the parts are combined.

<img width="680" src="docs/images/summaries.webp" alt="The summary of Weekly product sync written by Gemini 3.5 Flash-Lite, and Home with a one-line gist under each recording and the menu that opens when you hold one: Select, Rename, Move to folder, Tags, Share and Delete.">

## Find the line you remember.

Search every transcript and summary at once. Narrow it down by folder, tag or speaker, and tap a result to open the recording at that line.

<img width="680" src="docs/images/search.webp" alt="Search for offline with Folder, Speaker and Tag filters and the matching lines, and a transcript opened at the line that was tapped.">

## Ask all your recordings.

Ask one recording in its Chat tab, or many at once in Ask across recordings. Every answer lists its sources, and a tap on a source opens the recording at that line. While the model thinks, you see for how long, and its latest thoughts if the provider shares them.

When the transcripts in scope are short enough (about 80,000 tokens in total), holo sends them all. Otherwise the model first picks up to 5 recordings from a list of their titles, gists and tags, and answers from those.

<img src="docs/images/ask.webp" alt="Ask across recordings answering What did we decide on the budget? with two sources. Next to it, a chat about one recording where the model has been thinking for 12 seconds and shows its thoughts, and the transcript opened at a cited line.">

## Your keys, or your phone.

Paste in a key from OpenAI, Google Gemini, Anthropic, Meta, Deepgram, OpenRouter or AWS Bedrock. You pay the provider directly; holo takes no cut. You can also add your own Bedrock or OpenRouter models with their prices.

Or run it on the phone, free and offline. About 1.06 GB of models do the work:

- **Speech to text:** [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) with Silero VAD and X-ASR (Mandarin and English), or SenseVoice for Japanese, Korean and Cantonese.
- **Speakers:** pyannote segmentation 3.0 splits the turns, and CAM++ groups them by voice.
- **Summaries, tags and gists:** holo's fine-tuned Qwen3.5 0.8B, or LFM2.5 1.2B, with [LiteRT-LM](https://github.com/google-ai-edge/LiteRT-LM), on the CPU or the GPU on Android and on the CPU on iPhone.

Chat and Ask still need a cloud key. AI on the phone needs Android 8.0 or newer on a 64-bit ARM phone, or an iPhone with iOS 26 or newer.

<img src="docs/images/choose.webp" alt="Settings, API keys with Google Gemini connected and Add key for the other providers. Next to it, Settings, Local inference with the downloaded speech models, and further down the CPU or GPU choice for tags, gists and summaries, with an Adreno 740 found.">

## See what it costs.

holo logs every request with its cost. See your spend by provider or by task, for 7 days, 30 days or all time. Prices live in one file, [assets/config/models.json](assets/config/models.json).

<img src="docs/images/costs.webp" width="320" alt="API usage: 10 h 14 min recorded this week for $0.33 across 13 recordings, minutes per day, and the cost per provider.">

## Make it yours.

Most of holo can be set the way you work:

- **Prompts.** Edit the summary and tagging prompts, with `{transcript}`, `{speakers}` and `{allowed_tags}` filled in for you. Reset to the default any time.
- **A model for each job.** Pick one for transcripts, summaries, chat, and tags and gists, with each one's price per hour shown in the menu.
- **Tags.** Keep your own tag list, and choose whether the AI may suggest new ones.
- **Language.** AI notes follow the recording's language, or one you choose.
- **Automation.** Transcribe, summarize and tag after each recording, and have holo ask which saved people spoke.
- **Speed.** Send a long recording in 1 to 15 parallel parts. On the phone, set the CPU cores and how voice and speaker detection work.

<img src="docs/images/customize.webp" alt="Settings, Prompts with the summary and tagging prompts; the Transcription model menu with X-ASR, Gemini 3.5 Transcribe, Gemini Transcribe 1 at $0.19 an hour, GPT-4o Transcribe, Muse Voice Transcribe and Deepgram Nova-3; and Models and defaults with the Automation switches and Parallel chunks set to 15.">

## The model on your phone

The phone's summaries, tags and gists come from [Qwen3.5 0.8B, fine-tuned for holo](https://huggingface.co/alexc09/Qwen3.5-0.8B-Tags-Gist-Summary-LiteRT). It is a full fine-tune of all its weights on 21,197 examples from 9,967 recordings, in English, Chinese, Japanese, Korean, Spanish and French ([dataset](https://huggingface.co/datasets/alexc09/voice-recording-transcripts-tags-summaries)). Against the base model and LFM2.5 1.2B, with the phone files run on a server CPU and GPT-6.2 Sol as the judge:

<table>
  <tr>
    <td width="50%"><img src="docs/images/model-tags.png" alt="Tag F1 on 500 short recordings: fine-tuned Qwen 0.491, LFM2.5 0.160, base Qwen 0.126. In Tag list only mode: fine-tuned Qwen 0.708, base Qwen 0.270, LFM2.5 0.246."></td>
    <td width="50%"><img src="docs/images/model-summaries.png" alt="Summary quality on 98 recordings, judge score 1 to 5. Faithful: fine-tuned 2.69, base 2.06, LFM2.5 2.20. Covers the key points: 4.41, 2.18, 2.34. Right language: 4.90, 3.32, 4.47."></td>
  </tr>
</table>

Time on a Galaxy S23 Ultra, from the model card:

| Job | On the GPU | On the CPU (4 threads) |
|---|---:|---:|
| Tags for a 1-hour recording | **1:19** | 3:37 |
| Tags for a 4.9-hour recording | **3:22** | 12:49 |
| Summary of a 1-hour recording | **2:45** | 7:39 |

The three jobs together used 5% of the battery on the GPU and 10% on the CPU. Its summaries can still mix up facts, so each summary says which model wrote it. The [model card](https://huggingface.co/alexc09/Qwen3.5-0.8B-Tags-Gist-Summary-LiteRT) has every test.

## Also in there

- **Works in the background.** On Android, transcripts, summaries, answers and tags keep running when you lock the phone or open another app. A notification shows what is running, and tells you when a transcript or summary is done.
- **Export.** Plain text, subtitles (.srt, .vtt), a PDF with the summary, or the audio.
- **Import audio.** m4a, mp3, wav and more.
- **Edit the transcript.** Fix words, split or merge lines, rename speakers, and copy lines with their names.
- **A proper player.** Skip 10 seconds, play at 0.1× to 3×, and scrub along the waveform.
- **Backup.** One .zip with your settings, recordings, transcripts, summaries and voice profiles. API keys are never included. A restore switches over only once everything is ready, so if it can't finish, your library stays as it was.
- **Recording quality.** Standard mono (about 29 MB an hour) or High stereo.
- **Seven themes.** Light, Pastel Sky, Pastel Candy, Iris, Dark, Midnight and Opal.
- **Help with live demos.** Settings › How to use holo shows every gesture on the app's real screens.

## Others

| | |
| --- | --- |
| Internet | Used to reach the AI providers you set up, and to download the phone models when you choose them. |
| Your data | Recordings, transcripts, summaries and settings stay on the phone. They leave only for the provider you picked, straight to it. See [docs/PRIVACY.md](docs/PRIVACY.md). |
| API keys | Encrypted with the Android Keystore, or kept in the iPhone's Keychain. Each key is only sent to its own provider. |
| Ads, accounts, analytics | None. |
| Runs on | Android 7.0 or newer; AI on the phone needs Android 8.0 or newer on a 64-bit ARM phone. iPhone with iOS 26 or newer. |
| App language | English. |
| Download | Android: an [APK](https://github.com/Alexc09/holo/releases/latest) of about 220 MB. iPhone: not in the App Store yet, so [build it yourself](#iphone). The phone models download inside the app. |

---

# Build it yourself

holo is written in [Flutter](https://flutter.dev), with some Kotlin on Android and Swift on iPhone.

### Android

You need Flutter 3.44, JDK 17 and the Android SDK. With a phone connected:

```bash
git clone https://github.com/Alexc09/holo.git
cd holo
flutter run
```

A release build needs your own signing key. Put a `key.properties` file in `android/`:

```properties
storeFile=../keystore.jks
storePassword=<password>
keyAlias=<alias>
keyPassword=<password>
```

Then run `flutter build apk --release`.

### iPhone

You need Flutter 3.44, Xcode, [CocoaPods](https://cocoapods.org) and [Git LFS](https://git-lfs.com) (`brew install cocoapods git-lfs`). Then:

```bash
flutter pub get
cd ios && pod install
open Runner.xcworkspace
```

In Xcode, pick your own team under Signing & Capabilities, choose an iPhone with iOS 26 or newer, and press Run.

After a database change, run `dart run build_runner build --delete-conflicting-outputs`.

The phone models are not in this repository; the app downloads them when you choose them.

## Licence

holo's code is under the [MIT licence](LICENSE).

The phone models keep their own licences:

- **Silero VAD**: [MIT](https://github.com/snakers4/silero-vad/blob/master/LICENSE)
- **X-ASR**: [Apache-2.0](https://github.com/Gilgamesh-J/X-ASR/blob/main/LICENSE)
- **SenseVoice**: [FunASR Model Licence 1.1](https://github.com/modelscope/FunASR/blob/main/MODEL_LICENSE)
- **pyannote segmentation 3.0**: [MIT](https://huggingface.co/csukuangfj/sherpa-onnx-pyannote-segmentation-3-0/blob/9403a6902bb58e3d5ae8c7e77c3422de279db2e0/LICENSE)
- **3D-Speaker CAM++**: [Apache-2.0](https://github.com/modelscope/3D-Speaker/blob/main/LICENSE)
- **Qwen3.5 0.8B (fine-tuned)**: [Apache-2.0](https://huggingface.co/alexc09/Qwen3.5-0.8B-Tags-Gist-Summary-LiteRT/blob/faac48326a7a36375f8f39ccc90149c7ecab87d5/LICENSE)
- **LFM2.5 1.2B**: [LFM Open License v1.0](https://huggingface.co/litert-community/LFM2.5-1.2B-Instruct/blob/9319c661d4924d27f0289315da786b29ceefe685/LICENSE)

The bundled Inter and Figtree fonts are under the SIL Open Font License, and FFmpeg under LGPL-3.0.

<sub>holo isn't affiliated with any AI provider. The people and recordings in the pictures are made up. Only record people who know and agree.</sub>
