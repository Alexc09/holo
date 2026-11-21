/// A recording's gist (1.1.3): the one line "Ask across recordings" reads
/// first and Home shows under the title. Written by the tag call
/// (TagService.gistInstruction), the summary (SummaryPromptBuilder.
/// outputContract) and "Prepare older recordings" (LibraryAsk.gistPrompt),
/// all with these words, so every path writes the same kind of line.
library;

import 'package:holo/core/config/prompt_texts.dart';

/// The length a gist prompt asks for. A Home row line on a 384 dp wide
/// phone at normal text size fits 49-50 Latin characters but only ~24
/// Chinese ones; Home ellipsizes a longer gist and the recording page shows
/// up to 3 lines.
const kGistMaxChars = 45;

/// A safety cap only (QA-113 r3: hard cuts at one Home line left gists like
/// "… set the Q3 budget for ads and"): a saved gist keeps its whole sentence
/// up to this display width (Chinese, Japanese and Korean characters and
/// other fullwidth ones count 2, the rest 1). See LibraryAsk.cleanGist.
const kGistMaxWidth = 120;

/// What a gist is (each caller adds which language to write it in):
/// assets/config/prompts/library/gist_style.md.
String get kGistStyle => Prompts.gistStyle.fill({'max_chars': '$kGistMaxChars'});
