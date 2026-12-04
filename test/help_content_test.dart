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
        expect(t.keys.toSet().difference({'title', 'text', 'ios', 'iosOnly', 'icon', 'trick', 'picture'}), isEmpty, reason: '${p['id']} › ${t['title']}');
        final ios = t['ios'] as Map<String, dynamic>?;
        if (ios != null) {
          expect(ios.keys.toSet().difference(helpIosKeys), isEmpty, reason: '${p['id']} › ${t['title']}: ios');
          expect(ios, isNotEmpty, reason: '${p['id']} › ${t['title']}: empty ios');
          if (ios['hidden'] == true) expect(t['trick'], isNull, reason: '${p['id']} › ${t['title']}: a trick tip can’t be hidden on iPhone');
        }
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

  group('iPhone wording', () {
    test('the iPhone pages have no problem, curly quotes only, and every trick once', () {
      final problems = <String>[];
      final pages = parseHelpPages(json, problem: problems.add, ios: true);
      expect(problems, isEmpty);
      final tricks = [for (final p in pages) for (final t in p.tips) ?t.trick];
      expect(tricks.toSet(), HelpTrick.values.toSet());
      expect(tricks.length, HelpTrick.values.length);
      for (final p in pages) {
        expect(p.tips, isNotEmpty, reason: p.title);
        for (final t in p.tips) {
          expect('${t.title} ${t.text}', isNot(matches(RegExp('[\'"]'))), reason: '${p.title} › ${t.title}');
          expect(t.text, isNot(contains('Android')), reason: '${p.title} › ${t.title}');
          expect(t.text, isNot(contains(RegExp(r'\bBack\b'))), reason: '${p.title} › ${t.title}');
        }
      }
    });

    test('the switch picks the iPhone text on iOS and the plain text otherwise', () {
      const one = '{"pages": [{"id": "record", "title": "Record", "tips": ['
          '{"title": "A", "text": "Press Back.", "ios": {"text": "Drag it down."}},'
          '{"title": "B", "text": "Notification.", "ios": {"hidden": true}},'
          '{"title": "C", "text": "Same.", "ios": {"title": "C2"}}]}]}';
      final saved = helpOnIphone;
      addTearDown(() => helpOnIphone = saved);
      helpOnIphone = () => true;
      expect([for (final t in parseHelpPages(one).single.tips) '${t.title}: ${t.text}'], ['A: Drag it down.', 'C2: Same.']);
      helpOnIphone = () => false;
      expect([for (final t in parseHelpPages(one).single.tips) '${t.title}: ${t.text}'], ['A: Press Back.', 'B: Notification.', 'C: Same.']);
    });

    test('Android reads only the plain wording: the file without its ios objects gives the same pages', () {
      final root = jsonDecode(json) as Map<String, dynamic>;
      for (final p in (root['pages'] as List).cast<Map<String, dynamic>>()) {
        for (final t in (p['tips'] as List).cast<Map<String, dynamic>>()) {
          t.remove('ios');
        }
      }
      String words(List<HelpPage> pages) => [for (final p in pages) for (final t in p.tips) '${p.title} › ${t.title}: ${t.text}'].join('\n');
      expect(words(parseHelpPages(json, ios: false)), words(parseHelpPages(jsonEncode(root), ios: false)));
    });

    test('the real file: Hide the recorder drops Back and the notification tip names the lock screen on iPhone', () {
      final android = parseHelpPages(json, ios: false).first.tips;
      final iphone = parseHelpPages(json, ios: true).first.tips;
      expect(android.firstWhere((t) => t.title == 'From the notification').text, contains('the notification shows'));
      expect(iphone.firstWhere((t) => t.title == 'From the notification').text, contains('lock screen and Dynamic Island'));
      expect(android.firstWhere((t) => t.title == 'Hide the recorder').text, contains('press Back'));
      expect(iphone.firstWhere((t) => t.title == 'Hide the recorder').text, 'Drag the handle down. It keeps recording, and the bar above Record brings it back.');
    });

    test('an iosOnly tip shows on iPhone only', () {
      const only = '{"pages": [{"id": "record", "title": "T", "tips": [{"title": "A", "text": "x"}, {"title": "B", "text": "y", "iosOnly": true}]}]}';
      expect(parseHelpPages(only, ios: false).first.tips.map((t) => t.title), ['A']);
      expect(parseHelpPages(only, ios: true).first.tips.map((t) => t.title), ['A', 'B']);
    });

    test('an unknown ios key is reported', () {
      const bad = '{"pages": [{"id": "record", "title": "T", "tips": [{"title": "A", "text": "x", "ios": {"txt": "y"}}]}]}';
      final problems = <String>[];
      parseHelpPages(bad, problem: problems.add, ios: false);
      expect(problems, ['record › A: unknown ios key "txt"']);
    });
  });

  test('a broken file keeps the pages as they were', () {
    final before = helpPages;
    readHelpPages('{ not json');
    expect(helpPages, same(before));
  });
}
