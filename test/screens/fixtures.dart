// Demo content for the screen-render harness
// (scenarios `empty`, `first`, `week`, `many`,
// `busy`, `errors`, `nokey`, `folders`, `storage`), seeded into an in-memory
// drift database plus SharedPreferences / secure-storage mock values.
//
// Clock: the app reads `DateTime.now()` everywhere (no injectable clock), so
// every date is built relative to the real "today". Run
// the tests through `run_screens.sh`, which picks a TZ where the local hour
// is an evening hour, so the greeting reads "Good evening".

import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesper/core/config/pref_keys.dart';
import 'package:vesper/core/database/app_database.dart';
import 'package:vesper/core/utils/constants.dart';

/// Where the demo recordings' (empty) audio files live when a test needs the
/// file to exist (the transcription manager stats it before a job runs).
final demoAudioDir = '${Directory.systemTemp.path}/holo-screens/demo-audio';

// ---------------------------------------------------------------------------
// Model names (display names → app model ids)
// ---------------------------------------------------------------------------

// The app's ids for the display names (P1's Gemini/OpenRouter ids
// are the app's current generation, e.g. "DeepSeek V4" → deepseek-v3.2).
final modelIds = <String, String>{
  'GPT-6 Astra': 'gpt-6-astra',
  'GPT-6.1 Sol': 'gpt-6.1-sol',
  'GPT-6.1 Terra': 'gpt-6.1-terra',
  'GPT-6 Luna': 'gpt-6-luna',
  'Gemini 3.1 Pro': AppConstants.geminiPro,
  'Gemini 3 Flash': AppConstants.geminiFlash,
  'Gemini 3 Flash-Lite': AppConstants.geminiFlashLite,
  'Mistral Large 3': AppConstants.openRouterMistralLarge,
  'DeepSeek V4': AppConstants.openRouterDeepSeek,
  'Llama 5 Maverick': AppConstants.openRouterLlama,
  'Claude Fable 5.1': 'global.anthropic.claude-fable-5-1',
  'Claude Opus 5.5': 'global.anthropic.claude-opus-5-5',
  'Claude Sonnet 5.5': 'global.anthropic.claude-sonnet-5-5',
  'Claude Haiku 5.5': 'global.anthropic.claude-haiku-5-5',
  'GPT-4o Transcribe': AppConstants.transcriptionModelDiarize,
  'Muse Voice Transcribe': AppConstants.transcriptionModelMuse,
  'Gemini 3 Flash Audio': AppConstants.transcriptionModelGemini,
};

const _providerOf = <String, String>{
  'GPT-6 Astra': 'openai',
  'GPT-6.1 Sol': 'openai',
  'GPT-6.1 Terra': 'openai',
  'GPT-6 Luna': 'openai',
  'Gemini 3.1 Pro': 'gemini',
  'Gemini 3 Flash': 'gemini',
  'Gemini 3 Flash-Lite': 'gemini',
  'Mistral Large 3': 'openrouter',
  'DeepSeek V4': 'openrouter',
  'Llama 5 Maverick': 'openrouter',
  'Claude Fable 5.1': 'bedrock',
  'Claude Opus 5.5': 'bedrock',
  'Claude Sonnet 5.5': 'bedrock',
  'Claude Haiku 5.5': 'bedrock',
  'GPT-4o Transcribe': 'openai',
  'Muse Voice Transcribe': 'meta',
  'Gemini 3 Flash Audio': 'gemini',
};

String modelId(String name) => modelIds[name] ?? name;
String providerOf(String name) => _providerOf[name] ?? 'bedrock';

// ---------------------------------------------------------------------------
// Plain demo types
// ---------------------------------------------------------------------------

class DemoSpeaker {
  const DemoSpeaker(this.id, this.name);
  final String id;
  final String name;
}

class DemoSeg {
  DemoSeg(this.s, this.t, this.e, this.x);
  final String s;
  int t;
  int e;
  final String x;
}

class DemoAction {
  const DemoAction(this.who, this.text);
  final String who;
  final String text;
}

class DemoSummary {
  DemoSummary({
    required this.model,
    this.at,
    required this.overview,
    this.points = const [],
    this.decisions = const [],
    this.actions = const [],
  });
  String model;
  DateTime? at;
  final String overview;
  final List<String> points;
  List<String> decisions;
  final List<DemoAction> actions;
}

class DemoChat {
  const DemoChat(this.q, this.a, this.src, this.model, this.cost);
  final String q;
  final String a;
  final List<int> src;
  final String model;
  final double cost;
}

class DemoCost {
  DemoCost({this.transcription = 0, this.summary = 0, this.chat = 0, this.tagging = 0});
  double transcription, summary, chat, tagging;
}

/// `transcribed`, `transcribing`, `summarizing`, `none`, `importing`,
/// `failed`, `sumfailed`.
class DemoRec {
  DemoRec({
    required this.id,
    required this.title,
    required this.folder,
    required this.createdAt,
    required this.duration,
    required this.status,
    this.progress,
    this.tags = const [],
    DemoCost? cost,
    this.speakers = const [],
    this.segments = const [],
    this.summary,
    this.chats = const [],
    this.jobError,
    this.jobErrorAt,
    this.summaryError,
    this.summaryErrorAt,
  }) : cost = cost ?? DemoCost();
  final String id;
  final String title;
  String folder;
  DateTime createdAt;
  int duration; // seconds
  String status;
  final int? progress;
  List<String> tags;
  final DemoCost cost;
  List<DemoSpeaker> speakers;
  List<DemoSeg> segments;
  DemoSummary? summary;
  List<DemoChat> chats;
  final String? jobError;
  final DateTime? jobErrorAt;
  final String? summaryError;
  final DateTime? summaryErrorAt;
}

class DemoUsage {
  const DemoUsage(this.op, this.model, this.rec, this.at, this.cost);
  final String op;
  final String model;
  final String rec;
  final DateTime at;
  final double cost;
}

class DemoFlags {
  const DemoFlags({
    this.noKey = false,
    this.invalidKey = false,
    this.storageLeftGB = 38.4,
    this.storageTotalGB = 128,
  });
  final bool noKey;
  final bool invalidKey;
  final double storageLeftGB;
  final double storageTotalGB;
}

class DemoSet {
  DemoSet({required this.recordings, required this.usage, required this.folders, this.flags = const DemoFlags()});
  final List<DemoRec> recordings;
  final List<DemoUsage> usage;
  final List<String> folders;
  final DemoFlags flags;
}

// ---------------------------------------------------------------------------
// Clock helpers (relative to the real today)
// ---------------------------------------------------------------------------

final DateTime _today = () {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day);
}();

/// `daysAgo` days before today at `h:m` local time.
DateTime at(int daysAgo, int h, [int m = 0]) =>
    DateTime(_today.year, _today.month, _today.day - daysAgo, h, m);

DateTime plusMin(DateTime d, int min) => d.add(Duration(minutes: min));

double r3(double n) => (n * 1000).round() / 1000;

/// mulberry32, so generated data is deterministic.
class Rng {
  Rng(int seed) : _s = seed & _m;
  static const _m = 0xFFFFFFFF;
  int _s;

  static int _imul(int a, int b) => (a * b) & _m;

  double call() {
    _s = (_s + 0x6D2B79F5) & _m;
    var t = _imul(_s ^ (_s >> 15), (1 | _s) & _m);
    t = (((t + _imul(t ^ (t >> 7), (61 | t) & _m)) & _m) ^ t) & _m;
    return ((t ^ (t >> 14)) & _m) / 4294967296;
  }

  T pick<T>(List<T> a) => a[(call() * a.length).floor()];
  double between(double a, double b) => a + call() * (b - a);
}

// ---------------------------------------------------------------------------
// Base demo data. Dates are written for
// NOW = 2026-11-07, so each ISO date becomes (daysAgo, h, m).
// ---------------------------------------------------------------------------

List<DemoRec> _baseRecordings() {
  final r1 = DemoRec(
    id: 'r1',
    title: 'Weekly product sync',
    folder: 'Work',
    createdAt: at(1, 10, 2),
    duration: 2832,
    status: 'transcribed',
    tags: ['meeting', 'product', 'roadmap'],
    cost: DemoCost(transcription: 0.283, summary: 0.041, chat: 0.064, tagging: 0.004),
    speakers: const [DemoSpeaker('s1', 'Emma'), DemoSpeaker('s2', 'Daniel'), DemoSpeaker('s3', 'Sarah'), DemoSpeaker('s4', 'Tom')],
    segments: [
      DemoSeg('s1', 0, 21, "Okay, let's start. Three things today: the offline mode slip, the onboarding numbers, and whether we cut the export redesign from this cycle."),
      DemoSeg('s2', 21, 58, "Offline mode is about a week behind. Sync conflicts on edited transcripts were harder than we thought, so I'd rather ship it behind a flag than rush it."),
      DemoSeg('s1', 58, 74, 'A flag works. Can we still get it to the beta group by the 20th?'),
      DemoSeg('s2', 74, 96, "Yes, if QA can start on Monday. I'll write up the conflict rules so nobody has to guess."),
      DemoSeg('s3', 96, 141, 'On onboarding: completion went up after we moved the API key step later, but people still drop at the permissions page. I think the copy is doing too much work.'),
      DemoSeg('s4', 141, 172, "That matches what I hear on calls. Folks don't understand why we need notifications. They think it's marketing."),
      DemoSeg('s3', 172, 203, "Then we explain it in one line — it's how recording keeps running in the background — and make it skippable."),
      DemoSeg('s1', 203, 231, 'Good. Sarah, can you have a new version of that screen by Thursday? Tom, send her the three clearest quotes from customers.'),
      DemoSeg('s4', 231, 246, "Sure, I'll pull them today."),
      DemoSeg('s1', 246, 289, "Last item, export. I want to cut the redesign and only fix the PDF margins. It's the one complaint that keeps coming back."),
      DemoSeg('s2', 289, 312, 'Agreed. The margin fix is half a day. The redesign can wait for next cycle.'),
      DemoSeg('s1', 312, 330, "Great, that's decided. Same time next week."),
    ],
    summary: DemoSummary(
      model: 'Claude Sonnet 5.5',
      at: at(1, 10, 55),
      overview: 'The team agreed to ship offline mode behind a feature flag to beta testers by Nov 20, rework the permissions step in onboarding, and cut the export redesign in favour of a quick PDF margin fix.',
      points: const [
        'Offline mode is about a week late because of sync conflicts on edited transcripts; it will ship behind a flag.',
        'Onboarding completion improved after moving the API-key step, but users still drop at the permissions page.',
        'Customers misread the notification request as marketing; the copy should explain background recording in one line.',
        'Export redesign moves to next cycle; only the PDF margin bug gets fixed now.',
      ],
      decisions: const ['Offline mode ships behind a feature flag, not in the main release.', 'Export redesign is cut from this cycle; only PDF margins get fixed.'],
      actions: const [
        DemoAction('s2', 'Write up the sync-conflict rules before QA starts on Monday.'),
        DemoAction('s3', 'Deliver a revised permissions screen by Thursday.'),
        DemoAction('s4', 'Send Sarah the three clearest customer quotes today.'),
        DemoAction('s2', 'Fix the PDF export margins (about half a day).'),
      ],
    ),
    chats: const [
      DemoChat('When does offline mode reach the beta group?', 'By November 20, behind a feature flag. Daniel said that works as long as QA can start on Monday, and he’ll write up the sync-conflict rules first so nobody has to guess.', [2, 3], 'Claude Sonnet 5.5', 0.033),
      DemoChat('Who is fixing the permissions screen?', 'Sarah. Emma asked her for a new version of the permissions screen by Thursday, and Tom is sending her the three clearest customer quotes today.', [7, 8], 'Claude Sonnet 5.5', 0.031),
    ],
  );

  final r2 = DemoRec(
    id: 'r2',
    title: 'Customer interview — Harbor Dental',
    folder: 'Work',
    createdAt: at(2, 15, 31),
    duration: 1960,
    status: 'transcribed',
    tags: ['interview', 'customer', 'research'],
    cost: DemoCost(transcription: 0.196, summary: 0.028, chat: 0.007, tagging: 0.003),
    speakers: const [DemoSpeaker('s1', 'Emma'), DemoSpeaker('s2', 'Dr. Lucy Parker')],
    segments: [
      DemoSeg('s1', 0, 18, 'Thanks for making time, Lucy. Could you walk me through how you record patient consultations today?'),
      DemoSeg('s2', 18, 62, "Mostly I don't. I take quick notes between patients and fill in the chart at the end of the day. By then I've forgotten half of what was said."),
      DemoSeg('s1', 62, 80, 'What would have to be true for you to record every consultation?'),
      DemoSeg('s2', 80, 131, "It has to stay on my phone. Patient data can't sit on some company's server, and I need to be able to delete a recording on the spot if someone asks."),
      DemoSeg('s1', 131, 149, 'And the transcript itself — how would you use it?'),
      DemoSeg('s2', 149, 197, "Honestly, I'd only read the summary. Treatment discussed, what the patient agreed to, and what I promised to follow up on. Speaker names matter, because the hygienist talks too."),
      DemoSeg('s1', 197, 214, 'How much would you pay for that each month?'),
      DemoSeg('s2', 214, 248, "If it saves me thirty minutes a day, a lot. But I want to see what each summary costs. I don't like surprise bills."),
    ],
    summary: DemoSummary(
      model: 'Claude Sonnet 5.5',
      at: at(2, 16, 20),
      overview: 'Dr. Parker would record consultations only if data stays on her phone and can be deleted instantly. She mainly wants short summaries with speaker names, and visible per-summary costs.',
      points: const [
        'Today she writes charts at the end of the day and forgets details.',
        'On-device storage and instant deletion are hard requirements.',
        'She would read summaries, not full transcripts: treatment, consent, follow-ups.',
        'Speaker names matter because the hygienist also speaks.',
        'Willing to pay if it saves ~30 minutes a day, but wants cost per summary shown.',
      ],
      decisions: const ['On-device storage is a must-have for clinics.', 'Show the cost of every summary up front.'],
      actions: const [
        DemoAction('s1', 'Share the cost-per-summary screen with Lucy for feedback.'),
        DemoAction('s1', 'Add "delete right after recording" to the research notes.'),
      ],
    ),
    chats: const [
      DemoChat('What does Dr. Parker need before she records?', 'Two things: the recordings have to stay on her phone, and she must be able to delete one on the spot if a patient asks.', [3], 'Gemini 3 Flash', 0.004),
      DemoChat('Would she pay for it?', 'Yes, if it saves her about thirty minutes a day. She wants to see what each summary costs first, because she doesn’t like surprise bills.', [7], 'Gemini 3 Flash', 0.003),
    ],
  );

  final r3 = DemoRec(
    id: 'r3',
    title: 'Pricing page review',
    folder: 'Work',
    createdAt: at(0, 9, 5),
    duration: 1085,
    status: 'transcribing',
    progress: 42,
  );

  final r4 = DemoRec(
    id: 'r4',
    title: '1:1 with Sarah',
    folder: 'Work',
    createdAt: at(3, 11, 0),
    duration: 1590,
    status: 'transcribed',
    tags: ['1:1'],
    cost: DemoCost(transcription: 0.048, tagging: 0.002),
    speakers: const [DemoSpeaker('s1', 'Emma'), DemoSpeaker('s2', 'Sarah')],
    segments: [
      DemoSeg('s1', 0, 16, 'How are you feeling about the workload this cycle?'),
      DemoSeg('s2', 16, 58, 'Busy but okay. The thing that drains me is switching between onboarding and the settings work in the same day.'),
      DemoSeg('s1', 58, 81, "Let's protect two mornings a week for onboarding only. Would that help?"),
      DemoSeg('s2', 81, 112, "A lot. I'd also like to present the settings split at design review instead of over chat."),
      DemoSeg('s1', 112, 130, "Great — I'll put you on the agenda for next Wednesday."),
    ],
  );

  final r5 = DemoRec(
    id: 'r5',
    title: 'Cognitive Psychology — Lecture 7: Memory',
    folder: 'Lectures',
    createdAt: at(4, 9, 0),
    duration: 4364,
    status: 'transcribed',
    tags: ['lecture', 'psychology'],
    cost: DemoCost(transcription: 0.436, summary: 0.062, chat: 0.021, tagging: 0.004),
    speakers: const [DemoSpeaker('s1', 'Prof. Miller'), DemoSpeaker('s2', 'Student')],
    segments: [
      DemoSeg('s1', 0, 48, 'Today we move from attention to memory. I want you to leave with one model in your head: encoding, storage, retrieval — and that each can fail separately.'),
      DemoSeg('s1', 48, 112, 'Working memory is small. The classic estimate is seven items, but modern work puts it closer to four chunks. Chunking is how experts cheat that limit.'),
      DemoSeg('s2', 112, 128, 'Is a chunk always the same size?'),
      DemoSeg('s1', 128, 176, "No — that's the point. A chess master's chunk is a whole board position. Yours might be a single piece. Size depends on what you already know."),
      DemoSeg('s1', 176, 241, 'For the exam, know the testing effect: retrieving information strengthens it more than re-reading. So close your notes and quiz yourself.'),
      DemoSeg('s1', 241, 290, 'Next week: forgetting curves and spacing. Read chapter eight before you come.'),
    ],
    summary: DemoSummary(
      model: 'Mistral Large 3',
      at: at(4, 11, 2),
      overview: 'Lecture 7 introduced memory as encoding, storage and retrieval, covered working-memory limits and chunking, and stressed the testing effect for exam preparation.',
      points: const [
        'Memory has three stages — encoding, storage, retrieval — that can fail independently.',
        'Working memory holds about four chunks; chunk size grows with expertise.',
        'Retrieval practice (self-testing) beats re-reading.',
        'Next lecture covers forgetting curves and spaced repetition.',
      ],
      decisions: const ['Prepare for the exam with self-testing, not re-reading.'],
      actions: const [
        DemoAction('s2', "Read chapter eight before next week's lecture."),
        DemoAction('s2', 'Make self-quiz cards for chunking and the testing effect.'),
      ],
    ),
    chats: const [
      DemoChat('How should I study for the exam?', 'Use the testing effect: close your notes and quiz yourself, because retrieving information strengthens it more than re-reading does. Prof. Miller also asked everyone to read chapter eight before next week.', [4, 5], 'GPT-6.1 Sol', 0.021),
    ],
  );

  final r6 = DemoRec(
    id: 'r6',
    title: 'Study group — exam prep',
    folder: 'Study',
    createdAt: at(1, 18, 20),
    duration: 3250,
    status: 'summarizing',
    tags: ['study'],
    cost: DemoCost(transcription: 0.325, tagging: 0.003),
    speakers: const [DemoSpeaker('s1', 'Ryan'), DemoSpeaker('s2', 'Kate'), DemoSpeaker('s3', 'Me')],
    segments: [
      DemoSeg('s1', 0, 30, "Let's split the syllabus. I'll take perception and attention, since I missed the memory lecture anyway."),
      DemoSeg('s2', 30, 61, "I'll do memory and forgetting. Can someone share the lecture seven recording?"),
      DemoSeg('s3', 61, 84, "I have it, with a summary. I'll send it tonight and take language and reasoning."),
      DemoSeg('s1', 84, 110, "Perfect. Let's meet Sunday and quiz each other — no re-reading allowed."),
    ],
  );

  final r7 = DemoRec(
    id: 'r7',
    title: 'Podcast notes: building in public',
    folder: 'Default',
    createdAt: at(18, 8, 15),
    duration: 768,
    status: 'transcribed',
    tags: ['ideas', 'podcast'],
    cost: DemoCost(transcription: 0.077, summary: 0.003, chat: 0.003, tagging: 0.001),
    speakers: const [DemoSpeaker('s1', 'Me')],
    segments: [
      DemoSeg('s1', 0, 40, 'Notes from the episode on building in public. Main idea: share the decision, not just the result.'),
      DemoSeg('s1', 40, 92, 'They post the cost of every experiment. People trust numbers they can check.'),
      DemoSeg('s1', 92, 131, 'Idea for holo: a monthly post with our real API spend per recording hour.'),
    ],
    summary: DemoSummary(
      model: 'DeepSeek V4',
      at: at(18, 8, 30),
      overview: "Notes on building in public: share decisions and real numbers. Idea — publish holo's real API spend per recording hour each month.",
      points: const ['Share the reasoning behind decisions, not just outcomes.', 'Checkable numbers build trust.', 'Possible monthly "cost per recording hour" post.'],
      decisions: const ['Try a monthly "cost per recording hour" post.'],
      actions: const [DemoAction('s1', 'Draft the first monthly cost post.')],
    ),
    chats: const [
      DemoChat('What should the first cost post include?', 'The real API spend per recording hour, since the episode’s point was that people trust numbers they can check. Share the decision behind it too, not just the result.', [1, 2], 'DeepSeek V4', 0.003),
    ],
  );

  final r8 = DemoRec(
    id: 'r8',
    title: 'Voice memo — app idea',
    folder: 'Default',
    createdAt: at(0, 7, 42),
    duration: 134,
    status: 'none',
  );

  final r9 = DemoRec(
    id: 'r9',
    title: 'Apartment viewing notes',
    folder: 'Default',
    createdAt: at(24, 17, 10),
    duration: 391,
    status: 'transcribed',
    tags: ['personal', 'housing'],
    cost: DemoCost(transcription: 0.039, summary: 0.006, chat: 0.009, tagging: 0.001),
    speakers: const [DemoSpeaker('s1', 'Me'), DemoSpeaker('s2', 'Sam (agent)')],
    segments: [
      DemoSeg('s2', 0, 30, "Rent is fixed for two years, utilities aren't included, and the deposit is two months."),
      DemoSeg('s1', 30, 48, 'Is the heating shared or per apartment?'),
      DemoSeg('s2', 48, 75, 'Per apartment. The building was renovated in 2022, so the windows are new too.'),
      DemoSeg('s1', 75, 92, 'Okay. When would I need to decide?'),
      DemoSeg('s2', 92, 110, 'By Friday — there are two more viewings this week.'),
    ],
    summary: DemoSummary(
      model: 'Claude Haiku 5.5',
      at: at(24, 17, 30),
      overview: 'Rent fixed for two years, utilities extra, two-month deposit. Individual heating and new windows. Decision needed by Friday.',
      points: const ['Two-year fixed rent; utilities not included.', 'Deposit: two months.', 'Heating per apartment; renovated in 2022.', 'Decide by Friday.'],
      decisions: const ['Ask for utility bills before deciding.'],
      actions: const [DemoAction('s1', "Ask for last winter's utility bills."), DemoAction('s1', 'Reply to Sam by Friday.')],
    ),
    chats: const [
      DemoChat('What do I still need to find out?', 'Utilities aren’t included, so ask for last winter’s utility bills to estimate the real monthly cost. You also need to reply to Sam by Friday, because there are two more viewings this week.', [0, 4], 'Claude Haiku 5.5', 0.009),
    ],
  );

  final r10 = DemoRec(
    id: 'r10',
    title: 'Dentist follow-up call',
    folder: 'Default',
    createdAt: at(38, 12, 5),
    duration: 245,
    status: 'transcribed',
    tags: ['personal', 'health'],
    cost: DemoCost(transcription: 0.025, tagging: 0.001),
    speakers: const [DemoSpeaker('s1', 'Me'), DemoSpeaker('s2', 'Clinic')],
    segments: [
      DemoSeg('s2', 0, 26, 'We can fit you in on the 12th at 8:30 for the crown fitting.'),
      DemoSeg('s1', 26, 40, 'That works. Do I need to bring anything?'),
      DemoSeg('s2', 40, 61, "Just your insurance card, and please don't eat for an hour before."),
    ],
  );

  return [r1, r2, r3, r4, r5, r6, r7, r8, r9, r10];
}

List<DemoUsage> _baseUsage() => [
      DemoUsage('chat', 'Claude Sonnet 5.5', 'r1', at(1, 13, 37), 0.031),
      DemoUsage('chat', 'Claude Sonnet 5.5', 'r1', at(1, 13, 35), 0.033),
      DemoUsage('summary', 'Claude Sonnet 5.5', 'r1', at(1, 10, 55), 0.041),
      DemoUsage('tagging', 'GPT-6 Luna', 'r1', at(1, 10, 54), 0.004),
      DemoUsage('transcription', 'GPT-4o Transcribe', 'r1', at(1, 10, 52), 0.283),
      DemoUsage('transcription', 'Muse Voice Transcribe', 'r6', at(1, 19, 20), 0.325),
      DemoUsage('tagging', 'GPT-6 Luna', 'r6', at(1, 19, 21), 0.003),
      DemoUsage('summary', 'Claude Sonnet 5.5', 'r2', at(2, 16, 20), 0.028),
      DemoUsage('transcription', 'GPT-4o Transcribe', 'r2', at(2, 16, 12), 0.196),
      DemoUsage('tagging', 'GPT-6 Luna', 'r2', at(2, 16, 13), 0.003),
      DemoUsage('transcription', 'Gemini 3 Flash Audio', 'r4', at(3, 11, 40), 0.048),
      DemoUsage('chat', 'GPT-6.1 Sol', 'r5', at(4, 21, 10), 0.021),
      DemoUsage('summary', 'Mistral Large 3', 'r5', at(4, 11, 2), 0.062),
      DemoUsage('transcription', 'Muse Voice Transcribe', 'r5', at(4, 10, 30), 0.436),
      DemoUsage('summary', 'DeepSeek V4', 'r7', at(18, 8, 30), 0.003),
      DemoUsage('transcription', 'GPT-4o Transcribe', 'r7', at(18, 8, 29), 0.077),
      DemoUsage('chat', 'Claude Haiku 5.5', 'r9', at(24, 18, 2), 0.009),
      DemoUsage('summary', 'Claude Haiku 5.5', 'r9', at(24, 17, 30), 0.006),
      DemoUsage('transcription', 'GPT-4o Transcribe', 'r9', at(24, 17, 25), 0.039),
      DemoUsage('transcription', 'GPT-4o Transcribe', 'r10', at(38, 12, 20), 0.025),
      // v2 moreChats
      DemoUsage('chat', 'Gemini 3 Flash', 'r2', at(2, 16, 44), 0.004),
      DemoUsage('chat', 'Gemini 3 Flash', 'r2', at(2, 16, 47), 0.003),
      DemoUsage('chat', 'DeepSeek V4', 'r7', at(18, 9, 8), 0.003),
    ];

const baseFolders = ['Default', 'Work', 'Study', 'Lectures'];

// ---------------------------------------------------------------------------
// Special recordings (week + many)
// ---------------------------------------------------------------------------

List<DemoSeg> _lectureSegments() {
  final R = Rng(11);
  const C = ['slow-wave sleep', 'REM sleep', 'the hippocampus', 'sleep spindles', 'memory replay', 'synaptic downscaling', 'consolidation', 'interference', 'the neocortex', 'reconsolidation', 'retrieval practice', 'spaced repetition', 'the forgetting curve', 'emotional memories', 'procedural skills', 'targeted memory reactivation'];
  const L = [
    'So {a} is where {b} really starts to matter.', 'If you remember one thing today, it is that {a} supports {b}.', 'Let us look at the evidence for {a}.',
    'The classic study here compared {a} with {b}.', 'Notice that {a} does not happen evenly across the night.', 'This is why {a} and {b} are so easy to confuse.',
    'Write this down: {a} strengthens what {b} has already tagged as important.', 'Here is the graph. The steeper line is {a}; the flat one is {b}.',
    'A common exam mistake is to say {a} replaces {b}. It does not.', 'Think of {a} as rehearsal and {b} as filing.', 'We will come back to {a} after the break.',
    'Most of the effect comes from {a}, not from the total hours slept.', 'In rats, you can literally watch {a} replay the maze in the same order.',
    'The practical point: protect {a} the night after you learn something new.', 'Some of you asked about {a} last week, so here is the short answer.',
  ];
  const Q = ['Does {a} also happen during naps?', 'How do you actually measure {a} in people?', 'Is {a} the same thing as {b}?', 'Would caffeine in the afternoon affect {a}?', 'Is {a} on the exam?', 'Does {a} work differently in older adults?'];
  const A = ['Good question. Short naps mostly give you {a}, so partly yes.', 'Yes, but only the basics of {a}.', 'Not quite. {a} is one part of {b}.', 'We measure {a} with EEG, so electrodes on the scalp overnight.', 'It does, and that is a whole topic on its own. Briefly: less {a}.'];
  String fill(String s) {
    final a = R.pick(C);
    var b = R.pick(C);
    if (b == a) b = R.pick(C);
    final out = s.replaceFirst('{a}', a).replaceFirst('{b}', b);
    return out.substring(0, 1).toUpperCase() + out.substring(1);
  }

  final segs = <DemoSeg>[];
  var t = 0;
  const total = 11052;
  var i = 0;
  while (t < total - 8) {
    String s, x;
    if (i > 3 && R() < 0.11) {
      s = R.pick(['s2', 's3', 's4', 's5', 's6']);
      x = fill(R.pick(Q));
    } else if (segs.isNotEmpty && segs.last.s != 's1') {
      s = 's1';
      x = fill(R.pick(A));
    } else {
      s = 's1';
      x = fill(R.pick(L));
      if (R() < 0.45) x = '$x ${fill(R.pick(L))}';
    }
    final len = (6 + x.length / 10 + R() * 4).round();
    segs.add(DemoSeg(s, t, (t + len).clamp(0, total), x));
    t += len;
    i++;
  }
  segs[0] = DemoSeg(segs[0].s, segs[0].t, segs[0].e, 'Okay, let us start. Today is sleep and memory, which is probably the most useful lecture of the term for you personally.');
  return segs;
}

const _meetingSpk = [DemoSpeaker('s1', 'Emma'), DemoSpeaker('s2', 'Lucy'), DemoSpeaker('s3', 'Ben'), DemoSpeaker('s4', 'Grace')];

List<DemoSeg> _meetingSegs() => [
      DemoSeg('s1', 0, 31, 'Launch readiness. We go through the checklist and anything red gets an owner today.'),
      DemoSeg('s2', 31, 74, 'Store listing is done. Screenshots are approved, and the privacy section matches what the app actually does.'),
      DemoSeg('s3', 74, 118, 'Crash rate on the beta is under half a percent. The one remaining crash is on very old Android versions.'),
      DemoSeg('s1', 118, 151, 'Then we raise the minimum version instead of fixing it. Nobody on the beta uses it.'),
      DemoSeg('s4', 151, 197, 'Support docs are live. The most viewed page is still how API keys work, so that answers what people worry about.'),
      DemoSeg('s2', 197, 239, 'Pricing copy is final. We say clearly that you pay your provider directly and we never see the bill.'),
      DemoSeg('s3', 239, 282, 'Rollout plan: ten percent on Tuesday, fifty on Thursday, everyone the Monday after if nothing breaks.'),
      DemoSeg('s1', 282, 318, 'Good. Grace, you own the rollback switch. Ben, watch the crash dashboard for the first 48 hours.'),
      DemoSeg('s4', 318, 350, 'I will also prepare a short post explaining the costs with real examples.'),
      DemoSeg('s1', 350, 371, 'Great. We are green. Ship it Tuesday.'),
    ];

DemoSummary _meetingSum() => DemoSummary(
      model: 'Claude Sonnet 5.5',
      at: at(5, 15, 40),
      overview: 'The team confirmed launch readiness: store listing, support docs and pricing copy are done, crash rate is under 0.5%, and a staged rollout starts Tuesday.',
      points: const ['Store listing and privacy section are approved.', 'The last crash only affects very old Android versions.', 'Staged rollout: 10% Tuesday, 50% Thursday, 100% the Monday after.'],
      decisions: const ['Raise the minimum Android version instead of fixing the old crash.', 'Ship on Tuesday.'],
      actions: const [DemoAction('s4', 'Own the rollback switch and write the cost post.'), DemoAction('s3', 'Watch the crash dashboard for 48 hours.')],
    );

List<DemoRec> specials() {
  final lec = DemoRec(
    id: 'r-lecture',
    title: 'Neuroscience 204 — Lecture 11: Sleep and memory',
    folder: 'Lectures',
    createdAt: at(2, 9, 0),
    duration: 11052,
    status: 'transcribed',
    tags: ['lecture', 'study'],
    cost: DemoCost(transcription: 0.332, summary: 0.118, tagging: 0.004),
    speakers: const [DemoSpeaker('s1', 'Dr. Brooks'), DemoSpeaker('s2', 'Lucy'), DemoSpeaker('s3', 'Ben'), DemoSpeaker('s4', 'Grace'), DemoSpeaker('s5', 'Sam'), DemoSpeaker('s6', 'Kate')],
    segments: _lectureSegments(),
    summary: DemoSummary(
      model: 'Claude Sonnet 5.5',
      at: at(2, 13, 4),
      overview: 'A three-hour lecture on how sleep consolidates memory: slow-wave sleep replays the day through the hippocampus, REM sleep supports emotional and procedural memory, and protecting the first night after learning matters more than total hours.',
      points: const ['Slow-wave sleep and sleep spindles drive replay from the hippocampus to the neocortex.', 'REM sleep helps emotional memories and motor skills more than facts.', 'Short naps give mostly slow-wave benefits.', 'Retrieval practice plus a full night of sleep beats re-reading.', 'Caffeine late in the day reduces deep sleep.'],
      decisions: const ['The exam covers the basics of targeted memory reactivation only.'],
      actions: const [DemoAction('s1', 'Post the slides and the two study papers.'), DemoAction('s2', 'Read chapter 9 before Thursday.')],
    ),
  );
  final tr = DemoRec(
    id: 'r-transcribing',
    title: 'Design critique — onboarding v3',
    folder: 'Work',
    createdAt: at(0, 11, 20),
    duration: 2214,
    status: 'transcribing',
    progress: 31,
  );
  final qa = <(String, String, List<int>)>[
    ('When do we ship?', 'Tuesday, as a staged rollout: 10% first, 50% on Thursday, then everyone the Monday after if nothing breaks.', [6, 9]),
    ('Who owns the rollback switch?', 'Grace. Emma asked her to own it, and Ben watches the crash dashboard for the first 48 hours.', [7]),
    ('What is the crash rate?', 'Under half a percent on the beta. The one remaining crash only happens on very old Android versions.', [2]),
    ('Are we fixing that crash?', 'No. The team decided to raise the minimum Android version instead, because nobody on the beta uses it.', [3]),
    ('Is the store listing done?', 'Yes. Screenshots are approved and the privacy section matches what the app does.', [1]),
    ('What does the pricing copy say?', 'That you pay your provider directly and holo never sees the bill.', [5]),
    ('Which support page is most viewed?', 'How API keys work. Grace said it answers what people worry about most.', [4]),
    ('Did anyone mention a blog post?', 'Grace will prepare a short post explaining costs with real examples.', [8]),
    ('What happens if something breaks at 10%?', 'The rollout pauses and Grace can flip the rollback switch. Nobody moves to 50% until the dashboard is clean.', [6, 7]),
    ('List every owner and task.', 'Grace: rollback switch and the cost post. Ben: crash dashboard for 48 hours. Emma: final go/no-go on Tuesday.', [7, 8]),
    ('Was anything still red?', 'No. Emma closed the meeting with "We are green. Ship it Tuesday."', [9]),
    ('How long until everyone has it?', 'About a week: Tuesday 10%, Thursday 50%, and the following Monday 100%.', [6]),
    ('What did Lucy cover?', 'The store listing and the pricing copy, both final.', [1, 5]),
    ('Summarise this in one line.', 'Launch is ready; staged rollout from Tuesday with Grace on rollback and Ben on crashes.', [6, 7]),
    ('Draft a message to the team.', 'We are green for launch. Rollout starts Tuesday at 10%, then 50% Thursday and 100% next Monday. Grace owns rollback, Ben watches crashes for 48 hours. Thanks all!', [6, 7, 9]),
  ];
  final chat = <DemoChat>[];
  var chatCost = 0.0;
  for (var i = 0; i < qa.length; i++) {
    final c = r3(0.006 + (i % 4) * 0.004);
    chatCost += c;
    chat.add(DemoChat(qa[i].$1, qa[i].$2, qa[i].$3, 'Claude Sonnet 5.5', c));
  }
  final longchat = DemoRec(
    id: 'r-longchat',
    title: 'Launch readiness review',
    folder: 'Work',
    createdAt: at(5, 14, 30),
    duration: 2470,
    status: 'transcribed',
    tags: ['meeting', 'product'],
    cost: DemoCost(transcription: 0.247, summary: 0.036, chat: r3(chatCost), tagging: 0.003),
    speakers: _meetingSpk,
    segments: _meetingSegs(),
    summary: _meetingSum(),
    chats: chat,
  );
  final empty = DemoRec(
    id: 'r-emptychat',
    title: 'Hiring debrief — product designer',
    folder: 'Work',
    createdAt: at(4, 16, 10),
    duration: 1312,
    status: 'transcribed',
    tags: ['meeting'],
    cost: DemoCost(transcription: 0.131, summary: 0.013, tagging: 0.002),
    speakers: const [DemoSpeaker('s1', 'Emma'), DemoSpeaker('s2', 'Ben')],
    segments: [
      DemoSeg('s1', 0, 34, 'Overall I liked the portfolio. The case study on the booking flow was the strongest.'),
      DemoSeg('s2', 34, 77, 'Same. The whiteboard exercise was a bit slow, but the reasoning was clear.'),
      DemoSeg('s1', 77, 108, 'I would move to the final round. Can you set up the team lunch?'),
      DemoSeg('s2', 108, 126, 'Yes, I will send times today.'),
    ],
    summary: DemoSummary(
      model: 'Mistral Large 3',
      at: at(4, 16, 40),
      overview: 'Both interviewers liked the portfolio and the booking-flow case study, and agreed to move the candidate to the final round.',
      points: const ['Booking-flow case study was the highlight.', 'Whiteboard exercise was slow but well reasoned.'],
      decisions: const ['Move to the final round.'],
      actions: const [DemoAction('s2', 'Send team-lunch times today.')],
    ),
  );
  final nosum = DemoRec(
    id: 'r-nosummary',
    title: 'Call with the contractor',
    folder: 'Default',
    createdAt: at(3, 18, 5),
    duration: 655,
    status: 'transcribed',
    tags: ['personal'],
    cost: DemoCost(transcription: 0.066, tagging: 0.001),
    speakers: const [DemoSpeaker('s1', 'Me'), DemoSpeaker('s2', 'Ruth')],
    segments: [
      DemoSeg('s2', 0, 40, 'I measured the balcony. The railing needs two new posts and the floor boards on the left side are soft.'),
      DemoSeg('s1', 40, 61, 'How much would both cost together?'),
      DemoSeg('s2', 61, 104, 'About 1,400 for the posts and boards. I can start the week after next if you confirm by Friday.'),
      DemoSeg('s1', 104, 120, 'Okay, send it in writing and I will confirm by Friday.'),
    ],
  );
  final failed = DemoRec(
    id: 'r-sumfailed',
    title: 'Quarterly planning — Q1 bets',
    folder: 'Work',
    createdAt: at(6, 10, 0),
    duration: 3905,
    status: 'sumfailed',
    tags: ['meeting', 'roadmap'],
    cost: DemoCost(transcription: 0.391, tagging: 0.003),
    speakers: _meetingSpk,
    segments: [
      DemoSeg('s1', 0, 40, 'Three bets for Q1. Each one gets a sentence on why, and one number that tells us if it worked.'),
      DemoSeg('s2', 40, 92, 'Bet one: search across all recordings. Number: share of people who search at least once a week.'),
      DemoSeg('s3', 92, 140, 'Bet two: a home-screen widget with one-tap recording. Number: recordings started from the widget.'),
      DemoSeg('s4', 140, 188, 'Bet three: monthly recap, so people see their cost and hours without opening settings.'),
      DemoSeg('s1', 188, 214, 'Good. Owners by Monday, and we review the numbers in six weeks.'),
    ],
    summaryError: 'Model timed out',
    summaryErrorAt: at(6, 11, 12),
  );
  return [tr, lec, empty, nosum, longchat, failed];
}

/// Usage rows for the special recordings.
List<DemoUsage> specialUsage(List<DemoRec> list) {
  const specialTrans = {'r-lecture': 'Gemini 3 Flash Audio'};
  final u = <DemoUsage>[];
  for (final r in list) {
    final end = plusMin(r.createdAt, (r.duration / 60).round() + 4);
    final tm = specialTrans[r.id] ?? 'GPT-4o Transcribe';
    final sm = r.summary?.model ?? 'Claude Sonnet 5.5';
    if (r.cost.transcription > 0) u.add(DemoUsage('transcription', tm, r.id, end, r.cost.transcription));
    if (r.cost.tagging > 0) u.add(DemoUsage('tagging', 'GPT-6 Luna', r.id, plusMin(end, 1), r.cost.tagging));
    if (r.cost.summary > 0) u.add(DemoUsage('summary', sm, r.id, plusMin(end, 3), r.cost.summary));
    for (var i = 0; i < r.chats.length; i++) {
      final m = r.chats[i];
      u.add(DemoUsage('chat', m.model, r.id, plusMin(end, 30 + i * 2), m.cost));
    }
  }
  return u;
}

// ---------------------------------------------------------------------------
// 'many': ~240 recordings over 14 months (deterministic).
// ---------------------------------------------------------------------------

class _Kind {
  const _Kind(this.k, this.w, this.folder, this.min, this.max, this.spk, this.tags, this.titles, this.lines);
  final String k;
  final int w;
  final String folder;
  final int min;
  final int max;
  final List<int> spk;
  final List<List<String>> tags;
  final List<String> titles;
  final List<String> lines;
}

DemoSet _manyLibrary() {
  final R = Rng(240);
  const names = ['Emma', 'Daniel', 'Sarah', 'Tom', 'Lucy', 'Ben', 'Grace', 'Sam', 'Kate', 'Ryan', 'Ruth', 'Felix'];
  const kinds = [
    _Kind('meeting', 34, 'Work', 1500, 3900, [3, 5], [['meeting', 'product'], ['meeting', 'roadmap'], ['meeting'], ['1:1']],
        ['Weekly product sync', 'Design review', 'Sprint planning', 'Roadmap check-in', 'Pricing workshop', 'Launch readiness', 'Hiring debrief', 'Support triage', 'Sprint retro', 'Growth sync', 'Analytics review', '1:1 with Daniel', '1:1 with Lucy', 'Partnership call prep'],
        ['Let us start with what changed since last week.', 'The main risk is still the sync conflicts on edited transcripts.', 'We agreed to ship it behind a flag first.', 'Can someone own the follow-up by Thursday?', 'The numbers went up after we moved the key step later.', 'I would cut that from this cycle and revisit next month.', 'Customers keep asking about exporting to PDF.', 'Let us decide now so nobody has to guess.']),
    _Kind('lecture', 16, 'Lectures', 3000, 6600, [1, 3], [['lecture', 'study'], ['lecture', 'psychology']],
        ['Cognitive Psychology — Lecture {n}', 'Statistics II — Week {n}', 'Behavioural Economics — Lecture {n}', 'History of Design — Seminar {n}', 'Neuroscience 204 — Lecture {n}'],
        ['Today we build on last week’s model.', 'Write this down, it will be on the exam.', 'The classic experiment here is surprisingly simple.', 'Notice how the effect disappears when you control for attention.', 'Any questions before we move on?', 'For next week, read the chapter and try the practice set.']),
    _Kind('interview', 14, 'Interviews', 1200, 3000, [2, 2], [['interview', 'customer', 'research'], ['interview', 'research']],
        ['Customer interview — Northwind Clinic', 'Customer interview — Lumen Labs', 'Customer interview — Atlas Physio', 'Customer interview — Greenleaf Studio', 'User test — onboarding', 'Customer interview — Brightside Tutors', 'Research call — student panel'],
        ['Walk me through the last time you recorded a meeting.', 'Honestly, the transcript is what I come back to.', 'I would only use it if the audio stays on my phone.', 'What made you stop using the previous app?', 'Seeing the cost up front makes me trust it more.', 'I share the summary with people who missed the call.']),
    _Kind('note', 24, 'Default', 40, 300, [1, 1], [['ideas'], ['personal'], ['ideas', 'podcast'], []],
        ['Voice memo — app idea', 'Voice memo — book notes', 'Voice memo — gift ideas', 'Run reflections', 'Trip packing list', 'Shower thought', 'Podcast notes', 'Idea for the weekend', 'Reading notes'],
        ['Quick note before I forget.', 'The idea is to keep it to one question a day.', 'Remember to buy batteries and the charger.', 'Best quote from the chapter: start with the decision.', 'Next step is to sketch it and ask two friends.']),
    _Kind('call', 12, 'Personal', 180, 1500, [2, 2], [['personal'], ['personal', 'health'], ['personal', 'housing']],
        ['Call with the landlord', 'Dentist follow-up call', 'Call with Mum', 'Bank appointment call', 'Contractor quote call', 'Vet call', 'Insurance claim call'],
        ['Thanks for calling back.', 'The appointment is on the 12th at 8:30.', 'Could you send that in writing?', 'I can confirm by Friday.', 'Bring your insurance card and arrive ten minutes early.']),
  ];
  final wsum = kinds.fold<int>(0, (n, k) => n + k.w);
  _Kind kindFor() {
    var x = R() * wsum;
    for (final k in kinds) {
      x -= k.w;
      if (x <= 0) return k;
    }
    return kinds[0];
  }

  final lectureN = <String, int>{};
  final recs = <DemoRec>[];
  final usage = <DemoUsage>[];
  const N = 234;
  const spanDays = 425;
  for (var i = 0; i < N; i++) {
    final kd = kindFor();
    final daysAgo = ((i / N) * spanDays + R() * 1.6).floor();
    final hour = kd.k == 'lecture'
        ? R.pick([9, 11, 14])
        : kd.k == 'note'
            ? R.pick([7, 8, 12, 19, 21, 22])
            : R.pick([9, 10, 11, 13, 14, 15, 16, 17]);
    final createdAt = at(daysAgo, hour, R.pick([0, 5, 10, 15, 20, 30, 40, 45, 50]));
    var title = R.pick(kd.titles);
    if (title.contains('{n}')) {
      lectureN[title] = (lectureN[title] ?? 14) - 1;
      final n = lectureN[title]! % 14;
      title = title.replaceFirst('{n}', '${n <= 0 ? 1 : n}');
    }
    final duration0 = R.between(kd.min.toDouble(), kd.max.toDouble()).round();
    final nSpk = kd.spk[0] + (R() * (kd.spk[1] - kd.spk[0] + 1)).floor();
    List<String> nm;
    if (kd.k == 'note') {
      nm = ['Me'];
    } else if (kd.k == 'call') {
      nm = ['Me', R.pick(['Ruth', 'Felix', 'Dr. Carter', 'Mum', 'Sam'])];
    } else if (kd.k == 'lecture') {
      nm = [R.pick(['Prof. Miller', 'Dr. Brooks', 'Dr. Hayes']), 'Lucy', 'Ben'].sublist(0, nSpk.clamp(1, 3));
    } else {
      final shuffled = List<String>.from(names);
      for (var j = shuffled.length - 1; j > 0; j--) {
        final k = (R() * (j + 1)).floor();
        final tmp = shuffled[j];
        shuffled[j] = shuffled[k];
        shuffled[k] = tmp;
      }
      nm = shuffled.sublist(0, nSpk);
    }
    final speakers = [for (var j = 0; j < nm.length; j++) DemoSpeaker('s${j + 1}', nm[j])];
    final nSeg = 4 + (R() * 5).floor();
    final segments = <DemoSeg>[];
    var t = 0;
    for (var j = 0; j < nSeg; j++) {
      final e = j == nSeg - 1 ? duration0 : (((j + 1) / nSeg) * duration0).round().clamp(0, duration0);
      segments.add(DemoSeg(speakers[j % speakers.length].id, t, e > t + 1 ? e : t + 1, R.pick(kd.lines)));
      t = e;
    }
    final recent = daysAgo <= 1;
    var status = 'transcribed';
    int? progress;
    DemoSummary? summary;
    final sumObj = DemoSummary(
      model: R.pick(['Claude Sonnet 5.5', 'Claude Haiku 5.5', 'GPT-6.1 Sol', 'GPT-6 Luna', 'Gemini 3 Flash', 'DeepSeek V4']),
      at: plusMin(createdAt, (duration0 / 60).round() + 9),
      overview: segments.length > 1 ? segments.sublist(1, segments.length < 3 ? segments.length : 3).map((s) => s.x).join(' ') : segments[0].x,
      points: segments.sublist(0, 3).map((s) => s.x).toList(),
      decisions: [segments.last.x],
      actions: [DemoAction(speakers[0].id, 'Follow up on the open points.')],
    );
    final roll = R();
    if (i == 0) {
      status = 'transcribing';
      progress = 64;
    } else if (i == 2) {
      status = 'summarizing';
    } else if (roll < 0.03 && !recent) {
      status = 'none';
    } else if (roll < 0.11) {
      // transcribed, no summary
    } else {
      summary = sumObj;
    }
    final live = status == 'transcribing' || status == 'none';
    final transCost = live ? 0.0 : r3((duration0 / 60) * (R() < 0.7 ? 0.006 : 0.004));
    final sumCost = summary != null ? r3(0.008 + R() * 0.05) : 0.0;
    final chatCost = summary != null && R() < 0.14 ? r3(0.01 + R() * 0.06) : 0.0;
    final tagCost = live ? 0.0 : 0.002;
    final r = DemoRec(
      id: 'm${(i + 1).toString().padLeft(3, '0')}',
      title: title,
      folder: kd.folder,
      createdAt: createdAt,
      duration: duration0,
      status: status,
      progress: progress,
      tags: live ? [] : List<String>.from(R.pick(kd.tags)),
      cost: DemoCost(transcription: transCost, summary: sumCost, chat: chatCost, tagging: tagCost),
      speakers: live ? [] : speakers,
      segments: live ? [] : segments,
      summary: summary,
    );
    recs.add(r);
    final end = plusMin(createdAt, (duration0 / 60).round() + 4);
    if (transCost > 0) {
      final openai = transCost / (duration0 / 60) > 0.005;
      usage.add(DemoUsage('transcription', openai ? 'GPT-4o Transcribe' : 'Muse Voice Transcribe', r.id, end, transCost));
    }
    if (tagCost > 0) usage.add(DemoUsage('tagging', 'GPT-6 Luna', r.id, plusMin(end, 1), tagCost));
    if (sumCost > 0) usage.add(DemoUsage('summary', summary!.model, r.id, plusMin(end, 5), sumCost));
    if (chatCost > 0) usage.add(DemoUsage('chat', 'Claude Sonnet 5.5', r.id, plusMin(end, 60), chatCost));
  }
  // Scale durations so the whole library (specials included) is ~96 h.
  final sp = specials();
  final target = 96 * 3600 - sp.fold<int>(0, (n, r) => n + r.duration);
  final have = recs.fold<int>(0, (n, r) => n + r.duration);
  final f = target / have;
  for (final r in recs) {
    final d = (r.duration * f).round().clamp(40, 11400);
    final k = d / r.duration;
    r.duration = d;
    for (var j = 0; j < r.segments.length; j++) {
      final s = r.segments[j];
      s.t = (s.t * k).round();
      s.e = j == r.segments.length - 1 ? d : ((s.e * k).round() > s.t + 1 ? (s.e * k).round() : s.t + 1);
    }
  }
  final all = [...sp, ...recs]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  return DemoSet(
    recordings: all,
    usage: [...specialUsage(sp), ...usage],
    folders: ['Default', 'Work', 'Study', 'Lectures', 'Interviews', 'Personal'],
    flags: const DemoFlags(storageLeftGB: 21.7),
  );
}

// ---------------------------------------------------------------------------
// Scenarios
// ---------------------------------------------------------------------------

DemoSet _weekSet() {
  final sp = specials();
  return DemoSet(
    recordings: [..._baseRecordings(), ...sp],
    usage: [..._baseUsage(), ...specialUsage(sp)],
    folders: List.of(baseFolders),
  );
}

DemoRec _busyRow(String id, String title, int mins, String status, {int? progress, String folder = 'Work'}) => DemoRec(
      id: id,
      title: title,
      folder: folder,
      createdAt: at(0, 11, 50).subtract(Duration(minutes: mins)),
      duration: mins * 60,
      status: status,
      progress: progress,
    );

DemoSet demoScenario(String name) {
  switch (name) {
    case 'empty':
      return DemoSet(recordings: [], usage: [], folders: ['Default'], flags: const DemoFlags());
    case 'first':
      return DemoSet(
        recordings: [
          DemoRec(id: 'r-first', title: 'Team kickoff', folder: 'Default', createdAt: at(0, 11, 30), duration: 1260, status: 'transcribing', progress: 12),
        ],
        usage: [],
        folders: ['Default'],
      );
    case 'many':
      return _manyLibrary();
    case 'busy':
      final set = _weekSet();
      final sum = _busyRow('b-sum', 'Sprint planning', 52, 'summarizing')
        ..speakers = const [DemoSpeaker('s1', 'Emma'), DemoSpeaker('s2', 'Ben')]
        ..segments = [
          DemoSeg('s1', 0, 40, 'Three things this sprint: search, the widget and the recap card.'),
          DemoSeg('s2', 40, 3120, 'Search is the biggest. I would start there.'),
        ];
      final rows = [
        _busyRow('b-import', 'Board meeting — imported audio', 74, 'importing', progress: 38),
        _busyRow('b-trans1', 'Interview — Atlas Physio', 41, 'transcribing', progress: 72),
        _busyRow('b-trans2', 'Statistics II — Week 9', 96, 'transcribing', progress: 9, folder: 'Lectures'),
        sum,
        _busyRow('b-queue', 'Voice memo — trip ideas', 3, 'transcribing', progress: 0, folder: 'Default'),
      ];
      return DemoSet(
        recordings: [...rows, ...set.recordings.where((r) => r.status != 'transcribing' && r.status != 'summarizing')],
        usage: set.usage,
        folders: set.folders,
      );
    case 'errors':
      final set = _weekSet();
      final fail = DemoRec(
        id: 'e-failed',
        title: 'Customer interview — Lumen Labs',
        folder: 'Work',
        createdAt: at(0, 10, 15),
        duration: 38 * 60,
        status: 'failed',
        jobError: 'Upload interrupted. Check your connection and try again.',
        jobErrorAt: at(0, 10, 58),
      );
      // render_home_test queues these two while the fake connectivity is
      // offline, so they show as "Waiting for a connection".
      final p1 = DemoRec(id: 'e-pending1', title: 'Voice memo — onboarding idea', folder: 'Default', createdAt: at(0, 11, 40), duration: 120, status: 'none');
      final p2 = DemoRec(id: 'e-pending2', title: 'Call with the landlord', folder: 'Default', createdAt: at(0, 11, 5), duration: 540, status: 'none');
      return DemoSet(
        recordings: [p1, p2, fail, ...set.recordings.where((r) => r.status != 'transcribing' && r.status != 'summarizing')],
        usage: set.usage,
        folders: set.folders,
        flags: const DemoFlags(invalidKey: true),
      );
    case 'nokey':
      final base = _baseRecordings().sublist(0, 5);
      for (var i = 0; i < base.length; i++) {
        final r = base[i];
        r.status = 'none';
        r.tags = [];
        r.speakers = [];
        r.segments = [];
        r.summary = null;
        r.chats = [];
        r.createdAt = at(i ~/ 2, 9 + i * 2, 10);
      }
      return DemoSet(recordings: base, usage: [], folders: List.of(baseFolders), flags: const DemoFlags(noKey: true));
    case 'folders':
      final set = _weekSet();
      const names = [
        'Default', 'Work', 'Study', 'Lectures', 'Interviews', 'Personal', 'Product team weekly syncs and roadmap planning', 'Customer research', 'Book club', 'Podcast drafts',
        'Statistics II — tutorials and office hours', 'Home renovation', 'Health', 'Side project', 'Travel',
      ];
      for (var i = 0; i < set.recordings.length; i++) {
        if (i % 3 == 1) set.recordings[i].folder = names[6 + (i % 9)];
      }
      return DemoSet(recordings: set.recordings, usage: set.usage, folders: List.of(names));
    case 'storage':
      final set = _weekSet();
      return DemoSet(recordings: set.recordings, usage: set.usage, folders: set.folders, flags: const DemoFlags(storageLeftGB: 1.2));
    case 'week':
    default:
      return _weekSet();
  }
}

// ---------------------------------------------------------------------------
// Seeding
// ---------------------------------------------------------------------------

const demoOpenAiKey = 'sk-proj-demo-holo-3f9a';
const demoBedrockKey = 'bedrock-demo-holo-7c21';
const demoMetaKey = 'meta-demo-holo-a1b2';

/// Demo custom models (Settings › Custom models); stored as a
/// StringList of JSON objects.
const demoCustomModels = ['{"id":"us.deepseek.r1-v1:0","name":"DeepSeek R1","input":1.35,"output":5.4}'];

String summaryJsonOf(DemoSummary s, List<DemoSpeaker> speakers) {
  String who(String id) {
    for (final sp in speakers) {
      if (sp.id == id) return sp.name;
    }
    return id;
  }

  return jsonEncode({
    'overview': s.overview,
    'points': s.points,
    'decisions': s.decisions,
    'actions': [for (final a in s.actions) {'owner': who(a.who), 'text': a.text}],
  });
}

/// Writes [set] into [db]. Segment ids are drift autoincrements, so chat
/// `sources` are mapped from segment indexes after insert.
Future<void> seedDatabase(AppDatabase db, DemoSet set) async {
  for (final r in set.recordings) {
    final transcribed = r.status == 'transcribed' || r.status == 'summarizing' || r.status == 'sumfailed';
    final job = switch (r.status) {
      'transcribing' => JobStatus.transcribing,
      'importing' => JobStatus.importing,
      'failed' => JobStatus.failed,
      _ => JobStatus.idle,
    };
    await db.insertRecording(RecordingsCompanion.insert(
      id: r.id,
      title: r.title,
      folder: Value(r.folder),
      audioFilePath: '$demoAudioDir/${r.id}.m4a',
      durationMs: Value(r.duration * 1000),
      fileSize: Value(r.duration * 16000),
      isTranscribed: Value(transcribed),
      createdAt: Value(r.createdAt),
      jobStatus: Value(job),
      jobProgress: Value(r.progress == null ? null : r.progress! / 100),
      jobError: Value(r.jobError),
      jobErrorAt: Value(r.jobErrorAt),
    ));
    for (final t in r.tags) {
      await db.into(db.recordingTags).insert(RecordingTagsCompanion.insert(
        recordingId: r.id,
        tag: t,
        isAutoGenerated: const Value(true),
        createdAt: Value(r.createdAt),
      ));
    }
    final segIds = <int>[];
    if (transcribed) {
      final tid = 't-${r.id}';
      String name(String id) => r.speakers.firstWhere((s) => s.id == id, orElse: () => DemoSpeaker(id, id)).name;
      final full = r.segments.map((s) => '${name(s.s)}: ${s.x}').join('\n');
      final s = r.summary;
      await db.into(db.transcripts).insert(TranscriptsCompanion.insert(
        id: tid,
        recordingId: r.id,
        fullText: full,
        summary: Value(s?.overview),
        summaryModel: Value(s == null ? null : modelId(s.model)),
        createdAt: Value(plusMin(r.createdAt, (r.duration / 60).round() + 4)),
        summaryJson: Value(s == null ? null : summaryJsonOf(s, r.speakers)),
        summaryAt: Value(s?.at),
        summaryPreset: Value(s == null ? null : 'standard'),
        summaryStatus: Value(r.status == 'summarizing'
            ? SummaryStatus.running
            : r.status == 'sumfailed'
                ? SummaryStatus.failed
                : SummaryStatus.idle),
        summaryError: Value(r.summaryError),
        summaryErrorAt: Value(r.summaryErrorAt),
        summaryErrorModel: Value(r.summaryError == null ? null : modelId('Claude Sonnet 5.5')),
      ));
      for (var i = 0; i < r.segments.length; i++) {
        final seg = r.segments[i];
        final id = await db.into(db.transcriptSegments).insert(TranscriptSegmentsCompanion.insert(
          transcriptId: tid,
          speakerId: seg.s,
          speakerLabel: name(seg.s),
          startMs: seg.t * 1000,
          endMs: seg.e * 1000,
          segmentText: seg.x,
          orderIndex: i,
        ));
        segIds.add(id);
      }
    }
    var when = plusMin(r.createdAt, (r.duration / 60).round() + 30);
    for (var i = 0; i < r.chats.length; i++) {
      final m = r.chats[i];
      await db.into(db.chatMessages).insert(ChatMessagesCompanion.insert(
        id: '${r.id}-q$i',
        recordingId: r.id,
        role: 'user',
        content: m.q,
        model: modelId(m.model),
        createdAt: Value(when),
      ));
      when = when.add(const Duration(seconds: 20));
      await db.into(db.chatMessages).insert(ChatMessagesCompanion.insert(
        id: '${r.id}-a$i',
        recordingId: r.id,
        role: 'assistant',
        content: m.a,
        model: modelId(m.model),
        createdAt: Value(when),
        costUsd: Value(m.cost),
        sources: Value(jsonEncode([for (final s in m.src) if (s < segIds.length) segIds[s]])),
      ));
      when = when.add(const Duration(minutes: 2));
    }
  }
  final recIds = set.recordings.map((r) => r.id).toSet();
  for (final u in set.usage) {
    await db.into(db.usageLogs).insert(UsageLogsCompanion.insert(
      operationType: u.op,
      model: modelId(u.model),
      provider: providerOf(u.model),
      costUsd: u.cost,
      recordingId: Value(recIds.contains(u.rec) ? u.rec : null),
      createdAt: Value(u.at),
      inputTokens: Value(u.op == 'transcription' ? 0 : (u.cost * 400000).round()),
      outputTokens: Value(u.op == 'transcription' ? 0 : (u.cost * 20000).round()),
      audioDurationSeconds: Value(u.op == 'transcription' ? (u.cost / 0.0001).round() : 0),
    ));
  }
}

/// A fresh in-memory database seeded with the scenario.
Future<AppDatabase> openSeededDb(String scenario) async {
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  await seedDatabase(db, demoScenario(scenario));
  return db;
}

/// Mock SharedPreferences + secure storage for a scenario and theme.
/// [themeName] is a `HoloThemeId.name` (`light` / `midnight`).
void seedPrefs(DemoSet set, {required String themeName, bool onboardingComplete = true}) {
  final recIdsWithFolder = set.recordings.map((r) => r.folder).toSet();
  final custom = set.folders.where((f) => f != 'Default' && !recIdsWithFolder.contains(f)).toList();
  final prefs = <String, Object>{
    PrefKeys.appThemeMode: themeName,
    PrefKeys.onboardingComplete: onboardingComplete,
    PrefKeys.dataUseConsent: true,
    PrefKeys.dataUseConsentAt: at(40, 9, 0).toIso8601String(),
    PrefKeys.customFolders: custom,
    PrefKeys.folderOrder: set.folders,
    PrefKeys.sortOrder: 'newest',
    PrefKeys.configuredTags: ['meeting', 'product', 'roadmap', 'interview', 'customer', 'research', 'lecture', 'psychology', 'study', 'ideas', 'podcast', 'personal', 'health', 'housing', '1:1'],
    PrefKeys.autoTag: true,
    PrefKeys.allowAiSuggestedTags: false,
    PrefKeys.autoTranscribe: true,
    PrefKeys.autoSummary: false,
    PrefKeys.maxConcurrentChunks: 15,
    PrefKeys.defaultChatModel: modelId('Claude Sonnet 5.5'),
    PrefKeys.defaultSummaryModel: modelId('Claude Sonnet 5.5'),
    PrefKeys.defaultTagModel: modelId('GPT-6 Luna'),
    PrefKeys.defaultTranscriptionModel: modelId('GPT-4o Transcribe'),
    PrefKeys.customModels: demoCustomModels,
    PrefKeys.recentSearches: ['offline mode', 'pricing', 'Sarah'],
    PrefKeys.bedrockRegion: 'ap-southeast-1',
  };
  if (set.flags.invalidKey) {
    prefs[PrefKeys.keyStatusOpenai] = jsonEncode({
      'provider': 'openai',
      'kind': 'invalid',
      'serverMessage': 'OpenAI rejected the key (401). It may have been revoked.',
      'statusCode': 401,
      'at': at(0, 10, 58).toIso8601String(),
      'keyTail': demoOpenAiKey.substring(demoOpenAiKey.length - 4),
      'region': null,
    });
  }
  SharedPreferences.setMockInitialValues(prefs);
  FlutterSecureStorage.setMockInitialValues(set.flags.noKey
      ? {}
      : {
          'openai_api_key': demoOpenAiKey,
          'bedrock_api_key': demoBedrockKey,
          'meta_api_key': demoMetaKey,
        });
}
