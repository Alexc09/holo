import XCTest

/// Labels of the elements under [root] that [keep] accepts, read from one
/// snapshot of the tree. Mapping `allElementsBoundByIndex` to labels looks up
/// each element again by its index, which fails ("No matches found for
/// Element at index 5") when the list changes in between, as it often does
/// on a slower real iPhone.
func snapshotLabels(_ root: XCUIElement, where keep: (XCUIElementSnapshot) -> Bool) -> [String] {
  for _ in 0..<3 {
    guard let snap = try? root.snapshot() else { usleep(300_000); continue }
    var out: [String] = []
    func walk(_ s: XCUIElementSnapshot) {
      if keep(s) { out.append(s.label) }
      s.children.forEach(walk)
    }
    walk(snap)
    return out
  }
  return []
}

/// Shared steps for holo's flow tests (HoloFlowsUITests). Every check logs
/// `HOLO_T <check> <event> t=<unix seconds> +<seconds>` lines, and every
/// assertion made through [check] also logs `HOLO_T <check> PASS|FAIL <what>: <reason>`,
/// so a Device Farm log alone says what passed. A failed check is recorded but
/// does not stop the rest of its method (continueAfterFailure is on); a step
/// that can't go on (a screen that never opened) ends only that method.
class HoloUITestCase: XCTestCase {
  let app = XCUIApplication()
  let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
  /// The system file picker runs in its own process.
  let picker = XCUIApplication(bundleIdentifier: "com.apple.DocumentManagerUICore.Service")
  var checkName = ""
  var checkStart = Date()
  private var shotCount = 0

  override func setUp() {
    super.setUp()
    continueAfterFailure = true
  }

  // MARK: - Logging

  func begin(_ check: String) {
    checkName = check
    checkStart = Date()
    shotCount = 0
    mark("begin")
  }

  func mark(_ event: String) {
    let now = Date()
    let line = String(format: "HOLO_T %@ %@ t=%.1f +%.1f", checkName, event, now.timeIntervalSince1970, now.timeIntervalSince(checkStart))
    print(line)
    NSLog("%@", line)
  }

  /// Records PASS or FAIL for one concrete check, with the reason.
  @discardableResult
  func check(_ ok: Bool, _ what: String, _ reason: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) -> Bool {
    let why = reason()
    mark("\(ok ? "PASS" : "FAIL") \(what)\(why.isEmpty ? "" : ": \(why)")")
    if !ok {
      shot("FAIL_\(what.replacingOccurrences(of: " ", with: "_").prefix(40))")
      XCTFail("\(what): \(why)", file: file, line: line)
    }
    return ok
  }

  func shot(_ name: String) {
    shotCount += 1
    let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    attachment.name = String(format: "%@_%02d_%@", checkName, shotCount, name)
    attachment.lifetime = .keepAlways
    add(attachment)
    mark("screenshot \(attachment.name ?? name)")
  }

  // MARK: - Queries

  func any(_ predicate: String, _ args: CVarArg...) -> XCUIElement {
    app.descendants(matching: .any).matching(NSPredicate(format: predicate, argumentArray: args)).firstMatch
  }

  func button(_ label: String) -> XCUIElement { app.buttons[label].firstMatch }

  func buttonStarting(_ prefix: String) -> XCUIElement {
    app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
  }

  /// Any element whose label contains [text].
  func text(_ text: String) -> XCUIElement { any("label CONTAINS %@", text) }

  func shows(_ text: String, timeout: TimeInterval = 5) -> Bool {
    self.text(text).waitForExistence(timeout: timeout)
  }

  func recordingRow(_ title: String) -> XCUIElement {
    app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(title), ")).firstMatch
  }

  func recordingRows() -> XCUIElementQuery {
    app.buttons.matching(NSPredicate(format: "label MATCHES %@", ".*, (Today|Yesterday|[A-Z][a-z]{2} [0-9]{1,2}).*"))
  }

  // MARK: - Actions

  /// Taps when the element appears; returns false (logged) when it doesn't.
  @discardableResult
  func tapIf(_ element: XCUIElement, timeout: TimeInterval = 10, _ what: String = "") -> Bool {
    guard element.waitForExistence(timeout: timeout) else {
      mark("not found: \(what.isEmpty ? element.description : what)")
      return false
    }
    if !element.isHittable { scrollTo(element) }
    element.tap()
    return true
  }

  /// Taps or fails the method (for steps the rest of the method needs).
  func tapOrStop(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 15) throws {
    if !tapIf(element, timeout: timeout, what) {
      check(false, what, "not found on screen")
      throw XCTSkip("Can't go on: \(what) not found")
    }
  }

  func scrollTo(_ element: XCUIElement, orAny others: [XCUIElement] = []) {
    let found = { (element.exists && element.isHittable) || others.contains(where: { $0.exists }) }
    for _ in 0..<6 where !found() { app.swipeUp(); usleep(600_000) }
    for _ in 0..<10 where !found() { app.swipeDown(); usleep(600_000) }
    waitUntilSettled(element)
  }

  /// Flutter ignores a tap while a list is still sliding after a swipe, so
  /// wait until [element]'s frame stops moving (two equal reads 0.3 s apart,
  /// at most about 3 s).
  func waitUntilSettled(_ element: XCUIElement) {
    guard element.exists else { return }
    var last = element.frame
    for _ in 0..<10 {
      usleep(300_000)
      guard element.exists else { return }
      let now = element.frame
      if now == last { return }
      last = now
    }
  }

  func goBack() {
    let back = app.buttons["Back"].firstMatch
    if back.exists && back.isHittable { back.tap() } else {
      // Sheets and dialogs: swipe down from the top / tap outside.
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06)).tap()
    }
    sleep(1)
  }

  func waitUntil(_ what: String, timeout: TimeInterval, every: UInt32 = 2, _ done: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while !done() {
      if Date() > end { mark("timeout \(what) after \(Int(timeout)) s"); return false }
      sleep(every)
    }
    return true
  }

  func firstExisting(_ elements: [XCUIElement], timeout: TimeInterval) -> XCUIElement? {
    let end = Date().addingTimeInterval(timeout)
    repeat {
      if let e = elements.first(where: { $0.exists }) { return e }
      usleep(500_000)
    } while Date() < end
    return nil
  }

  func allowSystemAlerts() {
    let allow = springboard.buttons.matching(NSPredicate(format: "identifier ENDSWITH '-allow-button' OR label == 'Allow' OR label == 'Allow While Using App'")).firstMatch
    for _ in 0..<3 {
      guard allow.waitForExistence(timeout: 3) else { return }
      mark("system alert: \(allow.label)")
      allow.tap()
    }
  }

  // MARK: - Common steps

  /// Launches holo and gets to Home: through onboarding on a fresh install
  /// (In the cloud, Agree & continue, Skip the key; never types a key), or back
  /// from any page.
  func launchHome() throws {
    app.launch()
    try openHome()
  }

  func openHome() throws {
    let record = app.buttons["Record"]
    let start = app.buttons["Get started"]
    for _ in 0..<30 where !record.exists && !start.exists { sleep(1) }
    if start.exists {
      mark("onboarding")
      start.tap()
      tapIf(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'In the cloud'")).firstMatch)
      tapIf(app.buttons["Continue"])
      tapIf(app.buttons["Agree & continue"])
      tapIf(app.buttons["Skip"])
    }
    for _ in 0..<6 where !(record.exists && record.isHittable) {
      dismissKeyboardTip()
      let back = app.buttons["Back"].firstMatch
      if back.exists && back.isHittable { back.tap() } else {
        for l in ["Cancel", "Close search", "Close menu", "Close"] {
          let b = app.buttons[l].firstMatch
          if b.exists && b.isHittable { b.tap(); break }
        }
      }
      sleep(1)
    }
    guard record.waitForExistence(timeout: 30) else {
      check(false, "Home opens", "Record button never shown")
      throw XCTSkip("Home didn't open")
    }
  }

  /// iOS's one-time "Typing Predictions" sheet over the keyboard.
  func dismissKeyboardTip() {
    if app.staticTexts["Typing Predictions"].exists || app.otherElements["Typing Predictions"].exists {
      let c = app.buttons["Continue"].firstMatch
      if c.exists { c.tap(); mark("closed iOS Typing Predictions tip"); sleep(1) }
    }
  }

  func openSettings() throws {
    try tapOrStop(app.buttons["Settings"], "Settings button on Home")
    sleep(1)
  }

  func openSettingsPage(_ prefix: String) throws {
    try openSettings()
    let row = buttonStarting(prefix)
    scrollTo(row)
    try tapOrStop(row, "Settings › \(prefix)")
    sleep(1)
  }

  /// True when every phone model shows Delete in Local inference (downloaded
  /// by the device-farm test 3 earlier in the same run).
  func phoneModelsReady() throws -> Bool {
    try openSettingsPage("Local inference")
    let names = ["Silero VAD", "X-ASR", "Qwen3.5 0.8B (fine-tuned)"]
    var missing: [String] = []
    for n in names {
      let del = app.buttons["Delete \(n)"]
      scrollTo(del)
      if !del.exists { missing.append(n) }
    }
    try openHome()
    if !missing.isEmpty { mark("phone models missing: \(missing.joined(separator: ", "))") }
    return missing.isEmpty
  }

  /// Opens a recording made from the test clip, importing it when needed.
  func openClip(ext: String = "wav") throws {
    let row = recordingRow("holo df clip \(ext)")
    if !row.waitForExistence(timeout: 3) {
      try importClip(ext: ext)
      guard row.waitForExistence(timeout: 60) else {
        check(false, "clip imported", "holo df clip \(ext) not on Home")
        throw XCTSkip("no clip")
      }
    }
    row.tap()
    sleep(1)
  }

  /// Copies the clip into the runner's Documents (shared in Files) and picks
  /// it through holo's Import audio.
  func importClip(ext: String, as shown: String? = nil) throws {
    let name = shown ?? "holo_df_clip_\(ext)"
    let src = try XCTUnwrap(Bundle(for: HoloUITestCase.self).url(forResource: "holo_df_clip", withExtension: ext))
    let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    let dst = docs.appendingPathComponent("\(name).\(ext)")
    try? FileManager.default.removeItem(at: dst)
    try FileManager.default.copyItem(at: src, to: dst)
    let direct = app.buttons["Import audio"]
    if direct.waitForExistence(timeout: 3) {
      direct.tap()
    } else {
      try tapOrStop(app.buttons["More list options"], "More list options")
      try tapOrStop(any("label BEGINSWITH %@", "Import audio"), "Import audio")
    }
    let search = try XCTUnwrap(firstExisting([app.searchFields["Search"], picker.searchFields["Search"]], timeout: 20), "The file picker didn't open")
    search.tap()
    search.typeText(name)
    let named = NSPredicate(format: "label BEGINSWITH %@", "\(name), ")
    let cell = try XCTUnwrap(firstExisting([app.cells.matching(named).firstMatch, picker.cells.matching(named).firstMatch], timeout: 20), "The picker didn't find \(name)")
    cell.tap()
    firstExisting([app.buttons["Open"], picker.buttons["Open"]], timeout: 5)?.tap()
  }

  /// Writes the current accessibility tree to the test log (and, on a
  /// simulator, to $HOLO_DUMP_DIR when set) for finding labels.
  func dumpTree(_ name: String) {
    let tree = app.debugDescription
    let a = XCTAttachment(string: tree)
    a.name = "tree_\(name)"
    a.lifetime = .keepAlways
    add(a)
    if let dir = ProcessInfo.processInfo.environment["HOLO_DUMP_DIR"] {
      try? tree.write(toFile: "\(dir)/\(name).txt", atomically: true, encoding: .utf8)
    }
  }
}
