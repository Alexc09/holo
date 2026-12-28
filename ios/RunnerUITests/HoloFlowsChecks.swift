import AVFoundation
import XCTest

/// Keyless flow checks F01–F13. Each method starts from Home, makes its own throwaway
/// recording or clip copy where it renames, moves or deletes, logs
/// `HOLO_T <check> PASS|FAIL <what>: <reason>` per assertion and keeps going
/// after a FAIL. Where a phone model is needed they use X-ASR (speech) and
/// LFM2.5 1.2B (summaries); nothing here types an API key.
///
/// Runs after HoloDeviceFarmUITests (class names sort that way), so on Device
/// Farm the phone models are usually downloaded already.
final class HoloFlowsChecks: HoloUITestCase {
  /// Phone models these checks need (LFM2.5 writes the phone summaries;
  /// Qwen3.5's download is covered by HoloDeviceFarmUITests test 3).
  static let neededModels = ["Silero VAD", "X-ASR", "LFM2.5 1.2B"]
  static var modelsReady = false

  // MARK: - Logging

  /// A FAIL also writes the screen's accessibility tree (attachment, and
  /// $HOLO_DUMP_DIR on a simulator), so the label that changed can be found.
  @discardableResult
  override func check(_ ok: Bool, _ what: String, _ reason: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) -> Bool {
    if !ok { dumpTree("\(checkName)_\(what)".replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: "/", with: "-")) }
    return super.check(ok, what, reason(), file: file, line: line)
  }

  /// PASS when [text] shows within [timeout].
  @discardableResult
  func expect(_ text: String, _ what: String, timeout: TimeInterval = 8) -> Bool {
    let ok = shows(text, timeout: timeout)
    return check(ok, what, ok ? "" : "“\(text)” not on screen")
  }

  @discardableResult
  func expectEl(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 8) -> Bool {
    let ok = element.waitForExistence(timeout: timeout)
    return check(ok, what, ok ? "" : "not on screen")
  }

  /// Like the base tapIf, but first lets a menu or tray finish animating in
  /// (an item that exists but is still scaling in isn't hittable yet).
  @discardableResult
  override func tapIf(_ element: XCUIElement, timeout: TimeInterval = 10, _ what: String = "") -> Bool {
    if element.waitForExistence(timeout: timeout) {
      for _ in 0..<6 where !element.isHittable { usleep(500_000) }
      if !element.isHittable, tapInRowMenu(element) { return true }
    }
    return super.tapIf(element, timeout: 1, what)
  }

  /// Home's row menu ("Actions for “…”") reports its items' frames at about a
  /// third of their size from the screen's top-left corner, so XCUITest calls
  /// them not hittable. Scale the item's frame into the menu box and tap there.
  func tapInRowMenu(_ item: XCUIElement) -> Bool {
    let menu = starting("Actions for “")
    guard menu.exists else { return false }
    let box = menu.frame, f = item.frame
    guard f.width > 0, f.maxX <= box.width, f.maxY <= box.height else { return false }
    let scale = box.width / f.width
    let point = CGVector(dx: box.minX + f.midX * scale, dy: box.minY + f.midY * scale)
    mark("row menu item \(item.label): frame \(f) in menu \(box), tapping \(point)")
    app.coordinate(withNormalizedOffset: .zero).withOffset(point).tap()
    return true
  }

  /// A step that can't run here (not a failure of the app).
  func blocked(_ what: String, _ reason: String) {
    mark("BLOCKED \(what): \(reason)")
  }

  // MARK: - Queries

  func label(_ l: String) -> XCUIElement { any("label == %@", l) }
  func starting(_ prefix: String) -> XCUIElement { any("label BEGINSWITH %@", prefix) }
  func toast(_ text: String) -> XCUIElement { any("label CONTAINS %@", text) }

  func rowLabels() -> [String] {
    let row = NSPredicate(format: "SELF MATCHES %@", ".*, (Today|Yesterday|[A-Z][a-z]{2} [0-9]{1,2}).*")
    return snapshotLabels(app) { $0.elementType == .button && row.evaluate(with: $0.label) }
  }

  /// A row that [before] didn't have. Two recordings made in the same minute
  /// can read exactly alike (title, time and length), so labels are counted.
  func newRowLabel(since before: [String]) -> String? {
    var left = before
    for l in rowLabels() {
      if let i = left.firstIndex(of: l) { left.remove(at: i) } else { return l }
    }
    return nil
  }

  /// Title of a Home row ("Recording Dec 2, 11:09 PM, Today, 11:09 PM · 0:08, …").
  func titleOf(_ rowLabel: String) -> String {
    for sep in [", Today, ", ", Yesterday, "] {
      if let r = rowLabel.range(of: sep) { return String(rowLabel[..<r.lowerBound]) }
    }
    return rowLabel.components(separatedBy: ", ").first ?? rowLabel
  }

  /// The speaker chips over the transcript ("Speaker A. Tap to rename"), not
  /// the transcript lines (which ones are on screen depends on the scroll).
  func speakerNames() -> Set<String> {
    Set(speakerLabels().filter { $0.hasSuffix(". Tap to rename") })
  }

  /// Labels of [speakerButtons], from one snapshot (see snapshotLabels).
  func speakerLabels() -> [String] {
    let speaker = NSPredicate(format: "SELF MATCHES %@", "^Speaker [A-Z]\\b.*")
    return snapshotLabels(app) { $0.elementType == .button && speaker.evaluate(with: $0.label) }
  }

  func speakerButtons() -> XCUIElementQuery {
    app.buttons.matching(NSPredicate(format: "label MATCHES %@", "^Speaker [A-Z]\\b.*"))
  }

  // MARK: - Typing

  /// Puts the cursor at the field's end, deletes what's there and types [text].
  func replaceText(_ field: XCUIElement, _ text: String) {
    if !(field.value(forKey: "hasKeyboardFocus") as? Bool ?? false) {
      field.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5)).tap()
      usleep(500_000)
    }
    dismissKeyboardTip()
    let current = (field.value as? String) ?? ""
    field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 2) + text)
  }

  /// Types into a field that opens with its text selected (holo's rename trays).
  func typeIntoFocused(_ field: XCUIElement, _ text: String) {
    dismissKeyboardTip()
    if field.value(forKey: "hasKeyboardFocus") as? Bool ?? false {
      field.typeText(text)
    } else {
      replaceText(field, text)
    }
  }

  // MARK: - Throwaway recordings

  /// Record 3 s, Stop, then rename the new row to [title] (long-press ›
  /// Rename). Returns the row.
  @discardableResult
  func makeRecording(_ title: String, seconds: UInt32 = 3) throws -> XCUIElement {
    try openHome()
    deleteRows(titled: title)
    let before = rowLabels()
    try tapOrStop(button("Record"), "Record")
    allowSystemAlerts()
    let stop = button("Stop and save recording")
    guard stop.waitForExistence(timeout: 15) else {
      check(false, "recorder opens", "no Stop and save recording")
      throw XCTSkip("recorder didn't open")
    }
    sleep(seconds)
    stop.tap()
    var newLabel = ""
    let found = waitUntil("new row", timeout: 60, every: 1) {
      if let l = self.newRowLabel(since: before) { newLabel = l; return true }
      return false
    }
    guard found else {
      check(false, "throwaway recording saved", "no new row on Home")
      throw XCTSkip("no new row")
    }
    let row = recordingRow(titleOf(newLabel))
    renameRow(row, to: title, how: .menu)
    let renamed = recordingRow(title)
    guard renamed.waitForExistence(timeout: 10) else {
      check(false, "throwaway recording renamed", "no row \(title)")
      throw XCTSkip("rename failed")
    }
    mark("made recording \(title)")
    return renamed
  }

  enum RenameWay { case menu, swipe }

  func renameRow(_ row: XCUIElement, to title: String, how: RenameWay) {
    if how == .menu {
      row.press(forDuration: 1.0)
      tapIf(button("Rename"), timeout: 5, "Rename in the row menu")
    } else {
      row.swipeRight(velocity: .fast)
    }
    let field = app.textFields.firstMatch
    guard field.waitForExistence(timeout: 5) else { mark("no title field"); return }
    typeIntoFocused(field, title)
    tapIf(button("Save"), timeout: 5, "Save")
    sleep(1)
  }

  /// Swipes every row titled [title] away (left), so a rerun starts clean.
  func deleteRows(titled title: String) {
    for _ in 0..<4 {
      let row = recordingRow(title)
      guard row.exists else { return }
      bringIntoView(row)
      row.swipeLeft(velocity: .fast)
      sleep(2)
      mark("cleaned up \(title)")
    }
  }

  /// Scrolls until [row] is fully on screen above the Record bar. A row
  /// below the fold still exists, 1 pt tall at the screen's bottom edge,
  /// and a swipe there misses it.
  func bringIntoView(_ row: XCUIElement) {
    let limit = app.frame.height - 130
    let visible = { row.exists && row.frame.height >= 40 && row.frame.minY > 120 && row.frame.maxY < limit }
    for _ in 0..<8 where !visible() { app.swipeUp(velocity: .slow); usleep(500_000) }
    for _ in 0..<10 where !visible() { app.swipeDown(velocity: .slow); usleep(500_000) }
    waitUntilSettled(row)
  }

  // MARK: - Phone models and AI place

  /// Where AI runs (Settings › Models & defaults): "In the cloud", "On this phone" or "Both".
  func setWhereAIRuns(_ mode: String) throws {
    try openSettingsPage("Models & defaults")
    let field = buttonStarting("Where AI runs: ")
    guard field.waitForExistence(timeout: 8) else {
      check(false, "Where AI runs menu", "not on Models & defaults")
      try openHome(); return
    }
    let fieldLabel = field.label
    if fieldLabel.hasSuffix(": \(mode)") { mark("Where AI runs already \(mode)"); try openHome(); return }
    field.tap()
    // The open menu hides the field from the tree, so match by the label read
    // before the tap. Items read "<choice>, <sub line>".
    let items = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label != %@", mode, fieldLabel))
    let item = items.firstMatch
    if item.waitForExistence(timeout: 5) { tapIf(item, timeout: 1, "\(mode) in Where AI runs") } else { mark("no \(mode) item"); dumpTree("\(checkName)_where_ai_runs_menu") }
    sleep(1)
    // Switching to On this phone may ask first.
    for l in ["Switch", "Continue", "Use this phone only", "OK"] where button(l).exists { button(l).tap(); sleep(1) }
    // A slower phone may still be closing the menu: wait before reading.
    let after = buttonStarting("Where AI runs: ")
    mark("Where AI runs: \(after.waitForExistence(timeout: 8) ? after.label : "(field not shown)")")
    try openHome()
  }

  /// Silero VAD, X-ASR and LFM2.5 downloaded (Use Both when phone AI is off).
  /// Returns false (logged) when they can't be had.
  func ensureLocalModels() throws -> Bool {
    if Self.modelsReady { return true }
    try openSettingsPage("Local inference")
    if button("Use Both").waitForExistence(timeout: 3) { button("Use Both").tap(); mark("phone AI on (Use Both)"); sleep(1) }
    for name in Self.neededModels {
      let download = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Download \(name),")).firstMatch
      let delete = app.buttons["Delete \(name)"]
      scrollTo(download, orAny: [delete])
      if download.exists && !delete.exists { download.tap(); mark("download \(name)"); sleep(1) }
    }
    let ok = waitUntil("phone models", timeout: 1500, every: 10) {
      Self.neededModels.allSatisfy { name in
        let d = self.app.buttons["Delete \(name)"]
        if !d.exists { self.scrollTo(d) }
        return d.exists
      }
    }
    try openHome()
    Self.modelsReady = ok
    if !ok { mark("phone models not ready") }
    return ok
  }

  /// Settings › Models & defaults › Summaries model: LFM2.5 1.2B (needs Both).
  func pickPhoneSummaryModel() throws { try pickPhoneModel("Summaries model: ") }

  /// LFM2.5 1.2B in the menu [fieldPrefix] of Models & defaults (needs Both).
  func pickPhoneModel(_ fieldPrefix: String) throws {
    try openSettingsPage("Models & defaults")
    let field = buttonStarting(fieldPrefix)
    scrollTo(field)
    if field.label.contains("LFM2.5") { try openHome(); return }
    field.tap()
    let lfm = buttonStarting("LFM2.5")
    for _ in 0..<6 where !(lfm.exists && lfm.isHittable) { app.swipeUp(); usleep(600_000) }
    for _ in 0..<6 where !(lfm.exists && lfm.isHittable) { app.swipeDown(); usleep(600_000) }
    tapIf(lfm, timeout: 5, "LFM2.5 in the \(fieldPrefix)menu")
    sleep(1)
    if button("Switch to Both").exists { button("Switch to Both").tap(); sleep(1) }
    mark("\(fieldPrefix)\(buttonStarting(fieldPrefix).label)")
    try openHome()
  }

  // MARK: - Clip copies

  /// Imports the WAV clip as "holo_<name>" (row "holo <name with spaces>")
  /// unless it's on Home, opens it, and transcribes it on the phone (X-ASR)
  /// when [transcribe]. Returns the row title.
  @discardableResult
  func openClipCopy(_ name: String, transcribe: Bool) throws -> String {
    let file = "holo_\(name)"
    let title = file.replacingOccurrences(of: "_", with: " ")
    try openHome()
    let row = recordingRow(title)
    if !row.waitForExistence(timeout: 3) {
      try importClip(ext: "wav", as: file)
      guard row.waitForExistence(timeout: 60) else {
        check(false, "clip imported", "\(title) not on Home")
        throw XCTSkip("no clip")
      }
      mark("imported \(title)")
    }
    // A tap while the list still slides is lost on a slower phone: tap
    // again until the recording page shows (the row leaves the tree).
    for _ in 0..<3 where row.exists {
      bringIntoView(row)
      row.tap()
      _ = waitUntil("recording page", timeout: 8, every: 1) { !row.exists }
    }
    sleep(1)
    if transcribe && !speakerButtons().firstMatch.waitForExistence(timeout: 4) {
      try transcribeOnPhone()
    }
    return title
  }

  /// Long-press Transcribe › X-ASR, wait for speakers.
  func transcribeOnPhone() throws {
    let t = button("Transcribe")
    try tapOrStopPress(t, "Transcribe button")
    try tapOrStop(buttonStarting("X-ASR, "), "X-ASR in the Transcribe menu")
    mark("transcribe start")
    let failed = starting("Transcription didn’t finish")
    let ok = waitUntil("transcript", timeout: 900, every: 2) { self.speakerButtons().firstMatch.exists || failed.exists }
    if !ok || failed.exists {
      check(false, "phone transcript", failed.exists ? failed.label : "no speakers after 900 s")
      throw XCTSkip("no transcript")
    }
    mark("transcribe end")
  }

  func tapOrStopPress(_ element: XCUIElement, _ what: String) throws {
    guard element.waitForExistence(timeout: 20) else {
      check(false, what, "not found on screen")
      throw XCTSkip("Can't go on: \(what) not found")
    }
    element.press(forDuration: 1.2)
  }

  /// Taps a button inside a tray (the Add tags tray). With large text and
  /// the keyboard up the button sits below the tray's fold: scroll inside
  /// the tray by dragging up from the text field. Never swipe down (that
  /// closes the tray), so not tapIf's scrollTo.
  func tapInTray(_ target: XCUIElement, _ what: String) throws {
    guard target.waitForExistence(timeout: 15) else {
      check(false, what, "not found on screen")
      throw XCTSkip("Can't go on: \(what) not found")
    }
    let field = app.textFields.firstMatch
    for _ in 0..<4 where !target.isHittable {
      let from = (field.exists ? field : target).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
      from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -150)), withVelocity: XCUIGestureVelocity(600), thenHoldForDuration: 0.2)
      usleep(500_000)
    }
    waitUntilSettled(target)
    target.tap()
  }

  /// Labels of the buttons matching [predicate] over the whole page: reads
  /// the screen, swipes up, and repeats until nothing new shows. A long
  /// list only builds the rows near the screen, and with large text fewer
  /// rows fit, so a count of what is on screen comes up short.
  func labelsOverPage(_ keep: @escaping (XCUIElementSnapshot) -> Bool, swipes: Int = 6) -> Set<String> {
    var all = Set<String>()
    for _ in 0...swipes {
      let now = Set(snapshotLabels(app, where: keep))
      if now.isSubset(of: all) && !all.isEmpty { break }
      all.formUnion(now)
      app.swipeUp(velocity: XCUIGestureVelocity(800)); usleep(700_000)
    }
    return all
  }

  // MARK: - F01 Home, sort, filter

  func testF01HomeSortFilter() throws {
    begin("F01_home")
    try launchHome()
    let a = try makeRecording("F01 beta")
    _ = a
    try makeRecording("F01 alpha")
    expectEl(any("label MATCHES %@", "^(Good (morning|afternoon|evening)|Up late)$"), "greeting")
    expectEl(any("label MATCHES %@", "^[0-9]+ recordings? this week.*"), "N recordings this week")
    check(recordingRows().count >= 2, "rows on Home", "\(recordingRows().count) rows")

    // Sort: Name A–Z.
    // A tap right after the rename tray closes can be lost: try twice.
    for _ in 0..<2 where !button("Name A–Z, 3 of 6").exists {
      try tapOrStop(buttonStarting("Sort: "), "Sort button")
      _ = button("Name A–Z, 3 of 6").waitForExistence(timeout: 3)
    }
    try tapOrStop(button("Name A–Z, 3 of 6"), "Name A–Z, 3 of 6")
    expectEl(button("Sort: Name A–Z"), "button reads Sort: Name A–Z")
    let titles = rowLabels().map(titleOf)
    check(titles == titles.sorted { $0.localizedCaseInsensitiveCompare($1) != .orderedDescending }, "rows in A–Z order", titles.prefix(5).joined(separator: " | "))
    try tapOrStop(buttonStarting("Sort: "), "Sort button again")
    try tapOrStop(buttonStarting("Newest first"), "Newest first")
    expectEl(button("Sort: Newest first"), "back to Newest first")

    // Tag one recording, then Filter by tag.
    let tag = "f01tag"
    try addTagOnHome(recordingRow("F01 alpha"), tag)
    let filter = button("Filter by tag")
    scrollTo(filter)
    if expectEl(filter, "Filter by tag shown") {
      let before = recordingRows().count
      filter.tap()
      try tapOrStop(buttonStarting("\(tag), "), "tag \(tag) in Filter by tag")
      tapIf(button("Done"), timeout: 5, "Done")
      sleep(1)
      let after = recordingRows().count
      check(after < before && recordingRow("F01 alpha").exists && !recordingRow("F01 beta").exists, "filter shrinks rows", "\(before) → \(after)")
      shot("F01_filtered")
      // Clear: from the filter tray (or a Clear chip on Home).
      let clearHome = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Clear'")).firstMatch
      if !clearHome.exists { tapIf(buttonStarting("Filter by tag"), timeout: 5) }
      tapIf(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Clear'")).firstMatch, timeout: 5, "Clear")
      tapIf(button("Done"), timeout: 3)
      sleep(1)
      check(recordingRows().count >= before, "Clear shows every row", "\(recordingRows().count) of \(before)")
    }
    try openHome()
    deleteRows(titled: "F01 alpha")
    deleteRows(titled: "F01 beta")
  }

  /// Long-press › Tags on Home, type a new tag, done.
  func addTagOnHome(_ row: XCUIElement, _ tag: String) throws {
    bringIntoView(row)
    row.press(forDuration: 1.0)
    try tapOrStop(button("Tags"), "Tags in the row menu")
    sleep(1)
    dumpTree("F01_row_tags")
    // Tray "Tag 1 recording": New tag field "Tag name", Add this tag, then Add 1 tag.
    let field = app.textFields["Tag name"]
    if field.waitForExistence(timeout: 5) {
      typeIntoFocused(field, tag)
      tapIf(button("Add this tag"), timeout: 5, "Add this tag")
      sleep(1)
      // The new tag is picked; the confirm now reads "Add 1 tag".
      try tapInTray(button("Add 1 tag"), "Add 1 tag")
      sleep(1)
    } else {
      check(false, "tag field in Tags", "no Tag name field")
    }
    try openHome()
  }

  // MARK: - F02 Folders

  func testF02Folders() throws {
    begin("F02_folders")
    try launchHome()
    let folder = "Team Meetings"
    try deleteFolderIfThere(folder)
    try deleteFolderIfThere("Team Sync")
    let row = try makeRecording("F02 move me")

    // New folder.
    let newFolder = button("New folder")
    scrollTo(newFolder)
    try tapOrStop(newFolder, "New folder chip")
    expect("Folder name", "New folder tray")
    let field = app.textFields.firstMatch
    if field.waitForExistence(timeout: 5) { typeIntoFocused(field, folder) }
    try tapOrStop(button("Create"), "Create")
    expectEl(button("\(folder), 0 recordings"), "chip \(folder), 0 recordings")
    sleep(1)
    dumpTree("F02_after_create")
    if !row.exists { tapIf(button("All"), timeout: 3, "All chip") ; sleep(1) }

    // Move to folder.
    row.press(forDuration: 1.0)
    try tapOrStop(button("Move to folder"), "Move to folder in the row menu")
    sleep(1)
    dumpTree("F02_move_tray")
    // The tray's folder button comes after Home's chip of the same name.
    let inTray = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", folder)).allElementsBoundByIndex.last ?? buttonStarting(folder)
    try tapOrStop(inTray, "\(folder) in Move to folder")
    // From the Move tray the toast reads "Moved 1 recording to <folder>".
    expectEl(any("label BEGINSWITH 'Moved' AND label CONTAINS %@", "to \(folder)"), "toast Moved 1 recording to \(folder)")
    expectEl(button("\(folder), 1 recording"), "chip count 1")

    // Library › Edit folders: Rename, then Delete (move recordings to Default).
    try tapOrStop(button("Open library"), "Open library")
    try tapOrStop(button("Edit folders"), "Edit folders")
    sleep(1)
    dumpTree("F02_edit_folders")
    let renameBtn = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS[c] 'rename'", folder)).firstMatch
    if renameBtn.waitForExistence(timeout: 3) { renameBtn.tap() } else {
      // Rows open the folder sheet: tap (or hold) the folder row.
      let fr = buttonStarting(folder)
      if fr.exists { fr.tap() }
      tapIf(button("Rename folder"), timeout: 5, "Rename folder")
    }
    expect("Rename folder", "tray Rename folder")
    let rf = app.textFields.firstMatch
    if rf.waitForExistence(timeout: 5) { typeIntoFocused(rf, "Team Sync") }
    tapIf(button("Save"), timeout: 5, "Save") || tapIf(button("Rename"), timeout: 2, "Rename")
    expectEl(buttonStarting("Team Sync"), "folder renamed to Team Sync")

    let deleteBtn = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Team Sync' AND label CONTAINS[c] 'delete'")).firstMatch
    if deleteBtn.waitForExistence(timeout: 3) { deleteBtn.tap() } else {
      let fr = buttonStarting("Team Sync")
      if fr.exists { fr.tap() }
      tapIf(button("Delete folder"), timeout: 5, "Delete folder")
    }
    if expectEl(button("Move recordings to Default"), "Delete asks Move recordings to Default") {
      button("Move recordings to Default").tap()
    }
    sleep(1)
    check(!buttonStarting("Team Sync").exists, "folder gone from the library")
    try openHome()
    sleep(3)
    check(!buttonStarting("Team Sync, ").exists, "folder chip gone on Home")
    check(recordingRow("F02 move me").exists, "recording kept (in Default)")
    deleteRows(titled: "F02 move me")
  }

  func deleteFolderIfThere(_ folder: String) throws {
    try openHome()
    let chip = buttonStarting("\(folder), ")
    guard chip.exists else { return }
    chip.press(forDuration: 1.0)
    // Chip menu "<folder>, actions": "Rename folder", "Delete folder, N recordings".
    tapIf(buttonStarting("Delete folder"), timeout: 5, "Delete folder in the chip menu")
    sleep(1)
    tapIf(app.buttons.matching(NSPredicate(format: "label == 'Move recordings to Default' OR label == 'Delete folder'")).firstMatch, timeout: 5, "confirm Delete folder")
    sleep(6)
    mark("cleaned up folder \(folder)")
    try openHome()
  }

  // MARK: - F03 Search

  func testF03Search() throws {
    begin("F03_search")
    try launchHome()
    guard try ensureLocalModels() else { blocked("search a transcript", "phone models not downloaded"); return }
    let title = try openClipCopy("f03_search", transcribe: true)
    try openHome()
    try tapOrStop(button("Search recordings"), "Search recordings")
    let field = app.textFields["Search titles, tags and transcripts"]
    if expectEl(field, "search field Search titles, tags and transcripts") {
      dismissKeyboardTip()
      field.typeText("Sarah")
      sleep(2)
      let hit = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ OR label CONTAINS 'Sarah'", title)).firstMatch
      expectEl(hit, "Sarah finds the clip / transcript hit")
      shot("F03_results")
    }
    try tapOrStop(button("Close search"), "Close search")
    expectEl(button("Record"), "search closed, Home back")
    // Pull down also opens search.
    app.swipeDown(velocity: .slow)
    sleep(1)
    if app.textFields["Search titles, tags and transcripts"].waitForExistence(timeout: 3) {
      check(true, "pull down opens search")
      tapIf(button("Close search"), timeout: 3)
    } else { mark("pull down didn't open search (not asserted)") }
    try openHome()
    let row = recordingRow(title)
    if row.exists { row.tap(); sleep(1); deleteOpenRecording() }
  }

  // MARK: - F04 Row menu, swipe rename, swipe delete + Undo

  func testF04RowActions() throws {
    begin("F04_row")
    try launchHome()
    deleteRows(titled: "F04 renamed")
    let row = try makeRecording("F04 row")
    row.press(forDuration: 1.0)
    expectEl(starting("Actions for “F04 row”"), "Actions for “F04 row”")
    for item in ["Select", "Rename", "Move to folder", "Tags", "Share", "Delete"] {
      check(button(item).exists, "menu item \(item)")
    }
    check(closeMenu(timeout: 3), "the menu closes")
    sleep(1)

    // Swipe right → Rename recording.
    recordingRow("F04 row").swipeRight(velocity: .fast)
    expect("Rename recording", "swipe right opens Rename recording")
    expect("Title", "field Title")
    let field = app.textFields.firstMatch
    if field.waitForExistence(timeout: 5) { typeIntoFocused(field, "F04 renamed") }
    try tapOrStop(button("Save"), "Save")
    expectEl(toast("Renamed to “F04 renamed”"), "toast Renamed to “F04 renamed”")
    let renamed = recordingRow("F04 renamed")
    expectEl(renamed, "row shows the new title")

    // Swipe left → deleted, toast with Undo → row back.
    let before = recordingRows().count
    renamed.swipeLeft(velocity: .fast)
    let undoToast = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Deleted 1 recording'")).firstMatch
    if expectEl(undoToast, "toast Deleted 1 recording, Undo", timeout: 5) {
      check(undoToast.label.contains("Undo"), "toast has Undo", undoToast.label)
      check(!recordingRow("F04 renamed").exists, "row gone after swipe left")
      undoToast.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
      expectEl(recordingRow("F04 renamed"), "Undo puts the row back", timeout: 5)
      check(recordingRows().count == before, "row count back", "\(recordingRows().count) of \(before)")
    }
    sleep(5)
    deleteRows(titled: "F04 renamed")
  }

  // MARK: - F05 Recorder

  func testF05Recorder() throws {
    begin("F05_recorder")
    try launchHome()
    let before = rowLabels()
    try tapOrStop(button("Record"), "Record")
    allowSystemAlerts()
    expectEl(button("Stop and save recording"), "recorder opens", timeout: 15)
    sleep(2)
    try tapOrStop(button("Pause recording"), "Pause recording")
    expectEl(label("Paused"), "Paused")
    expectEl(button("Resume recording"), "Resume recording")
    button("Resume recording").tap()
    expectEl(label("Recording"), "Recording after Resume")
    expectEl(button("Pause recording"), "Pause recording back")
    sleep(1)
    try tapOrStop(button("Discard recording"), "Discard recording")
    expect("Discard this recording?", "asks Discard this recording?")
    let discard = app.buttons.matching(NSPredicate(format: "label == 'Discard'")).allElementsBoundByIndex.last
    if let discard { discard.tap() } else { check(false, "Discard button", "not found") }
    sleep(2)
    try openHome()
    check(rowLabels() == before, "no new row after Discard", "\(rowLabels().count) rows vs \(before.count)")

    // Record + Stop → a new row.
    try tapOrStop(button("Record"), "Record again")
    allowSystemAlerts()
    let stop = button("Stop and save recording")
    expectEl(stop, "recorder opens again", timeout: 15)
    sleep(3)
    stop.tap()
    var newLabel = ""
    let ok = waitUntil("new row", timeout: 60, every: 1) {
      if let l = self.newRowLabel(since: before) { newLabel = l; return true }
      return false
    }
    check(ok, "Stop and save adds a row", newLabel)
    // In the cloud with no key: "Add a key to transcribe"; with phone AI on
    // the row says "Not transcribed".
    check(newLabel.contains("Add a key to transcribe") || newLabel.contains("Not transcribed"), "new row's status line", newLabel)
    if ok { let r = recordingRow(titleOf(newLabel)); r.swipeLeft(velocity: .fast); sleep(2) }
  }

  // MARK: - F06 Recording page

  func testF06RecordingPage() throws {
    begin("F06_recording_page")
    try launchHome()
    let canTranscribe = try ensureLocalModels()
    try openClipCopy("f06_player", transcribe: canTranscribe)
    let pos = starting("Playback position")
    expectEl(pos, "Playback position")
    let start = position("start")
    try tapOrStop(button("Play"), "Play")
    expectEl(button("Pause"), "Pause shown while playing")
    sleep(3)
    let playing = position("playing")
    check(!playing.isEmpty && playing != start, "position moves while playing", "\(start) → \(playing)")
    // The page glides to the second line when it starts, at 0:07, and takes
    // the player with it: a tap at that moment misses Pause. Tap after it.
    _ = waitUntil("the second line plays", timeout: 20, every: 1) { self.seconds(self.position("before Pause")) >= 9 }
    waitUntilSettled(button("Pause"))
    tapIf(button("Pause"), timeout: 3, "Pause")
    expectEl(button("Play"), "Play back after Pause")
    let p0 = position("after Pause")
    showFullPlayer()
    try tapOrStop(button("Forward 10 seconds"), "Forward 10 seconds")
    sleep(1)
    let p1 = position("after Forward")
    check(seconds(p1) - seconds(p0) >= 9, "Forward 10 seconds moves the position", "\(p0) → \(p1)")
    showFullPlayer()
    try tapOrStop(button("Back 10 seconds"), "Back 10 seconds")
    sleep(1)
    let p2 = position("after Back")
    check(seconds(p1) - seconds(p2) >= 9, "Back 10 seconds moves the position", "\(p1) → \(p2)")

    // Speed.
    showFullPlayer()
    let speed = buttonStarting("Playback speed")
    // A tap steps to the next speed; press and hold opens the slider, which
    // stays open (5 s idle close) when the finger lifts without sliding.
    guard speed.waitForExistence(timeout: 5) else { check(false, "Playback speed 1×", "not on screen"); throw XCTSkip("no speed chip") }
    speed.press(forDuration: 1.0)
    // The slider is a vertical track (an "Other" labelled "Playback speed",
    // value "1×"), not a UISlider: drag up on it for a faster speed.
    let slider = label("Playback speed")
    if expectEl(slider, "speed slider", timeout: 3) {
      let mid = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
      mid.press(forDuration: 0.1, thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)))
      usleep(500_000)
    }
    shot("F06_speed")
    tapIf(button("Close speed slider"), timeout: 5, "Close speed slider") || tapIf(label("Close speed slider"), timeout: 1)
    sleep(1)
    let after = buttonStarting("Playback speed").label
    check(!after.hasPrefix("Playback speed 1×"), "speed label changes", after)

    // More (⋮).
    try tapOrStop(button("More"), "More")
    for item in ["Rename", "Move to folder", "Add tags", "Rename speakers", "Transcribe again", "Suggest tags"] {
      check(button(item).exists, "More item \(item)")
    }
    // "Regenerate summary" once there is a summary; this clip has none yet.
    check(button("Regenerate summary").exists || button("Generate summary").exists, "More item Generate / Regenerate summary")
    check(buttonStarting("Details and cost").exists, "More item Details and cost")
    try tapOrStop(button("Delete"), "Delete in More")
    expect("Delete this recording?", "asks Delete this recording?")
    // The dialog's buttons: Close, "Keep it", Delete.
    tapIf(button("Keep it"), timeout: 5, "Keep it")
    sleep(1)
    expectEl(starting("Playback position"), "Cancel keeps the recording")
    deleteOpenRecording()
  }

  /// The "Playback position" slider's value ("00:12 of 02:06"); "" (and a
  /// tree dump) when it isn't on screen.
  func position(_ when: String) -> String {
    showFullPlayer()
    let pos = starting("Playback position")
    if pos.waitForExistence(timeout: 3) { return pos.value as? String ?? "" }
    mark("no Playback position \(when)")
    dumpTree("F06_no_position_\(when.replacingOccurrences(of: " ", with: "_"))")
    return ""
  }

  /// While playing, the transcript follows along and the player shrinks to a
  /// bar ("0:07 / 2:07", "Show full player"); open it again for the slider
  /// and the 10-second buttons.
  func showFullPlayer() {
    guard !starting("Playback position").exists else { return }
    let full = button("Show full player")
    if full.exists { full.tap(); sleep(1) }
  }

  /// "01:23 of 02:06" → 83.
  func seconds(_ position: String) -> Int {
    let first = position.components(separatedBy: " ").first ?? ""
    let parts = first.split(separator: ":").compactMap { Int($0) }
    return parts.reduce(0) { $0 * 60 + $1 }
  }

  // MARK: - F07 Stop a phone transcription

  func testF07StopTranscription() throws {
    begin("F07_stop_transcription")
    try launchHome()
    guard try ensureLocalModels() else { blocked("stop phone transcription", "phone models not downloaded"); return }
    let title = try openClipCopy("f07_stop", transcribe: false)
    if speakerButtons().firstMatch.exists { deleteOpenRecording(); try openClipCopy("f07_stop", transcribe: false) }
    try tapOrStopPress(button("Transcribe"), "Transcribe")
    try tapOrStop(buttonStarting("X-ASR, "), "X-ASR in the Transcribe menu")
    let stop = button("Stop transcribing")
    if expectEl(stop, "Stop transcribing shown", timeout: 10) {
      stop.tap()
      expectEl(toast("Transcription stopped"), "toast Transcription stopped")
      expectEl(toast("The recording is kept."), "toast The recording is kept.")
    }
    try openHome()
    let row = recordingRow(title)
    check(row.waitForExistence(timeout: 5) && row.label.contains("Not transcribed"), "row still Not transcribed", row.label)

    // Transcribe fully, then Transcribe again and stop: the old transcript stays.
    row.tap()
    sleep(1)
    try transcribeOnPhone()
    let speakersBefore = speakerNames()
    try tapInMore("Transcribe again")
    // ⋮ › Transcribe again asks "Transcribe again?" (no model menu; the
    // picked model runs). Its confirm button is also "Transcribe again".
    expect("Transcribe again?", "asks Transcribe again?")
    sleep(1) // let the ⋮ menu finish fading, so the dialog's button is the match
    try tapOrStop(button("Transcribe again"), "Transcribe again in the dialog")
    // A 2-minute clip transcribes in a few seconds here: tap Stop at once.
    let stopAgain = button("Stop transcribing")
    if expectEl(stopAgain, "Stop transcribing on Transcribe again", timeout: 10) {
      if stopAgain.exists { stopAgain.tap() } else { check(false, "Stop tapped before the job finished", "Stop transcribing left the screen first") }
      expectEl(toast("Transcription stopped"), "toast Transcription stopped (again)")
      expectEl(toast("Your old transcript is kept."), "toast Your old transcript is kept.")
    }
    sleep(2)
    let speakersAfter = speakerNames()
    check(!speakersAfter.isEmpty && speakersAfter == speakersBefore, "speakers unchanged", "\(speakersBefore.sorted()) → \(speakersAfter.sorted())")
    deleteOpenRecording()
  }

  // MARK: - F08 Speakers

  func testF08Speakers() throws {
    begin("F08_speakers")
    try launchHome()
    guard try ensureLocalModels() else { blocked("speakers", "phone models not downloaded"); return }
    try openClipCopy("f08_speakers", transcribe: true)
    tapIf(button("Transcript, tab 2 of 3"), timeout: 5)
    sleep(1)
    let names = Set(speakerLabels().map { $0.components(separatedBy: ",").first ?? $0 })
    mark("speakers: \(names.sorted())")
    guard names.contains("Speaker A") && names.contains("Speaker B") else {
      check(false, "two speakers in the transcript", "\(names.sorted())")
      deleteOpenRecording(); return
    }

    // Rename Speaker B to Speaker A → Same person? → Merge → Undo.
    try tapInMore("Rename speakers")
    expect("Rename speakers", "tray Rename speakers")
    // Long-press a name: plays that voice.
    let rowA = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Speaker A'")).firstMatch
    if expectEl(rowA, "Speaker A in the tray") {
      rowA.press(forDuration: 1.0)
      sleep(1)
      dumpTree("F08_voice_preview")
      let playing = any("label CONTAINS[c] 'playing' OR identifier CONTAINS[c] 'playing'")
      check(playing.waitForExistence(timeout: 3) || rowA.isSelected, "long-press plays the voice", "no playing mark")
      rowA.tap() // a tap while it plays stops it
      sleep(1)
    }
    let rowB = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Speaker B'")).firstMatch
    try tapOrStop(rowB, "Speaker B in the tray")
    expect("Rename speaker", "step Rename speaker")
    let field = app.textFields.firstMatch
    if field.waitForExistence(timeout: 5) { typeIntoFocused(field, "Speaker A") }
    try tapOrStop(button("Save"), "Save (Rename speaker)")
    expect("Same person?", "asks Same person?")
    check(button("Keep separate").exists, "Keep separate offered")
    try tapOrStop(button("Merge"), "Merge")
    let mergedToast = toast("merged into")
    expectEl(mergedToast, "toast Speaker B merged into Speaker A")
    sleep(1)
    let afterMerge = Set(speakerLabels().map { $0.components(separatedBy: ",").first ?? $0 })
    check(!afterMerge.contains("Speaker B"), "one speaker after Merge", "\(afterMerge.sorted())")
    let undo = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Undo'")).firstMatch
    if undo.exists {
      if undo.label == "Undo" { undo.tap() } else { undo.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap() }
      sleep(2)
      expectEl(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Speaker B'")).firstMatch, "Undo brings Speaker B back")
    } else { check(false, "Undo on the merge toast", "no Undo") }

    // Jump to bottom / top on the Transcript tab.
    // A slower phone shows the button later, and may need one more swipe
    // before the list has moved far enough: swipe, wait, then check.
    for _ in 0..<3 { app.swipeUp(velocity: .fast) }
    let bottom = button("Jump to bottom")
    if !bottom.waitForExistence(timeout: 6) { app.swipeUp(velocity: .fast) }
    if expectEl(bottom, "Jump to bottom shown after a fast scroll", timeout: 10) {
      waitUntilSettled(bottom)
      bottom.tap(); sleep(3)
      // The button shows after 1.5 screens of scrolling in one run and hides
      // 1.6 s after the list stops, or near the top. A fast fling can carry
      // a short transcript all the way up (hidden again), and a pause
      // between swipes starts a new run. So drag a fixed distance (about
      // 0.6 of the screen) and hold at the end, which leaves no fling, and
      // look after each drag.
      let top = button("Jump to top")
      var seen = false
      for _ in 0..<4 where !seen {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: XCUIGestureVelocity(1500), thenHoldForDuration: 0.3)
        seen = top.waitForExistence(timeout: 0.7)
      }
      if check(seen, "Jump to top shown", seen ? "" : "not on screen after 4 held drags") { top.tap(); sleep(2) }
    }
    deleteOpenRecording()
  }

  // MARK: - F09 Phone summary + Cancel, tags

  func testF09SummaryCancelAndTags() throws {
    begin("F09_summary_tags")
    try launchHome()
    guard try ensureLocalModels() else { blocked("phone summary", "phone models not downloaded"); return }
    try pickPhoneSummaryModel()
    try openClipCopy("f09_summary", transcribe: true)
    tapIf(button("Summary, tab 1 of 3"), timeout: 5)
    sleep(1)
    let stop = button("Stop summarizing")
    if expectEl(button("Generate summary"), "Generate summary on the phone", timeout: 10) {
      // Stopped early and later on: nothing is written, and it can start again.
      for (name, seconds) in [("early", UInt32(1)), ("later", UInt32(8))] {
        startPhoneSummary("Generate summary")
        guard expectEl(stop, "Stop summarizing while it writes (\(name))", timeout: 20) else { break }
        sleep(seconds)
        guard stop.exists else {
          mark("NOT TESTED \(name) stop: the summary was written within \(seconds) s")
          break
        }
        shot("F09_summarizing_\(name)")
        stop.tap()
        expectEl(button("Generate summary"), "Generate summary back after the \(name) stop", timeout: 5)
        check(!text("Written on this phone").exists, "no summary after the \(name) stop")
      }

      // Written, then a rewrite stopped: the summary from before stays.
      if button("Generate summary").exists { startPhoneSummary("Generate summary") }
      // Read together with the date before it and the summary after it.
      let written = text("Written on this phone")
      if check(written.waitForExistence(timeout: 300), "summary written on the phone") {
        startPhoneSummary("Regenerate")
        if expectEl(stop, "Stop summarizing while it rewrites", timeout: 20) {
          sleep(2)
          if stop.exists { stop.tap() }
          check(written.waitForExistence(timeout: 5), "the summary from before is back after Stop")
          check(!stop.exists, "the rewrite has ended")
        }
      }
    }

    // Tags: Add tag, then Remove tag.
    let tag = "f09tag"
    let add = button("Add tag")
    scrollTo(add)
    if expectEl(add, "Add tag") {
      add.tap()
      let field = app.textFields.firstMatch
      if expectEl(field, "tag field") {
        // The Add tag tray: "Tag name" field; Enter puts the tag on the
        // list, then the primary button ("Add 1 tag") saves it.
        check(((field.placeholderValue ?? "") + field.label).contains("Tag name"), "tag field hint Tag name", "\(field.label) / \(field.placeholderValue ?? "")")
        typeIntoFocused(field, tag)
        field.typeText("\n")
        sleep(1)
        try tapInTray(button("Add 1 tag"), "Add 1 tag in the tray")
        sleep(1)
      }
      // A real iPhone keyboard capitalises the first letter ("F09tag");
      // the simulator's hardware keyboard doesn't. Match without case.
      let removeTag = NSPredicate(format: "label ==[c] %@", "Remove tag \(tag)")
      let remove = app.buttons.matching(removeTag).firstMatch
      if expectEl(remove, "tag shown (Remove tag \(tag))") {
        remove.tap()
        sleep(1)
        for l in ["Remove", "Remove tag"] where button(l).exists { button(l).tap(); break }
        check(!app.buttons.matching(removeTag).firstMatch.waitForExistence(timeout: 2), "tag gone after Remove")
      }
    }

    // Phone tags for every recording, stopped early and later on.
    try openHome()
    try pickPhoneModel("Tags and gists model: ")
    try openSettingsPage("Tags")
    let retagAll = button("Re-tag all recordings")
    for (name, seconds) in [("early", UInt32(1)), ("later", UInt32(6))] {
      scrollTo(retagAll)
      guard tapIf(retagAll, timeout: 5, "Re-tag all recordings") else { check(false, "Re-tag all recordings (\(name))"); break }
      // "Re-tag 3 recordings?" with the button "Re-tag all".
      guard tapIf(button("Re-tag all"), timeout: 8, "Re-tag all") else { check(false, "Re-tag all asks first"); break }
      let stopTags = button("Stop re-tagging")
      guard expectEl(stopTags, "Stop re-tagging while it runs (\(name))", timeout: 10) else { break }
      sleep(seconds)
      guard stopTags.exists else { mark("NOT TESTED \(name) stop of phone tags: they were done within \(seconds) s"); break }
      stopTags.tap()
      check(text("the rest keep their tags").waitForExistence(timeout: 5), "\(name) stop of phone tags says the rest keep their tags")
      tapIf(button("Dismiss"), timeout: 5, "Dismiss")
      expectEl(retagAll, "Re-tag all can start again after the \(name) stop")
    }
    try openHome()
    recordingRow("holo f09 summary").tap()
    sleep(1)
    deleteOpenRecording()
  }

  /// Taps [start]; a tray with steps ("Next", then "Summarize · Free") may
  /// come before the phone starts to write.
  private func startPhoneSummary(_ start: String) {
    scrollTo(button(start))
    guard tapIf(button(start), timeout: 5, start) else { check(false, "\(start) can be tapped"); return }
    let begin = buttonStarting("Summarize · ")
    for _ in 0..<4 where !button("Stop summarizing").waitForExistence(timeout: 2) {
      if begin.exists { waitUntilSettled(begin); begin.tap() } else if button("Next").exists { button("Next").tap() }
    }
  }

  // MARK: - F10 No key / locks

  func testF10NoKeyLocks() throws {
    begin("F10_locks")
    try launchHome()
    let phoneOk = try ensureLocalModels()
    try setWhereAIRuns("In the cloud")
    try makeRecording("F10 cloud")
    expectEl(button("Add key"), "Home Add key (no key)")
    check(recordingRow("F10 cloud").label.contains("Add a key to transcribe"), "row Add a key to transcribe", recordingRow("F10 cloud").label)
    try openSettingsPage("Models & defaults")
    // The note under each pick is part of a longer merged label: CONTAINS.
    expect("No Google Gemini key yet", "No Google Gemini key yet")
    // Every "Add key" has the same label, so name each one by the pick
    // above it ("Chat model: ..."), across the whole page.
    var picksWithAddKey = Set<String>()
    for _ in 0...6 {
      var lastPick = ""
      var before = picksWithAddKey.count
      if let snap = try? app.snapshot() {
        func walk(_ n: XCUIElementSnapshot) {
          if n.elementType == .button {
            if let r = n.label.range(of: " model: ") { lastPick = String(n.label[..<r.lowerBound]) }
            else if n.label == "Add key" && !lastPick.isEmpty { picksWithAddKey.insert(lastPick) }
          }
          n.children.forEach(walk)
        }
        walk(snap)
      }
      if picksWithAddKey.count == before && before > 0 { break }
      before = picksWithAddKey.count
      app.swipeUp(velocity: XCUIGestureVelocity(800)); usleep(700_000)
    }
    check(picksWithAddKey.count >= 3, "Add key under each cloud pick", "\(picksWithAddKey.sorted())")
    try openHome()
    deleteRows(titled: "F10 cloud")

    // On this phone: chat and cloud summaries locked, Switch to Both.
    guard phoneOk else { blocked("On this phone locks", "phone models not downloaded"); try setWhereAIRuns("Both"); return }
    try setWhereAIRuns("On this phone")
    try openSettingsPage("Models & defaults")
    expect("Local models don’t support chat.", "Models & defaults chat note")
    try openHome()
    try openClipCopy("f10_locks", transcribe: true)
    tapIf(button("Chat, tab 3 of 3"), timeout: 5)
    expect("Local models don’t support chat.", "Chat tab Local models don’t support chat.")
    expectEl(button("Switch to Both"), "Chat tab Switch to Both")
    tapIf(button("Summary, tab 1 of 3"), timeout: 5)
    sleep(1)
    // Switching to On this phone moves the summary pick to a phone model, and
    // with that pick the tab offers a phone summary (no lock). The lock card
    // ("AI runs on this phone only" + Switch to Both) shows only when the
    // summary pick is a cloud model.
    if button("Generate summary").exists {
      mark("Summary tab offers Generate summary (phone summary pick): no lock card")
    } else {
      expect("AI runs on this phone only", "Summary card AI runs on this phone only")
      expect("Switch to Both", "Summary card names the fix (Switch to Both)")
    }
    tapIf(button("Chat, tab 3 of 3"), timeout: 5)
    try tapOrStop(button("Switch to Both"), "Switch to Both")
    let undo = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Undo'")).firstMatch
    expectEl(undo, "toast with Undo after Switch to Both", timeout: 5)
    shot("F10_switched")
    deleteOpenRecording()
    try setWhereAIRuns("Both")
  }

  // MARK: - F11 Settings pages

  func testF11SettingsPages() throws {
    begin("F11_settings")
    try launchHome()
    let phoneOk = try ensureLocalModels()

    // Appearance: a theme pick responds.
    try openSettingsPage("Appearance")
    let themes = app.buttons.matching(NSPredicate(format: "label ENDSWITH ' theme'"))
    check(themes.count >= 2, "Appearance has theme choices", "\(themes.count)")
    let was = themes.matching(NSPredicate(format: "selected == true")).firstMatch
    let knewOld = was.exists
    let wasLabel = knewOld ? was.label : "Pastel Sky theme"
    let other = wasLabel == "Light theme" ? "Dark theme" : "Light theme"
    if tapIf(button(other), timeout: 3, other) {
      sleep(1)
      check(button(other).isSelected, "tapping \(other) selects it")
      // Put the old theme back. A theme change repaints the whole app, and
      // XCUITest has called the tile not hittable at its own on-screen frame
      // (Pastel Sky at {{207,192},{175,213}}): tap its centre then.
      let back = button(wasLabel)
      if back.waitForExistence(timeout: 3) {
        waitUntilSettled(back)
        if back.isHittable { back.tap() } else { back.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        sleep(1)
        if knewOld { check(button(wasLabel).isSelected, "\(wasLabel) back on") }
      }
    }
    try openHome()

    // API keys: 7 providers, never tapped.
    try openSettingsPage("API keys")
    let keyRows = labelsOverPage { $0.elementType == .button && ($0.label.hasPrefix("Add key ") || $0.label.hasPrefix("Change ")) }
    check(keyRows.count == 7, "API keys lists 7 providers", "\(keyRows.count): \(keyRows.sorted())")
    try openHome()

    // Models & defaults.
    try setWhereAIRuns("Both")
    try openSettingsPage("Models & defaults")
    expectEl(button("Where AI runs: Both"), "Where AI runs: Both")
    try openHome()
    if phoneOk {
      try setWhereAIRuns("In the cloud")
      try openSettingsPage("Models & defaults")
      let sum = buttonStarting("Summaries model: ")
      let place = buttonStarting("Where AI runs: ")
      let sumBefore = sum.label, placeBefore = place.label
      sum.tap()
      let lfm = buttonStarting("LFM2.5")
      for _ in 0..<6 where !(lfm.exists && lfm.isHittable) { app.swipeUp(); usleep(600_000) }
      if tapIf(lfm, timeout: 5, "LFM2.5 in Summaries menu") {
        expect("Switch to Both?", "picking a phone model asks Switch to Both?")
        tapIf(button("Cancel"), timeout: 5, "Cancel")
        sleep(1)
        try? openHome()
        try openSettingsPage("Models & defaults")
        check(buttonStarting("Summaries model: ").label == sumBefore && buttonStarting("Where AI runs: ").label == placeBefore,
              "Cancel leaves both picks unchanged", "\(buttonStarting("Summaries model: ").label) / \(buttonStarting("Where AI runs: ").label)")
      }
      try openHome()
      try setWhereAIRuns("Both")
      try pickPhoneSummaryModel()
      try openSettingsPage("Models & defaults")
      let lang = buttonStarting("Language for AI notes")
      scrollTo(lang)
      lang.tap()
      sleep(1)
      let greyed = labelsOverPage({ $0.elementType == .button && !$0.isEnabled && $0.frame.height > 20 }, swipes: 8)
      check(!greyed.isEmpty, "Language for AI notes greys languages a phone model can't write", "\(greyed.count) greyed")
      shot("F11_language_menu")
      check(closeMenu(timeout: 3), "the language menu closes")
      sleep(1)
      check(lang.label.hasPrefix("Language for AI notes: Same as the recording"), "closing the menu picks no language", lang.label)
      try openHome()
    } else { blocked("Switch to Both? and greyed languages", "phone models not downloaded") }

    // Local inference.
    try openSettingsPage("Local inference")
    // Below the model downloads: scroll to it.
    let tagsOn = buttonStarting("Tags, gists and summaries run on: ")
    scrollTo(tagsOn)
    expectEl(tagsOn, "Local inference Tags, gists and summaries run on")
    try openHome()

    // Tags: add then delete one.
    try openSettingsPage("Tags")
    let tf = app.textFields["e.g. follow-up"]
    if expectEl(tf, "Tags field e.g. follow-up") {
      tf.tap()
      typeIntoFocused(tf, "f11tag")
      tapIf(button("Add"), timeout: 3, "Add")
      expect("f11tag", "tag added")
      let del = app.buttons.matching(NSPredicate(format: "label CONTAINS 'f11tag'")).firstMatch
      if del.exists { del.tap(); sleep(1); tapIf(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete' OR label BEGINSWITH 'Remove'")).firstMatch, timeout: 3) }
    }
    try openHome()

    // Custom models.
    try openSettingsPage("Custom models")
    expectEl(button("Add custom model"), "Custom models Add custom model")
    try openHome()

    // Prompts.
    try openSettingsPage("Prompts")
    check(app.textFields.count >= 2, "Prompts shows the prompt boxes", "\(app.textFields.count)")
    try openHome()

    // Voice profiles.
    try openSettingsPage("Voice profiles")
    sleep(1)
    shot("F11_voice_profiles")
    check(starting("Voice profiles").exists || any("label CONTAINS[c] 'voice'").exists, "Voice profiles opens")
    try openHome()

    // Storage & backup.
    try openSettingsPage("Storage & backup")
    // Part of the merged "Recordings folder" label: CONTAINS.
    expect("Inside holo’s own storage", "Inside holo’s own storage…")
    let export = buttonStarting("Export backup")
    scrollTo(export)
    if tapIf(export, timeout: 5, "Export backup") {
      // The zip is made first: "Backup ready" (Share / Save to phone).
      // On iOS 26+ the Share sheet is drawn by another process: the app's tree
      // only gains an empty window, so count windows before and after Share.
      var windows = app.windows.count
      if expect("Backup ready", "Export backup shows Backup ready", timeout: 30) {
        let shareButton = button("Share")
        if shareButton.waitForExistence(timeout: 5) { waitUntilSettled(shareButton); sleep(1); windows = app.windows.count; shareButton.tap() }
      }
      let opened = { [self] in app.windows.count > windows || app.otherElements["ActivityListView"].exists || springboard.otherElements["ActivityListView"].exists }
      var share = waitUntil("Share sheet", timeout: 15, opened)
      // A tap while the dialog was still scaling in is dropped: once more.
      if !share, button("Share").isHittable { button("Share").tap(); share = waitUntil("Share sheet", timeout: 15, opened) }
      check(share, "Export backup opens the Share sheet", "windows \(windows) → \(app.windows.count)")
      shot("F11_share")
      if app.buttons["Close"].exists { app.buttons["Close"].tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap() }
      // The Share sheet slides away slowly on a slower phone: wait for its
      // window to go before closing "Backup ready" underneath it.
      _ = waitUntil("Share sheet closed", timeout: 10, every: 1) { [self] in app.windows.count <= windows }
      sleep(1)
      // Back on "Backup ready" after the Share sheet: close it (a tap made
      // while the sheet was still leaving is lost, so try again).
      // The "Dismiss" barrier fills the screen, so tapping the element taps
      // its centre, which is the dialog: tap the barrier near the top.
      for _ in 0..<3 where shows("Backup ready", timeout: 3) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        sleep(2)
      }
    }
    let restore = buttonStarting("Restore from backup")
    scrollTo(restore)
    if tapIf(restore, timeout: 5, "Restore from backup") {
      expectEl(starting("Everything on this phone"), "Restore warns Everything on this phone… will be replaced")
      tapIf(button("Cancel"), timeout: 5, "Cancel")
    }
    try openHome()

    // API usage & costs.
    try openSettingsPage("API usage & costs")
    expectEl(any("label CONTAINS '$'"), "API usage & costs shows money")
    try openHome()

    // About & privacy.
    try openSettingsPage("About & privacy")
    let lic = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'licen'")).firstMatch
    scrollTo(lic)
    if expectEl(lic, "licences link") {
      lic.tap(); sleep(2); shot("F11_licences")
      check(!buttonStarting("Privacy policy").isHittable || app.staticTexts.count > 3, "licences page opens")
      goBack()
    }
    let pp = buttonStarting("Privacy policy")
    scrollTo(pp)
    if expectEl(pp, "Privacy policy link") {
      pp.tap(); sleep(2)
      expectEl(any("label CONTAINS 'Privacy'"), "privacy policy opens")
      goBack()
    }
    try openHome()
  }

  // MARK: - F12 Help

  static let helpPages = ["Record", "On this phone", "Find a recording", "Hold or swipe", "Inside a recording", "Speakers",
                          "Voice profiles", "Name speakers", "Chat", "Ask across recordings", "Long transcripts",
                          "Models and costs", "Prompts", "While you’re away"]

  func testF12Help() throws {
    begin("F12_help")
    try launchHome()
    try openSettingsPage("How to use holo")
    for (i, page) in Self.helpPages.enumerated() {
      // The page heading reads "Page 1 of 14: Record".
      let shown = starting("Page \(i + 1) of \(Self.helpPages.count): \(page)").waitForExistence(timeout: 5)
      check(shown, "Help page \(i + 1) \(page)")
      // Some demos hold a frame for a moment: look up to 3 s for a change.
      let a = XCUIScreen.main.screenshot().pngRepresentation
      var moved = false
      for _ in 0..<3 where !moved { sleep(1); moved = XCUIScreen.main.screenshot().pngRepresentation != a }
      check(moved, "demo animates on \(page)")
      if i == 0 {
        expect("Drag the handle down. It keeps recording", "iPhone tip on Record")
        check(!text("Press Back again and holo leaves").exists, "no Android-only tip on Record")
        shot("F12_record")
      }
      if i < Self.helpPages.count - 1 {
        guard tapIf(button("Next"), timeout: 5, "Next") else { check(false, "Next on \(page)"); break }
        sleep(1)
      } else {
        tapIf(button("Done"), timeout: 5, "Done")
      }
    }
    try openHome()
  }

  // MARK: - F13 An interruption while recording

  /// Another app (this test's own) takes the sound during a recording, twice:
  /// once it says when it is done, as a call does, and holo goes on by itself;
  /// once it doesn't, and Resume must work. The saved recording is as long as
  /// the timer says. Blocked when iOS never took the microphone from holo.
  func testF13InterruptedRecording() throws {
    begin("F13_interruption")
    try launchFromIcon()
    let before = rowLabels()
    try tapOrStop(button("Record"), "Record")
    allowSystemAlerts()
    let stop = button("Stop and save recording")
    expectEl(stop, "recorder opens", timeout: 15)
    sleep(5)

    for saysDone in [true, false] {
      let round = saysDone ? "app that says it is done" : "app that says nothing"
      let from = timerSeconds() ?? 0
      let leftAt = Date()
      try takeSound(for: 15, saysDone: saysDone)
      sleep(10) // holo is still off screen: does it record again?
      app.activate()
      _ = stop.waitForExistence(timeout: 15)
      shot("F13_back_\(saysDone)")
      let hint = text("Paused while the microphone is in use.").exists
      let recording = button("Pause recording").exists
      let lost = Int(Date().timeIntervalSince(leftAt)) - ((timerSeconds() ?? 0) - from)
      mark("\(round): recording \(recording), hint \(hint), timer behind by \(lost) s")
      guard lost >= 8 else { blocked(round, "iOS did not take the microphone from holo"); continue }
      if saysDone {
        check(recording, "goes on by itself: \(round)")
        check(lost <= 22, "goes on while holo is off screen: \(round)", "\(lost) s missing of about 25")
      }
      if !recording {
        let resume = button("Resume recording")
        check(resume.exists, "shown as paused: \(round)")
        if resume.exists { resume.tap() }
        expectEl(button("Pause recording"), "Resume records again: \(round)")
      }
      sleep(5)
    }

    let timer = timerSeconds() ?? -1
    stop.tap()
    var newLabel = ""
    let ok = waitUntil("new row", timeout: 60, every: 1) {
      if let l = self.newRowLabel(since: before) { newLabel = l; return true }
      return false
    }
    check(ok, "the recording is saved", newLabel)
    let length = lengthSeconds(newLabel) ?? -1
    check(abs(length - timer) <= 2, "length within 2 s of the timer", "row \(length) s, timer \(timer) s")
  }

  /// Brings this test's own app to the front and plays there, not mixed with
  /// other apps' sound.
  private func takeSound(for seconds: UInt32, saysDone: Bool) throws {
    let own = XCUIApplication(bundleIdentifier: try XCTUnwrap(Bundle.main.bundleIdentifier))
    own.activate()
    mark("own app in front: \(own.wait(for: .runningForeground, timeout: 10)), holo in front: \(app.state == .runningForeground)")
    let clip = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "holo_df_clip", withExtension: "wav"))
    let session = AVAudioSession.sharedInstance()
    do {
      try session.setCategory(.playback)
      try session.setActive(true)
      let player = try AVAudioPlayer(contentsOf: clip)
      player.volume = 0.2
      mark("plays: \(player.play())")
      sleep(seconds)
      shot("F13_other_app_\(saysDone)")
      player.stop()
      try session.setActive(false, options: saysDone ? .notifyOthersOnDeactivation : [])
    } catch {
      mark("sound not taken: \(error)")
    }
  }
}
