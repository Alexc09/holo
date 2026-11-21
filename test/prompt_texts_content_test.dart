// Guards assets/config/prompts/: every prompt the code sends has its file,
// none is empty, each holds exactly the {{tokens}} the code fills in, no file
// is left over, and pubspec bundles every folder. At runtime a bad file only
// falls back (prompt_texts.dart), so this test is where a broken edit shows.
// The words themselves are pinned by test/prompt_texts_golden_test.dart.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/prompt_texts.dart';

String _fileOf(PromptText p) => File(p.asset).readAsStringSync();

/// Reads every real file again, as the app does at startup.
void _readAll() {
  for (final p in Prompts.all) {
    readPrompt(p, _fileOf(p));
  }
}

void main() {
  tearDown(_readAll);

  test('every prompt has a good file', () {
    for (final p in Prompts.all) {
      expect(File(p.asset).existsSync(), isTrue, reason: '${p.asset} is missing');
      expect(promptProblems(p, promptFileText(_fileOf(p))), isEmpty, reason: p.asset);
    }
  });

  test('every file in the folder is a prompt the code sends, named once', () {
    final names = [for (final p in Prompts.all) p.name];
    expect(names.toSet().length, names.length, reason: 'a prompt is listed twice');
    final files = Directory(promptsFolder)
        .listSync(recursive: true)
        .whereType<File>()
        .map((f) => f.path.replaceAll('\\', '/'))
        .where((path) => path.endsWith('.md') && !path.endsWith('README.md'))
        .map((path) => path.substring(promptsFolder.length, path.length - '.md'.length))
        .toSet();
    expect(files.difference(names.toSet()), isEmpty, reason: 'files no code reads');
  });

  test('pubspec bundles every prompts folder (Flutter skips subfolders)', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final folders = {for (final p in Prompts.all) p.asset.substring(0, p.asset.lastIndexOf('/') + 1)};
    for (final folder in folders) {
      expect(pubspec, contains('- $folder\n'), reason: '$folder is not in pubspec.yaml');
    }
  });

  test('every fallback is a usable prompt', () {
    for (final p in Prompts.all) {
      expect(promptProblems(p, p.fallback), isEmpty, reason: '${p.name} fallback');
    }
  });

  test('the file text is the prompt: one final line break and Windows line ends dropped', () {
    expect(promptFileText('Reply with OK\n'), 'Reply with OK');
    expect(promptFileText('Line one\r\n\r\nLine two\r\n'), 'Line one\n\nLine two');
    expect(promptFileText('Keeps a blank last line\n\n'), 'Keeps a blank last line\n');
  });

  group('a bad file keeps the previous text and is logged', () {
    late List<String> logged;
    late DebugPrintCallback saved;
    setUp(() {
      logged = [];
      saved = debugPrint;
      debugPrint = (message, {wrapWidth}) => logged.add(message ?? '');
    });
    tearDown(() => debugPrint = saved);

    void expectKept(PromptText p, String raw, String problem) {
      final before = p.text;
      readPrompt(p, raw);
      expect(p.text, before, reason: raw);
      expect(logged.single, contains(p.asset));
      expect(logged.single, contains(problem));
      logged.clear();
    }

    test('empty, a token missing, a token unknown or misspelt', () {
      const p = Prompts.libraryPickedNote;
      expectKept(p, '  \n', 'is empty');
      expectKept(p, 'You were given {{looked_in}} recordings in "{{scope}}".', 'is missing {{scope_count}}');
      expectKept(p, '{{looked_in}} of {{scope_count}} in {{scope}} for {{user}}', 'unknown token {{user}}');
      expectKept(p, '{{looked_in}} of {{scope_count}} in {{ scope }}', 'is missing {{scope}}');
    });

    test('before any good file, a prompt sends its fallback, never an empty text', () {
      forgetPromptFilesForTest();
      readPrompt(Prompts.chatNeutral, '');
      expect(Prompts.chatNeutral.text, Prompts.chatNeutral.fallback);
      expect(Prompts.chatNeutral.text.trim(), isNotEmpty);
    });

    test('a good file replaces the text', () {
      readPrompt(Prompts.checkModel, 'Answer with OK only.\n');
      expect(Prompts.checkModel.text, 'Answer with OK only.');
      expect(logged, isEmpty);
    });
  });

  group('fill', () {
    test('replaces every token in one pass: a value holding {{…}} is sent as it is', () {
      final filled = Prompts.libraryGist.fill({
        'transcript': 'Ann: keep {{gist_style}} literally',
        'gist_style': 'one line',
        'mixed_language': 'use the main language.',
      });
      expect(filled, contains('Ann: keep {{gist_style}} literally'));
      expect(filled, contains('Write a gist of this recording: one line.'));
    });

    test('a missing or extra value is a bug in the caller', () {
      expect(() => Prompts.chatNeutral.fill({'x': 'y'}), throwsArgumentError);
      expect(() => Prompts.unnamedSpeakerOne.fill({}), throwsArgumentError);
    });
  });
}
