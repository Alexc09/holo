import XCTest

/// Label-finding helpers for writing the flow checks (not checks themselves).
/// They run only on a simulator with HOLO_DUMP_DIR set (pass
/// TEST_RUNNER_HOLO_DUMP_DIR=<folder> to xcodebuild); on Device Farm they skip.
final class HoloFlowsUITests: HoloUITestCase {
  override func setUpWithError() throws {
    try super.setUpWithError()
    try XCTSkipIf(ProcessInfo.processInfo.environment["HOLO_DUMP_DIR"] == nil, "dump helpers run only with HOLO_DUMP_DIR")
  }

  func cancelAny() {
    for l in ["Cancel", "Close", "Close menu", "Done"] {
      let b = app.buttons[l].firstMatch
      if b.exists && b.isHittable { b.tap(); sleep(1); return }
    }
    let o = any("label == %@", "Close menu")
    if o.exists { o.tap(); sleep(1) }
  }

  func testDump2Home() throws {
    begin("dump")
    try launchHome()
    tapIf(button("Record")); allowSystemAlerts(); sleep(4); dumpTree("rec")
    tapIf(buttonStarting("Pause")); sleep(1); dumpTree("rec_paused")
    tapIf(button("Stop and save recording")); sleep(3); dumpTree("h_after_rec")
    let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Recording '")).firstMatch
    row.swipeLeft(); sleep(1); dumpTree("h_swipeleft1"); sleep(2); dumpTree("h_swipeleft3")
    tapIf(any("label CONTAINS 'Undo'"), timeout: 3); sleep(2); dumpTree("h_undone"); try openHome()
    tapIf(button("Open library")); sleep(1); dumpTree("h_library"); cancelAny(); try openHome()
    tapIf(button("Search recordings")); sleep(1); dumpTree("h_search"); cancelAny(); try openHome()
    app.swipeDown(); sleep(1); dumpTree("h_pull"); try openHome()
    try openClip()
    tapIf(button("Transcript, tab 2 of 3")); sleep(1); dumpTree("r_transcript")
    tapIf(button("Chat, tab 3 of 3")); sleep(1); dumpTree("r_chat")
    tapIf(buttonStarting("Playback speed")); sleep(1); dumpTree("r_speed"); cancelAny()
    tapIf(button("Export or share")); sleep(1); dumpTree("r_export"); cancelAny()
    tapIf(button("More")); tapIf(button("Rename speakers")); sleep(1); dumpTree("r_speakers"); cancelAny()
  }

  func testDump3Settings() throws {
    begin("dump")
    try launchHome()
    for (i, p) in ["Appearance", "API keys", "Models & defaults", "Local inference", "Tags", "Custom models", "Prompts", "Voice profiles", "Storage & backup", "API usage & costs", "About & privacy", "How to use holo"].enumerated() where i >= 2 {
      try openSettingsPage(p)
      dumpTree("s\(i)a")
      app.swipeUp(); sleep(1); dumpTree("s\(i)b")
      app.swipeUp(); sleep(1); dumpTree("s\(i)c")
      try openHome()
    }
  }

  func testDiagQwen() throws {
    begin("diag")
    try launchHome()
    try openSettingsPage("Local inference")
    let d = buttonStarting("Download Qwen3.5")
    scrollTo(d)
    d.tap()
    for i in 0..<40 {
      let row = any("label CONTAINS 'Qwen3.5'")
      let all = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Qwen3.5'")).allElementsBoundByIndex.map { $0.label.replacingOccurrences(of: "\n", with: " / ") }
      mark("t\(i*3) \(all.joined(separator: " | ").prefix(300)) \(row.exists)")
      sleep(3)
    }
    dumpTree("qwen_after")
  }

  func testDump4Record() throws {
    begin("dump")
    try launchHome()
    tapIf(button("Record")); allowSystemAlerts(); sleep(3); dumpTree("rec")
    tapIf(buttonStarting("Pause")); sleep(1); dumpTree("rec_paused")
    tapIf(buttonStarting("Delete")); sleep(1); dumpTree("rec_delete")
  }
}
