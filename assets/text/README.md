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

## iPhone wording

Android shows each tip's `title` and `text` word for word. When a tip isn't
true on an iPhone, add an `ios` object right after its `text`:

- `"ios": {"text": "…"}` (and/or `"title"`) replaces those words on iPhone.
- `"ios": {"hidden": true}` leaves the tip out on iPhone. A tip with a
  `trick` can't be hidden.
- `"iosOnly": true` (next to `title`) shows the tip on iPhone only;
  Android leaves it out.

The content test checks the iPhone wording the same way as the rest.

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
- `transcribeAgainNames`: added after it when the recording has named
  speakers.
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

iPhone only, Settings › Storage & backup › Restore from backup (an iPhone app
can’t restart itself, so holo reloads in place; Android’s words stay in code):

- `restoreConfirmIphone`: the confirm before picking the backup file.
- `restoreDoneIphone`: the line under “Restore complete”.
- `reloadHolo`: its one button.
- `reloadBlockedTitle`, `reloadBlockedSub`: the toast when it is tapped while
  a recording runs.

Settings › Storage & backup › Restore from backup:

- `restoreWhileModelDownloads`, `waitOrPauseModelDownload`: the toast when a
  phone model is downloading.
- `restoreNewRecording`, `restoreNewRecordingSub`: the toast when a recording
  was added while the backup was prepared.
- `restoreDatabaseUnreadable`: “Couldn’t restore” for a damaged backup.
- `restoreNotUndone`: “Couldn’t restore” when the old library couldn’t be put
  back either; `{button}` is Restart holo or Reload holo.

iPhone only, Settings › Storage & backup › Recordings folder (iOS lets holo
into a folder picked in Files only until holo closes, so recordings always
stay in holo’s own storage there):

- `recordingsFolderIphone`: the line under “Recordings folder”, in place of
  the folder and its Change button.

iPhone only, local AI (the GPU waits for a test on a real iPhone; iOS ends
holo if it runs out of memory):

- `localModelLowMemory`: where a local tags, gist or summary job’s failure
  shows, when iOS left holo less free memory than app.json
  `phoneAi.iosMinFreeMemoryMB`. `{model}` is the local model’s name.
- `localJobStoppedTitle`, `localJobStoppedSub`: the toast at start when the
  last run ended while a local model was working (a crash, a memory kill or a
  swipe-away; iOS doesn’t say which). `{model}` is its name.
- `gpuNotOnIphone`: Settings › Local inference › Tags, gists and summaries run on, the line under
  the greyed-out GPU choice.
- `localInferenceRowIphone`: Settings, the line under Local inference.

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

`localModelGreedyRefused` ({model}: the local model’s name) shows where a
local tags, gist or summary job’s failure shows when the phone’s AI runtime
refused greedy decoding, the only way the local models were trained and
tested. holo never runs them another way, and a retry fails the same way.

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
- `voiceNamesMissed`: over a cloud transcript when the people the user picked
  couldn’t be looked for in all of it.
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
  only and a key is saved, and its button. In chat and on Ask the text is
  `phoneOnlyChatLockBody` instead.
- `phoneOnlyChatNote`: Settings › Models & defaults, in place of the Chat
  menu while AI runs on this phone only, next to Switch to Both.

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
  `{model}` is the local model’s name (“Qwen3.5 0.8B (fine-tuned)”).
- `phoneSummaryOfferTitle`, `phoneSummaryOfferNoKey` and
  `phoneSummaryOfferPhoneOnly`: the card offering one while no cloud summary
  can run (no key for the Summaries model, or AI on this phone only).
  `{key}` is the missing key (`providerKeyName` “Gemini key”, or
  `customModelKeyName` “key for Groq Llama”). `{minutes}` is how long
  (“3 minutes”). `phoneSummaryReplaces` is added over a cloud summary.
- `missingKeyTitle`, `tagsNoKey`, `tagsNoKeyPhone`, `tagsNoKeyPhoneAll` and `tagOnThisPhone`:
  Suggest tags / Retag while the Tags and gists model has no key. The title
  names the key (`{key}` as above); `tagsNoKey` goes under it in a toast with
  Add key; in Both with a local text model downloaded, a dialog shows
  `tagsNoKeyPhone` (`{model}` the cloud pick, `{phoneModel}` the local one)
  with Add key and `tagOnThisPhone`. Settings › Tags › Re-tag all recordings
  shows the same, with `tagsNoKeyPhoneAll` (“these recordings”) in the dialog.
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
- `savedInFolder`: the line under “Saved <file name>” after a save:
  “In Documents”, the folder’s name, never its full path.

Any Share button (backup, recording audio, transcript, voice profile file):

- `shareFailed`: the error toast when the system share sheet can’t open.
  The reason goes under it.

Setup’s last page (You’re all set), for screen readers only:

- `setupDoneFoldersSpoken` and `setupDoneFoldersStyleSpoken`: what a screen
  reader says for the folder note (phone only, and with cloud summaries).
  The screen shows the menu icon; this names the Open library button.

Settings › Storage & backup › Import settings:

- `importSettingsMessage`: the text of the confirmation before you pick the
  file.

Settings › Models & defaults:

- `aiNotesLanguage` / `aiNotesLanguageHelp` / `aiNotesLanguageSaved`: the
  label and title of the language menu for new summaries, gists and new
  tags, the line under it, and the toast after a pick.
- `aiNotesLanguageSame`: the line under that menu's "Same as the recording".
- `aiNotesLanguageLocalCant` (`{model}`): the line under a language the menu
  greys out while a local model is picked for Summaries or Tags and gists
  and can't write it (phone_models.json `outputLanguages`).
- `aiNotesLanguageLocalTags` (`{model}`): a line under that menu while a
  phone tag model is picked that doesn't write its new tags in the picked
  language (phone_models.json `newTagLanguage`).
- `aiNotesLanguageLocalFallback` (`{model}`, `{language}`): a second line under
  the menu when the saved language is one that local model can't write; the
  setting stays, and cloud jobs still use it.
- `tagsAndGists`: the label above the menu that picks the model for tags and
  each recording's gist (one request writes both).
- `autoTagHelp` / `autoTagHelpPhone`: the line under "Auto-tag after
  transcription", for a cloud Tags and gists model or the phone's.

Settings › Prompts (the local boxes show only on a phone that can run local
AI; the cloud and local prompts are separate):

- `tagPromptCloudNote` / `tagPromptCloudNoteLocal`: the line under the
  Tagging prompt, on a phone without local AI or with it (then it points to
  the Local tagging prompt).
- `localTagPromptLabel`, `localTagPromptTitle` and `localTagPromptNote`: the
  Local tagging prompt box’s label, its editor title (the reset toast adds
  “reset to default”) and the line under it.
- `localSummaryPromptLabel` and `localSummaryPromptTitle`: the same for the
  Local summary prompt (it was “Phone summary prompt”).
- `localTagPromptWarning` / `localSummaryPromptWarning` (`{model}`, “Qwen3.5
  0.8B (fine-tuned)”): the warning under a local box whose text isn’t the
  default, while that job’s local model learned the default prompt
  (phone_models.json `strictListPrompt`).

Settings › Local inference › Tags, gists and summaries › Tags on long recordings (how a local
model tags a recording over one part, about 15 minutes):

- `localLongRecordingsLabel`: the menu’s label, “Tags on long recordings”.
- `localLongWhole` / `localLongWholeSub`: the default choice, every part
  then combined, and its line in the menu.
- `localLongFirst` / `localLongFirstSub`: one request on the first 15
  minutes, and its line in the menu.
- `localLongRecordingsNote`: the line under the menu (faster, but can miss
  later topics).

Long local tag jobs (a recording over one part, about 15 minutes, tagged by
a local model):

- `taggingPart` (`{part}`, `{parts}`): “Tagging part 3 of 20” on the
  recording page; it counts the parts only. `taggingPartNotice`
  (`{title}`, `{part}`, `{parts}`) is the same in holo’s notification.
- `taggingMerging`: “Combining the parts” on that chip once every part is
  tagged, while the local model combines them in a merge request (Qwen
  only; LFM votes, runs no request and keeps the last part line);
  `taggingMergingNotice` (`{title}`) is the same in the notification.
- `stopTagging`: the Stop tagging button (page and notification).
  `stoppingTagging`: the Stop re-tagging button after a tap.
- `tagsDeclined`: why Suggest tags, Retag or Re-tag all failed when the tag
  model refused the request.
- `taggingStopped` + `taggingStoppedKept`: the toast after a stop; nothing is
  saved, the recording keeps its tags and gist.
- `retagProgress` (`{done}`, `{total}`) and `retagPartProgress` (adds
  `{part}`, `{parts}`): Settings › Tags › Re-tag all’s progress line, also in
  the notification. `retagMergeProgress` (`{recording}`, `{total}`): the same
  while that recording’s parts are combined. On a local run every line
  numbers the recording being tagged (“6 of 12” while the 6th runs); a
  cloud run (parallel batches) counts the finished ones.
- `stopRetag` / `retagStopped` (`{done}`, `{total}`): the Stop re-tagging
  button and the toast and heading after it; finished recordings keep their
  new tags, the rest keep their old ones.
- `retagLocalEstimate` (`{duration}`): Re-tag all’s confirm with a local tag
  model; the time counts each long recording’s parts (phone_models.json pack
  times).

Ask across recordings › Prepare older recordings (the gist run):

- `stopPreparing` / `stoppingPreparing`: the Stop preparing button on the
  Preparing older recordings card and its text after a tap (holo’s
  notification has no Stop button).
- `preparingStoppingCloud` (“Stopping… recordings already sent finish
  first”): after Stop on a cloud model, until the run ends, on the card and
  in the notification.
- `preparingStopped` (`{done}`, `{total}`): the toast after it; prepared
  recordings keep their gists, the rest can be prepared later.
- `prepareConfirmPhone` (`{model}`) and `prepareConfirmPhoneTime` (`{model}`,
  `{duration}`): the Prepare confirm when the Tags and gists model runs on
  this phone (nothing is sent, free); the second with the time estimate.

Setup, after Decline on the data-use step, when Where AI runs is Both:

- `declinedPhoneSpeechTags`: speech to text and tags both use phone models
  (always so on a first setup into Both).
- `declinedPhoneSpeech`: speech to text uses a phone model, tags a cloud one
  (running setup again into Both keeps your picks).
- `declinedPhoneSpeechTagsSummary`: speech to text, tags and summaries all use
  phone models.
- `declinedPhoneSpeechSummary`: speech to text and summaries use phone models,
  tags a cloud one.

When speech to text uses a cloud model, setup shows the In the cloud text
instead. Settings › About & privacy shows the same four texts under Send data
to AI providers when it is off, and one more:

- `declinedPhoneSummary`: summaries use a phone model, speech to text a cloud
  one.

iPhone only, the recording Live Activity (lock screen and Dynamic Island,
Android's recording notification):

- `recordingActivityTitle`: its title (“Taking notes...”).
- `recordingActivityPause` / `recordingActivityResume`: its pause button.
- `recordingActivityStop`, `recordingActivityDelete`: its other buttons.
- `recordingActivityPaused` (`{time}`): shown instead of the timer while
  paused.

The widget gallery names on iPhone (“holo · Record”, “holo · Recent
recordings”) are in ios/HoloWidgets/en.lproj/Localizable.strings, because
iOS shows them before holo has run.

Change the text after the key; leave the `@` entries (notes for whoever
edits next) as they are, or update their `description`. Use curly quotes
and apostrophes. Check your edit with
`flutter test test/app_text_content_test.dart`: it names an unknown or
missing key, an empty message and a dropped `{placeholder}`. In the app such
a message falls back to its built-in wording, and the problem is printed in
the debug log on a line starting `Text:`. Like Help, the file is read once
at startup (rebuild, or `R` in a debug run).
