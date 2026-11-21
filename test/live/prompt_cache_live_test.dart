// Live check of "Save on follow-up questions" (E10) against Anthropic's own
// API: two questions on one long transcript with Claude Haiku 5.5, through
// the app's ChatService and UsageLogger. The first answer should write the
// cache, the second (seconds later) read it, and the second usage row's
// cost must use the cache-read price. Key: CLAUDE_API_KEY in .env.
//   flutter test --no-pub --tags live --dart-define=HOLO_LIVE=1 test/live/prompt_cache_live_test.dart
// Without HOLO_LIVE or the key it skips. Well under a cent.
@Tags(['live'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/anthropic_client.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/services/usage_logger.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/features/chat/services/chat_service.dart';

import '../support/app_harness.dart';

const _enabled = String.fromEnvironment('HOLO_LIVE') != '';

/// CLAUDE_API_KEY from .env. Sent only to api.anthropic.com by
/// AnthropicClient; never printed.
String _readKey() {
  final file = File('.env');
  if (!file.existsSync()) return '';
  for (final raw in file.readAsLinesSync()) {
    final line = raw.trim().replaceFirst(RegExp(r'^export\s+'), '');
    if (!line.startsWith('CLAUDE_API_KEY=')) continue;
    var v = line.substring('CLAUDE_API_KEY='.length).trim();
    if (v.length >= 2 && (v.startsWith('"') && v.endsWith('"') || v.startsWith("'") && v.endsWith("'"))) {
      v = v.substring(1, v.length - 1);
    }
    return v;
  }
  return '';
}

final _key = _readKey();

void _say(String s) {
  var out = s;
  if (_key.length >= 8) out = out.replaceAll(_key, '<redacted>');
  // ignore: avoid_print
  print('[live] $out');
}

/// A long two-person meeting (well over the 512-token cache minimum).
String _transcript() {
  const lines = [
    ('Emma', 'Let us go through the warehouse move item by item.'),
    ('Jacob', 'The lease on the old site ends on the thirtieth of June.'),
    ('Emma', 'Movers quoted eighteen thousand dollars for the full job.'),
    ('Jacob', 'IT needs two days to set up the network at the new site.'),
    ('Emma', 'We should tell the night shift about the new bus route.'),
    ('Jacob', 'Forklift training starts the week before the move.'),
  ];
  final b = StringBuffer();
  for (var i = 0; i < 60; i++) {
    final (who, text) = lines[i % lines.length];
    final m = i ~/ 2;
    b.writeln('[${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}] $who: '
        '$text (point ${i + 1} of the agenda, noted for the minutes).');
  }
  return b.toString();
}

void main() {
  test('two questions: the second reads the cache and is priced at the read rate', () async {
    const model = AppConstants.anthropicHaiku;
    final keys = ProviderKeys(anthropic: _key);
    final transcript = _transcript();
    final db = memoryDb();
    final rows = <(int, int, int, int, double)>[];
    final history = <Map<String, String>>[];

    Future<String> ask(String q) async {
      var inT = 0, outT = 0, written = 0, read = 0;
      final String answer;
      try {
        answer = await ChatService()
            .sendMessageStream(q, transcript, List.of(history),
                model: model,
                keys: keys,
                cache: true,
                onCacheUsage: (w, r) {
                  written = w;
                  read = r;
                },
                onUsage: (i, o) {
                  inT = i;
                  outT = o;
                })
            .join();
      } on AnthropicException catch (e) {
        _say('FAILED: HTTP ${e.statusCode} ${e.type ?? ''} ${e.message}');
        rethrow;
      }
      final cost = await UsageLogger.text(db, UsageOp.chat,
          billedModel: model,
          inputTokens: inT,
          outputTokens: outT,
          cacheWriteTokens: written,
          cacheReadTokens: read,
          recordingId: 'live');
      rows.add((inT, outT, written, read, cost));
      _say('Q: $q\n       A: ${answer.trim()}\n       usage: $inT in, $outT out, cache write $written, '
          'cache read $read, cost \$${cost.toStringAsFixed(7)}');
      history
        ..add({'role': 'user', 'content': q})
        ..add({'role': 'assistant', 'content': answer});
      return answer;
    }

    await ask('When does the lease on the old site end?');
    await ask('How much did the movers quote?');

    final (in1, out1, w1, r1, c1) = rows[0];
    final (in2, out2, w2, r2, c2) = rows[1];
    expect(w1 + r1, greaterThan(0), reason: 'the first answer should write (or hit) the cache');
    expect(r2, greaterThan(0), reason: 'the second answer should read the cache');

    // The logged cost uses the cache prices: Haiku 5.5 write $0.125/M,
    // read $0.01/M, input $0.10/M, output $0.50/M.
    final (inRate, outRate) = ApiPricing.chatRates(model)!;
    double expected(int i, int o, int w, int r) =>
        i * inRate / 1e6 + o * outRate / 1e6 + w * 0.125 / 1e6 + r * 0.01 / 1e6;
    expect(c1, closeTo(expected(in1, out1, w1, r1), 1e-12));
    expect(c2, closeTo(expected(in2, out2, w2, r2), 1e-12));
    final noCache = ApiPricing.calculateChatCost(model, in2 + w2 + r2, out2);
    _say('second question: \$${c2.toStringAsFixed(7)} with the cache vs \$${noCache.toStringAsFixed(7)} '
        'at the normal input price; total spent \$${(c1 + c2).toStringAsFixed(7)}');
    expect(c2, lessThan(noCache));

    final logged = await db.select(db.usageLogs).get();
    expect([for (final l in logged) l.inputTokens], [in1 + w1 + r1, in2 + w2 + r2]);
    expect([for (final l in logged) l.costUsd], [c1, c2]);
    await db.close();
  },
      skip: !_enabled
          ? 'live: pass --dart-define=HOLO_LIVE=1'
          : _key.isEmpty
              ? 'live: no CLAUDE_API_KEY in .env'
              : false,
      timeout: const Timeout(Duration(minutes: 2)));
}
