# holo's config files

The files in this folder hold the facts holo runs on, so they can change
without touching Dart. This README ships inside the app too (the whole folder is listed in pubspec.yaml); it is a few KB.

The files are read once when holo starts, so an edit shows only after the
app is rebuilt and reinstalled (`flutter run` or a new APK). In a debug run,
press `R` (hot restart); a plain hot reload (`r`) does not re-read them.

A mistake in a file never stops holo from starting: a bad entry is left out
or falls back, and the problem is printed in the debug log (lines starting
`Models:`). Run the file's content test after every edit, because that is
where a typo shows up.

## prompts/: what holo tells the AI models

One Markdown file per prompt, in a folder per part of the app (summary,
tags, library, chat, language, speakers), with `{{name}}` placeholders holo
fills in. How to edit them, and what to watch for with the Settings ›
Prompts defaults: `prompts/README.md`. Problems show in the debug log on
lines starting `Prompts:`.

## models.json: models, descriptions and prices

Every built-in model holo knows, what the menus show for it, what it costs,
and which model takes over from one that was removed.

Before changing it, check the provider's official model and pricing pages
(see CLAUDE.md). Ask the user before changing a default or removing a model.

### Check your edit

```
flutter test test/model_catalog_content_test.dart test/model_catalog_golden_test.dart
```

The content test names any unknown key, provider or creature, a duplicate
id, a model without a price, a replacement to an id that isn't offered, and
a bad date or pattern. The golden test pins today's models and prices on
purpose, so after a wanted change update it with
`UPDATE_GOLDENS=1 flutter test test/model_catalog_golden_test.dart`
and check the diff shows only what you meant to change.

### Add a model

Copy a model in the same list and change its fields. The order of
`textModels` and `speechModels` is the order of the menus. A new text model
needs `id`, `name`, `provider`, `description`, `creature` and `price`; a new
speech model needs `perMinute` instead of `price` (and a code change if its
provider is new to speech).

### Change a price

Edit the model's `price` (or `perMinute`). For a price the provider has
announced for a later date, add a `priceChanges` entry instead, so the
current price stays until that day:

```json
"priceChanges": [{"from": "2027-01-01", "input": 1.50, "output": 7.50}]
```

From the start of that day (UTC) on, requests bill the new rates. List a
model's changes oldest first. Usage rows already logged keep their cost.

### Retire a model

1. Move its entry from `textModels` to `retiredModels`. Keep `id`, `name`,
   `provider` and the prices (and `cache`): old chats, summaries and usage
   rows still show its name, and a request still on it is priced. Drop
   `description`, `creature` and `notice`.
2. Add `"old id": "new id"` to `replacements`, so a default saved on the old
   model moves to the new one. The new id must be in `textModels` or
   `speechModels`.

`replacementPrefixes` catches whole families (any
`global.anthropic.claude-opus-…` moves to the current Opus). Exact
`replacements` are checked first, then the prefixes in order; any other
stale id goes to the default model. Some ids in the code (the defaults, and
models the code names such as Gemini 3.8 Flash for speaker names) are named
in `lib/core/utils/constants.dart`; the content test fails if one of those
leaves this file, so retire it rather than deleting it.

### The lists

- `textModels`: offered in the summary, chat and tag menus.
- `speechModels`: offered in the "Turn speech into text" menu.
- `fallbackModels`: Claude models a request can be answered by after a
  server-side fallback. Named and priced only, never offered.
- `retiredModels`: replaced models, named and priced only, never offered.
- `unlistedModels`: models holo calls but never offers, priced only
  (`gpt-4o-transcribe`, used when speaker labels are off).

An id may appear only once across all lists.

### Model fields

- `id`: the model id the provider's API takes. It is also stored in
  settings and usage rows, so changing it means retiring the old id.
- `name`: the name shown in menus and on usage rows.
- `provider`: whose key the model needs. One of:
  openai, anthropic, gemini, openrouter, bedrock, meta, deepgram
- `description`: the short line under the name in menus, such as
  `Fastest · great for tags`. Use `·` between parts.
- `creature`: the mascot drawn next to the model; the more capable, the
  more formidable. One of:
  dragon (most capable), wolf (powerful), owl (reasoning), fox (everyday),
  hummingbird (quick), parrot (speech), blob (custom)
- `notice` (optional): a short warning that leads the line under the name,
  such as `Ends May 2027` for a model the provider is shutting down.
- `price`: text models, in US dollars per 1 million tokens:
  `{"input": 2.00, "output": 10.00}` (output includes thinking). Only for
  openai, anthropic, gemini, openrouter and bedrock models.
- `cache` (optional): Claude models only, per 1 million tokens:
  `{"write": 2.50, "read": 0.10}` (5-minute cache write, cache read). A
  model with `cache` is one holo turns "Save on follow-up questions" on for.
- `priceChanges` (optional): see "Change a price".
- `perMinute`: speech models, in US dollars per minute of audio.
- `note` (optional): where the price was checked and anything not modelled.
  holo ignores it.

### Other keys

- `unknownSpeechModelPerMinute`: the rate for a speech model id that has
  no `perMinute` of its own.
- `replacements`, `replacementPrefixes`: see "Retire a model".
- `creatureRules`: how a custom model (one the user adds) gets its
  creature: the first `pattern` that matches the lowercase
  "id name" wins (a regular expression; write `\\b` for a word edge). No
  match gives the blob. Built-in models use their own `creature`.
- `costEstimates`: the token counts behind the "≈" costs shown before a
  job runs, and the per-hour figure in the model menus:
  - `summaryPromptOverheadTokens`: what a summary request adds beyond the
    transcript (instructions, output format, speaker list);
  - `summaryBaseOutputTokens`: a Standard summary's length (presets scale it);
  - `tagInputTokens`, `tagOutputTokens`: one tagging request;
  - `hourSummaryInputTokens`, `hourSummaryOutputTokens`: one summary of an
    hour-long recording, for "$0.36/hr" next to a text model.
