// Guards the "How to use holo" wording in assets/text/help_en.json: every
// name in it must exist in code, and every page and tip must have words.
// At runtime a bad entry only falls back (help_pages.dart), so this test is
// where a typo shows up.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/features/tutorial/help_pages.dart';
import 'package:holo/features/tutorial/help_pictures.dart';

void main() {
  final json = File(helpAsset).readAsStringSync();

  test('the help file has no unknown page id, icon, trick, picture or placeholder, and no empty title or text', () {
    final problems = <String>[];
    final pages = parseHelpPages(json, problem: problems.add);
    expect(problems, isEmpty);
    expect(pages, isNotEmpty);
  });

  test('page ids are unique and every demo has a page', () {
    final ids = [for (final p in parseHelpPages(json)) p.id];
    expect(ids.toSet().length, ids.length, reason: 'a page id is used twice');
    expect(ids.toSet(), helpDemos.keys.toSet(), reason: 'a demo in helpDemos with no page, or the reverse');
  });

  test('the wording uses curly quotes (’ “ ”), never straight ones', () {
    for (final p in parseHelpPages(json)) {
      expect(p.title, isNot(matches(RegExp('[\'"]'))), reason: p.title);
      for (final t in p.tips) {
        expect(t.title, isNot(matches(RegExp('[\'"]'))), reason: '${p.title} › ${t.title}');
        expect(t.text, isNot(matches(RegExp('[\'"]'))), reason: '${p.title} › ${t.title}');
      }
    }
  });

  test('every page and tip in the file has only the known keys', () {
    final root = jsonDecode(json) as Map<String, dynamic>;
    expect(root.keys, ['pages']);
    for (final p in (root['pages'] as List).cast<Map<String, dynamic>>()) {
      expect(p.keys.toSet().difference({'id', 'title', 'tips'}), isEmpty, reason: '${p['id']}');
      for (final t in (p['tips'] as List).cast<Map<String, dynamic>>()) {
        expect(t.keys.toSet().difference({'title', 'text', 'icon', 'trick', 'picture'}), isEmpty, reason: '${p['id']} › ${t['title']}');
      }
    }
  });

  test('the how-to lists every allowed icon, trick, picture and page id', () {
    final readme = File('assets/text/README.md').readAsStringSync();
    final words = RegExp(r'[\w-]+').allMatches(readme).map((m) => m[0]).toSet();
    for (final name in [...helpIcons.keys, ...helpTricks.keys, ...helpPictures.keys, ...helpDemos.keys]) {
      expect(words, contains(name), reason: 'assets/text/README.md does not list "$name"');
    }
  });

  test('a bad entry falls back instead of crashing', () {
    const bad = '{"pages": [{"id": "nope", "title": "T", "tips": ['
        '{"title": "A", "text": "x {{nope}}", "icon": "nope", "trick": "nope", "picture": "nope"}]}]}';
    final problems = <String>[];
    final page = parseHelpPages(bad, problem: problems.add).single;
    expect(page.demo(true), isA<SizedBox>(), reason: 'an unknown page id shows no demo');
    final tip = page.tips.single;
    expect(tip.icon, isNull, reason: 'an unknown icon shows holo’s logo');
    expect(tip.trick, isNull);
    expect(tip.picture, isNull, reason: 'an unknown picture shows none');
    expect(tip.text, 'x {{nope}}');
    expect(problems, hasLength(5));
    expect(problems, contains('nope › A: unknown picture "nope"'));
  });

  test('a broken file keeps the pages as they were', () {
    final before = helpPages;
    readHelpPages('{ not json');
    expect(helpPages, same(before));
  });
}
