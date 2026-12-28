import XCTest

/// holo on a real iPhone (AWS Device Farm) or a simulator: launch, recording +
/// Live Activity, phone AI downloads, phone transcription / summary / tags,
/// and the CPU-only choice.
///
/// Methods run in name order (test1 … test5, with test4a–c). Each one re-checks what it needs
/// (onboarding, phone models, the imported clip), so one can also run alone;
/// in order, the models download once.
///
/// Timings: every `HOLO_T` line (test output and device log) is
/// `HOLO_T <check> <event> t=<unix seconds> +<seconds since the check began>`.
/// Screenshots are kept in the result bundle (named NN_what).
final class HoloDeviceFarmUITests: XCTestCase {
  /// Screen labels as the app shows them (assets/text/app_en.arb and lib/).
  enum L {
    static let getStarted = "Get started"
    static let inTheCloud = "In the cloud"
    static let continueButton = "Continue"
    static let agree = "Agree & continue"
    static let skip = "Skip"
    static let record = "Record"
    static let settings = "Settings"
    static let back = "Back"
    static let stopRecording = "Stop and save recording"
    static let localInference = "Local inference"
    static let useBoth = "Use Both"
    static let importAudio = "Import audio"
    static let moreListOptions = "More list options"
    static let downloading = "Downloading phone models"
    static let transcribe = "Transcribe"
    static let phoneSpeechModel = "X-ASR, "
    static let transcriptionFailed = "Transcription didn’t finish"
    static let summaryTab = "Summary, tab 1 of 3"
    static let generateSummary = "Generate summary"
    static let writingSummary = "Writing your summary"
    static let suggestTags = "Suggest tags"
    static let retag = "Retag"
    static let tagging = "Tagging"
    static let modelsAndDefaults = "Models & defaults"
    static let tagModelField = "Tags and gists model: "
    static let phoneTagModel = "Qwen3.5 0.8B"
    static let tagsFailed = "Couldn’t suggest tags"
    static let tagsRunOn = "Tags, gists and summaries run on: CPU"
    static let gpuNotOnIphone = "Not available on iPhone yet"
  }

  /// Phone models in Settings › Local inference, top to bottom. "X-ASR" also
  /// downloads the two speaker models. Qwen3.5 is the recommended (default)
  /// tags/summary model; LFM2.5 is the other choice.
  static let phoneModels = ["Silero VAD", "X-ASR", "Qwen3.5 0.8B (fine-tuned)", "LFM2.5 1.2B"]

  /// Set once every phone model is seen downloaded in this run.
  static var modelsReady = false
  private var missingModels = phoneModels

  let app = XCUIApplication()
  let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
  /// The system file picker runs in its own process; its view may show up
  /// under either app.
  let picker = XCUIApplication(bundleIdentifier: "com.apple.DocumentManagerUICore.Service")
  private var checkName = ""
  private var checkStart = Date()

  override func setUp() {
    super.setUp()
    continueAfterFailure = false
  }

  // MARK: - 1. Launch

  /// holo opens to Home (through onboarding on a fresh install, no key).
  func test1Launch() throws {
    begin("launch")
    app.launch()
    mark("launched")
    try openHome()
    mark("home")
    shot("01_home")
  }

  // MARK: - 2. Recording + Live Activity

  /// Records 20 s (silence on Device Farm), goes Home, screenshots the Live
  /// Activity, comes back, stops, and finds the new recording on Home.
  func test2RecordingLiveActivity() throws {
    begin("recording")
    app.launch()
    try openHome()
    // Earlier tests on the same install leave many recordings, and Home
    // builds only the rows on screen, so the row count may not grow. Find
    // the new row by its title instead: holo names it "Recording <MMM d,
    // h:mm a>" from the time Record was tapped.
    let before = Set(rowLabels())
    let minute = DateFormatter()
    minute.locale = Locale(identifier: "en_US_POSIX")
    minute.dateFormat = "MMM d, h:mm a"
    let tappedAt = Date()
    let titles = [-60.0, 0, 60].map { "Recording \(minute.string(from: tappedAt.addingTimeInterval($0))), " }
    tap(app.buttons[L.record])
    allowSystemAlerts()
    let stop = app.buttons[L.stopRecording]
    XCTAssertTrue(stop.waitForExistence(timeout: 15), "The recorder didn't open")
    mark("recording started")
    sleep(20)
    XCUIDevice.shared.press(.home)
    sleep(3)
    shot("02_live_activity_home_screen", springboardTree: true)
    logSpringboard("recording")
    app.activate()
    XCTAssertTrue(stop.waitForExistence(timeout: 15), "The recorder wasn't there after coming back")
    shot("02_recorder_back")
    stop.tap()
    mark("stopped")
    var newLabel = ""
    var tries = 0
    waitUntil("new row", timeout: 90, every: 2) {
      tries += 1
      let labels = self.rowLabels()
      if let l = labels.first(where: { l in !before.contains(l) && (titles.contains { l.hasPrefix($0) } || l.hasPrefix("Recording ")) }) {
        newLabel = l
        return true
      }
      if tries % 10 == 0 {
        self.mark("rows on screen: \(labels.prefix(4).joined(separator: " | "))")
        self.app.swipeDown() // back to the top of Home
      }
      return false
    }
    mark("row shown: \(newLabel)")
    shot("02_home_new_recording")
  }

  // MARK: - 3. Phone AI downloads

  /// Settings › Local inference: downloads the phone models, goes Home for
  /// about 60 s (iOS shows a progress Live Activity for background work),
  /// comes back and waits until all are downloaded. Logs the percent seen.
  func test3PhoneModelDownloads() throws {
    begin("downloads")
    app.launch()
    try openHome()
    try ensurePhoneModels(goHomeDuringDownload: true)
    shot("03_models_downloaded")
  }

  // MARK: - 4. Phone transcription, summary, tags

  /// 4a: imports the two-voice clip (WAV), transcribes it on the phone (Home
  /// during it, screenshot of the progress), then summarizes it on the phone.
  func test4aPhoneTranscriptionAndSummary() throws {
    begin("phone_transcript_summary")
    try openClipRecording(ext: "wav", fresh: true)
    try transcribeOnPhone("transcript", goHome: true)
    shot("04a_transcript")

    // Summary on the phone (the downloaded Qwen3.5 is the default summary model on the phone).
    tap(app.buttons[L.summaryTab])
    tap(app.buttons[L.generateSummary], timeout: 30)
    mark("summary start")
    sleep(3)
    shot("04a_summarizing")
    waitUntil("summary", timeout: 1800) {
      !self.textContains(L.writingSummary) && !self.app.buttons[L.generateSummary].exists
    }
    mark("summary end")
    shot("04a_summary")
  }

  /// 4b: the same clip as AAC .m4a (the format holo records in), transcribed
  /// on the phone, to check the phone's FFmpeg decodes it. (On the iOS 27.2
  /// simulator, before Silero VAD was downloaded, an .m4a once failed with
  /// "Couldn’t read this audio file"; with every model downloaded it passes.)
  func test4bPhoneTranscriptionOfM4a() throws {
    begin("phone_transcript_m4a")
    try openClipRecording(ext: "m4a", fresh: true)
    try transcribeOnPhone("transcript_m4a", goHome: false)
    shot("04b_transcript_m4a")
  }

  /// 4c: Suggest tags (or Retag) on the phone for the WAV clip's recording.
  /// Use Both keeps the cloud Tags and gists pick (Gemini 3.5 Flash-Lite,
  /// no key here), so the phone's Qwen3.5 is picked first.
  func test4cPhoneTags() throws {
    begin("phone_tags")
    app.launch()
    try openHome()
    try ensurePhoneModels(goHomeDuringDownload: false)
    pickPhoneTagModel()
    try openClipRecording(ext: "wav")
    // The tags chip shows only once there is a transcript.
    let suggest = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", L.suggestTags, L.retag)).firstMatch
    if !suggest.waitForExistence(timeout: 10) {
      try transcribeOnPhone("transcript", goHome: false)
    }
    tap(suggest, timeout: 30)
    mark("tags start")
    let tagging = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", L.tagging)).firstMatch
    if tagging.waitForExistence(timeout: 10) { shot("04c_tagging") } else { mark("Tagging… never shown") }
    let failed = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", L.tagsFailed)).firstMatch
    waitUntil("tags", timeout: 900) { !tagging.exists || failed.exists }
    mark("tags end")
    shot("04c_tags")
    XCTAssertFalse(failed.exists, "Suggest tags failed: \(failed.label)")
    XCTAssertTrue(app.buttons[L.retag].waitForExistence(timeout: 5), "No tags after Suggest tags (the chip still says Suggest tags)")
  }

  // MARK: - 5. CPU only

  /// Settings › Local inference › Tags, gists and summaries run on: CPU is the pick; GPU is
  /// greyed out with "Not available on iPhone yet…".
  func test5CpuOnlyChoice() throws {
    begin("cpu_only")
    app.launch()
    try openHome()
    openLocalInference()
    let field = app.buttons[L.tagsRunOn]
    scrollTo(field)
    tap(field)
    let gpu = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'GPU'")).firstMatch
    XCTAssertTrue(gpu.waitForExistence(timeout: 10), "No GPU line under Tags, gists and summaries run on")
    shot("05_tags_run_on")
    XCTAssertTrue(gpu.label.contains(L.gpuNotOnIphone), "The GPU line says: \(gpu.label)")
    XCTAssertFalse(gpu.isEnabled, "GPU can be picked on iPhone")
    let cpu = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'CPU'")).firstMatch
    XCTAssertTrue(cpu.isSelected, "CPU isn't the pick")
    mark("checked")
  }

  // MARK: - Steps

  /// Gets to Home: through onboarding on a fresh install (In the cloud,
  /// Agree & continue, Skip the key; never types a key), or back from any page.
  private func openHome() throws {
    let record = app.buttons[L.record]
    let start = app.buttons[L.getStarted]
    for _ in 0..<30 where !record.exists && !start.exists { sleep(1) }
    if start.exists {
      mark("onboarding")
      shot("01_onboarding_welcome")
      start.tap()
      tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", L.inTheCloud)).firstMatch)
      tap(app.buttons[L.continueButton])
      tap(app.buttons[L.agree])
      tap(app.buttons[L.skip])
    }
    for _ in 0..<5 where !record.exists {
      let back = app.buttons[L.back].firstMatch
      if back.exists { back.tap() }
      sleep(1)
    }
    XCTAssertTrue(record.waitForExistence(timeout: 30), "Home didn't open")
  }

  /// Settings › Models & defaults › Tags and gists: the phone's Qwen3.5.
  private func pickPhoneTagModel() {
    tap(app.buttons[L.settings])
    let models = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", L.modelsAndDefaults)).firstMatch
    tap(models)
    let field = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", L.tagModelField)).firstMatch
    scrollTo(field)
    if field.label.contains(L.phoneTagModel) {
      mark("tags model already \(field.label)")
    } else {
      tap(field)
      let qwen = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", L.phoneTagModel)).firstMatch
      for _ in 0..<6 where !(qwen.exists && qwen.isHittable) { app.swipeDown(); sleep(1) }
      tap(qwen)
      sleep(1)
      XCTAssertTrue(field.label.contains(L.phoneTagModel), "Tags and gists model: \(field.label)")
      mark("tags model: \(field.label)")
    }
    let back = app.buttons[L.back].firstMatch
    for _ in 0..<2 where back.exists { back.tap(); sleep(1) }
  }

  private func openLocalInference() {
    tap(app.buttons[L.settings])
    tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", L.localInference)).firstMatch)
    sleep(1)
  }

  /// Phone AI on (Use Both when it's off) and every model in [phoneModels]
  /// downloaded; ones already downloaded are skipped. A download that ends
  /// without the model (seen once on the simulator for Qwen3.5 on a flaky
  /// network) is logged and started again, up to 3 tries.
  private func ensurePhoneModels(goHomeDuringDownload: Bool) throws {
    // Checked once per run: all methods run in one test-runner process.
    if Self.modelsReady { return }
    defer { Self.modelsReady = missingModels.isEmpty }
    var missing = Self.phoneModels
    for attempt in 1...3 where !missing.isEmpty {
      openLocalInference()
      let useBoth = app.buttons[L.useBoth]
      if useBoth.waitForExistence(timeout: 3) {
        useBoth.tap()
        mark("phone AI on (Use Both)")
      }
      var started = 0
      for name in missing {
        let download = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Download \(name),")).firstMatch
        let delete = app.buttons["Delete \(name)"]
        let pause = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Pause the \(name)")).firstMatch
        scrollTo(download, orAny: [delete, pause])
        if download.exists {
          download.tap()
          started += 1
          mark("download \(name) (try \(attempt))")
          sleep(1)
        }
      }
      if started > 0 {
        shot("03_downloads_started_try\(attempt)")
        if goHomeDuringDownload && attempt == 1 {
          XCUIDevice.shared.press(.home)
          sleep(60)
          shot("03_download_live_activity_home_screen", springboardTree: true)
          logSpringboard("downloads")
          app.activate()
          mark("back after 60 s")
        }
      }
      // Home shows "Downloading phone models, N%" until all are done.
      try openHome()
      let card = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", L.downloading)).firstMatch
      var lastSeen = ""
      waitUntil("downloads", timeout: 1800, every: 10) {
        guard card.exists else { return true }
        let seen = "\(card.value as? String ?? "?") \(card.label.components(separatedBy: "\n").first ?? "")"
        if seen != lastSeen { self.mark("progress \(seen)"); lastSeen = seen }
        return false
      }
      mark("downloads done (try \(attempt))")
      openLocalInference()
      missing = Self.phoneModels.filter { name in
        let delete = app.buttons["Delete \(name)"]
        scrollTo(delete)
        return !delete.exists
      }
      if !missing.isEmpty {
        shot("03_missing_after_try\(attempt)")
        mark("not downloaded after try \(attempt): \(missing.joined(separator: ", "))")
      }
      try openHome()
    }
    missingModels = missing
    XCTAssertTrue(missing.isEmpty, "Not downloaded after 3 tries: \(missing.joined(separator: ", "))")
  }

  /// Opens the recording made from the clip, importing it first when it
  /// isn't on Home yet. Phone models are made ready first.
  /// With [fresh], a copy that already has a transcript (another test, such
  /// as 4c, can run first on Device Farm) is swiped away and imported again,
  /// so the page shows Transcribe.
  private func openClipRecording(ext: String, fresh: Bool = false) throws {
    app.launch()
    try openHome()
    try ensurePhoneModels(goHomeDuringDownload: false)
    let row = recordingRow("holo df clip \(ext)")
    if fresh {
      for _ in 0..<3 where row.waitForExistence(timeout: 3) && !row.label.contains("Not transcribed") {
        mark("removing transcribed \(ext) clip")
        scrollTo(row)
        row.swipeLeft(velocity: .fast)
        sleep(6) // past the Undo window
      }
    }
    if !row.waitForExistence(timeout: 3) {
      try importClip(ext: ext)
      XCTAssertTrue(row.waitForExistence(timeout: 60), "The imported \(ext) clip isn't on Home")
      mark("imported \(ext)")
    }
    row.tap()
  }

  /// Copies the clip from the test bundle into the test runner's Documents
  /// (Files shows it as On My iPhone › RunnerUITests-Runner: the Device Farm
  /// packaging turns on file sharing for the runner), then picks it in holo's
  /// Import audio through the picker's own Search.
  private func importClip(ext: String) throws {
    let shown = "holo_df_clip_\(ext)"
    let src = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "holo_df_clip", withExtension: ext), "holo_df_clip.\(ext) isn't in the test bundle")
    let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    let dst = docs.appendingPathComponent("\(shown).\(ext)")
    try? FileManager.default.removeItem(at: dst)
    try FileManager.default.copyItem(at: src, to: dst)

    let direct = app.buttons[L.importAudio]
    if direct.waitForExistence(timeout: 3) {
      direct.tap()
    } else {
      tap(app.buttons[L.moreListOptions])
      tap(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", L.importAudio)).firstMatch)
    }
    let search = try XCTUnwrap(firstExisting([app.searchFields["Search"], picker.searchFields["Search"]], timeout: 20), "The file picker didn't open")
    search.tap()
    search.typeText(shown)
    let named = NSPredicate(format: "label BEGINSWITH %@", "\(shown), ")
    let cell = try XCTUnwrap(firstExisting([app.cells.matching(named).firstMatch, picker.cells.matching(named).firstMatch], timeout: 20), "The picker didn't find \(shown)")
    shot("04_picker_\(ext)")
    // iOS 26 may call a result in plain sight not hittable.
    if cell.isHittable { cell.tap() } else { cell.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
    // Import takes several files, so Open confirms the pick.
    firstExisting([app.buttons["Open"], picker.buttons["Open"]], timeout: 5)?.tap()
  }

  /// On a recording page: long-press Transcribe, pick X-ASR (this phone), and
  /// wait for the transcript. With [goHome], goes Home 5 s in and
  /// screenshots the progress there.
  private func transcribeOnPhone(_ name: String, goHome: Bool) throws {
    let transcribe = app.buttons[L.transcribe]
    XCTAssertTrue(transcribe.waitForExistence(timeout: 20), "No Transcribe button")
    transcribe.press(forDuration: 1.2)
    tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", L.phoneSpeechModel)).firstMatch)
    mark("\(name) start")
    if goHome {
      sleep(5)
      shot("04_transcribing")
      XCUIDevice.shared.press(.home)
      sleep(10)
      shot("04_transcribing_home_screen", springboardTree: true)
      logSpringboard(name)
      app.activate()
    }
    let speaker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Speaker '")).firstMatch
    let failed = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", L.transcriptionFailed)).firstMatch
    waitUntil(name, timeout: 1800, every: 2) { speaker.exists || failed.exists }
    if failed.exists {
      shot("04_\(name)_failed")
      XCTFail("\(name): \(failed.label)")
    }
    mark("\(name) end")
  }

  // MARK: - Helpers

  /// Labels of today's Home rows, read from one snapshot (see snapshotLabels).
  private func rowLabels() -> [String] {
    snapshotLabels(app) { $0.elementType == .button && $0.label.contains(", Today, ") }
  }

  private func recordingRow(_ title: String) -> XCUIElement {
    app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(title), ")).firstMatch
  }

  private func textContains(_ text: String) -> Bool {
    app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch.exists
  }

  /// Taps Allow on system permission alerts (microphone, notifications).
  private func allowSystemAlerts() {
    let allow = springboard.buttons.matching(NSPredicate(format: "identifier ENDSWITH '-allow-button' OR label == 'Allow'")).firstMatch
    for _ in 0..<3 {
      guard allow.waitForExistence(timeout: 4) else { return }
      mark("system alert: Allow")
      allow.tap()
    }
  }

  private func tap(_ element: XCUIElement, timeout: TimeInterval = 15, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(element.waitForExistence(timeout: timeout), "Not found: \(element)", file: file, line: line)
    element.tap()
  }

  private func firstExisting(_ elements: [XCUIElement], timeout: TimeInterval) -> XCUIElement? {
    let end = Date().addingTimeInterval(timeout)
    repeat {
      if let e = elements.first(where: { $0.exists }) { return e }
      sleep(1)
    } while Date() < end
    return nil
  }

  /// Swipes up, then down, until [element] or one of [others] is on screen.
  private func scrollTo(_ element: XCUIElement, orAny others: [XCUIElement] = []) {
    // Flutter keeps rows just off screen in the tree (empty visible frame),
    // so "exists" isn't enough: scroll until the element can be tapped.
    let onScreen = { (e: XCUIElement) in e.exists && e.isHittable }
    let found = { onScreen(element) || others.contains(where: onScreen) }
    for _ in 0..<6 where !found() { app.swipeUp(); sleep(1) }
    for _ in 0..<8 where !found() { app.swipeDown(); sleep(1) }
    waitUntilSettled(element)
  }

  /// Flutter ignores a tap while a list is still sliding after a swipe, so
  /// wait until [element]'s frame stops moving (two equal reads 0.3 s apart,
  /// at most about 3 s).
  private func waitUntilSettled(_ element: XCUIElement) {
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

  private func waitUntil(_ what: String, timeout: TimeInterval, every: UInt32 = 5, _ done: () -> Bool) {
    let end = Date().addingTimeInterval(timeout)
    while !done() {
      if Date() > end {
        shot("timeout_\(what)")
        XCTFail("\(what): not done after \(Int(timeout)) s")
        return
      }
      sleep(every)
    }
  }

  private func begin(_ check: String) {
    checkName = check
    checkStart = Date()
    mark("begin")
  }

  private func mark(_ event: String) {
    let now = Date()
    let line = String(format: "HOLO_T %@ %@ t=%.1f +%.1f", checkName, event, now.timeIntervalSince1970, now.timeIntervalSince(checkStart))
    print(line)
    NSLog("%@", line)
  }

  /// What the Home Screen shows about holo (Live Activity, Dynamic Island).
  private func logSpringboard(_ what: String) {
    // One snapshot: the Home Screen changes while it is read (a Live
    // Activity updates every second), so reading the matches by index fails.
    let wanted = NSPredicate(format: "label CONTAINS[c] 'holo' OR label CONTAINS 'Taking notes' OR label CONTAINS '%' OR identifier CONTAINS[c] 'activity'")
    var found: [String] = []
    func walk(_ e: XCUIElementSnapshot) {
      guard found.count < 12 else { return }
      if wanted.evaluate(with: ["label": e.label, "identifier": e.identifier]) {
        found.append("\(e.identifier)|\(e.label)|\(e.value as? String ?? "")")
      }
      e.children.forEach(walk)
    }
    if let snap = try? springboard.snapshot() { walk(snap) } else { found = ["(no snapshot)"] }
    mark("springboard \(what): \(found.joined(separator: " ; "))")
  }

  private func shot(_ name: String, springboardTree: Bool = false) {
    let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
    mark("screenshot \(name)")
    if springboardTree {
      let tree = XCTAttachment(string: springboard.debugDescription)
      tree.name = "\(name)_tree"
      tree.lifetime = .keepAlways
      add(tree)
    }
  }
}
