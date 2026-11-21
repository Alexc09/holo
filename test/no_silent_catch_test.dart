// Silent-catch guard (CODING_BEST_PRACTICES.md §11, "Errors are handled or
// explained, never swallowed"). Dart's `empty_catches` lint lets
// `catch (_) {}` through because the variable is named `_`, so this test
// reads every file in lib/ (generated *.g.dart files excluded) and fails on:
//   - a `catch (…)` or `} on Type` block with nothing inside, not even a
//     comment saying why ignoring is safe;
//   - a `.catchError(…)`, `.onError(…)` or `onError:` handler with an empty
//     body;
//   - a `.catchError((_) => null)` (or `onError:`) with no `//` comment on
//     its line or the two lines above.
// Fix one by handling the error, logging it, or adding the one-line reason
// inside the block.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Known debt (lib-relative): files skipped until their catch gets a reason.
/// When you fix one, delete its line.
const _skipped = {
  'main.dart', // its one catch is the main agent's to fix
};

final _emptyCatchBlock = RegExp(r'(?:\bcatch\s*\([^)]*\)|\}\s*on\s+[A-Z]\w*(?:<[^>]*>)?)\s*\{\s*\}');
final _emptyErrorHandler =
    RegExp(r'(?:\.catchError\(|\.onError(?:<[^>]*>)?\(|\bonError:\s*)\s*\([^)]*\)\s*(?:async\s*)?\{\s*\}');
final _nullErrorHandler = RegExp(r'(?:\.catchError\(|\.onError(?:<[^>]*>)?\(|\bonError:\s*)\s*\([^)]*\)\s*=>\s*null\b');

/// `line N: snippet` for each silent catch in [source].
List<String> silentCatches(String source) {
  final lines = source.split('\n');
  int lineOf(int offset) => '\n'.allMatches(source.substring(0, offset)).length + 1;
  String at(Match m) => 'line ${lineOf(m.start)}: ${m.group(0)!.replaceAll(RegExp(r'\s+'), ' ')}';

  final found = <String>[
    for (final m in _emptyCatchBlock.allMatches(source)) at(m),
    for (final m in _emptyErrorHandler.allMatches(source)) at(m),
  ];
  for (final m in _nullErrorHandler.allMatches(source)) {
    final line = lineOf(m.start);
    final nearby = lines.sublist((line - 3).clamp(0, lines.length), line);
    if (!nearby.any((l) => l.contains('//'))) found.add(at(m));
  }
  return found;
}

void main() {
  group('the detector', () {
    test('flags the silent forms', () {
      for (final source in [
        'try { a(); } catch (_) {}',
        'try { a(); } catch (e) {}',
        'try { a(); } catch (e, st) {\n  \n}',
        'try { a(); } on FileSystemException catch (_) {}',
        'try { a(); } on FormatException {}',
        'f.catchError((_) {});',
        'f.then((_) => 1, onError: (_) {});',
        'f.onError<Object>((_, __) {});',
        'final x = await f.catchError((_) => null);',
      ]) {
        expect(silentCatches(source), hasLength(1), reason: source);
      }
    });

    test('lets explained and handled ones through', () {
      for (final source in [
        'try { a(); } catch (_) {\n  // Best effort: a temp file.\n}',
        'try { a(); } on FormatException {\n  // Not JSON.\n}',
        'try { a(); } catch (e) {\n  debugPrint(e.toString());\n}',
        'f.catchError((_) {\n  // Cancelled.\n}, test: (e) => e is TickerCanceled);',
        '// Saved by now: only the sub line drops.\nfinal x = await f.catchError((_) => null);',
        'mixin _M on State<W> {}',
      ]) {
        expect(silentCatches(source), isEmpty, reason: source);
      }
    });
  });

  test('no silent catch in lib/ without a reason', () {
    final problems = <String>[];
    final files = Directory('lib').listSync(recursive: true).whereType<File>().where(
          (f) => f.path.endsWith('.dart') && !f.path.endsWith('.g.dart'),
        );
    for (final file in files) {
      final relative = p.posix.joinAll(p.split(p.relative(file.path, from: 'lib')));
      if (_skipped.contains(relative)) continue;
      for (final found in silentCatches(file.readAsStringSync())) {
        problems.add('lib/$relative $found');
      }
    }
    expect(
      problems,
      isEmpty,
      reason: 'Each catch needs handling, a log, or a one-line comment inside saying why '
          'ignoring is safe (CODING_BEST_PRACTICES.md §11):\n${problems.join('\n')}',
    );
  });
}
