// Test kit (not a test file): a dart:io HttpClient stand-in installed with
// HttpOverrides, so code that builds its own Dio inside (OpenAIClient,
// ChatService, SummaryService) can be driven without a network.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// One canned reply. Give [body] for a finished response, or [stream] to feed
/// bytes over time (an SSE answer that a test can hold open).
class FakeReply {
  FakeReply(this.status, {String? body, this.stream, this.contentType = 'application/json', this.headers = const {}})
      : body = body == null ? null : utf8.encode(body);

  factory FakeReply.json(int status, Object json, {Map<String, String> headers = const {}}) =>
      FakeReply(status, body: jsonEncode(json), headers: headers);

  /// An OpenAI streaming answer: one `data:` event per piece, then usage and [DONE].
  factory FakeReply.sse(List<String> pieces, {int? promptTokens, int? completionTokens}) {
    final b = StringBuffer();
    for (final p in pieces) {
      b.write('data: ${jsonEncode({
            'choices': [
              {'delta': {'content': p}}
            ]
          })}\n\n');
    }
    if (promptTokens != null) {
      b.write('data: ${jsonEncode({
            'choices': [],
            'usage': {'prompt_tokens': promptTokens, 'completion_tokens': completionTokens ?? 0}
          })}\n\n');
    }
    b.write('data: [DONE]\n\n');
    return FakeReply(200, body: b.toString(), contentType: 'text/event-stream');
  }

  final int status;
  final List<int>? body;
  final Stream<List<int>>? stream;
  final String contentType;

  /// Extra response headers (Gemini's `x-goog-upload-url`).
  final Map<String, String> headers;
}

class FakeRequestLog {
  FakeRequestLog(this.method, this.uri, this.body, {this.headers = const {}});
  final String method;
  final Uri uri;
  final String body;

  /// The request headers, names lower-cased.
  final Map<String, String> headers;
  Map<String, dynamic> get json => jsonDecode(body) as Map<String, dynamic>;
}

/// One [FakeHttp] for the whole file, installed before its first test and
/// removed after its last. Call it once, at the top of `main` (or a group).
/// API clients cache their HttpClient under the first override, so never
/// make one per test: later tests would see no requests.
FakeHttp useFakeHttp() {
  final http = FakeHttp();
  setUpAll(() => HttpOverrides.global = http);
  tearDownAll(() => HttpOverrides.global = null);
  return http;
}

/// Install with `HttpOverrides.global = FakeHttp()` (or [useFakeHttp]); set
/// [handler] per test.
class FakeHttp extends HttpOverrides {
  FutureOr<FakeReply> Function(FakeRequestLog request) handler =
      (_) => FakeReply.json(500, {'error': 'no handler'});
  final requests = <FakeRequestLog>[];

  /// Whether the keys may use the Responses API, which a streamed OpenAI or
  /// Meta answer asks first (it tells the thinking). False: it refuses them
  /// as the real one refuses a restricted key, without reaching [handler] or
  /// [requests], and chat completions answers, whose events [FakeReply.sse]
  /// speaks.
  bool hasResponsesApi = false;

  /// Before each test: forget earlier requests and answer with [handler]
  /// (default: a 500 "unexpected request").
  void reset([FutureOr<FakeReply> Function(FakeRequestLog request)? handler]) {
    requests.clear();
    this.handler = handler ?? (_) => FakeReply.json(500, {'error': 'unexpected request'});
  }

  @override
  HttpClient createHttpClient(SecurityContext? context) => _Client(this);
}

class _Client implements HttpClient {
  _Client(this._owner);
  final FakeHttp _owner;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async => _Request(_owner, method, url);

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null; // timeouts, proxies, …
}

class _Headers implements HttpHeaders {
  _Headers([Map<String, List<String>>? values]) : _values = values ?? {};
  final Map<String, List<String>> _values;

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) =>
      _values[name.toLowerCase()] = ['$value'];

  @override
  void forEach(void Function(String name, List<String> values) action) => _values.forEach(action);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Request implements HttpClientRequest {
  _Request(this._owner, this.method, this.uri);
  final FakeHttp _owner;
  @override
  final String method;
  @override
  final Uri uri;
  @override
  final HttpHeaders headers = _Headers();
  final _body = <int>[];

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final chunk in stream) {
      _body.addAll(chunk);
    }
  }

  @override
  void add(List<int> data) => _body.addAll(data);

  @override
  Future<HttpClientResponse> close() async {
    final sent = <String, String>{};
    headers.forEach((name, values) => sent[name] = values.join(', '));
    final log = FakeRequestLog(method, uri, utf8.decode(_body, allowMalformed: true), headers: sent);
    if (uri.path.endsWith('/responses') && !_owner.hasResponsesApi) {
      return _Response(FakeReply.json(404, {'error': {'message': 'No access to this endpoint.'}}));
    }
    _owner.requests.add(log);
    final reply = await _owner.handler(log);
    return _Response(reply);
  }

  @override
  void abort([Object? exception, StackTrace? stackTrace]) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null; // followRedirects, …
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(this._reply)
      : headers = _Headers({
          'content-type': [_reply.contentType],
          for (final h in _reply.headers.entries) h.key.toLowerCase(): [h.value],
        });
  final FakeReply _reply;

  @override
  final HttpHeaders headers;

  @override
  int get statusCode => _reply.status;
  @override
  String get reasonPhrase => _reply.status == 200 ? 'OK' : 'Error';
  @override
  bool get isRedirect => false;
  @override
  List<RedirectInfo> get redirects => const [];
  @override
  X509Certificate? get certificate => null;

  @override
  StreamSubscription<List<int>> listen(void Function(List<int> event)? onData,
      {Function? onError, void Function()? onDone, bool? cancelOnError}) {
    final source = _reply.stream ?? Stream<List<int>>.fromIterable([if (_reply.body != null) _reply.body!]);
    return source.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
