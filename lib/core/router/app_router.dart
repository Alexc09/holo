import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'holo_page_transitions.dart';
import 'holo_routes.dart';
import '../../features/chat/screens/library_chat_screen.dart';
import '../../features/home/screens/home_screen.dart';
import '../../features/library/screens/library_screen.dart';
import '../../features/onboarding/screens/onboarding_screen.dart';
import '../../features/recording/screens/recording_screen.dart';
import '../../features/recording/screens/open_recorder.dart' show RecorderLaunch;
import '../../features/transcription/screens/transcript_viewer_screen.dart';
import '../../features/settings/screens/settings_screen.dart';
import '../../features/settings/screens/usage_stats_screen.dart';
import '../../features/tutorial/screens/tutorial_screen.dart';
import '../../features/voices/screens/voice_profile_screen.dart';

export 'holo_routes.dart';


HoloPage<void> _page(GoRouterState state, Widget child) => HoloPage<void>(
      key: state.pageKey,
      name: state.name ?? state.uri.path,
      child: child,
    );

/// `/record` is a NON-opaque page: Home stays painted underneath (frozen by
/// Home itself while `recorderSheetOpenProvider` is true). The route has no
/// transition of its own: the recorder sheet (package S2) plays its own
/// rise, ghost and exit, and pops once they have finished.
CustomTransitionPage<void> _recorderPage(GoRouterState state, Widget child) {
  return CustomTransitionPage<void>(
    key: state.pageKey,
    name: state.name ?? state.uri.path,
    child: child,
    opaque: false,
    barrierColor: null,
    transitionDuration: Duration.zero,
    reverseTransitionDuration: Duration.zero,
    transitionsBuilder: (context, animation, secondaryAnimation, child) => child,
  );
}

/// Set by HoloApp each time it starts: once per process, and once more after
/// each "Reload holo" on iPhone (InPlaceReload), so it is not final.
late GoRouter appRouter;

/// Opens recording [recordingId] from a notification or the widget. When its
/// page is already on top (the app was only backgrounded), it is just brought
/// forward: a second push would need two Backs to reach Home.
void openRecordingFromOutside(GoRouter router, String recordingId) =>
    _openFromOutside(router, HoloRoutes.transcript(recordingId));

/// The same for Ask across recordings (the notification while it answers).
void openAskFromOutside(GoRouter router) => _openFromOutside(router, HoloRoutes.askAcrossPath);

void _openFromOutside(GoRouter router, String path) {
  if (router.routerDelegate.currentConfiguration.lastOrNull?.matchedLocation == path) return;
  router.push(path);
}

GoRouter createAppRouter({bool showOnboarding = false}) => GoRouter(
  initialLocation: showOnboarding ? HoloRoutes.onboarding : HoloRoutes.home,
  // Until onboarding is done, a cold-start `route` from outside can't skip it.
  overridePlatformDefaultLocation: showOnboarding,
  routes: [
    GoRoute(
      path: HoloRoutes.home,
      pageBuilder: (context, state) => _page(state, const HomeScreen()),
      // The recording page sits under Home, so opening it as the first route
      // (the background-work notification's `route` on a cold start) still
      // has Home below it and Back lands there. A push adds only this page,
      // so in-app navigation is unchanged.
      routes: [
        // `/record` likewise: the recording notification's `route` on a cold
        // start opens the recorder over Home, and closing it lands there.
        GoRoute(
          path: 'record',
          pageBuilder: (context, state) => _recorderPage(
            state,
            RecordingScreen(launch: state.extra is RecorderLaunch ? state.extra! as RecorderLaunch : null),
          ),
        ),
        GoRoute(
          path: 'transcript/:recordingId',
          pageBuilder: (context, state) {
            final args = TranscriptRouteArgs.fromUri(state.pathParameters['recordingId']!, state.uri);
            return _page(
              state,
              TranscriptViewerScreen(
                recordingId: args.recordingId,
                initialSegmentIndex: args.segment,
                initialTab: args.tab,
                query: args.query,
                ask: args.ask,
              ),
            );
          },
        ),
      ],
    ),
    // `?replay=1` when started again from Settings (B intro only, no variant).
    GoRoute(
      path: HoloRoutes.onboarding,
      pageBuilder: (context, state) =>
          _page(state, OnboardingScreen(replay: HoloRoutes.isOnboardingReplay(state.uri))),
    ),
    GoRoute(
      path: '/chat/:recordingId',
      redirect: (context, state) => chatRedirect(state.uri, state.pathParameters['recordingId']!),
    ),
    GoRoute(
      path: HoloRoutes.library,
      pageBuilder: (context, state) => _page(state, const LibraryScreen()),
    ),
    GoRoute(
      path: HoloRoutes.settings,
      pageBuilder: (context, state) => _page(state, const SettingsScreen()),
    ),
    // Each sub-page is its own push (back returns to the index).
    GoRoute(
      path: '/settings/:page',
      redirect: (context, state) => settingsPageRedirect(state.pathParameters['page']),
      pageBuilder: (context, state) =>
          _page(state, SettingsSubPage(page: SettingsPage.fromId(state.pathParameters['page'])!)),
    ),
    GoRoute(
      path: '/voice/:profileId',
      pageBuilder: (context, state) =>
          _page(state, VoiceProfileScreen(profileId: state.pathParameters['profileId']!)),
    ),
    GoRoute(
      path: HoloRoutes.askAcrossPath,
      pageBuilder: (context, state) => _page(
        state,
        LibraryChatScreen(
          ask: state.uri.queryParameters['q'],
          scope: state.uri.queryParameters['scope'],
          send: state.uri.queryParameters['send'] == '1',
          past: state.uri.queryParameters['view'] == 'past',
        ),
      ),
    ),
    GoRoute(
      path: HoloRoutes.usage,
      pageBuilder: (context, state) => _page(state, const UsageStatsScreen()),
    ),
    GoRoute(
      path: HoloRoutes.help,
      pageBuilder: (context, state) => _page(state, const TutorialScreen()),
    ),
    // v1 path, kept so old links and call sites still land on Help.
    GoRoute(
      path: '/tutorial',
      redirect: (context, state) => HoloRoutes.help,
    ),
  ],
);
