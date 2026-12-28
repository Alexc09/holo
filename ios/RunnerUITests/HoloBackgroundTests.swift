import XCTest
import notify

/// Work that goes on while holo is off screen, and recording in pieces, on an
/// iPhone: an answer, tags and a recording with holo closed or the phone
/// locked, iOS's own stop button, and a recording holo was ended in.
///
/// Needs the build with the mock start file (ios/devicefarm/main_mock_ai.dart,
/// `MOCK_AI=1 build_ipas.sh`): there Meta's API is [HoloMockAI] and
/// every other host is refused. No real key is used. Each method runs
/// alone too.
///
/// A simulator has no BGContinuedProcessingTask, so there the answers are
/// short enough for the 30 seconds iOS gives any app after it is left. It
/// doesn't really suspend holo either ("Ignoring suspend because this process
/// is simulated and has background audio capabilities"), so what goes on in
/// the background is proven only on a phone, and only where B0 passes.
final class HoloBackgroundTests: HoloMockTestCase {
  /// The words iOS's progress shows (assets/text/app_en.arb).
  private static let noticeWords = ["Answering your question", "Waiting for the AI model", "Suggesting tags"]

  #if targetEnvironment(simulator)
  private static let hasContinuedTasks = false
  private static let longAnswer = (silence: 8.0, writing: 10.0)
  private static let tagSeconds = 15.0
  #else
  private static let hasContinuedTasks = true
  private static let longAnswer = (silence: 90.0, writing: 60.0)
  private static let tagSeconds = 60.0
  #endif

  override func tearDown() {
    // A test that failed halfway must not leave the phone locked.
    if PhoneLock.isLocked { unlock() }
    super.tearDown()
  }

  // MARK: - B0 control

  /// Left with nothing to do, holo is suspended: its signs of life stop.
  func testB0IdleHoloIsSuspended() throws {
    begin("B0")
    try launchHome()
    _ = try pieceSeconds()
    try leaveHolo()
    let leftAt = Date()
    mark("left holo with nothing to do")
    sleepUntil(leftAt.addingTimeInterval(60))
    let gap = ai.longestSilence(from: leftAt, to: Date())
    let found = String(format: "longest time without a sign of life: %.0f s of 60 s", gap)
    if Self.hasContinuedTasks {
      check(gap >= 12, "iOS suspends an idle holo", found)
    } else {
      mark("NOT PROVEN iOS suspends an idle holo: a simulator doesn't; \(found)")
    }
  }

  // MARK: - B1 … B4 answers

  /// A short answer with holo open: it shows, and iOS shows no progress.
  func testB1ShortAnswerHoloOpen() throws {
    begin("B1")
    try openChatOnNewRecording()
    let points = answerPoints("B1", count: 3)
    ai.answers = [.init(points: points, silence: 3, writing: 1)]
    try ask("What did Sarah decide?")
    var progress: [String] = []
    let arrived = waitUntil("answer", timeout: 30, every: 1) {
      progress += self.iosProgress()
      return self.text(points[2]).exists
    }
    check(arrived, "short answer shows")
    checkWholeAnswer(points)
    check(progress.isEmpty, "iOS shows no progress for a short answer", progress.joined(separator: " ; "))
    checkNotCut("answer")
    checkOnlyTheMockWasAsked()
  }

  /// A long answer with holo left 3 s after Send, until it is over.
  func testB2LongAnswerHoloLeft() throws {
    begin("B2")
    try longAnswerAway(lock: false)
  }

  /// The same with the phone locked.
  func testB3LongAnswerPhoneLocked() throws {
    begin("B3")
    try longAnswerAway(lock: true)
  }

  /// iOS's stop button during a long answer; then a new question works.
  func testB4SystemStopThenNewQuestion() throws {
    begin("B4")
    try openChatOnNewRecording()
    let first = answerPoints("B4 first", count: 10)
    let second = answerPoints("B4 second", count: 4)
    ai.answers = [
      .init(points: first, silence: Self.longAnswer.silence, writing: Self.longAnswer.writing),
      .init(points: second, silence: Self.hasContinuedTasks ? 20 : 4, writing: 6),
    ]
    try ask("What did Emily plan?")
    sleep(3)
    try leaveHolo()
    sleep(3)
    let tapped = tapSystemStop()
    if tapped {
      let ended = waitUntil("request ended", timeout: 15, every: 1) { self.ai.request("answer")?.cutAt != nil }
      check(ended, "iOS's stop ends the request", "tapped a stop control; \(ai.request("answer").map { "\($0)" } ?? "no request")")
    } else if Self.hasContinuedTasks {
      check(false, "stop control found", "no stop control in the Dynamic Island, Notification Center or lock screen: see the trees and screenshots")
    } else {
      mark("NOT TESTED iOS's stop button: a simulator has no continued tasks")
    }
    returnToHolo()
    if tapped {
      check(!shownText().contains(first[9]), "stopped answer is not complete")
      check(button("Send").waitForExistence(timeout: 10), "composer ready again after iOS's stop")
      shot("after_stop")
    } else {
      // The new question still needs the first answer out of the way.
      let stop = button("Stop generating")
      if stop.exists { stop.tap() }
    }
    try ask("What does Mike do next?")
    sleep(3)
    try leaveHolo()
    checkIosProgress("second question")
    _ = waitUntil("second answer sent", timeout: 60, every: 1) { self.ai.request("answer", 2)?.finishedAt != nil }
    returnToHolo()
    checkWholeAnswer(second)
    checkNotCut("answer", 2)
    checkOnlyTheMockWasAsked()
  }

  // MARK: - B5 tags

  /// Suggest tags, holo left at once: the tags are there on return.
  func testB5TagsHoloLeft() throws {
    begin("B5")
    try openNewRecordingWithTranscript()
    let suggest = button("Suggest tags")
    scrollTo(suggest)
    let before = ai.requests("tags").count
    ai.tags = ["budget", "hiring"]
    ai.tagSeconds = Self.tagSeconds
    try tapOrStop(suggest, "Suggest tags")
    let leftAt = Date()
    try leaveHolo()
    if Self.tagSeconds > 30 { checkIosProgress("tags") }
    let done = waitUntil("tags sent", timeout: Self.tagSeconds + 30, every: 1) { self.ai.request("tags", before + 1)?.finishedAt != nil }
    check(done, "tags request finished while away", ai.request("tags", before + 1).map { "\($0)" } ?? "no request came")
    sleep(3)
    checkKeptRunning(since: leftAt)
    returnToHolo()
    for tag in ["budget", "hiring"] {
      check(text(tag).waitForExistence(timeout: 5), "tag \(tag) there on return")
    }
    checkNotCut("tags", before + 1)
    checkOnlyTheMockWasAsked()
    shot("tags")
  }

  // MARK: - B6, B7 recording in pieces

  /// Two piece changes with holo off screen, the phone locked for part of
  /// it: one recording, as long as the timer said.
  func testB6RecordPiecesAway() throws {
    begin("B6")
    try launchHome()
    let piece = try pieceSeconds()
    let title = try startRecording()
    let startedAt = Date()
    let total = piece * 2.2
    sleep(5)
    try leaveHolo()
    mark("recording \(Int(total)) s in pieces of \(Int(piece)) s")
    sleep(5)
    shot("recording_home_screen")
    // Locked across the first piece change, unlocked before the second.
    waitUntilRecorded(piece * 0.7, since: startedAt)
    checkLocked("phone locked while recording")
    shot("recording_locked")
    waitUntilRecorded(piece * 1.5, since: startedAt)
    unlock()
    waitUntilRecorded(total, since: startedAt)
    checkKeptRunning(since: startedAt)
    let pieces = ai.laterPieces
    check(pieces.count == 2 && pieces.values.allSatisfy { $0 > 10_000 }, "two more pieces were recorded into", "\(pieces)")
    returnToHolo()
    let stop = button("Stop and save recording")
    guard stop.waitForExistence(timeout: 20) else {
      check(false, "recorder still there", "no Stop and save recording after coming back")
      return
    }
    let timer = try XCTUnwrap(timerSeconds(), "The recorder's timer can't be read")
    stop.tap()
    mark("stopped at \(timer) s on the timer")
    let rows = rowsAfterStop(titled: title)
    check(rows.count == 1, "one recording", rows.joined(separator: " | "))
    let length = rows.first.flatMap(lengthSeconds) ?? -1
    check(abs(length - timer) <= 3, "length within 3 s of the timer", "row \(length) s, timer \(timer) s")
    check(Double(timer) >= total - 3, "the timer ran all along", "\(timer) s of \(Int(total)) s")
    shot("saved")
  }

  /// holo ended during the second piece: the first one comes back.
  func testB7RecoverAfterEnd() throws {
    begin("B7")
    try launchHome()
    let piece = try pieceSeconds()
    let title = try startRecording()
    let startedAt = Date()
    waitUntilRecorded(piece * 1.2, since: startedAt)
    shot("before_end")
    app.terminate()
    mark("holo ended after \(Int(Date().timeIntervalSince(startedAt))) s")
    // iOS may start it again by itself in the background, so "not running" is
    // only logged; "(recovered)" below appears only after a real end.
    if !app.wait(for: .notRunning, timeout: 10) { mark("iOS started holo again in the background") }
    sleep(5)
    if PhoneLock.isLocked { unlock() }
    app.launch()
    _ = text("Recovered ").waitForExistence(timeout: 10)
    shot("after_relaunch")
    try openHome()
    let rows = rowsAfterStop(titled: "\(title) (recovered)")
    check(rows.count == 1, "one (recovered) recording", rows.joined(separator: " | "))
    let length = rows.first.flatMap(lengthSeconds) ?? -1
    check(abs(Double(length) - piece) <= 5, "the finished piece is kept", "row \(length) s, piece \(Int(piece)) s")
  }

  // MARK: - Steps: answers

  private func longAnswerAway(lock shouldLock: Bool) throws {
    try openChatOnNewRecording()
    let points = answerPoints(checkName, count: 10)
    ai.answers = [.init(points: points, silence: Self.longAnswer.silence, writing: Self.longAnswer.writing)]
    try ask("What did Daniel and Megan agree on?")
    let sentAt = Date()
    sleep(3)
    let locked = shouldLock && checkLocked("phone locked")
    if !locked { try leaveHolo() }
    let leftAt = Date()
    let whole = Self.longAnswer.silence + Self.longAnswer.writing
    for after in [5.0, 30, 100] where after < whole {
      sleepUntil(leftAt.addingTimeInterval(after))
      shot("away_\(Int(after))s")
      dumpSpringboard("away_\(Int(after))s")
      // A locked phone's screen may be off, so there it is only logged.
      if after == 5, locked { mark("iOS's progress while locked: \(iosProgress())") }
      if after == 5, !locked { checkIosProgress("long answer") }
    }
    let done = waitUntil("answer sent", timeout: whole + 30, every: 1) { self.ai.request("answer")?.finishedAt != nil || self.ai.request("answer")?.cutAt != nil }
    check(done, "server sent the answer to its end or saw it cut")
    sleep(3)
    checkKeptRunning(since: leftAt)
    if locked {
      check(PhoneLock.isLocked, "phone stayed locked all along")
      unlock()
    }
    returnToHolo()
    mark("back after \(Int(Date().timeIntervalSince(sentAt))) s")
    checkWholeAnswer(points)
    checkNotCut("answer")
    checkOnlyTheMockWasAsked()
  }

  // MARK: - Steps: what the server saw

  /// holo said it was alive every 3 s: a longer gap means iOS had
  /// suspended it, and the text only arrived once it was opened again.
  private func checkKeptRunning(since start: Date) {
    let gap = ai.longestSilence(from: start, to: Date())
    let found = String(format: "longest time without a sign of life: %.0f s", gap)
    if Self.hasContinuedTasks {
      check(gap < 12, "holo kept running while away", found)
    } else {
      mark("NOT PROVEN holo kept running while away: a simulator doesn't suspend it; \(found)")
    }
  }

  // MARK: - Steps: set-up

  /// Every test here is about holo off screen.
  override func launchHome() throws {
    if PhoneLock.isLocked { unlock() }
    try launchFromIcon()
  }

  // MARK: - Steps: recording

  private func pieceSeconds() throws -> Double {
    _ = waitUntil("piece length", timeout: 20, every: 1) { self.ai.pieceMinutes != nil }
    guard let minutes = ai.pieceMinutes else {
      check(false, "piece length known", "no hello from holo: built without MOCK_AI=1?")
      throw XCTSkip("no piece length")
    }
    mark("pieces of \(minutes) min")
    return minutes * 60
  }

  /// Waits on the clock, with a sign of life in the log each minute.
  private func waitUntilRecorded(_ seconds: Double, since start: Date) {
    let end = start.addingTimeInterval(seconds)
    while Date() < end {
      sleepUntil(min(end, Date().addingTimeInterval(60)))
      mark("recorded about \(Int(Date().timeIntervalSince(start))) s")
    }
  }

  // MARK: - Steps: iOS around holo

  /// Takes holo off the screen and makes sure of it: some rented iPhones
  /// ignore the Home button, and then nothing here would be in the background.
  private func leaveHolo() throws {
    let ways: [(String, () -> Void)] = [
      ("Home button", { XCUIDevice.shared.press(.home) }),
      ("swipe up", {
        let from = self.springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.998))
        from.press(forDuration: 0.05, thenDragTo: self.springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)))
      }),
      ("Home Screen brought to the front", { self.springboard.activate() }),
      ("Settings opened", { XCUIApplication(bundleIdentifier: "com.apple.Preferences").activate() }),
    ]
    for (way, go) in ways {
      go()
      if waitUntil("holo off screen (\(way))", timeout: 4, every: 1, { self.app.state != .runningForeground }) {
        mark("left holo: \(way)")
        return
      }
    }
    check(false, "holo is off screen", "it stayed in front whatever was tried")
    throw XCTSkip("holo can't be left on this phone: nothing in the background to test")
  }

  /// Locks the phone; one whose side button does nothing is said, not failed.
  @discardableResult
  private func checkLocked(_ what: String) -> Bool {
    if lock() { return check(true, what) }
    mark("NOT TESTED \(what): the side button does nothing on this phone")
    return false
  }

  private func returnToHolo() {
    if PhoneLock.isLocked { unlock() } // the phone may lock itself while a test waits
    app.activate()
    check(app.wait(for: .runningForeground, timeout: 15), "holo opens again")
    sleep(2)
  }

  /// What iOS shows about holo's work, outside holo itself.
  private func iosProgress() -> [String] {
    guard let snap = try? springboard.snapshot() else { return [] }
    var found: [String] = []
    func walk(_ s: XCUIElementSnapshot) {
      let words = "\(s.label) \(s.value as? String ?? "")"
      if Self.noticeWords.contains(where: words.contains) { found.append("\(s.elementType.rawValue)|\(s.identifier)|\(words)") }
      s.children.forEach(walk)
    }
    walk(snap)
    return found
  }

  /// iOS's progress for the running work. A simulator never shows it.
  private func checkIosProgress(_ what: String) {
    guard Self.hasContinuedTasks else {
      mark("NOT TESTED iOS's progress (\(what)): a simulator has no continued tasks")
      return
    }
    var seen: [String] = []
    _ = waitUntil("iOS progress", timeout: 10, every: 1) { seen = self.iosProgress(); return !seen.isEmpty }
    if seen.isEmpty, !PhoneLock.isLocked {
      // The compact Dynamic Island may say little: look at it opened.
      openIsland()
      seen = iosProgress()
      shot("island_open")
      dumpSpringboard("island_open")
      XCUIDevice.shared.press(.home)
    }
    check(!seen.isEmpty, "iOS shows its progress (\(what))", seen.isEmpty ? "none of holo's words outside holo: see the screenshots and trees" : seen.prefix(3).joined(separator: " ; "))
  }

  private func openIsland() {
    springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.035)).press(forDuration: 1.5)
    sleep(2)
  }

  /// Looks for iOS's stop control where it can be, and taps it.
  private func tapSystemStop() -> Bool {
    let places: [(String, () -> Void)] = [
      ("home_screen", {}),
      ("island_open", { self.openIsland() }),
      ("notification_center", {
        XCUIDevice.shared.press(.home)
        let top = self.springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.0))
        top.press(forDuration: 0.1, thenDragTo: self.springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.8)))
        sleep(2)
      }),
      ("lock_screen", {
        XCUIDevice.shared.press(.home)
        _ = self.lock()
        PhoneLock.pressButton() // wakes the screen
        sleep(2)
      }),
    ]
    for (place, open) in places {
      open()
      shot("stop_\(place)")
      dumpSpringboard("stop_\(place)")
      if tapStopControl(place) { return true }
      // Some progress shows its stop button only once it is opened.
      let card = springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", Self.noticeWords[0])).firstMatch
      if card.exists {
        card.press(forDuration: 1.2)
        sleep(2)
        shot("stop_\(place)_pressed")
        dumpSpringboard("stop_\(place)_pressed")
        if tapStopControl("\(place) pressed") { return true }
      }
    }
    return false
  }

  private func tapStopControl(_ place: String) -> Bool {
    let wanted = NSPredicate(format: "label IN[c] %@ OR label BEGINSWITH[c] 'Stop' OR identifier CONTAINS[c] 'stop' OR identifier CONTAINS[c] 'cancel' OR identifier CONTAINS[c] 'xmark'",
                             ["Stop", "Cancel", "End", "End Task", "Cancel Task", "Close"])
    let control = springboard.buttons.matching(wanted).firstMatch
    guard control.exists, control.isHittable else {
      mark("stop control not found: \(place)")
      return false
    }
    mark("stop control in \(place): \(control.identifier)|\(control.label)")
    control.tap()
    sleep(1)
    shot("stop_tapped")
    // iOS may ask once more.
    let confirm = springboard.alerts.buttons.matching(wanted).firstMatch
    if confirm.exists {
      mark("confirmed: \(confirm.label)")
      confirm.tap()
    }
    return true
  }

  private func dumpSpringboard(_ name: String) {
    let tree = springboard.debugDescription
    let attachment = XCTAttachment(string: tree)
    attachment.name = "\(checkName)_springboard_\(name)"
    attachment.lifetime = .keepAlways
    add(attachment)
    // Device Farm may keep only the log: the labels go there too.
    let labels = snapshotLabels(springboard) { !$0.label.isEmpty && $0.elementType != .icon }
    mark("springboard \(name): \(labels.prefix(40).joined(separator: " ; "))")
  }

  private func lock() -> Bool {
    PhoneLock.pressButton()
    return waitUntil("locked", timeout: 5, every: 1) { PhoneLock.isLocked }
  }

  private func unlock() {
    for attempt in 0..<6 where PhoneLock.isLocked {
      // Either one wakes the screen; which one works differs by iPhone.
      if attempt % 2 == 0 { XCUIDevice.shared.press(.home) } else { PhoneLock.pressButton() }
      sleep(1)
      let from = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.995))
      from.press(forDuration: 0.05, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)))
      sleep(2)
    }
    check(!PhoneLock.isLocked, "phone unlocked")
  }
}

/// The side button and the lock state. XCUITest has no public call for
/// either; test code never ships.
private enum PhoneLock {
  static func pressButton() {
    let press = NSSelectorFromString("pressLockButton")
    guard XCUIDevice.shared.responds(to: press) else {
      XCTFail("XCUIDevice has no pressLockButton on this iOS: the phone can't be locked")
      return
    }
    XCUIDevice.shared.perform(press)
    sleep(1)
  }

  static var isLocked: Bool {
    var token: Int32 = 0
    guard notify_register_check("com.apple.springboard.lockstate", &token) == NOTIFY_STATUS_OK else { return false }
    defer { notify_cancel(token) }
    var state: UInt64 = 0
    notify_get_state(token, &state)
    return state != 0
  }
}
