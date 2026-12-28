import XCTest

/// Steps shared by the tests that run on the build with the mock start file
/// (ios/devicefarm/main_mock_ai.dart, `MOCK_AI=1 build_ipas.sh`): there
/// Meta's API is [HoloMockAI] and every other host is refused, so no real key
/// is used and nothing leaves the phone.
class HoloMockTestCase: HoloUITestCase {
  /// Accepted by the Meta key field; never a real key.
  static let madeUpKey = "test-key-not-real-0000"
  static let speechModel = "Muse Voice Transcribe"
  static let textModel = "Meta Muse Ember"

  var ai: HoloMockAI { HoloMockAI.shared }

  override func setUp() {
    super.setUp()
    ai.reset()
    ai.log = { [weak self] line in self?.mark("server: \(line)") }
  }

  override func tearDown() {
    ai.log = nil
    super.tearDown()
  }

  // MARK: - Steps

  func openChatOnNewRecording() throws {
    try openNewRecordingWithTranscript()
    try tapOrStop(button("Chat, tab 3 of 3"), "Chat tab")
    sleep(1)
  }

  func ask(_ question: String) throws {
    let field = try XCTUnwrap(firstExisting([app.textViews.firstMatch, app.textFields.firstMatch], timeout: 15), "No question field")
    field.tap()
    sleep(1)
    dismissKeyboardTip()
    field.typeText(question)
    try tapOrStop(button("Send"), "Send")
    mark("sent: \(question)")
  }

  /// Numbered lines, so a missing part of an answer can be named.
  func answerPoints(_ name: String, count: Int) -> [String] {
    let facts = ["Sarah opens the budget", "Mike lists the costs", "Emily plans the launch", "Jake books the room", "Megan writes the notes"]
    return (1...count).map { "\(name) point \($0) of \(count): \(facts[($0 - 1) % facts.count])." }
  }

  func checkWholeAnswer(_ points: [String]) {
    var missing = points
    // The chat builds only what is near the screen: read it page by page.
    _ = waitUntil("answer on screen", timeout: 15, every: 1) {
      let shown = self.shownText()
      missing.removeAll { shown.contains($0) }
      return missing.isEmpty || !self.button("Stop generating").exists
    }
    for swipe in 0..<8 where !missing.isEmpty {
      if swipe < 4 { app.swipeDown() } else { app.swipeUp() }
      sleep(1)
      let shown = shownText()
      missing.removeAll { shown.contains($0) }
    }
    check(missing.isEmpty, "whole answer on the chat screen", "\(points.count - missing.count) of \(points.count) points" + (missing.isEmpty ? "" : "; missing: \(missing.joined(separator: " | "))"))
    // While an answer is still coming, Send is Stop.
    check(button("Send").waitForExistence(timeout: 10), "the answer has ended on the chat screen")
    shot("answer")
    if !missing.isEmpty { dumpTree("answer") }
  }

  func shownText() -> String {
    guard let snap = try? app.snapshot() else { return "" }
    var out: [String] = []
    func walk(_ s: XCUIElementSnapshot) {
      out.append(s.label)
      if let value = s.value as? String { out.append(value) }
      s.children.forEach(walk)
    }
    walk(snap)
    return out.joined(separator: "\n")
  }

  func checkNotCut(_ kind: String, _ number: Int = 1) {
    guard let request = ai.request(kind, number) else {
      check(false, "\(kind) request reached the server")
      return
    }
    check(request.cutAt == nil && request.finishedAt != nil, "connection for the \(kind) was never cut", "\(request)")
  }

  func checkOnlyTheMockWasAsked() {
    mark("refused hosts: \(ai.refusedHosts.isEmpty ? "none" : ai.refusedHosts.joined(separator: ", "))")
    check(ai.unexpected.isEmpty, "server knew every request", ai.unexpected.joined(separator: ", "))
  }

  /// A new 6 s recording, transcribed (by the server), its page open.
  /// Returns its title.
  @discardableResult
  func openNewRecordingWithTranscript() throws -> String {
    try launchHome()
    try requireMockBuild()
    try useMeta()
    return try openTranscribedRecording()
  }

  /// Nothing is typed or sent in a build that could reach a real provider.
  func requireMockBuild() throws {
    _ = waitUntil("mock build", timeout: 20, every: 1) { self.ai.pieceMinutes != nil }
    guard ai.pieceMinutes != nil else {
      check(false, "app is the mock AI build", "no hello from holo: built without MOCK_AI=1?")
      throw XCTSkip("Not the mock build: nothing is typed or sent")
    }
  }

  /// A new 6 s recording with its page open, not transcribed yet.
  func openShortRecording() throws -> String {
    let title = try startRecording()
    sleep(6)
    try tapOrStop(button("Stop and save recording"), "Stop and save recording")
    guard rowsAfterStop(titled: title).first != nil else {
      check(false, "short recording saved")
      throw XCTSkip("no recording")
    }
    try openHome()
    recordingRow(title).tap()
    sleep(1)
    return title
  }

  /// [openShortRecording], transcribed: the page shows [line], a part of the
  /// server's transcript.
  @discardableResult
  func openTranscribedRecording(showing line: String = "quarterly budget") throws -> String {
    let tagsBefore = ai.requests("tags").count
    let title = try openShortRecording()
    try tapOrStop(button("Transcribe"), "Transcribe")
    allowSystemAlerts()
    guard text(line).waitForExistence(timeout: 60) else {
      check(false, "transcript shows", "no transcript after 60 s")
      dumpTree("no_transcript")
      throw XCTSkip("no transcript")
    }
    // Auto-tag follows the transcript; its answer has no tags.
    _ = waitUntil("auto-tag", timeout: 15, every: 1) { self.ai.request("tags", tagsBefore + 1)?.finishedAt != nil }
    sleep(1)
    mark("transcript ready")
    return title
  }

  /// The made-up key, and Meta's models for every job these tests use.
  func useMeta(forSummaries: Bool = false) throws {
    try openSettingsPage("API keys")
    let add = button("Add key Meta key")
    let change = button("Change Meta key")
    scrollTo(add, orAny: [change])
    if !change.exists {
      try tapOrStop(add, "Add key for Meta")
      let field = try XCTUnwrap(firstExisting([app.secureTextFields.firstMatch, app.textFields.firstMatch], timeout: 10), "No key field")
      field.tap()
      sleep(1)
      dismissKeyboardTip()
      field.typeText(Self.madeUpKey)
      try tapOrStop(button("Verify key"), "Verify key")
      try tapOrStop(button("Done"), "Done (key works)", timeout: 30)
      mark("made-up Meta key saved")
      sleep(1)
    }
    try openHome()
    try openSettingsPage("Models & defaults")
    try pick(Self.speechModel, in: "Transcription model: ")
    if forSummaries { try pick(Self.textModel, in: "Summaries model: ") }
    try pick(Self.textModel, in: "Chat model: ")
    try pick(Self.textModel, in: "Tags and gists model: ")
    try openHome()
  }

  func pick(_ model: String, in fieldPrefix: String) throws {
    let field = buttonStarting(fieldPrefix)
    scrollTo(field)
    guard field.exists else {
      check(false, "\(fieldPrefix)field", "not on Models & defaults")
      dumpTree("models_page")
      throw XCTSkip("no \(fieldPrefix)field")
    }
    if field.label.contains(model) { return }
    field.tap()
    sleep(1)
    let row = buttonStarting(model)
    // The menu opens at the picked model; the wanted one can be either way.
    for swipe in 0..<12 where !(row.exists && row.isHittable) {
      if swipe < 6 { app.swipeUp() } else { app.swipeDown() }
      usleep(700_000)
    }
    waitUntilSettled(row)
    try tapOrStop(row, "\(model) in the menu")
    sleep(1)
    check(field.label.contains(model), "\(fieldPrefix)\(model) picked", field.label)
  }

  /// Starts one and returns its title ("Recording Dec 27, 9:05 AM").
  func startRecording() throws -> String {
    // A title holds the minute it began in: two in one minute would clash.
    let clock = DateFormatter()
    clock.locale = Locale(identifier: "en_US_POSIX")
    clock.dateFormat = "MMM d, h:mm a"
    var title = ""
    _ = waitUntil("free title", timeout: 70, every: 1) {
      title = "Recording \(clock.string(from: Date()))"
      let secondsLeft = 60 - Calendar.current.component(.second, from: Date())
      return secondsLeft > 8 && !self.rowLabels().contains { $0.hasPrefix(title) }
    }
    try tapOrStop(button("Record"), "Record")
    allowSystemAlerts()
    guard button("Stop and save recording").waitForExistence(timeout: 20) else {
      check(false, "recorder opens", "no Stop and save recording")
      throw XCTSkip("recorder didn't open")
    }
    mark("recording: \(title)")
    return title
  }

  func sleepUntil(_ date: Date) {
    let left = date.timeIntervalSinceNow
    if left > 0 { usleep(UInt32(left * 1_000_000)) }
  }

  func rowLabels() -> [String] {
    snapshotLabels(app) { $0.elementType == .button && $0.label.contains(" · ") && $0.label.contains(", Today, ") }
  }

  func rowsAfterStop(titled title: String) -> [String] {
    var rows: [String] = []
    // A row first shows without its length while the pieces are joined.
    _ = waitUntil("row \(title)", timeout: 60, every: 1) {
      rows = self.rowLabels().filter { $0.hasPrefix("\(title), ") }
      return rows.contains { self.lengthSeconds($0) != nil }
    }
    mark("rows: \(rows.joined(separator: " | "))")
    return rows
  }
}
