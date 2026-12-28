# holo's config files

The files in this folder hold the facts holo runs on, so they can change
without touching Dart. This README ships inside the app too (the whole folder is listed in pubspec.yaml); it is a few KB.

The files are read once when holo starts, so an edit shows only after the
app is rebuilt and reinstalled (`flutter run` or a new APK). In a debug run,
press `R` (hot restart); a plain hot reload (`r`) does not re-read them.

A mistake in a file never stops holo from starting: a bad entry is left out
or falls back, and the problem is printed in the debug log (lines starting
`Models:`, `Providers:`, `App:`, `Prompts:` or `Phone models:`). Run the file's content test after every edit, because that is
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

Before changing it, check the provider's official model and pricing pages.
Ask the user before changing a default or removing a model.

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
A model with `cache` rates gives each change its new ones too
(`"cache": {"write": 1.50, "read": 0.15}`); the check fails without them.
The latest change that has started replaces all the rates, so give every one
of them, also those that stay the same (Gemini 4's 2027-01-12 change only
raises `write`).

### Retire a model

1. Move its entry from `textModels` to `retiredModels`. Keep `id`, `name`,
   `provider` and the prices (and `cache`): old chats, summaries and usage
   rows still show its name, and a request still on it is priced. Drop
   `description`, `creature` and `notice`.
2. Add `"old id": "new id"` to `replacements`, so a default saved on the old
   model moves to the new one. The new id must be in `textModels` or
   `speechModels`.

List every id holo itself ever built in, one by one, never a family such as
"anything that starts with `gpt-`": a custom model the user deleted can have
such a name, and its picks must not move to a provider the user didn't
choose. An id that isn't listed goes to the default model.
Some ids in the code (the defaults, and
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
- `phoneModels`: the models that run on the phone (provider `local`):
  `this-phone` (speech to text), `this-phone-qwen` and `this-phone-lfm`
  (tags and gists with Qwen3.5 0.8B fine-tuned or LFM2.5 1.2B), and
  `this-phone-qwen-notes` and `this-phone-notes` (summaries written on the
  phone with each). They are free, so their `price` or
  `perMinute` must be 0, and every `local` model belongs here. A menu
  shows them only on a phone that can run them (arm64, Android 8 or
  later). Which model file runs is in `phone_models.json`. Their ids are
  stored in settings, summaries and usage rows: never change them. A
  phone transcription's usage row also names the speech model, by its
  `phone_models.json` id (`this-phone#xasr`).

An id may appear only once across all lists.

### Model fields

- `id`: the model id the provider's API takes. It is also stored in
  settings and usage rows, so changing it means retiring the old id.
- `name`: the name shown in menus and on usage rows.
- `provider`: whose key the model needs. One of:
  openai, anthropic, gemini, openrouter, bedrock, meta, deepgram, or
  local (the phone itself, no key; `phoneModels` only)
- `description`: the short line under the name in menus, such as
  `Fastest · great for tags`. Use `·` between parts.
- `creature`: the mascot drawn next to the model; the more capable, the
  more formidable. One of:
  dragon (most capable), wolf (powerful), owl (reasoning), fox (everyday),
  hummingbird (quick), parrot (speech), blob (custom)
- `notice` (optional): a short warning that leads the line under the name,
  such as `Ends May 2027` for a model the provider is shutting down.
- `endsOn` (optional, speech models in `speechModels` or `unlistedModels`):
  the day the provider switches the model off, such as `2027-02-26`. From
  that day (the phone's own date) the menus grey it out with `Ended Feb 2027`
  in place of its `notice`, and a transcription with it sends nothing and
  asks for another speech model. holo never changes the user's pick itself.
  Before that day it does nothing, so give the model a `notice` too.
- `maxInputTokens` (optional, text models): the most input tokens the
  model takes, a whole number from the provider's model page. Where input
  and answer share one window (Claude, Gemini 4, Meta), give the window:
  Ask across recordings keeps room for the answer itself (app.json
  `askAcrossRecordings`). Ask uses it to send only as many picked
  recordings as fit. A model without it, and every custom model, uses
  app.json's `defaultMaxInputTokens`. Put the source in `note`.
- `maxChunkSeconds` (optional, speech models): the longest piece of a
  recording one request to this model takes, a whole number of 60 or more.
  It replaces the provider's `speech.maxChunkSeconds` (providers.json) for
  this model only. A recording up to this plus app.json's
  `singleRequestSlackSeconds` (30 s) goes in one request, so keep the sum
  under the model's own per-request limit. Gemini Transcribe 1 gives
  speaker labels only on up to 15 minutes (900 s) per request: 860 + 30 =
  890 s, with 10 s spare for rounding and cut points. Put the source in
  `note`.
- `price`: text models, in US dollars per 1 million tokens:
  `{"input": 2.00, "output": 10.00}` (output includes thinking). Only for
  openai, anthropic, gemini, openrouter, bedrock, meta and local models
  (local: always 0).
- `cache` (optional): prompt-cache rates, per 1 million tokens:
  `{"write": 2.50, "read": 0.10}` (cache write, cache read). Only for
  anthropic, bedrock, openai, meta and gemini models.
  - Claude (anthropic, bedrock): the 5-minute cache write. A model with
    `cache` is one holo turns "Save on follow-up questions" on for.
  - OpenAI: add `"automatic": true`. GPT-5.6 and later cache every prompt
    of 1,024 tokens or more by themselves, so holo turns nothing on and
    shows no "Save on follow-up questions"; it only prices the cache tokens
    each reply reports. `write` is the 30-minute cache write (1.25x input),
    `read` the "Cached input" price on OpenAI's pricing page. One-off
    requests (summaries, tags, gists, the model check) to these models opt
    out of the cache (providers.json `noCacheFields`), so only chat writes
    it. Leave `automatic` off an older OpenAI model: it refuses that field.
  - Meta: `"automatic": true` too. Meta caches prompt prefixes by itself,
    bills no cache write (so `write` is the input price) and has no
    opt-out, so one-off requests send nothing extra. `read` is the "Cached
    input" price on dev.meta.ai/docs/pricing-rate-limits.
  - Gemini: `"automatic": true` too. Gemini 2.5 and later cache long
    prompts by themselves (implicit caching), with no write fee
    (`write` = input) until 2027-01-12. From that day Google bills cache
    writes on Gemini 4 models at 1.25x input (aistudio.google.com/docs/
    caching, read 2026-12-25), which is their dated `priceChanges` entry;
    one-off requests to them opt out (providers.json `noCacheFields`), so
    only chat writes it. No reply says how many tokens were written, so
    holo counts all uncached prompt tokens of a chat request as written
    once the prompt is long enough to be cached (providers.json
    `cacheWriteMinTokens`): an upper estimate, so the real bill can be a
    little lower. `read` is the "Context caching" price on
    aistudio.google.com/docs/pricing (the text rate). A reply's
    `cachedContentTokenCount` is inside its `promptTokenCount`, so holo
    takes it out of the input and bills it at `read`.
  - Cache tokens a reply reports for a model without `cache` are billed at
    its input rate. The "≈" estimates shown before a job runs (and "About
    $0.01 per question") leave caching out.
- `priceChanges` (optional): see "Change a price".
- `perMinute`: speech models, in US dollars per minute of audio.
- `note` (optional): where the price was checked and anything not modelled.
  holo ignores it.

### Other keys

- `unknownSpeechModelPerMinute`: the rate for a speech model id that has
  no `perMinute` of its own.
- `replacements`: see "Retire a model".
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

## providers.json: provider facts and limits

What holo knows about each AI provider: the names and key help on
Settings › API keys, what a key looks like, where each API is and how long
to wait for it, and how much audio one request takes. Check a change
against the provider's own docs first.

### Check your edit

```
flutter test test/providers_content_test.dart test/provider_facts_golden_test.dart
```

The content test names any unknown key or provider, a missing provider, a
wrong type, an address that isn't `https://`, a path that doesn't start
with `/`, and an unknown voice strategy or placeholder. Problems also show
in the debug log as lines starting `Providers:`. The golden test pins
today's facts on purpose: after a wanted change, update it with
`UPDATE_GOLDENS=1 flutter test test/provider_facts_golden_test.dart` and
check the diff shows only what you meant.

### `providers`

One entry per provider id: openai, anthropic, gemini, openrouter, bedrock,
meta, deepgram, openai_compatible (custom models), local (the phone
itself). The ids are fixed; which provider offers speech or text, its icon
and its default models stay in the code. `local` has no `key` and no `api`
(nothing is sent anywhere); its `speech` block describes the phone: the
whole recording is one job (`maxChunkSeconds` one day, `maxUploadMiB` far
above any recording: nothing is uploaded), one at a time, and the progress
pace measured on the S23 Ultra (about 6 minutes per hour of audio with
speakers, bench 2026-11-11).

- `label`: the short name ("OpenAI key stopped working").
- `longLabel`: the full name in rows and menu groups ("Google Gemini").
- `key`: the key tray's words and the key's shape:
  - `label`, `placeholder`, `help`, `where`, `noneHint`: what the tray
    shows. Use curly apostrophes (’) and quotes (“ ”).
  - `pageUrl` (optional): where the user gets a key.
  - `rejectedMessage`: shown when the provider refuses the key.
  - `forms`: each shape a key can have, a `prefix` ("" when keys have no
    known start) and its `minLength`. Gemini has two (`AIza…`, 39
    characters, and the newer `AQ.…`, 53 seen).
  - `formatIsStrict`: true refuses a key of the wrong shape without asking
    the provider; false shows the shape only as a hint. Anthropic,
    OpenRouter and Deepgram are false: their shapes are a convention, and
    the key check decides.
- `api`: where the code calls the provider. Which parts each provider needs
  is fixed in `apiNeeds` (lib/core/config/provider_facts.dart):
  - `baseUrl`; `paths` (each starts with `/`); `urls` (Bedrock's full
    addresses). `{model}` and `{region}` are filled in by the code.
  - `version`: the API version header (`anthropic-version`, Gemini's
    `Api-Revision`); `fallbackBeta`: Anthropic's `anthropic-beta` value for
    server-side fallback; `headers`: extra headers (OpenRouter's `X-Title`).
  - `regions`: Bedrock's Settings menu. It must offer `ap-southeast-1`, the
    default (kept in the code because the default settings need it).
  - `seconds`: timeouts and waits. `receiveTimeout` also bounds the wait for
    the first byte, so speaker-labelled transcription and always-thinking
    Claude models get long ones. Gemini's `rateLimitWait` (at least) and
    `rateLimitWaitPerPart` (per part, when more) bound how long a part
    answered 429 keeps trying; `rateLimitDelay` is the wait when Google
    names none.
  - `noCacheFields` (openai, openrouter, gemini): fields added as they are to a
    one-off request's body (a summary, tags, a gist: nothing reuses its
    prompt) to a model with `"automatic": true` in models.json, so it pays
    no cache write. Today `{"prompt_cache_options": {"mode": "explicit"}}`:
    explicit mode with no breakpoints neither caches nor writes (OpenAI's
    prompt-caching guide; OpenRouter documents the same for its OpenAI
    models). Chat never gets it. `noCacheModelPrefix` (openrouter):
    `"openai/"`, how OpenRouter names those models.
    Gemini: `{"cacheControl": {"mode": "OFF"}}`, the `generateContent`
    request field that turns off cache writes for that request while
    cached reads still work (aistudio.google.com/api-reference/
    generate-content/generate-content; Google bills the writes on Gemini 4
    from 2027-01-12). Its `noCacheModelPrefixes`, `"gemini-4-"` and
    `"gemini-helium"`, work differently: only models whose id starts with
    one of them get the field, so older Gemini models never see it. Add a
    new Gemini model that bills cache writes here.
  - `cacheWriteMinTokens` (gemini): the shortest prompt, in tokens, that the
    models named by `noCacheModelPrefixes` cache by themselves (4,096 on
    Gemini 4 Carbon and Neon, and Gemini Helium: aistudio.google.com/docs/caching,
    read 2026-12-25). A chat request with a prompt this long or longer has
    its uncached tokens priced as cache writes; a shorter one, and any
    request that sends `noCacheFields`, pays the input rate.
  - `thinkingFields` (openai, anthropic, gemini, bedrock, meta): fields added
    as they are to the body of a streamed chat answer, so the provider sends
    the model's thinking (a summary of it) along to be shown. Summaries,
    tags and other one-off requests never get them. Only models whose id
    starts with one of `thinkingModelPrefixes` do, and only a model that
    thinks without being asked may be named there: for those, asking changes
    neither the answer nor its price. So `claude-opus-4-8` is left out (the
    field would turn its thinking on), and Claude 4.5 refuses the field.
    What each provider calls it:
    - Claude: `thinking.display` `"summarized"` (platform.claude.com/docs/en/
      build-with-claude/thinking/reference/configuration); on Bedrock inside
      `additionalModelRequestFields`. Opus 5.6 and Sonnet 5.6 send the
      summary only when a stretch of thinking ends.
    - Gemini: `thinkingConfig.includeThoughts`.
    - OpenAI and Meta: `reasoning.summary`, which only their Responses API
      has, so these answers go to `paths.responses` instead of `paths.chat`
      (developers.openai.com/api/docs/guides/reasoning, dev.meta.ai/docs/
      reasoning). A key that is refused there gets its answer from
      `paths.chat`, without thinking.

    OpenRouter and OpenAI-compatible servers are asked nothing; thinking
    they send by themselves is passed on.
  - `awsReviewErrors` (bedrock): words (any case) in a Bedrock error that
    mean the model runs only on an AWS account opted in to AWS review
    (data retention mode `aws_review`) in that region, as Claude Fable 5.2
    does. holo then shows app_en.arb's `awsReviewNeeded` wording instead of
    a general error. Today `["data retention", "aws_review"]`, from AWS's
    data retention guide (docs.aws.amazon.com/bedrock/latest/userguide/
    data-retention.html).
- `speech` (speech providers only):
  - `maxChunkSeconds`: the longest piece of a recording per request. A
    speech model's own `maxChunkSeconds` in models.json replaces it for
    that model (Gemini Transcribe 1: 860).
  - `maxConcurrentRequests`, `maxUploadMiB` (1 MiB = 1,048,576 bytes): the
    provider's limits. OpenAI refuses uploads over 25 MB.
  - `voiceStrategy`: how picked people are sent: `leadIn` (their clips play
    before the recording), `nativeReferences` (the provider takes named
    clips; OpenAI), `namesFromGeneralModel` (a general model names the
    speakers; Gemini), `onPhone` (the phone compares voices itself; local).
  - `maxVoicePeople` (optional): how many people one transcription can be
    told about; none means no limit. OpenAI's is also its limit for speaker
    references.
  - `minReferenceMs`, `maxReferenceMs` (OpenAI): a reference clip's length.
    OpenAI says 1.2 to 10.0 s but refuses exactly 10.0 s, so 9.5.
  - `progressSecondsPerAudioSecond`, `minProgressSeconds`: how fast the
    progress bar eases while the provider works on a piece.

### Other keys

- `chatRetry`: `maxAttempts` (the first try included) and
  `firstDelaySeconds` (doubling after each failure) for text requests.
- `keyCheck`: `timeoutSeconds` for each key check, and `bedrockMaxTokens`,
  the reply length of Bedrock's one-word check.
- `voiceClips`: `maxMsPerPerson` (voice per person), `minClipMs` (shortest
  clip that can be saved), and the lead-in's silences: `leadInGapSameMs`
  (between one person's clips), `leadInGapPeopleMs` (between people),
  `leadInGapRecordingMs` (before the recording).

## app.json: links, emails and tuning numbers

Addresses holo shows or sends to, and the numbers that tune how it records,
transcribes and estimates.

### Check your edit

```
flutter test test/app_tuning_content_test.dart test/app_tuning_golden_test.dart test/ffmpeg_licence_pin_test.dart
```

The content test names any unknown key, a wrong type, a number out of
range, a link that isn't `https://`, a bad email and an unknown
placeholder. Problems also show in the debug log as lines starting `App:`.
The golden tests pin today's values; after a wanted change, update them
with `UPDATE_GOLDENS=1` and check the diff.

### Keys

- `links`: `aiReportEmail` (where "Report this reply" drafts go; Help says
  it as `{{aiReportEmail}}`) and the FFmpeg addresses.
- `ffmpeg`: `aboutNotice` (Settings › About) and `licence` (the licence
  page's FFmpeg entry; the LGPL asks it to say where the source is).
  `{{link}}` is a link's address, `{{linkBare}}` the same without
  `https://`. Update the package version and FFmpeg tag with the ffmpeg-kit
  dependency.
- `aiReport.maxChars`: a reported reply is cut after this many characters.
- `outputTokenCaps`: the longest answer requested: `anthropic` (direct),
  `anthropicStream` (streamed chat), `bedrock` (when a request names none),
  `openaiCompatibleTest` (a custom OpenAI-compatible model's "Test
  connection": a word or two is enough).
  Thinking counts toward them; only tokens produced are billed.
- `chatQuestionEstimate`: the "About $0.01 per question" before a chat
  question: the transcript's characters / `charsPerToken`, plus
  `promptOverheadTokens` in, `answerTokens` out.
- `askAcrossRecordings` (Ask across recordings): `maxPicks` (the most
  recordings holo picks to read for one question), `readAllUnderTokens`
  (a scope whose transcripts are smaller than this is read whole, without
  picking, when it also fits the model), `maxCitations` (source cards per
  answer), `maxPickTokens` (the most the picked transcripts of one
  question may take, whatever the model; at least `readAllUnderTokens`).
  The transcripts of one question get the smaller of `maxPickTokens` and
  the model's `maxInputTokens` (models.json; `defaultMaxInputTokens` for
  custom models and models without one) minus `promptReserveTokens` (the
  instructions, the question and a follow-up's earlier questions and
  answers) and minus `answerReserveTokens` (the answer, where it shares
  the window: Claude's streamed cap is `outputTokenCaps.anthropicStream`,
  Gemini's default answer 65,536). The picks go in pick order, each whole;
  one that doesn't fit in the room left is left out (the top pick is
  always read), and the line over the conversation says how many and
  which limit it was: Ask's own (`maxPickTokens`) or the model's.
  `defaultMaxInputTokens` must be more than the two reserves together.
- `recording`: `sampleRateHz` for every recording; `qualities` (`standard`,
  `high`: Settings › Recording quality) and `voiceTake` (a clip recorded
  for a voice) each with `channels` and `bitRate` (bits per second, AAC).
  Existing recordings are never re-encoded. `pieceMinutes`: the recorder
  starts a new file this often (recording time, pauses not counted) and
  joins them into one at Stop without re-encoding, so a recording cut off
  when holo is closed loses at most this much. `piecesOnIphone`: whether
  the iPhone records in pieces too (false: one file, so a recording cut off
  there usually can't be played).
- `backgroundWork` (iPhone only): an answer, a recording's tags or any other
  single cloud request that takes longer than `iosBriefWorkDelaySeconds`
  gets iOS's progress banner; a shorter one shows nothing. Leaving holo
  before the answer is there shows the banner at once. Transcripts,
  summaries, imports and phone AI jobs always show it from the start.
- `storage`: free space below `blockRecordingBelowMB` blocks a new
  recording; at or below `lowAtOrBelowGB` it's shown as low. Decimal, like
  Android's storage screen.
- `transcription`: `jobsAtOnce` (recordings transcribed at the same time;
  the rest wait in line), `retryMaxAttempts` and `retryFirstDelaySeconds`
  (doubling) for a failed piece, `singleRequestSlackSeconds` (a recording
  up to a provider's longest piece plus this is sent whole),
  `minVoiceChunkSeconds` (a voice lead-in that leaves shorter pieces is
  too long for that provider).
- `keptMinutes`: `voiceClipTrash` (a deleted voice clip can be undone this
  long), `shareCopies` (shared audio copies older than this are cleared at
  start).
- `voiceMatching`: `nameShare` (the share of a speaker's lead-in time one
  person needs to name them) and `minSpeakerConfidence` (Deepgram's
  confidence below which a lead-in match is not trusted), both 0 to 1.
- `voicePreview`: `lengthMs` (how much of a voice a long-press plays) and
  `tailMs` (how far past its line it may run).
- `phoneAi`: phone AI's numbers (holo v2's, from the S23 Ultra bench):
  - `minAndroidApi`: phone AI is offered from this Android API level on
    (26: LiteRT-LM's native library). Below it, and on any phone that isn't
    arm64, holo works as a cloud-only app.
  - `autoThreadsMax`: "Auto" CPU threads use the fast cores, at most this
    many.
  - `besideStoppedRunMaxMinutes`: after Stop, a phone transcription can keep
    working unseen for a while (speaker detection can't be cut short). A new
    one starts beside it only while the two recordings together are at most
    this many minutes long; above that it waits for the old one to end. Each
    takes about 128 KB of memory per second of audio (120 minutes: about
    0.9 GB for both).
  - `iosMinFreeMemoryMB` (iPhone only): a tags, gist or summary job on the
    phone starts only while iOS still lets holo use at least this many MB
    (2048: the text models use about 2 GB on the CPU). iOS ends an app that
    goes past its memory limit without an error holo could show.
  - `voiceDetection` (Silero VAD): `threshold` (speech probability, 0 to
    1), `minSilenceSeconds` (silence that ends a piece),
    `minSpeechSeconds` (shorter speech is ignored), `maxSpeechSeconds` (a
    piece is cut here).
  - `speakers`: `clusterThreshold` (larger = fewer speakers), `shiftFast`
    and `shiftThorough` (the window shift of "Fast" and "Thorough"; 0.1 is
    about five times slower), `minDurationOnSeconds` and
    `minDurationOffSeconds` (the shortest turn and gap), `pieceDominance`
    (the share of a transcript piece, or of a sentence inside it, one
    speaker needs to own it).
  - `speakerMerge`: speakers under
    `tinySeconds` or `tinyShare` of all speech fold into their nearest;
    two speakers merge at `bigCosine`, or at `smallCosine` when the
    smaller has under `smallShare` of all speech.
  - `embeddingWindows`: a speaker's voiceprint comes from its `maxTurns`
    longest turns between `minSeconds` and `maxSeconds`.
  - `progressStages`: the progress bar's share per stage (`decode`,
    `voiceDetection`, `speech`, `speakers`), `withSpeakers` and
    `withoutSpeakers`; each set adds up to 1.
  - `llm` (LiteRT-LM, the local text models): `contextTokens`, the most
    `inputTokens` holo gives it and the longest answer (`outputTokens`;
    both must fit in the context), and `retagSecondsPerRecording`, Re-tag
    all's seconds per request for a pack without its own times (see
    `tagSecondsWhole` below). `scriptTokenFactors`: how many times the
    usual estimate (a quarter token per character) one character of a
    listed script counts, for example `"devanagari": 1.8`, so a local
    request in that script still fits the 4,096-token window (a Hindi
    excerpt measured at 5,387 Qwen tokens without it). The excerpt and the
    long-recording part cutter both use it. Latin and Chinese, Japanese or
    Korean text are not affected; a script not listed counts as usual.
  - `roughNotes`: part and overview sizes in tokens (`partTokens`,
    `partOutputTokens`, `overviewInputTokens`, `overviewOutputTokens`;
    `overviewSpareTokens` is room the overview request leaves in
    `llm.contextTokens` beyond its answer, so a very long recording's
    overview is cut to fit),
    one point per `secondsPerPoint` of audio from `minPoints` to
    `maxPoints`, and the time estimate (`secondsPerPart` per part plus
    `extraSeconds`).
  - `downloads`: `idleTimeoutSeconds` (a silent connection is dropped),
    `spareMB` (free space kept over a model's size), `quietRetries` (a
    dropped download is retried this many times before the error shows)
    and `retryFirstDelaySeconds` (doubling between those tries).
  - `languageCheck`: a phone transcript with under `minCommonEnglishShare`
    common English words and under `cjkShare` CJK characters gets the
    "language the phone doesn't know" note.
  - `voiceMatch`: naming saved people on a phone transcript: a speaker is
    named when its best person scores `acceptCosine` or more, it spoke
    `minSpeakerSeconds` or more, and the best beats the second best by
    `lookAlikeMargin`. Calibrated on the CAM++ test cases (0.62: no wrong
    names; lib/core/local_ai/voice_match.dart).
  - `advancedSliders`: the four sliders of Settings › Local inference ›
    Advanced (`vadThreshold`, `minSilenceSeconds`, `minSpeechSeconds`,
    `clusterThreshold`), in the setting's own unit (a share, or seconds):
    `min`, `max`, `step` (it must divide `max` - `min`) and `captionsUpTo`,
    the value each live caption covers up to, rising from `min` to `max`,
    one per caption the app has (6, 4, 4 and 5; the caption texts are in
    the app). The matching default (`voiceDetection` / `speakers`) must sit
    in the range. A slider that doesn't fit is named and keeps holo v2's.

## phone_models.json: the models phone AI downloads

Every model the phone can download (nothing ships inside the app), where
each file comes from, how big it is and its SHA-256, what it is for and
who made it. A file is downloaded only after the user taps Download, and
checked against its `sha256` before it is used.

### Check your edit

```
flutter test test/phone_models_content_test.dart test/phone_models_golden_test.dart
```

The content test names any unknown key, group, creature or glyph, a
missing field, an address that isn't `https://`, a bad SHA-256, a changed
pack id and a speech or text model that names no pack of its group. Problems also
show in the debug log as lines starting `Phone models:`. The golden test
pins today's models; after a wanted change, update it with
`UPDATE_GOLDENS=1 flutter test test/phone_models_golden_test.dart` and
check the diff.

### Keys

- `packs`: one entry per model, in the order shown and downloaded:
  - `id`: the folder the files go in on the phone. **Never change it**: a
    phone that has the files would download them again. Today: `vad`,
    `xasr`, `sensevoice_2024`, `diar`, `campplus`, `qwen35_08b_ft`,
    `lfm25_12b`.
  - `name`, `purpose` (the short line under the name) and `about`
    (optional: the longer text on Settings › Local inference; `purpose`
    when absent).
  - `group`: `speech`, `speakers` or `tags` (the list it is shown in).
  - `needed` (optional): phone speech can't run without it, so setup ticks
    and locks it (Silero VAD, X-ASR and, since 2026-11-22, both speaker
    models: phone transcription needs them). `optional` (optional): setup leaves it unticked.
  - `creature` (speech and tags models: a model menu creature) or `glyph`
    (support models: an icon from assets/icons/ui), exactly one.
  - `credit`, `licence` (`name` and `url`) and `modelPage`: shown on the
    Licences page. Keep the model's own name (SenseVoice's licence asks for
    it) and re-read each licence before a release.
  - `files`: each file's `name` on the phone, `url`, `bytes` and `sha256`
    (64 lower-case hex digits). Pin addresses to a fixed commit or release,
    never `main`.
  - `outputLanguages` (optional, text models): the Settings › Language for
    AI notes languages the model can write, spelled exactly as that menu
    does (`"Chinese (Simplified)"`). With a local model picked, the menu
    greys out the others, and a saved one it can't write makes its
    summaries, gists and tags follow each recording. Absent: none. A label
    the menu doesn't have is named and left out.
  - `newTagLanguage` (optional, text models, default false): true when the
    model writes the tags it makes up in the picked language and keeps the
    user's list tags as written; holo then asks it to. False: its new tags
    get no language line, and Settings says so under the menu (LFM2.5 1.2B
    translated list tags in tests, 2026-11-25).
  - `strictListPrompt` (optional, text models, default false): true sends
    the strict list-only tag prompt when "Let AI suggest new tags" is off,
    as the cloud does (the fine-tuned Qwen learned it). False: the
    prefer-list prompt (LFM2.5 1.2B's 1.1.8 workaround).
  - `longRecordings` (optional, text models): how a recording too long for
    one request is tagged. `"merge"`: each part is tagged, then one merge
    request writes the tags and gist (the fine-tuned Qwen learned it).
    `"vote"` (the default): the tags most parts gave win, no merge request.
  - Time estimates (optional, text models, whole seconds on a phone CPU,
    measured on a Galaxy S23 Ultra): `tagSecondsWhole` (a tag request that
    fits in one go), `tagSecondsPerPart` (one part of a long recording),
    `tagSecondsMerge` (the merge request; 0 for a vote model),
    `summarySecondsPerPart` and `summaryExtraSeconds` (a phone summary's
    part and its overview). Re-tag all's confirm adds them up per
    recording, counting each long recording's parts. Qwen3.5 0.8B
    (fine-tuned): whole 6–29 s by length, parts 20–37 s, merge 8–17 s,
    summary parts 41–47 s, overview 43 s (2026-11-26). Left out: app.json's
    `phoneAi.llm.retagSecondsPerRecording` and `phoneAi.roughNotes`
    `secondsPerPart` / `extraSeconds`.
  - `archive` (optional): when the files come out of one `.tar.bz2`: its
    `url`, `bytes` and `sha256`; each file then names its `archiveMember`
    (its path inside) instead of a `url`.
- `speechModels`: the phone's speech models in the Speech model menu:
  `id` (the saved choice: `xasr` or `senseVoice`), the `pack` it needs,
  `name` and `description`.
- `textModels`: the local text models (tags, gists and phone summaries) in
  the Tags and gists and Summaries menus: `id` (`qwen` or `lfm`; each has
  two fixed saved picks in the code, AppConstants.localTextPicks), the
  `pack` it runs (a `tags` pack), `name` and `description` (the menu line).
  The first is the default for new setups (Qwen3.5 0.8B fine-tuned). Each
  job keeps its own pick; a pick runs its own pack's file. Optional
  `onCpu` and `onGpu`: what running it on the CPU or the GPU costs, shown
  under Settings › Local inference › Tags, gists and summaries run on for the model the tags
  pick runs (and in its Help demo for the default). The CPU line follows
  "The default · ", so it starts lower case ("about 4.5 GB of memory");
  the GPU line stands alone ("About 2 GB of memory · much faster"). Use
  measured numbers: an S23 Ultra benchmark for LFM2.5 1.2B (2.1 GB CPU, 4.1 GB GPU
  peak), an S23 Ultra running holo for Qwen3.5 0.8B (about 4.6 GB CPU,
  1.8 GB GPU). Optional `gpuSavesMemory` (true/false, default false):
  the GPU takes less memory than the CPU for this model, so the note shown
  after the phone closed holo during a tag run may suggest the GPU.
- `socNames`: a phone chip's code (Android's `Build.SOC_MODEL`, upper case)
  and the name shown for it after a GPU check ("SM8550": "Snapdragon 8 Gen
  2"). A chip not listed shows its code.
