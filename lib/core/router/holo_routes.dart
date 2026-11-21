/// Route paths, parameters and redirect rules — no screen imports, so any
/// screen or widget can import this to build a path without pulling in the
/// whole app. `app_router.dart` re-exports it.
library;

import 'dart:async';

import '../local_ai/phone_ai_support.dart';

/// The three tabs of the recording page (`?tab=`).
enum RecordingTab {
  summary,
  transcript,
  chat;

  /// Parses a `?tab=` value; null when missing or unknown.
  static RecordingTab? fromQuery(String? value) {
    for (final t in values) {
      if (t.name == value) return t;
    }
    return null;
  }
}

/// The Settings sub-pages (`/settings/:page`), in index order.
enum SettingsPage {
  appearance,
  keys,
  models,

  /// Settings › Local inference (1.1.8): the phone's models, GPU and CPU.
  /// Only where PhoneAiSupport says this phone can run phone AI.
  phone,
  tags,
  custom,
  prompts,
  voices,
  storage,
  about;

  /// Parses a `:page` value; null when unknown.
  static SettingsPage? fromId(String? id) {
    for (final p in values) {
      if (p.name == id) return p;
    }
    return null;
  }
}

/// Everything the recording page can be opened with:
/// `/transcript/:recordingId?tab=&segment=&q=&ask=`.
class TranscriptRouteArgs {
  const TranscriptRouteArgs({
    required this.recordingId,
    this.tab,
    this.segment,
    this.query,
    this.ask,
  });

  /// Reads the args from a route's [uri] (`state.uri`).
  ///
  /// When `tab` is missing, a `segment` implies the Transcript tab and an
  /// `ask` implies Chat; otherwise [tab] stays null and
  /// the page uses its own default (Summary).
  factory TranscriptRouteArgs.fromUri(String recordingId, Uri uri) {
    final qp = uri.queryParameters;
    final segment = int.tryParse(qp['segment'] ?? '');
    final query = _nonEmpty(qp['q']);
    final ask = _nonEmpty(qp['ask']);
    final tab = RecordingTab.fromQuery(qp['tab']) ??
        (segment != null
            ? RecordingTab.transcript
            : ask != null
                ? RecordingTab.chat
                : null);
    return TranscriptRouteArgs(
      recordingId: recordingId,
      tab: tab,
      segment: segment,
      query: query,
      ask: ask,
    );
  }

  final String recordingId;

  /// Tab to open on; null = the page's default.
  final RecordingTab? tab;

  /// Segment `orderIndex` to scroll to and mark (search hits, deep links).
  final int? segment;

  /// Search words to highlight inside that segment (`?q=`).
  final String? query;

  /// A question to put into the Chat composer (`?ask=`, "Ask holo: …").
  final String? ask;

  static String? _nonEmpty(String? s) => (s == null || s.isEmpty) ? null : s;
}

/// Route paths, so callers never hand-build query strings.
///
/// Wire contract: `/record` (notification + home-screen widget, with
/// `extra: true` = start in background) and `/transcript/:id` (widget
/// OPEN_RECORDING) must never change.
abstract final class HoloRoutes {
  static const home = '/';
  static const record = '/record';
  static const library = '/library';
  static const settings = '/settings';
  static const usage = '/usage';
  static const help = '/help';
  static const onboarding = '/onboarding';

  /// `/transcript/<id>` plus only the parameters given.
  static String transcript(
    String recordingId, {
    RecordingTab? tab,
    int? segment,
    String? query,
    String? ask,
  }) {
    final qp = <String, String>{
      if (tab != null) 'tab': tab.name,
      if (segment != null) 'segment': '$segment',
      if (query != null && query.isNotEmpty) 'q': query,
      if (ask != null && ask.isNotEmpty) 'ask': ask,
    };
    return Uri(
      path: '/transcript/$recordingId',
      queryParameters: qp.isEmpty ? null : qp,
    ).toString();
  }

  /// The recording page on its Chat tab (what `/chat/<id>` redirects to).
  static String chat(String recordingId, {String? ask}) =>
      transcript(recordingId, tab: RecordingTab.chat, ask: ask);

  /// "Ask across recordings": `/ask?q=&scope=&send=1&view=past`. [ask] goes
  /// into the composer as a new question, or with [send] is sent at once
  /// (search's "Ask holo: …" row); [scope] is a `LibraryScope.encode()`;
  /// [past] opens on Past questions.
  static String askAcross({String? ask, String? scope, bool send = false, bool past = false}) {
    final qp = <String, String>{
      if (ask != null && ask.isNotEmpty) 'q': ask,
      if (scope != null && scope.isNotEmpty) 'scope': scope,
      if (send && ask != null && ask.isNotEmpty) 'send': '1',
      if (past) 'view': 'past',
    };
    return Uri(path: askAcrossPath, queryParameters: qp.isEmpty ? null : qp).toString();
  }

  static const askAcrossPath = '/ask';

  static String settingsPage(SettingsPage page) => '/settings/${page.name}';

  /// One voice profile's page (Settings › Voice profiles › a person).
  static String voiceProfile(String profileId) => '/voice/$profileId';

  /// Onboarding started again from Settings › Show onboarding again.
  static const onboardingReplay = '/onboarding?replay=1';

  /// True when the onboarding route was opened as a replay.
  static bool isOnboardingReplay(Uri uri) {
    final v = uri.queryParameters['replay'];
    return v != null && v != '0' && v != 'false';
  }
}

/// `/chat/:recordingId` → `/transcript/:recordingId?tab=chat` (keeps `ask`).
String chatRedirect(Uri uri, String recordingId) =>
    HoloRoutes.chat(recordingId, ask: uri.queryParameters['ask']);

/// `/settings/:page` with an unknown page → the Settings index. So does
/// Local inference ([SettingsPage.phone]) on a phone that can't run phone AI
/// ([phoneAiAvailable], default [PhoneAiSupport.instance]).
FutureOr<String?> settingsPageRedirect(String? page, {Future<bool> Function()? phoneAiAvailable}) {
  final p = SettingsPage.fromId(page);
  if (p == null) return HoloRoutes.settings;
  if (p != SettingsPage.phone) return null;
  return (phoneAiAvailable ?? PhoneAiSupport.instance.isAvailable)().then((ok) => ok ? null : HoloRoutes.settings);
}
