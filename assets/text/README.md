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
  holdModelPrice, holdPlaceholder, jumpButton, costLink, backgroundWork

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

When AWS Bedrock refuses a model (Claude Fable 5.2) because the AWS account
isn’t opted in to AWS review (data retention mode `aws_review`) in the
selected region:

- `awsReviewNeeded`: the reason on the Summary tab’s failed card.
- `awsReviewNeededTitle` and `awsReviewNeededDetail`: the chat error card’s
  title and the text under it (the card has a Retry button).

Change the text after the key; leave the `@` entries (notes for whoever
edits next) as they are, or update their `description`. Use curly quotes
and apostrophes. Check your edit with
`flutter test test/app_text_content_test.dart`: it names an unknown or
missing key, an empty message and a dropped `{placeholder}`. In the app such
a message falls back to its built-in wording, and the problem is printed in
the debug log on a line starting `Text:`. Like Help, the file is read once
at startup (rebuild, or `R` in a debug run).
