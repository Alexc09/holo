/// Which language a text is mainly in, guessed on the phone (1.1.3). Some
/// models (Gemini 3.5 Flash-Lite) answer a Chinese transcript in English, or
/// drift into English halfway through a Spanish one, unless told the language
/// by name, so the summary and gist prompts add it, and chat names the
/// question's language. Non-Latin scripts are told apart by their letters;
/// the major Latin-script languages by counting common function words.
library;

import 'package:holo/core/config/prompt_texts.dart';

/// A non-Latin script "dominates" at this share of a text's word-like units
/// or more; below it (mixed, mostly Latin) there is no hint and the contract's
/// "use the one most of the talking is in" decides.
const double kScriptHintShare = 0.60;

/// The language to name for [text], or null when no non-Latin script has at
/// least [kScriptHintShare] of its word-like units (Latin, mixed, empty).
///
/// Units, so mixed text is measured fairly (an English word is ~5 letters,
/// a Chinese character ~1 word): each Han, kana or Thai character is one
/// unit; each run of Latin, Cyrillic, Arabic, Hebrew, Devanagari, Hangul or
/// Greek letters (a word) is one unit. Han with any noticeable kana is
/// Japanese (kanji + kana), else Chinese.
String? dominantScriptLanguage(String text) {
  final (counts, units) = _units(text);
  if (units == 0) return null;
  int n(_Script s) => counts[s] ?? 0;

  final han = n(_Script.han);
  final kana = n(_Script.kana);
  final candidates = <(String, int)>[
    // Japanese mixes kanji with kana; a few kana among Chinese is noise.
    if (kana > 0 && kana * 10 >= han + kana) ('Japanese', han + kana) else ('Chinese', han + kana),
    ('Korean', n(_Script.hangul)),
    ('Arabic', n(_Script.arabic)),
    ('Hebrew', n(_Script.hebrew)),
    ('Russian or another Cyrillic-script language', n(_Script.cyrillic)),
    ('Hindi or another Devanagari-script language', n(_Script.devanagari)),
    ('Thai', n(_Script.thai)),
    ('Greek', n(_Script.greek)),
  ]..sort((a, b) => b.$2.compareTo(a.$2));
  final best = candidates.first;
  return best.$2 > 0 && best.$2 >= units * kScriptHintShare ? best.$1 : null;
}

/// A Latin-script language "leads" at this share of the stop-word hits or
/// more, with at least the given number of hits (QA-113 r3).
const double kLatinLeadShare = 0.60;

/// Hits a transcript needs before holo names its Latin-script language.
const int kTranscriptMinHits = 6;

/// The main language of [text]: a non-Latin script with
/// [kScriptHintShare] of its units ([dominantScriptLanguage]), else, when
/// Latin-script words are that share, the language whose common function
/// words lead ([latinLanguage]). Null for mixed, unclear or short text.
String? mainLanguage(String text, {int minHits = kTranscriptMinHits}) {
  final script = dominantScriptLanguage(text);
  if (script != null) return script;
  return latinShare(text) >= kScriptHintShare ? latinLanguage(text, minHits: minHits) : null;
}

/// How many word-like units [text] has (see [dominantScriptLanguage]).
int wordUnits(String text) => _units(text).$2;

/// The share of [text]'s word-like units that are Latin-script words.
double latinShare(String text) {
  final (counts, units) = _units(text);
  return units == 0 ? 0 : (counts[_Script.latin] ?? 0) / units;
}

/// English, Spanish, French, German, Portuguese, Italian, Dutch, Polish,
/// Turkish, Indonesian or Vietnamese, when that language's common function
/// words are at least [kLatinLeadShare] of all the hits and number at least
/// [minHits]; else null (another Latin language, a mix, too few words).
String? latinLanguage(String text, {int minHits = kTranscriptMinHits}) {
  final hits = <String, int>{};
  var total = 0;
  for (final w in _latinWords(text)) {
    final lang = _stopWords[w];
    if (lang == null) continue;
    hits[lang] = (hits[lang] ?? 0) + 1;
    total++;
  }
  if (total == 0) return null;
  final best = hits.entries.reduce((a, b) => b.value > a.value ? b : a);
  return best.value >= minHits && best.value >= total * kLatinLeadShare ? best.key : null;
}

/// "The transcript is mainly in Chinese; write every value in that
/// language." for the summary contract; null when there is no hint.
String? transcriptLanguageHint(String transcript, {String what = 'every value'}) {
  final lang = mainLanguage(transcript);
  return lang == null ? null : Prompts.transcriptLanguageHint.fill({'language': lang, 'what': what});
}

/// Chat's last line (QA-113 r3): answer in the question's language, even when
/// the summary or transcripts above are in another, naming it when the
/// question shows it ("The user's question is in English; answer in
/// English."). A Latin-script question holo can't place is "English or
/// another Latin-script language".
String answerLanguageRule(String question) {
  final rule = Prompts.answerLanguage.text;
  final lang = mainLanguage(question, minHits: 1) ??
      (latinShare(question) >= kScriptHintShare ? 'English or another Latin-script language' : null);
  if (lang == null) return rule;
  // A script family ("Russian or another Cyrillic-script language") can't be
  // answered in by name.
  final named = lang.contains(' or another ') ? Prompts.answerLanguageSame : Prompts.answerLanguageNamed;
  return '$rule ${named.fill({'language': lang})}';
}

(Map<_Script, int>, int) _units(String text) {
  final counts = <_Script, int>{};
  var units = 0;
  _Script? run;
  for (final r in text.runes) {
    final s = _scriptOf(r);
    if (s == null) {
      run = null;
      continue;
    }
    if (s.perCharacter || s != run) {
      units++;
      counts[s] = (counts[s] ?? 0) + 1;
    }
    run = s;
  }
  return (counts, units);
}

Iterable<String> _latinWords(String text) sync* {
  final b = StringBuffer();
  for (final r in text.runes) {
    if (_scriptOf(r) == _Script.latin) {
      b.writeCharCode(r);
    } else if (b.isNotEmpty) {
      yield b.toString().toLowerCase();
      b.clear();
    }
  }
  if (b.isNotEmpty) yield b.toString().toLowerCase();
}

/// Common function words, each in one language only (words shared by two of
/// them, like "de", "la", "que", "con", "para", "en", "il", are left out).
final Map<String, String> _stopWords = {
  for (final (lang, words) in const [
    ('English', 'the and is are was were of to with that this have has will you we they it what how for not be on at '
        'from would there about can did does when where who why much many our your'),
    ('Spanish', 'el los las y muy también cuando hay están ya más pero eso nosotros ustedes tiene tienen puede ahora '
        'yo usted cuánto cuántos cuesta cuestan qué dónde quién cuándo entonces bueno'),
    ('French', 'les des du est et une pas nous vous avec pour dans sur mais ce cette elle sont très aussi être avons je '
        'ça au aux combien quoi où quand pourquoi comment alors donc'),
    ('German', 'der die das und ist nicht ein eine mit auf für wir ich sie auch sind haben wird dem den zu von im noch '
        'aber oder wenn dass sehr wie wann warum wer wo viel wieviel'),
    ('Portuguese', 'não é são com uma um os ao dos nós você vocês muito isso isto estão foi mesmo então agora '
        'quanto quantos onde quem porquê'),
    ('Italian', 'gli della delle degli che è sono per anche molto questo questa ho abbiamo siamo nel alla perché più '
        'già cosa essere dei dove chi'),
    ('Dutch', 'het een van niet dat wij zijn hebben met voor op ook maar dit deze naar wat nog kunnen wordt bij ik '
        'jullie heel geen hoeveel waar wanneer waarom hoe'),
    ('Polish', 'w z się nie jest że jak ale tak co są mamy czy dla od już tylko będzie jestem więc bardzo przez który '
        'która gdzie kiedy dlaczego kto'),
    ('Turkish', 've bir bu için ile çok ama var yok olarak daha gibi şu ben biz sen onlar değil kadar sonra şimdi evet '
        'hayır nasıl neden bunu şey nerede kim'),
    ('Indonesian', 'yang dan ini itu dengan untuk tidak ada akan kami kita saya dari ke juga sudah bisa karena atau '
        'pada mereka apa belum harus lebih berapa kapan siapa mengapa bagaimana'),
    ('Vietnamese', 'và của là có không được những các một này cho với người đã sẽ trong khi thì chúng tôi bạn rất '
        'cũng nhưng để đến làm gì bao nhiêu đâu sao'),
  ])
    for (final w in words.split(' ')) w: lang,
};

enum _Script {
  latin,
  han(perCharacter: true),
  kana(perCharacter: true),
  hangul,
  arabic,
  hebrew,
  cyrillic,
  devanagari,
  thai(perCharacter: true),
  greek;

  const _Script({this.perCharacter = false});

  /// One unit per character (no spaces between words) instead of per word.
  final bool perCharacter;
}

_Script? _scriptOf(int r) {
  if ((r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A) || (r >= 0xC0 && r <= 0x24F && r != 0xD7 && r != 0xF7) ||
      (r >= 0x1E00 && r <= 0x1EFF) || // Vietnamese and other precomposed letters
      (r >= 0x0300 && r <= 0x036F)) { // combining accents
    return _Script.latin;
  }
  if ((r >= 0x4E00 && r <= 0x9FFF) || (r >= 0x3400 && r <= 0x4DBF) || (r >= 0xF900 && r <= 0xFAFF) ||
      (r >= 0x20000 && r <= 0x2EBEF)) {
    return _Script.han;
  }
  if ((r >= 0x3040 && r <= 0x30FF) || (r >= 0x31F0 && r <= 0x31FF) || (r >= 0xFF66 && r <= 0xFF9F)) return _Script.kana;
  if ((r >= 0xAC00 && r <= 0xD7AF) || (r >= 0x1100 && r <= 0x11FF) || (r >= 0x3130 && r <= 0x318F)) return _Script.hangul;
  if ((r >= 0x0600 && r <= 0x06FF) || (r >= 0x0750 && r <= 0x077F) || (r >= 0x08A0 && r <= 0x08FF) ||
      (r >= 0xFB50 && r <= 0xFDFF) || (r >= 0xFE70 && r <= 0xFEFF)) {
    return _Script.arabic;
  }
  if (r >= 0x0590 && r <= 0x05FF) return _Script.hebrew;
  if (r >= 0x0400 && r <= 0x052F) return _Script.cyrillic;
  if (r >= 0x0900 && r <= 0x097F) return _Script.devanagari;
  if (r >= 0x0E00 && r <= 0x0E7F) return _Script.thai;
  if (r >= 0x0370 && r <= 0x03FF) return _Script.greek;
  return null;
}
