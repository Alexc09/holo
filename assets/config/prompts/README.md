# holo's AI prompts

Every instruction holo sends to an AI model is a Markdown file here, one
prompt per file, so the wording can change without touching Dart. This
README is not bundled into the app.

The files are read once when holo starts, like the rest of
`assets/config/`: an edit shows after a rebuild, or a hot restart (`R`) in
a debug run.

## The folders

- `summary/`: the Settings › Prompts summary default, the Brief, Detailed
  and Meeting minutes presets, the output format holo appends to every
  summary, the language rules, and the language-repair call.
- `tags/`: the Settings › Prompts Tagging prompt defaults (cloud models only), the built-in tagging
  prompts, the gist that the tagging call also asks for, and the lines that
  set the language of new tags (Settings › Language for AI notes, or the
  text's own language; `new_tags_*.md`) and keep the user's list tags as
  written (`list_tags_as_written.md`). holo adds them whenever the model may
  make up tags, never in list-only mode.
- `library/`: "Ask across recordings" (picking the recordings, answering),
  what a gist is, and "Prepare older recordings".
- `chat/`: chatting about one recording, the "Test connection" / model
  check request, and what the model is told when an answer was stopped.
- `language/`: the lines that name the transcript's or question's language.
- `speakers/`: unnamed speakers, matching speakers across the parts of a
  long recording, and naming known voices (Gemini).
- `phone/`: a summary written on this phone by the phone's own model (it
  was called "Rough notes"; the files keep that name): the Settings ›
  Prompts "Local summary prompt" default for each part (`rough_notes_part.md`, `{{max_points}}`),
  the frame around it with the part's lines (`rough_notes_part_frame.md`),
  the overview and gist call (`rough_notes_overview.md`; holo reads the
  reply's `Overview:` and `Gist:` lines, so keep those labels), the
  language line (`language.md`, `{{what}}` and `{{language}}`: sent last in
  each part and overview prompt when Settings › Language for AI notes names
  a language the local model can write, instead of
  `language/transcript_hint.md`) and the system line
  (`rough_notes_system.md`). The local model reads at most
  4,096 tokens, so keep them short.
  Also "Prepare older recordings" on a local model that wasn't fine-tuned
  (LFM2.5): `gist.md` (`{{transcript}}`, `{{gist_style}}`,
  `{{language_line}}`), `gist_style.md` (`{{max_chars}}`, `{{cjk_length}}`:
  `gist_cjk_length.md` only when the gist may be in Chinese, Japanese or
  Korean), and its last line: `language.md` with the language by name, or
  `gist_same_language.md` when holo can't tell the language. A small model
  wrote Chinese gists for English transcripts from the cloud wording,
  which names Chinese for the length.

- `phone/tags/`: tags and gists written on the phone by the local model
  (a whole recording, each part of a long one, the merge of the parts, and
  "Prepare older recordings"). **These files are frozen.** They are, byte
  for byte, the text the fine-tuned local model (Qwen3.5 0.8B) was trained
  on: copies of `tags/default.md`, `tags/default_suggest.md`,
  `tags/no_list.md`, the `tags/gist*.md`, `tags/new_tags_*.md` and
  `tags/list_tags_as_written.md` files, `library/gist_style.md`,
  `library/mixed_language.md`, `language/transcript_hint.md` and
  `chat/neutral.md` (as `system.md`), plus the merge files
  (`merge_head.md`, `merge_part_line*.md`, `merge_no_tags.md`,
  `merge_no_list.md`, `merge_prefer_list.md`, `merge_pick_from_list.md`,
  `merge_gist*.md`). Changing any of them needs a retrain of the model
  first, and the lock test fails until then
  (`test/phone_prompt_lock_test.dart`, which rebuilds real training
  requests from `test/fixtures/phone_prompt_lock.json`). The cloud files
  in `tags/`, `library/` and `language/` are separate: edit them freely,
  the phone does not read them for tags. `phone/tags/default.md` and
  `phone/tags/default_suggest.md` are also the defaults of the Settings ›
  Prompts "Local tagging prompt" box (which one follows the "Let AI suggest
  new tags" switch). A user's edit there replaces only that instruction;
  under the box holo warns that the fine-tuned model learned the default.

`lib/core/config/prompt_texts.dart` lists every file, with the tokens it
takes.

## How to edit

- The file is the prompt, character for character. Line breaks and blank
  lines are sent as they are; the one line break at the very end of the
  file is dropped. Markdown is not rendered: `**`, `#` and `-` reach the
  model as typed.
- `{{name}}` is a placeholder holo fills in (the transcript, a language, a
  count). Keep every placeholder the file has, spelt exactly, and add no new
  ones: holo can only fill the ones its code knows.
- Some files hold JSON the reply must follow (`summary/output_format.md`,
  `speakers/linking.md`, `library/pick.md`, the tag prompts). holo parses
  the reply, so change the key names only together with the code.
- A few placeholders hold another file: `{{gist_style}}` is
  `library/gist_style.md` and `{{mixed_language}}` is
  `library/mixed_language.md`. Edit those once and every gist prompt follows.

## The Settings › Prompts defaults

`summary/default.md`, `tags/default.md`, `tags/default_suggest.md`,
`phone/tags/default.md`, `phone/tags/default_suggest.md` and
`phone/rough_notes_part.md` are what a new install starts with and what the
editor's Reset button restores. holo also saves the first three in the user's
settings, and recognises a saved prompt as
"not the user's own" only when it equals the default exactly. So after
changing one of them, users who never edited their prompt keep the old
text. To move them to the new one, the old text has to become a "v1" file
like the ones below (a code change; ask a developer). The Local summary and
Local tagging defaults are saved only once the user edits them or taps
Reset, so a change to `phone/rough_notes_part.md` reaches everyone who
never did (the `phone/tags/` files are frozen, see above).

The `*_v1.md` files are old defaults that saved settings are upgraded from.
They are history: never edit them.

## If a file is wrong

A missing or empty file, a missing placeholder or an unknown one never stops
holo from starting. That prompt keeps its previous text, which on a first
read is a short built-in fallback, and the debug log says what is wrong
(lines starting `Prompts:`). Run the checks after every edit, because that
is where a mistake shows up:

```
flutter test --no-pub test/prompt_texts_content_test.dart test/prompt_texts_golden_test.dart
```

The content test names a missing file, an empty one, a missing or unknown
placeholder, a file no code reads, and a folder pubspec.yaml doesn't bundle
(each folder needs its own line there). The golden test pins today's exact
wording on purpose, so after a wanted change update it with
`UPDATE_GOLDENS=1 flutter test --no-pub test/prompt_texts_golden_test.dart`
and check the diff of `test/fixtures/prompt_texts_golden.json` shows only
what you meant to change.

A new file needs an entry in `lib/core/config/prompt_texts.dart` and code
that sends it.
