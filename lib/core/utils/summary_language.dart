/// Settings › Models & defaults › Language for AI notes (1.1.3): summaries and
/// gists in one language whatever the recording's. Chat and tags are not
/// affected. Stored as the label below in `PrefKeys.summaryLanguage`; ''
/// (or anything unknown) means "Same as the recording".
library;

const kSameAsRecording = 'Same as the recording';

/// The menu, in order, after "Same as the recording".
const kSummaryLanguages = <String>[
  'English',
  'Chinese (Simplified)',
  'Spanish',
  'French',
  'German',
  'Portuguese',
  'Italian',
  'Dutch',
  'Polish',
  'Turkish',
  'Russian',
  'Arabic',
  'Hindi',
  'Japanese',
  'Korean',
  'Thai',
  'Vietnamese',
  'Indonesian',
];

/// The flag drawn next to each menu value ('' = "Same as the recording").
/// Picked by the user: Portuguese = Brazil, Arabic = Saudi Arabia.
const kSummaryLanguageFlags = <String, String>{
  '': '🎙️',
  'English': '🇺🇸',
  'Spanish': '🇪🇸',
  'French': '🇫🇷',
  'German': '🇩🇪',
  'Portuguese': '🇧🇷',
  'Italian': '🇮🇹',
  'Dutch': '🇳🇱',
  'Polish': '🇵🇱',
  'Turkish': '🇹🇷',
  'Russian': '🇷🇺',
  'Arabic': '🇸🇦',
  'Hindi': '🇮🇳',
  'Chinese (Simplified)': '🇨🇳',
  'Japanese': '🇯🇵',
  'Korean': '🇰🇷',
  'Thai': '🇹🇭',
  'Vietnamese': '🇻🇳',
  'Indonesian': '🇮🇩',
};

/// The language a prompt names for [stored], or null for "Same as the
/// recording" ('' or a value this version doesn't know).
String? summaryLanguageForPrompt(String? stored) => switch (stored) {
      'Chinese (Simplified)' => 'Simplified Chinese',
      final s? when kSummaryLanguages.contains(s) => s,
      _ => null,
    };

/// The settings row's value: the label, or "Same as the recording".
String summaryLanguageLabel(String? stored) => summaryLanguageForPrompt(stored) == null ? kSameAsRecording : stored!;
