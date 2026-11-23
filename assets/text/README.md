# Editing holo's words

This folder holds two files: `help_en.json` (the Help pages, below) and
`app_en.arb` (other messages on screen, at the end).

## Editing "How to use holo"

All the words on the Help pages (Settings › How to use holo) live in
`help_en.json` in this folder. This README ships inside the app too (the whole folder is listed in pubspec.yaml); it is a few KB.

## Edit a tip

1. Open `help_en.json`. Pages are listed in the order the app shows them.
   Each page has an `id`, a `title` and a list of `tips`.
2. Find the tip and change its `title` (the bold line) or `text` (the line
   under it). Keep the JSON quotes and commas as they are.
3. Use curly apostrophes and quotes like the rest of the app: ’ “ ”, not
   ' or ". Write `›` between menu steps, as in `Settings › Voice profiles`.
4. `{{aiReportEmail}}` is replaced by holo’s report address. Leave it as is.
   Single braces such as `{speakers}` are shown exactly as typed.
5. Check your edit:
   `flutter test test/help_content_test.dart test/help_golden_test.dart test/s6_help_demos_test.dart`.
   The content test names any unknown icon, trick, picture or page id, and
   any straight quote. The s6 test checks each trick has one tip and every page
   fits. The golden test pins the old wording on purpose, so after
   a wanted change update it with
   `UPDATE_GOLDENS=1 flutter test test/help_golden_test.dart`.

To add a tip, copy an existing one inside the same `tips` list. To move a
tip, cut and paste it within or between pages. Don't change a page's `id`:
it picks the page's animation, which lives in code
(`lib/features/tutorial/demos/`). A new page needs a new animation, so it
needs a code change in `helpDemos` (`lib/features/tutorial/help_pages.dart`).

## See the change in the app

The file is read once when holo starts, so an edit shows only after the app
is rebuilt and reinstalled (`flutter run` or a new APK). In a debug run, press
`R` (hot restart) in the terminal; a plain hot reload (`r`) does not re-read it.

## The `icon` and `trick` fields

- `icon` (optional): the small picture left of the tip. Leave it out to show
  holo’s logo instead. Allowed names (the icons in `assets/icons/ui/`):

  alert, arrowUp, az, back, bell, captions, chart, chat, check, checkCircle,
  checkbox, checkboxOn, chevDown, chevRight, chevUp, circle, circleOn, clock,
  close, collapse, copy, cpu, download, edit, expand, external, eye, eyeOff,
  file, fileUp, folder, folderMove, folderPlus, forward10, gear, globe, help,
  history, info, key, library, lock, longest, menu, merge, mic, minus, moon,
  more, newest, oldest, palette, pause, play, playFill, plus, prompt, refresh,
  rename, rewind10, search, select, send, share, shield, shortest, sliders,
  sort, split, stop, stopFill, storage, sun, tag, toastDelete, toastError,
  toastInfo, toastSuccess, trash, upload, users, voiceMark, waveform, za

- `trick` (optional): marks the tip that teaches one of holo’s gestures or
  tricks. It changes nothing on screen; a test checks that every trick has
  exactly one tip, so don't delete or copy a tip that has one. Allowed names:

  record, pullToSearch, newFolderChip, slideToPick, swipeRename, swipeDelete,
  recordingTabs, tapLine, speedSlider, moreMenu, speakerPreview, renameMerge,
  matchSpeakers, saveVoice, whoIsIn, chatCitations, newChat, askAcross,
  holdModelPrice, holdPlaceholder, jumpButton, costLink, backgroundWork,
  holdTranscribe

## The `picture` field

- `picture` (optional): a still picture shown under the tip, in the app’s
  theme colours. The pictures themselves are drawn in code
  (`lib/features/tutorial/pictures/`, listed in
  `lib/features/tutorial/help_pictures.dart`), so a new one needs a code
  change; moving a `picture` line to another tip doesn't. Allowed names:

  howItKnows

## Page ids

record, on-this-phone, find, hold-swipe, inside-recording, speakers, voice-profiles,
name-speakers, chat, ask-across, long-transcripts, models-costs, prompts, away

An unknown name never crashes the app: an unknown icon shows holo’s logo, an
unknown trick is ignored, an unknown picture shows no picture, and an unknown
page id shows the page without an animation. The content test fails on each of them, so run it after editing.

## app_en.arb: messages on screen

Messages shown outside Help, one per key, in Flutter's ARB format (the one
its translation tools read). So far it holds Transcribe again's wording and Ask's note on picks that were too long.

The toast shown when Transcribe again doesn’t finish:

- `transcribeAgainKeptTitle`: the bold line. `{title}` is replaced by the
  recording’s name in curly quotes; keep it in the text.
- `transcribeAgainKept`: the line under it. A failure’s own reason (for
  example "Upload interrupted. Check your connection and try again.") goes
  before it.

The confirm after ⋮ › Transcribe again:

- `transcribeAgainTitle`: its title.
- `transcribeAgainMessage`: the text under it. `{title}` is replaced by the
  recording’s name (the quotes around it are in the text). Re-transcribe in
  the cloud? ends with the same text.
- `transcribeAgainButton`: the one button, when the recording has no summary
  or AI runs on this phone only.
- `transcribeOnly` and `transcribeAndSummarize`: the two buttons over a
  summary: keep the summary, or make a new one.

The Summary tab over a summary Transcribe only kept:

- `summaryFromEarlier`: the line on top.
- `summarizeAgain`: its button.

Ask across recordings, after "Read 2 of 12 recordings" in the line over a
conversation and on top of Recordings it read, when picks were left out
because together they were too long for the AI model:

- `askPickTooLong`: one pick left out. `{model}` is the model’s name.
- `askPicksTooLong`: two or more. `{count}` is how many, `{model}` the
  model’s name.
- `askPickOverCap` and `askPicksOverCap`: the same when the picks went over
  Ask’s own limit (app.json `askAcrossRecordings.maxPickTokens`) rather
  than the model’s. `{limit}` is that limit with commas ("200,000").

Home, under a recording’s title when its transcript has no words (a silent
recording):

- `noSpeechFound`: as the notification says it.

Save voice, the list of a speaker’s passages, the ▶ next to each passage:

- `passagePlay`: what a screen reader says for it.
- `passageStop`: the same while that passage plays (■).

Voice profiles, above the list of saved people:

- `voiceProfilesPickHint`: what ticking them before a transcription does.

Models & defaults, while Where AI runs is On this phone:

- `cloudModelsOnly`: the first words of a setting’s help when it applies
  only to cloud models (Parallel chunks; Auto-summarize while the default
  summary model is a cloud one). The rest of the help follows it.

When AWS Bedrock refuses a model (Claude Fable 5.2) because the AWS account
isn’t opted in to AWS review (data retention mode `aws_review`) in the
selected region:

- `awsReviewNeeded`: the reason on the Summary tab’s failed card.
- `awsReviewNeededTitle` and `awsReviewNeededDetail`: the chat error card’s
  title and the text under it (the card has a Retry button).

Phone transcription needs voice detection, the speech model and both speaker
models (pyannote segmentation, 3D-Speaker CAM++) on the phone:

- `phoneSpeakersFirst`: the line under the phone speech model in a model
  menu while only a speaker model is missing.
- `phoneModelsMissing`: why a phone transcription failed at once. `{models}`
  is the missing models’ names (“A and B”).
- `phoneSpeakersMissed`: over a phone transcript whose speaker detection
  failed, so every line has one speaker.
- `phoneDownloadAddsSpeakers`: under X-ASR or SenseVoice on Settings › Local
  inference when its Download also fetches the speaker models. `{size}` is
  the whole download.
- `phoneSpeakersNeededHelp`: the help under the greyed Detect speakers
  switch while a speaker model is missing.

Where AI runs (In the cloud / On this phone / Both):

- `aiPlaceBoth`: the name of the third choice.
- `aiModeNowBoth`: the toast (with Undo) after a Switch to Both button.
- `switchToBothTitle`, `switchToBothPhoneModel`, `switchToBothCloudAudio`
  and `switchToBothCloudTranscript`: the question before a model pick the
  current choice doesn’t allow (a phone model In the cloud, `{model}`; a
  cloud model On this phone, `{model}` and `{provider}`: speech to text
  sends the recording’s audio, tags and summaries the transcript). Its
  buttons are `switchToBoth` and Cancel; only Switch to Both changes
  anything.
- `wherePhoneSub` and `whereBothSub`: the lines under On this phone and
  Both in Settings › Models & defaults (`whereBothSub` also under Both in
  onboarding’s Where AI runs step).
- `phoneOnlyLockTitle`, `phoneOnlyLockBody` and `switchToBoth`: the card on
  the Summary tab, a recording’s chat and Ask while AI runs on this phone
  only and a key is saved, and its button.

Stopping a transcription, and the model menu on a recording’s Transcribe:

- `stopTranscribing`: the button on the progress card while a recording is
  being transcribed, and on the background-work notification while it
  names a transcription.
- `stoppingTranscription`: that button after a tap, until the job has
  stopped (a part already sent is waited for and thrown away).
- `transcriptionStopped`: the toast after it. Under it, `recordingKept`
  after a first transcription, or `transcribeAgainKept` after Transcribe
  again.
- `partStillCharged`: added after that line when a part of a cloud
  transcription was already sent at the Stop (it still answers and is
  billed). `{provider}` is the provider’s name (“OpenAI”).
- `transcribeWith`: the title of the menu a long-press on Transcribe or
  Transcribe again opens.
- `transcribeWithNote`: the line at the top of that menu (the pick becomes
  the default).
- `transcribeWithHint`: what a screen reader says after those buttons.

A summary written on the phone (Summary tab; it was called Rough notes):

- `phoneSummaryLine`: the one grey line under its “Summary” heading.
  `{model}` is the phone model’s name (“LFM2.5 1.2B”).
- `phoneSummaryOfferTitle`, `phoneSummaryOfferNoKey` and
  `phoneSummaryOfferPhoneOnly`: the card offering one while no cloud summary
  can run (no cloud key, or AI on this phone only). `{minutes}` is how long
  (“3 minutes”). `phoneSummaryReplaces` is added over a cloud summary.
- `phoneSummaryModelNeeded` and `phoneSummaryModelOnItsWay`: its model isn’t
  on the phone, or is downloading (`{status}`, “Downloading 42%”).
- `phoneSummaryWriting`: the card while it’s written. `{step}` is
  `phoneSummaryWaiting`, `phoneSummaryPart` (“Part 3 of 9”) or
  `phoneSummaryOverviewStep`; `{time}` is the time so far.
- `phoneSummaryFailed`: why it failed when the phone gave no reason.
- `phoneSummaryNotice` and `phoneSummaryNoticeStep`: the notification.

Save to phone, after the first save of a backup, a settings file or a voice
profile file (holo remembers one folder for all three):

- `saveToFolderAgain`: the button that saves into that folder again.
  `{folder}` is the folder’s name (“Download”).
- `pickAnotherFolder`: the button that opens Android’s folder picker.
- `saveFolderFailed`: the toast when that folder refused the save. The
  reason goes under it (“That folder isn’t there any more. Pick another
  folder.”), and the picker opens.

Settings › Storage & backup › Import settings:

- `importSettingsMessage`: the text of the confirmation before you pick the
  file.

Change the text after the key; leave the `@` entries (notes for whoever
edits next) as they are, or update their `description`. Use curly quotes
and apostrophes. Check your edit with
`flutter test test/app_text_content_test.dart`: it names an unknown or
missing key, an empty message and a dropped `{placeholder}`. In the app such
a message falls back to its built-in wording, and the problem is printed in
the debug log on a line starting `Text:`. Like Help, the file is read once
at startup (rebuild, or `R` in a debug run).
