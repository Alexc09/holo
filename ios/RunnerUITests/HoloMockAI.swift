import Network
import XCTest

/// The AI provider of these tests: a small HTTP server on 127.0.0.1 that
/// speaks the parts of Meta's API holo uses (transcription, chat completions
/// for tags and summaries, streamed Responses for the chat). It logs each request, how it
/// ended, and what the mock start file tells it. It never logs a header.
final class HoloMockAI {
  static let shared = HoloMockAI()

  /// The same port as ios/devicefarm/main_mock_ai.dart.
  static let port: NWEndpoint.Port = 48713

  struct Answer {
    let points: [String]
    /// Seconds before the first word, and from the first to the last.
    let silence: Double
    let writing: Double
    /// The model's thinking, told piece by piece during the silence.
    var thinking: [String] = []
    /// Words of the transcript line the answer names as its source.
    var citing: String?
  }

  /// What a request gets instead of its answer, until the test clears it.
  enum Failure {
    /// An error reply, in the shape OpenAI's API and Meta's share.
    case status(Int, type: String, message: String)
    /// The connection breaks: an answer after this many words, anything else
    /// before a reply.
    case cut(afterWords: Int)

    static let badKey = Failure.status(401, type: "authentication_error", message: "Invalid API key provided")
    static let serverError = Failure.status(500, type: "server_error", message: "The server had an error while processing your request")
  }

  struct Request: CustomStringConvertible {
    let kind: String
    let startedAt = Date()
    var finishedAt: Date?
    var cutAt: Date?

    var description: String {
      let after = { (d: Date) in String(format: "%.1f s", d.timeIntervalSince(self.startedAt)) }
      if let cutAt { return "\(kind): cut by holo after \(after(cutAt))" }
      if let finishedAt { return "\(kind): sent to its end in \(after(finishedAt))" }
      return "\(kind): still open after \(after(Date()))"
    }
  }

  private struct State {
    var answers: [Answer] = []
    var tags: [String] = []
    var tagSeconds = 0.5
    var transcripts: [[(speaker: String, text: String)]] = []
    var transcriptSeconds = 1.0
    var summaries: [[String: Any]] = []
    var summarySeconds = 1.0
    var failures: [String: Failure] = [:]
    var requests: [Request] = []
    var signsOfLife: [Date] = []
    var refusedHosts: Set<String> = []
    var unexpected: [String] = []
    var pieceMinutes: Double?
    var laterPieces: [String: Int] = [:]
    var log: ((String) -> Void)?
  }

  /// Everything below runs on this queue; the test reads through [read].
  private let queue = DispatchQueue(label: "holo.mock-ai")
  private var state = State()
  private var listener: NWListener?

  private init() {
    let parameters = NWParameters.tcp
    parameters.allowLocalEndpointReuse = true
    parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: Self.port)
    do {
      let listener = try NWListener(using: parameters)
      listener.newConnectionHandler = { [weak self] in self?.accept($0) }
      listener.stateUpdateHandler = { NSLog("HOLO_T server: listener %@", "\($0)") }
      listener.start(queue: queue)
      self.listener = listener
    } catch {
      XCTFail("The mock AI server didn't start: \(error)")
    }
  }

  // MARK: For the test

  var log: ((String) -> Void)? {
    get { read { $0.log } }
    set { queue.sync { state.log = newValue } }
  }
  /// The coming answers, first one first.
  var answers: [Answer] {
    get { read { $0.answers } }
    set { queue.sync { state.answers = newValue } }
  }
  var tags: [String] {
    get { read { $0.tags } }
    set { queue.sync { state.tags = newValue } }
  }
  var tagSeconds: Double {
    get { read { $0.tagSeconds } }
    set { queue.sync { state.tagSeconds = newValue } }
  }
  /// The coming transcripts, first one first; then [transcript] again.
  var transcripts: [[(speaker: String, text: String)]] {
    get { read { $0.transcripts } }
    set { queue.sync { state.transcripts = newValue } }
  }
  var transcriptSeconds: Double {
    get { read { $0.transcriptSeconds } }
    set { queue.sync { state.transcriptSeconds = newValue } }
  }
  /// The coming summaries, as the JSON object holo asks the model for.
  var summaries: [[String: Any]] {
    get { read { $0.summaries } }
    set { queue.sync { state.summaries = newValue } }
  }
  var summarySeconds: Double {
    get { read { $0.summarySeconds } }
    set { queue.sync { state.summarySeconds = newValue } }
  }
  /// By kind of request: transcript, tags, summary, answer.
  var failures: [String: Failure] {
    get { read { $0.failures } }
    set { queue.sync { state.failures = newValue } }
  }
  var refusedHosts: [String] { read { $0.refusedHosts.sorted() } }
  var unexpected: [String] { read { $0.unexpected } }
  var pieceMinutes: Double? { read { $0.pieceMinutes } }
  /// The largest size seen of each piece after the first, by file name.
  var laterPieces: [String: Int] { read { $0.laterPieces } }

  func reset() { queue.sync { state = State() } }

  func requests(_ kind: String) -> [Request] { read { $0.requests.filter { $0.kind == kind } } }

  /// The [number]th request of its kind, 1 first.
  func request(_ kind: String, _ number: Int = 1) -> Request? {
    let all = requests(kind)
    return all.count >= number ? all[number - 1] : nil
  }

  func longestSilence(from start: Date, to end: Date) -> TimeInterval {
    let times = [start] + read { $0.signsOfLife }.filter { $0 > start && $0 < end } + [end]
    return zip(times, times.dropFirst()).map { $1.timeIntervalSince($0) }.max() ?? 0
  }

  private func read<T>(_ get: (State) -> T) -> T { queue.sync { get(state) } }

  // MARK: HTTP

  private func say(_ line: String) {
    // Not on this queue: the test's log also takes its lock.
    let log = state.log
    DispatchQueue.global().async { log?(line) }
  }

  private func accept(_ connection: NWConnection) {
    connection.start(queue: queue)
    receive(connection, Data())
  }

  private func receive(_ connection: NWConnection, _ soFar: Data) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isComplete, error in
      guard let self else { return }
      var buffer = soFar
      if let data { buffer.append(data) }
      if let (path, body) = Self.wholeRequest(buffer) {
        self.answer(connection, path: path, body: body)
      } else if isComplete || error != nil {
        connection.cancel()
      } else {
        self.receive(connection, buffer)
      }
    }
  }

  /// The path and body once all of it is here.
  private static func wholeRequest(_ data: Data) -> (path: String, body: Data)? {
    guard let headEnd = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
    let lines = String(decoding: data[..<headEnd.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
    let path = lines[0].split(separator: " ").dropFirst().first.map(String.init) ?? "?"
    let body = data[headEnd.upperBound...]
    let headers = lines.dropFirst().map { $0.lowercased() }
    if headers.contains(where: { $0.hasPrefix("transfer-encoding:") && $0.contains("chunked") }) {
      // The text around the chunk sizes doesn't matter to this server.
      return body.suffix(5) == Data("0\r\n\r\n".utf8) ? (path, body) : nil
    }
    let length = headers.first { $0.hasPrefix("content-length:") }.flatMap { Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) } ?? 0
    return body.count >= length ? (path, body) : nil
  }

  private func answer(_ connection: NWConnection, path: String, body: Data) {
    if path.hasPrefix("/mock/") {
      heard(path)
      send(connection, Self.response("{}"), last: true)
      return
    }
    switch path {
    case "/v1/asr/transcribe":
      let index = begin("transcript", connection, bytes: body.count)
      if fail(index, connection) { return }
      let turns = state.transcripts.isEmpty ? Self.transcript : state.transcripts.removeFirst()
      finish(index, connection, json: Self.transcriptReply(turns), after: state.transcriptSeconds)
    case "/v1/chat/completions":
      let request = String(decoding: body, as: UTF8.self)
      if request.contains("\"stream\":true") {
        // Asked only when the Responses API refused: this server refuses too.
        let index = begin("answer", connection, bytes: body.count)
        if !fail(index, connection) { refuse(index, connection, "an answer asked without its thinking") }
      } else if request.contains("summarizing a recorded conversation") {
        let index = begin("summary", connection, bytes: body.count)
        if fail(index, connection) { return }
        guard !state.summaries.isEmpty else { return refuse(index, connection, "a summary nobody planned") }
        finish(index, connection, json: Self.chatReply(Self.json(state.summaries.removeFirst())), after: state.summarySeconds)
      } else {
        let index = begin("tags", connection, bytes: body.count)
        if fail(index, connection) { return }
        let tags = state.tags.map { "\"\($0)\"" }.joined(separator: ",")
        let content = "{\"tags\":[\(tags)],\"gist\":\"Sarah and Mike plan the quarterly budget\"}"
        finish(index, connection, json: Self.chatReply(content), after: state.tagSeconds)
      }
    case "/v1/responses":
      let index = begin("answer", connection, bytes: body.count)
      if case .cut(let words) = state.failures["answer"], !state.answers.isEmpty {
        stream(state.answers.removeFirst(), index, connection, cutAfter: words, source: nil)
        return
      }
      if fail(index, connection) { return }
      guard !state.answers.isEmpty else { return refuse(index, connection, "an answer nobody planned") }
      let answer = state.answers.removeFirst()
      stream(answer, index, connection, cutAfter: nil, source: answer.citing.flatMap { Self.handle(of: $0, in: body) })
    default:
      state.unexpected.append(path)
      say("unexpected request \(path)")
      send(connection, Self.response("{}", status: "404 Not Found"), last: true)
    }
  }

  /// What the mock start file tells: hello, alive, pieces, refused.
  private func heard(_ path: String) {
    let parts = path.split(separator: "/").map { $0.removingPercentEncoding ?? String($0) }
    guard parts.count == 3 else { return }
    switch parts[1] {
    case "hello":
      state.pieceMinutes = Double(parts[2])
      say("holo started, pieces of \(parts[2]) min")
    case "alive":
      state.signsOfLife.append(Date())
    case "pieces":
      for piece in parts[2].split(separator: ",") {
        let half = piece.split(separator: ":")
        guard half.count == 2, let size = Int(half[1]) else { continue }
        let name = String(half[0])
        if state.laterPieces[name] == nil { say("new piece \(name)") }
        state.laterPieces[name] = max(size, state.laterPieces[name] ?? 0)
      }
    case "refused":
      if state.refusedHosts.insert(parts[2]).inserted { say("REFUSED host \(parts[2])") }
    default:
      break
    }
  }

  // MARK: One request

  /// Answers with the failure the test set for this kind; false when none is.
  private func fail(_ index: Int, _ connection: NWConnection) -> Bool {
    guard let failure = state.failures[state.requests[index].kind] else { return false }
    finished(index)
    switch failure {
    case .status(let status, let type, let message):
      say("failed on purpose: \(status)")
      let error: [String: Any] = ["error": ["message": message, "type": type, "code": type]]
      send(connection, Self.response(Self.json(error), status: "\(status) Failed on purpose"), last: true)
    case .cut:
      say("connection broken on purpose")
      connection.forceCancel()
    }
    return true
  }

  private func refuse(_ index: Int, _ connection: NWConnection, _ what: String) {
    state.unexpected.append(what)
    finished(index)
    send(connection, Self.response("{}", status: "500 Not planned"), last: true)
  }

  private func begin(_ kind: String, _ connection: NWConnection, bytes: Int) -> Int {
    state.requests.append(Request(kind: kind))
    let index = state.requests.count - 1
    say("\(kind) request #\(index + 1) started, \(bytes) bytes")
    watch(connection, index)
    return index
  }

  /// holo sends nothing more on this connection: anything that ends the
  /// wait before the answer is out is holo (or iOS) closing it.
  private func watch(_ connection: NWConnection, _ index: Int) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self] _, _, isComplete, error in
      guard let self else { return }
      if isComplete || error != nil { self.wasCut(index) } else { self.watch(connection, index) }
    }
  }

  private func wasCut(_ index: Int) {
    guard state.requests.indices.contains(index), state.requests[index].finishedAt == nil, state.requests[index].cutAt == nil else { return }
    state.requests[index].cutAt = Date()
    say("\(state.requests[index])")
  }

  private func isOpen(_ index: Int) -> Bool {
    state.requests.indices.contains(index) && state.requests[index].cutAt == nil
  }

  private func finished(_ index: Int) {
    guard isOpen(index) else { return }
    state.requests[index].finishedAt = Date()
    say("\(state.requests[index])")
  }

  private func finish(_ index: Int, _ connection: NWConnection, json: [String: Any], after seconds: Double) {
    queue.asyncAfter(deadline: .now() + seconds) { [self] in
      guard isOpen(index), let data = try? JSONSerialization.data(withJSONObject: json) else { return }
      finished(index)
      send(connection, Self.response(String(decoding: data, as: UTF8.self)), last: true)
    }
  }

  /// Server-sent events of the Responses API, a word at a time.
  /// [source]: the transcript line it names; [cutAfter]: the connection
  /// breaks after this many words.
  private func stream(_ answer: Answer, _ index: Int, _ connection: NWConnection, cutAfter: Int?, source: Int?) {
    send(connection, "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n")
    send(connection, Self.event(["type": "response.created"]))
    for (n, thought) in answer.thinking.enumerated() {
      let after = answer.silence * Double(n + 1) / Double(answer.thinking.count + 1)
      queue.asyncAfter(deadline: .now() + after) { [self] in
        guard isOpen(index) else { return }
        send(connection, Self.event(["type": "response.reasoning_summary_text.delta", "output_index": 0, "summary_index": n, "delta": thought]))
      }
    }
    let cited = answer.points.map { source == nil ? $0 : "\($0) [#\(source!)]" }
    let words = cited.joined(separator: "\n\n").split(separator: " ", omittingEmptySubsequences: false).map { "\($0) " }
    let pause = answer.writing / Double(max(words.count, 1))
    func sendWord(_ next: Int) {
      guard isOpen(index) else { return }
      if let cutAfter, next >= min(cutAfter, words.count) {
        finished(index)
        say("connection broken on purpose after \(next) words")
        connection.forceCancel()
        return
      }
      guard next < words.count else {
        finished(index)
        let usage = ["input_tokens": 100, "output_tokens": words.count]
        send(connection, Self.event(["type": "response.completed", "response": ["usage": usage]]) + "0\r\n\r\n", last: true)
        return
      }
      if next == 0 { say("first word of answer #\(index + 1)") }
      send(connection, Self.event(["type": "response.output_text.delta", "delta": words[next]]))
      queue.asyncAfter(deadline: .now() + pause) { sendWord(next + 1) }
    }
    queue.asyncAfter(deadline: .now() + answer.silence) { sendWord(0) }
  }

  /// [last]: the connection closes once this is out.
  private func send(_ connection: NWConnection, _ text: String, last: Bool = false) {
    connection.send(content: Data(text.utf8), completion: .contentProcessed { _ in
      if last { connection.cancel() }
    })
  }

  /// One server-sent event as one HTTP chunk.
  private static func event(_ json: [String: Any]) -> String {
    let data = (try? JSONSerialization.data(withJSONObject: json)) ?? Data()
    let line = "data: \(String(decoding: data, as: UTF8.self))\n\n"
    return "\(String(line.utf8.count, radix: 16))\r\n\(line)\r\n"
  }

  private static func response(_ json: String, status: String = "200 OK") -> String {
    "HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nContent-Length: \(json.utf8.count)\r\nConnection: close\r\n\r\n\(json)"
  }

  private static func json(_ object: [String: Any]) -> String {
    (try? JSONSerialization.data(withJSONObject: object)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
  }

  /// A chat completion with [content] as the model's words.
  private static func chatReply(_ content: String) -> [String: Any] {
    [
      "choices": [["message": ["role": "assistant", "content": content]]],
      "usage": ["prompt_tokens": 100, "completion_tokens": 20],
    ]
  }

  /// The number of the transcript line with [words] in a chat request, whose
  /// lines read "[#12 3:59] Speaker A: …".
  private static func handle(of words: String, in body: Data) -> Int? {
    let request = String(decoding: body, as: UTF8.self)
    guard let found = request.range(of: words) else { return nil }
    let before = request[..<found.lowerBound]
    guard let start = before.range(of: "[#", options: .backwards) else { return nil }
    return Int(before[start.upperBound...].prefix { $0.isNumber })
  }

  private static let transcript = [
    (speaker: "A", text: "Let us go through the quarterly budget."),
    (speaker: "B", text: "Good, I will write the notes."),
  ]

  /// Meta's reply for [turns], 2.5 s each.
  private static func transcriptReply(_ turns: [(speaker: String, text: String)]) -> [String: Any] {
    [
      "transcript": turns.map(\.text).joined(separator: " "),
      "audioDurationMs": turns.count * 2500,
      "turns": turns.enumerated().map { n, turn in
        ["speaker": turn.speaker, "startMs": n * 2500, "endMs": (n + 1) * 2500, "transcript": turn.text] as [String: Any]
      },
    ]
  }
}
