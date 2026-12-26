<!-- Generated from lib/features/settings/privacy_policy_copy.dart. Edit it there, then run
     UPDATE_PRIVACY_MD=1 flutter test --no-pub test/s4_privacy_policy_page_test.dart -->

# Privacy policy

_Last updated: 25 December 2026_

holo records your conversations and, with an AI provider you set up, turns them into transcripts, summaries and answers. This page explains what holo keeps, what it sends and to whom.

## The short version

- **No server.** holo has no server and no account to sign up for. The people who make holo never receive your recordings, transcripts, keys or anything else, unless you email them yourself (for example to report an AI reply).
- **Nothing tracks you.** No analytics, no crash reporting, no tracking and no ads.
- **Your data stays on your phone.** Recordings, transcripts, summaries, chats, tags, folders, voice profiles and settings are stored only on this phone.
- **You choose what is sent.** When you use an AI feature, holo sends what that feature needs straight from your phone to the AI provider you set up, using your own API key.

## What holo keeps on your phone

- **Recordings**: audio files in holo’s private storage, which other apps can’t read. If you pick a different recordings folder in Settings › Storage & backup, new recordings and imported audio are saved there instead.
- **Voice profiles**: the names and voice clips you save, in holo’s private storage. They’re included in backups, and sent only to your chosen cloud AI provider when a transcription uses them. When a long recording is sent in parts, the names also go to your tag model’s provider, which matches the speakers between the parts. With AI on the phone they never leave it. A voice can identify someone, so save only people who agree.
- **Transcripts, summaries, chats, tags and folders**: in a local database in holo’s private storage.
- **Settings, prompts and recent searches**: in holo’s private storage.
- **A cost log**: one line per AI request with the task, the model, its size (tokens or minutes) and the cost. It holds none of your content. Settings › API usage & costs is built from it.

holo is left out of Android’s automatic cloud backup, so your phone doesn’t copy this data to your Google account.

## Your API keys

holo works with API keys you get from each provider and paste in yourself.

- They are stored encrypted on your phone, in Android’s encrypted storage, locked with a key kept in the Android Keystore.
- Each key is sent only to the provider it belongs to, to sign your requests. It never goes anywhere else.
- The key of an OpenAI-compatible custom model is stored the same way and sent only to the https:// address you entered for that model. holo doesn’t follow redirects, so it can’t be passed on to another address.
- When you check a key, holo makes one small request to that provider to see if it works.
- Keys are never put in backups or settings exports. Removing a key in Settings › API keys erases it from your phone, and deleting the last custom model at an address erases that address’s key.

## AI on your phone

Local inference is off until you turn it on.

- **Made on the phone**: when you use AI on the phone, the audio, the transcript, the tags, the one-line gist and a summary written on the phone are made there and never leave it.
- **Model downloads**: a model is downloaded from github.com or huggingface.co only when you tap Download. Those sites see your IP address and the file requested, nothing else.
- **Voice profiles matched on the phone**: when you pick people from your voice profiles, holo works out a voiceprint on the phone for each transcription. Voiceprints are never stored and never sent anywhere.

## What goes to AI providers

This section is about cloud AI providers. holo sends something only when you use a feature, and only to providers you’ve added a key for. It goes straight from your phone to the provider. There is no holo server in between.

Everything holo sends travels over encrypted HTTPS connections.

- **Audio, for transcripts**: goes to OpenAI, Google Gemini, Meta or Deepgram, whichever transcription model you choose. If you turn on Auto-transcribe (it’s off until you do), each new recording is sent as soon as you stop. With OpenAI, holo also sends a few short clips (2 to 10 seconds) of each voice from the same recording, so speakers keep their labels across a long recording.
- **Voice clips, for naming speakers**: if you pick people from your voice profiles before a transcription (or when holo asks for known speakers), their saved clips go only to the same transcription provider, with every part of the recording that’s sent, so it can tell who is who. With Google Gemini, each part also goes a second time, with the clips (labelled Person 1, Person 2…, never by name), to Gemini 3.8 Flash under the same key, which says who is speaking. OpenAI gets one clip of each person, for up to 4 people. With nobody picked, no clips are sent.
- **Transcript text, for summaries, chat, tags and speaker matching**: goes to the provider of the model you choose: OpenAI, Anthropic, Google Gemini, OpenRouter, AWS Bedrock or Meta. Custom models you add run on AWS Bedrock, OpenRouter or the OpenAI-compatible address you entered. Your question, your prompt and your list of allowed tags go with it, and for speaker matching the names of the people you picked.
- **OpenAI-compatible custom models**: if you add one in Settings › Custom models, the transcript text, questions and prompts of the summaries, chats and tags that use it go to the https:// address you entered. That can be any service (Groq, Together, Fireworks, Mistral, DeepSeek and others) or your own server. holo doesn’t know who runs it: what you send is handled under that provider’s own terms and privacy policy.
- **Asking across recordings**: the titles, dates, lengths, folders, tags, speaker names and short summaries (the one-line gist and, when there’s a summary, its overview) of the recordings in the scope you pick go to your chat model’s provider, then the transcripts of the few recordings holo picks (up to 5; all of them when they’re small enough to fit). The one-line gists are written during the tagging or summarizing requests that already read each transcript, so nothing extra is sent for them; only if you tap Prepare older recordings does holo send one request per older recording to your tag model’s provider.
- **Sent on its own after a transcript**: auto-tags (on by default), an auto-summary (only if you turn it on), and matching speakers between the parts of a long recording.

Deepgram only ever gets audio. Anthropic, OpenRouter, AWS Bedrock and OpenAI-compatible addresses only ever get text. OpenRouter passes your request on to the company that runs the model you picked.

Each provider handles what you send under its own privacy policy and the terms of your account with it.

Claude Fable 5.2 and Claude Opus 5.6 on AWS Bedrock need AWS review turned on in your AWS account: AWS then keeps what you send them for up to 30 days and may have people review it.

## The providers and their privacy policies

- **OpenAI** (audio and text, api.openai.com): https://openai.com/policies/privacy-policy
- **Google Gemini** (audio and text, generativelanguage.googleapis.com): https://policies.google.com/privacy
- **Meta** (audio and text, api.meta.ai): https://www.facebook.com/privacy/policy/
- **Deepgram** (audio, api.deepgram.com): https://deepgram.com/privacy
- **Anthropic** (text, api.anthropic.com): https://www.anthropic.com/legal/privacy
- **OpenRouter** (text, openrouter.ai): https://openrouter.ai/privacy
- **AWS Bedrock** (text, sent to the AWS region you choose. For the Claude models, AWS may process a request in another AWS region (AWS global cross-Region inference)): https://aws.amazon.com/privacy/
- **OpenAI-compatible custom models** (text, the https:// address you entered): the policy of the service that runs it.

## How long providers keep it

holo can’t decide what a provider keeps. That’s set by the provider’s policy and your account settings with it.

Where holo can limit it, it does. For Gemini transcripts, holo asks Google not to store the request, and deletes the uploaded audio right after the transcript comes back. Google would otherwise keep uploads for 48 hours. For Deepgram transcripts, holo asks Deepgram not to keep the audio for training its models.

## Backups and exports

Backups and exports go only where you send them: a folder you pick in the system file picker, or an app you pick in the share sheet. holo never uploads them anywhere.

A backup holds your recordings, transcripts, summaries, chats, settings and every voice profile, but no API keys. It isn’t encrypted, so keep it somewhere safe. Restoring one replaces every voice profile on this phone with the backup’s.

Export in Settings › Voice profiles puts the people you pick, with their voice clips, in one file. A voice can identify someone, so share it only with people you trust.

Audio files, backups and voice profile files you import are read only from the file you choose.

## Notifications and widgets

Notifications are made on your phone. Nothing is pushed from a server. Notifications and home-screen widgets can show a recording’s title.

## Permissions

- **Microphone**: to record. holo uses it only during a recording you start. While it records, holo shows a notification if notifications are allowed; Android 12 and later also show the green microphone dot, even with notifications off.
- **Notifications**: for the recording notification, and to tell you when a transcript or summary is ready.
- **Background work**: so a recording, transcript, summary, answer or tagging keeps going when the screen is off or you switch apps.
- **Internet and network status**: to reach the providers you set up, and to wait for a connection when you’re offline.
- **Audio files and storage**: to import audio you pick and to save into a folder you choose (storage only on Android 10 and older).

One library holo uses also declares permission to start when your phone restarts. holo doesn’t use it.

## Deleting your data

- Delete a recording in holo to remove its audio, transcript, summary, chat and tags from your phone. The cost log keeps its lines, with no content, so your spending totals stay right.
- Delete a person or a clip in Settings › Voice profiles to remove it. Its audio is kept hidden for at least an hour so Undo can bring it back, then erased the next time holo uses its voice clips. Clips are copies, so deleting the recording a clip came from doesn’t delete the clip.
- To remove everything, clear holo’s storage in Android settings, or uninstall holo.
- Recordings saved to a folder you picked, and backups or exports you saved or shared, stay where they are. Delete those yourself.
- What a provider already received is kept or deleted under its own policy. Your account with it may let you delete it.

## Children

holo isn’t made for children under 13. holo’s makers don’t collect personal data from anyone, children included.

## Changes to this policy

If this policy changes, the new version comes with an app update and the date at the top changes.

## Reporting an AI reply

If an AI reply or summary is offensive or harmful, you can report it. holo opens your own email app with a draft to report@useholo.app holding the reason you picked, your note, the model, the reported text and your holo and Android versions. A report is sent only if you choose to send that email; holo sends nothing itself.

## Contact

holo is made by Alex.

Questions about this policy or your data? Email hello@useholo.app.
