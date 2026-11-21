// R10 layering guard: `lib/core/` must not import `lib/features/`, and
// features must not import each other in a cycle. Reads the import and export
// lines of every file in lib/ (generated *.g.dart files excluded).
//
// The lists below are what was already there when the guard was added
// (2026-11-21). Each one is KNOWN DEBT, not a pattern to copy: the test only
// fails when a NEW one appears. When you pay one off, delete its line.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Known debt: `core/` files importing `features/` (from → to, lib-relative).
const _allowedCoreToFeatures = {
  // The router builds every screen.
  'core/router/app_router.dart -> features/chat/screens/library_chat_screen.dart',
  'core/router/app_router.dart -> features/home/screens/home_screen.dart',
  'core/router/app_router.dart -> features/library/screens/library_screen.dart',
  'core/router/app_router.dart -> features/onboarding/screens/onboarding_screen.dart',
  'core/router/app_router.dart -> features/recording/screens/open_recorder.dart',
  'core/router/app_router.dart -> features/recording/screens/recording_screen.dart',
  'core/router/app_router.dart -> features/settings/screens/settings_screen.dart',
  'core/router/app_router.dart -> features/settings/screens/usage_stats_screen.dart',
  'core/router/app_router.dart -> features/transcription/screens/transcript_viewer_screen.dart',
  'core/router/app_router.dart -> features/tutorial/screens/tutorial_screen.dart',
  'core/router/app_router.dart -> features/voices/screens/voice_profile_screen.dart',
  'core/api/transcription_client.dart -> features/transcription/services/speaker_linker.dart',
  'core/services/key_health.dart -> features/settings/providers/settings_provider.dart',
  'core/widgets/prompt_editor.dart -> features/transcription/services/placeholder_examples.dart',
};

/// Known debt: feature → feature imports that sit on a cycle (the other
/// feature imports this one back, directly or through others). Most features
/// are one tangle today; an import between two features that is not on a
/// cycle is fine and needs no entry.
const _allowedCycleEdges = {
  'backup -> home',
  'backup -> recording',
  'backup -> settings',
  'backup -> transcription',
  'backup -> voices',
  'chat -> home',
  'chat -> library',
  'chat -> settings',
  'chat -> transcription',
  'home -> chat',
  'home -> library',
  'home -> recording',
  'home -> settings',
  'home -> transcription',
  'home -> voices',
  'library -> home',
  'onboarding -> home',
  'onboarding -> settings',
  'recording -> home',
  'recording -> settings',
  'recording -> transcription',
  'recording -> voices',
  'recording -> widgets',
  'settings -> backup',
  'settings -> chat',
  'settings -> home',
  'settings -> library',
  'settings -> onboarding',
  'settings -> recording',
  'settings -> transcription',
  'settings -> voices',
  'transcription -> chat',
  'transcription -> home',
  'transcription -> settings',
  'transcription -> voices',
  'voices -> backup',
  'voices -> home',
  'voices -> recording',
  'voices -> settings',
  'voices -> transcription',
  'widgets -> home',
};

final _directive = RegExp(r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''', multiLine: true);

/// Every (from, to) import inside lib/, both lib-relative.
List<(String, String)> _libImports() {
  final edges = <(String, String)>[];
  for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
    if (!f.path.endsWith('.dart') || f.path.endsWith('.g.dart')) continue;
    final from = p.posix.joinAll(p.split(p.relative(f.path, from: 'lib')));
    for (final m in _directive.allMatches(f.readAsStringSync())) {
      final uri = m.group(1)!;
      final String to;
      if (uri.startsWith('package:holo/')) {
        to = uri.substring('package:holo/'.length);
      } else if (uri.startsWith('package:') || uri.startsWith('dart:')) {
        continue;
      } else {
        to = p.posix.normalize(p.posix.join(p.posix.dirname(from), uri));
      }
      edges.add((from, to));
    }
  }
  return edges;
}

String? _feature(String path) {
  final parts = path.split('/');
  return parts.length > 2 && parts.first == 'features' ? parts[1] : null;
}

void main() {
  final edges = _libImports();

  test('the scan sees lib/ (sanity)', () {
    expect(edges.length, greaterThan(500));
    expect(edges, contains(('main.dart', 'app.dart')));
  });

  test('no new core/ → features/ import', () {
    final found = {
      for (final (from, to) in edges)
        if (from.startsWith('core/') && to.startsWith('features/')) '$from -> $to',
    };
    final added = found.difference(_allowedCoreToFeatures).toList()..sort();
    expect(added, isEmpty,
        reason: 'core/ must not depend on features/. Move the shared code into core/ '
            '(or the caller into features/) instead of importing:\n${added.join('\n')}');
  });

  test('no new feature ↔ feature import cycle', () {
    final graph = <String, Set<String>>{};
    for (final (from, to) in edges) {
      final a = _feature(from), b = _feature(to);
      if (a != null && b != null && a != b) (graph[a] ??= {}).add(b);
    }
    bool reaches(String start, String goal) {
      final seen = <String>{};
      final stack = [start];
      while (stack.isNotEmpty) {
        for (final next in graph[stack.removeLast()] ?? const <String>{}) {
          if (next == goal) return true;
          if (seen.add(next)) stack.add(next);
        }
      }
      return false;
    }

    final onCycle = {
      for (final a in graph.keys)
        for (final b in graph[a]!)
          if (reaches(b, a)) '$a -> $b',
    };
    final added = onCycle.difference(_allowedCycleEdges).toList()..sort();
    expect(added, isEmpty,
        reason: 'These feature imports close a cycle (the other feature already imports '
            'this one, directly or through others). Move the shared piece to core/ or '
            'to the feature that owns it:\n${added.join('\n')}');
  });
}
