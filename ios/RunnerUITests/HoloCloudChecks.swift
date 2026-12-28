import UIKit
import Vision
import XCTest

/// Everything holo does with a cloud AI provider, as a user sees it:
/// transcripts, summaries, chat, Ask across recordings, provider errors,
/// backup and restore, Re-tag all and the usage page.
///
/// Needs the build with the mock start file (see [HoloMockTestCase]). Each
/// method runs alone too: it makes its own recordings and leaves them.
final class HoloCloudChecks: HoloMockTestCase {
  /// How long a Stop may take to be seen, and to reach the server.
  private static let stopSeconds = 3.0

  private static let meeting: [(speaker: String, text: String)] = [
    (speaker: "A", text: "Sarah moves the beta launch to March."),
    (speaker: "B", text: "Mike orders the new microphones on Friday."),
  ]
  private static let picnic: [(speaker: String, text: String)] = [
    (speaker: "A", text: "Emily books the picnic at the lake."),
    (speaker: "B", text: "Jake brings the lemonade."),
  ]

  // MARK: - C1 transcription

  func testC1CloudTranscription() throws {
    begin("C1")
    try openCloudHome()
    let title = try openShortRecording()

    // Stop early and late: the recording stays, and can start again at once.
    ai.transcriptSeconds = 25
    for (name, seconds) in [("early", 1.0), ("late", 12.0)] {
      let before = ai.requests("transcript").count
      try tapOrStop(button("Transcribe"), "Transcribe (\(name) stop)")
      allowSystemAlerts()
      guard waitUntil("audio sent", timeout: 20, every: 1, { self.ai.requests("transcript").count > before }) else {
        check(false, "audio reaches the provider (\(name) stop)")
        return
      }
      sleepUntil(Date().addingTimeInterval(seconds))
      try tapOrStop(button("Stop transcribing"), "Stop transcribing (\(name))")
      let tapped = Date()
      check(text("Transcription stopped").waitForExistence(timeout: Self.stopSeconds), "\(name) stop says so", "after \(since(tapped))")
      let words = shownText()
      check(words.contains("The recording is kept."), "\(name) stop says the recording is kept")
      check(words.contains("still charged by Meta"), "\(name) stop names the charge")
      check(button("Transcribe").waitForExistence(timeout: 5), "Transcribe is back after the \(name) stop")
      check(!shows("Transcription didn’t finish", timeout: 1), "\(name) stop is not shown as a failure")
      waitForToastToGo("Transcription stopped")
    }

    ai.transcriptSeconds = 1
    ai.transcripts = [Self.meeting]
    try tapOrStop(button("Transcribe"), "Transcribe")
    check(text("beta launch to March").waitForExistence(timeout: 60), "transcript after two stops")
    let page = shownText()
    check(page.contains("Speaker A") && page.contains("Speaker B"), "both speakers named")
    check(page.contains("new microphones"), "second speaker's words shown")
    shot("transcript")
    waitForAutoTag()

    // Transcribe again, stopped: the old transcript is back.
    ai.transcriptSeconds = 25
    ai.transcripts = [Self.picnic]
    let before = ai.requests("transcript").count
    try tapInMore("Transcribe again")
    try confirmDialog("Transcribe again?", button: ["Transcribe again", "Transcribe only"])
    _ = waitUntil("audio sent again", timeout: 20, every: 1) { self.ai.requests("transcript").count > before }
    try tapOrStop(button("Stop transcribing"), "Stop transcribing (again)")
    check(text("Your old transcript is kept.").waitForExistence(timeout: Self.stopSeconds), "Transcribe again stopped: says the old one is kept")
    check(text("beta launch to March").waitForExistence(timeout: 10), "old transcript is back")
    try openHome()
    check(recordingRow(title).exists, "recording still on Home")
    checkOnlyTheMockWasAsked()
  }

  // MARK: - C2 summary

  func testC2CloudSummary() throws {
    begin("C2")
    try openCloudHome()
    ai.transcripts = [Self.meeting]
    let title = try openTranscribedRecording(showing: "beta launch to March")
    try openSummaryTab()

    ai.summarySeconds = 8
    ai.summaries = [Self.summary("The beta launch moves to March", point: "Microphones come on Friday", action: "Order the microphones")]
    try writeSummary("Generate summary")
    check(text("Writing your summary").waitForExistence(timeout: 10), "summary shows it is being written")
    let first = shownText()
    sleep(3)
    check(shownText() != first, "the time runs while it writes")
    check(text("The beta launch moves to March").waitForExistence(timeout: 40), "summary written")
    let page = shownText()
    for part in ["Microphones come on Friday", "Hold the launch in March", "Order the microphones", "Mike"] {
      check(page.contains(part), "summary shows \(part)")
    }
    shot("summary")

    ai.summaries = [Self.summary("A second look at the launch plan", point: "Sarah tells the team", action: "Write to the team")]
    try writeSummary("Regenerate")
    check(text("Rewriting your summary").waitForExistence(timeout: 10), "rewrite says so")
    check(text("A second look at the launch plan").waitForExistence(timeout: 40), "summary regenerated")
    check(!shownText().contains("Microphones come on Friday"), "the old summary is replaced")

    // The page says it keeps going when it is left.
    ai.summarySeconds = 12
    ai.summaries = [Self.summary("A third summary, written while away", point: "Mike writes the tests", action: "Read the tests")]
    try writeSummary("Regenerate")
    check(waitUntil("summary asked", timeout: 15, every: 1) { self.ai.requests("summary").count == 3 }, "the third summary was asked for")
    check(shows("It keeps going if you leave this page"), "the card says it keeps going")
    try openHome()
    sleep(14)
    recordingRow(title).tap()
    try openSummaryTab()
    check(text("A third summary, written while away").waitForExistence(timeout: 20), "the summary was written with its page left")
    checkOnlyTheMockWasAsked()
  }

  // MARK: - C3 chat

  func testC3Chat() throws {
    begin("C3")
    try openCloudHome()
    ai.transcripts = [Self.meeting]
    try openTranscribedRecording(showing: "beta launch to March")
    try tapOrStop(button("Chat, tab 3 of 3"), "Chat tab")
    sleep(1)

    let thought = "Looking for the launch month"
    ai.answers = [HoloMockAI.Answer(points: ["Sarah moved the launch to March."], silence: 16, writing: 2, thinking: [thought, " and who said it"], citing: "beta launch to March")]
    try ask("When is the launch?")
    check(any("label == 'Thinking'").waitForExistence(timeout: 5), "Thinking shows")
    check(text(thought).waitForExistence(timeout: 12), "the model's thinking shows")
    // The seconds are only drawn, not spoken: read them from the screen.
    let early = thinkingSecondsOnScreen()
    sleep(3)
    let late = thinkingSecondsOnScreen()
    if let early, let late {
      check(late > early, "the time runs while it thinks", "\(early) s, then \(late) s")
    } else {
      check(false, "the time runs while it thinks", "no \"Thinking · n s\" read on the screen: \(early.map(String.init) ?? "nothing"), \(late.map(String.init) ?? "nothing")")
    }
    shot("thinking")
    check(text("Sarah moved the launch to March.").waitForExistence(timeout: 30), "answer shows")
    check(button("Send").waitForExistence(timeout: 10), "answer has ended")
    check(!text(thought).exists, "the thinking is gone after the answer")
    check(buttonStarting("Source 1: ").waitForExistence(timeout: 5), "answer names its source")

    // Two quick taps on Send ask once and don't stop it.
    let asked = ai.requests("answer").count
    ai.answers = [
      HoloMockAI.Answer(points: ["Mike orders them on Friday."], silence: 3, writing: 1),
      HoloMockAI.Answer(points: ["A second answer nobody asked for."], silence: 0, writing: 1),
    ]
    try type("Who orders the microphones?")
    button("Send").doubleTap()
    check(text("Mike orders them on Friday.").waitForExistence(timeout: 20), "answer after two quick taps")
    sleep(3)
    check(ai.requests("answer").count == asked + 1, "two quick taps ask once", "\(ai.requests("answer").count - asked) requests")
    check(!text("A second answer nobody asked for.").exists, "no second answer")

    // Stop before the first word, in the middle, and near the end.
    let long = answerPoints("Long", count: 10)
    for (name, seconds, silence) in [("early", 2.0, 30.0), ("middle", 6.0, 1.0), ("late", 14.0, 1.0)] {
      let count = ai.requests("answer").count
      ai.answers = [HoloMockAI.Answer(points: long, silence: silence, writing: 18)]
      try ask("Tell me everything, \(name)")
      sleepUntil(Date().addingTimeInterval(seconds))
      try tapOrStop(button("Stop generating"), "Stop generating (\(name))")
      let tapped = Date()
      check(button("Send").waitForExistence(timeout: Self.stopSeconds), "\(name) stop ends the answer at once", "after \(since(tapped))")
      check(waitUntil("request cut", timeout: 5, every: 1) { self.ai.request("answer", count + 1)?.cutAt != nil }, "\(name) stop ends the request")
      if name == "early" {
        // Read together with the model's name under it.
        check(any("label == 'Stopped' OR label BEGINSWITH %@", "Stopped\n").waitForExistence(timeout: 3), "an answer stopped before its first word says Stopped")
      } else {
        check(shows("Long point 1 of 10"), "\(name) stop keeps the words already written")
        check(!shownText().contains("Long point 10 of 10"), "\(name) stop writes no more")
      }
    }
    ai.answers = [HoloMockAI.Answer(points: ["Back again."], silence: 1, writing: 1)]
    try ask("Are you there?")
    check(text("Back again.").waitForExistence(timeout: 15), "a new question works after Stop")
    checkOnlyTheMockWasAsked()
  }

  // MARK: - C4 Ask across recordings

  func testC4AskAcross() throws {
    begin("C4")
    try openCloudHome()
    ai.transcripts = [Self.meeting]
    let title = try openTranscribedRecording(showing: "beta launch to March")
    try openHome()
    ai.transcripts = [Self.picnic]
    try openTranscribedRecording(showing: "picnic at the lake")
    try openHome()

    let question = "When is the launch and who brings lemonade?"
    ai.answers = [HoloMockAI.Answer(points: ["The launch is in March."], silence: 5, writing: 2, citing: "beta launch to March")]
    try tapOrStop(button("Search recordings"), "Search recordings")
    let field = try XCTUnwrap(firstExisting([app.textFields.firstMatch, app.searchFields.firstMatch], timeout: 10), "No search field")
    field.typeText(question)
    try tapOrStop(buttonStarting("Ask holo: "), "Ask holo row")
    // The question is sent at once.
    check(any("label == 'Thinking'").waitForExistence(timeout: 5), "Thinking shows")
    check(text("The launch is in March.").waitForExistence(timeout: 25), "answer across recordings")
    // "Read all 12 recordings", pinned over the conversation.
    let read = any("label MATCHES %@", "(?s).*Read (all )?[0-9]+( of [0-9]+)? recordings?.*")
    check(read.waitForExistence(timeout: 5), "says how many recordings it read", read.exists ? read.label : "")
    let source = any("label BEGINSWITH 'Source 1: ' AND label CONTAINS %@", title)
    guard check(source.waitForExistence(timeout: 10), "source names the recording \(title)") else {
      dumpTree("ask_across")
      return
    }
    shot("answer")
    for _ in 0..<3 where !source.isHittable { app.swipeUp(); sleep(1) }
    source.tap()
    check(text("beta launch to March").waitForExistence(timeout: 10) && button("More").waitForExistence(timeout: 5), "the source opens the recording")
    check(!text("picnic at the lake").exists, "it is the right recording")
    shot("source_opened")
    goBack()
    check(text("The launch is in March.").waitForExistence(timeout: 10), "Back returns to the answer")
    checkOnlyTheMockWasAsked()
  }

  // MARK: - C5 errors

  func testC5ProviderErrors() throws {
    begin("C5")
    try openCloudHome()

    // Transcription.
    try openShortRecording()
    ai.failures = ["transcript": .badKey]
    try tapOrStop(button("Transcribe"), "Transcribe (bad key)")
    allowSystemAlerts()
    check(text("Meta rejected your key").waitForExistence(timeout: 30), "transcription: bad key named")
    check(shows("Transcription didn’t finish"), "transcription: says it didn't finish")
    shot("transcript_bad_key")
    ai.failures = ["transcript": .cut(afterWords: 0)]
    try tapOrStop(button("Retry"), "Retry (cut connection)")
    // The time of the failure follows: "… and try again · Today, 9:05 AM."
    check(text("Upload interrupted. Check your connection and try again").waitForExistence(timeout: 90), "transcription: cut connection named")
    ai.failures = [:]
    ai.transcripts = [Self.meeting]
    try tapOrStop(button("Retry"), "Retry")
    check(text("beta launch to March").waitForExistence(timeout: 60), "transcription: Retry works")
    waitForAutoTag()

    // Chat.
    try tapOrStop(button("Chat, tab 3 of 3"), "Chat tab")
    sleep(1)
    let cases: [(name: String, failure: HoloMockAI.Failure, title: String, fix: String)] = [
      ("bad key", .badKey, "Meta rejected your key", "Update it in Settings › API keys, then tap Retry."),
      ("server error", .serverError, "Meta had a problem on its side", "Try again in a few minutes."),
      ("cut connection", .cut(afterWords: 3), "No connection", "Check your connection and try again."),
    ]
    for item in cases {
      ai.failures = ["answer": item.failure]
      ai.answers = Array(repeating: HoloMockAI.Answer(points: ["Half an answer that breaks off."], silence: 1, writing: 1), count: 6)
      try ask("What about the \(item.name)?")
      check(text(item.title).waitForExistence(timeout: 60), "chat: \(item.name) named")
      check(shows(item.fix, timeout: 2), "chat: \(item.name) says what to do")
      check(shows("Not answered"), "chat: the question stays, not answered (\(item.name))")
      shot("chat_\(item.name)")
      let answer = "Answered after the \(item.name)."
      ai.failures = [:]
      ai.answers = [HoloMockAI.Answer(points: [answer], silence: 1, writing: 1)]
      waitForToastToGo(item.title)
      try tapOrStop(button("Retry"), "Retry (\(item.name))")
      check(text(answer).waitForExistence(timeout: 30), "chat: Retry works after the \(item.name)")
      check(!text("Not answered").exists, "chat: no question left unanswered (\(item.name))")
    }

    // Summary.
    try openSummaryTab()
    ai.failures = ["summary": .badKey]
    try writeSummary("Generate summary")
    check(text("The summary didn’t finish").waitForExistence(timeout: 40), "summary: says it didn't finish")
    check(shownText().localizedCaseInsensitiveContains("key"), "summary: bad key named")
    shot("summary_bad_key")
    ai.failures = [:]
    ai.summaries = [Self.summary("The launch is in March", point: "It works again", action: "Go on")]
    try writeSummary("Retry")
    check(text("It works again").waitForExistence(timeout: 40), "summary: Retry works")
    checkOnlyTheMockWasAsked()
  }

  // MARK: - C6 backup and restore

  func testC6BackupAndRestore() throws {
    begin("C6")
    try openCloudHome()
    ai.transcripts = [Self.meeting]
    let title = try openTranscribedRecording(showing: "beta launch to March")
    try openHome()
    // Big enough that a restore can be cancelled while it runs.
    let big = "holo_big_\(Int(Date().timeIntervalSince1970) % 100_000)"
    try makeNoise(named: "\(big).wav", megabytes: 400)
    try pickAudio(named: big)
    let bigRow = recordingRow(big.replacingOccurrences(of: "_", with: " "))
    guard check(bigRow.waitForExistence(timeout: 120), "big file imported") else { dumpTree("import"); return }
    sleep(3)

    // Export, saved into this test's own folder in Files.
    try openSettingsPage("Storage")
    scrollTo(button("Export backup"))
    try tapOrStop(button("Export backup"), "Export backup")
    check(seenSoon("Creating backup…", timeout: 10), "export shows its progress")
    guard check(text("Backup ready").waitForExistence(timeout: 180), "backup made") else { return }
    // After an earlier save holo offers that folder again: pick this test's.
    let another = button("Pick another folder")
    try tapOrStop(another.exists ? another : button("Save to phone"), "Save to phone")
    try pickRunnerFolder()
    check(any("label CONTAINS 'Saved ' AND label CONTAINS '.zip'").waitForExistence(timeout: 90), "backup saved to Files, and says so")
    shot("saved")
    guard let zip = newestZip() else {
      check(false, "the backup is in the picked folder")
      dumpTree("saved")
      return
    }
    addTeardownBlock { try? FileManager.default.removeItem(at: zip) }
    mark("backup: \(zip.lastPathComponent), \(((try? zip.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) / 1_000_000) MB")

    // Something the backup doesn't have, and something it brings back.
    try openHome()
    recordingRow(title).tap()
    sleep(1)
    deleteOpenRecording()
    check(!recordingRow(title).waitForExistence(timeout: 3), "recording deleted after the backup")
    let before = Set(rowLabels())

    // Cancelled: nothing changes.
    try startRestore(of: zip)
    // Cancel at once: a fast phone restores even this file in a few seconds.
    let shown = seenSoon("Restoring backup…", timeout: 60)
    let page = shownText()
    let cancel = button("Cancel")
    let cancelled = cancel.exists
    if cancelled { cancel.tap() }
    check(shown, "restore shows its progress")
    check(page.contains("%") || page.contains("Restore progress"), "restore shows how far it is")
    if check(cancelled, "restore can be cancelled", "no Cancel while it runs") {
      check(text("Restore cancelled").waitForExistence(timeout: 20), "cancelled restore says so")
      check(shows("Nothing was changed", timeout: 2), "cancelled restore says nothing changed")
    }
    try openHome()
    check(Set(rowLabels()) == before, "cancelled restore keeps the library", "\(before.count) rows before, \(rowLabels().count) after")

    // To its end.
    try startRestore(of: zip)
    guard check(text("Restore complete").waitForExistence(timeout: 240), "restore finishes") else { dumpTree("restore"); return }
    check(shows("holo reloads to show your backup.", timeout: 2), "says that holo reloads")
    try tapOrStop(button("Reload holo"), "Reload holo")
    sleep(4)
    try openHome()
    check(recordingRow(title).waitForExistence(timeout: 20), "the deleted recording is back")
    check(bigRow.exists, "the big recording is still there")
    recordingRow(title).tap()
    check(text("beta launch to March").waitForExistence(timeout: 15), "with its transcript")
    try openHome()
    // The big file would slow down every later test.
    bigRow.tap()
    sleep(1)
    deleteOpenRecording()
    clearDocuments()
    checkOnlyTheMockWasAsked()
  }

  // MARK: - C7 Re-tag all

  func testC7RetagAll() throws {
    begin("C7")
    try openCloudHome()
    ai.transcripts = [Self.meeting]
    let title = try openTranscribedRecording(showing: "beta launch to March")

    ai.tags = ["launch"]
    ai.tagSeconds = 4
    let count = try startRetagAll()
    check(text("Re-tagging recordings…").waitForExistence(timeout: 5), "Re-tag all shows its progress")
    check(text("Re-tagged \(count) recording").waitForExistence(timeout: 60), "all \(count) re-tagged")
    check(shownText().contains("Cost "), "names the cost")
    shot("retagged")
    try tapOrStop(button("Dismiss"), "Dismiss")
    try openHome()
    recordingRow(title).tap()
    check(button("Remove tag launch").waitForExistence(timeout: 10), "the new tag is on the recording")

    // Stop: requests already sent end first, and the page says so.
    try openHome()
    ai.tags = ["launch", "march"]
    ai.tagSeconds = 12
    let sent = ai.requests("tags").count
    try startRetagAll()
    _ = waitUntil("tags asked", timeout: 15, every: 1) { self.ai.requests("tags").count > sent }
    try tapOrStop(button("Stop re-tagging"), "Stop re-tagging")
    check(shows("Stopping…", timeout: 3), "Stop shows at once that it is stopping")
    let ended = waitUntil("run ended", timeout: 30, every: 1) { self.button("Dismiss").exists }
    let words = shownText().split(separator: "\n").first { $0.contains("re-tagged") || $0.contains("Re-tagged") }
    check(ended, "the stopped run ends", "\(words ?? "no result line")")
    mark("result after Stop: \(words ?? "none")")
    check(!shownText().contains("the rest keep their tags"), "nothing was left out, so no rest is named", "\(words ?? "")")
    shot("stopped")
    tapIf(button("Dismiss"), timeout: 3, "Dismiss")
    let again = button("Re-tag all recordings")
    scrollTo(again)
    check(again.exists && again.isEnabled, "Re-tag all can start again")
    checkOnlyTheMockWasAsked()
  }

  // MARK: - C8 usage

  func testC8Usage() throws {
    begin("C8")
    try openCloudHome()
    // One of each kind, so this runs alone too.
    ai.transcripts = [Self.meeting]
    let title = try openTranscribedRecording(showing: "beta launch to March")
    ai.summaries = [Self.summary("The launch is in March", point: "One point", action: "One action")]
    try openSummaryTab()
    try writeSummary("Generate summary")
    check(text("One point").waitForExistence(timeout: 40), "summary written")
    try tapOrStop(button("Chat, tab 3 of 3"), "Chat tab")
    sleep(1)
    ai.answers = [HoloMockAI.Answer(points: ["In March."], silence: 1, writing: 1)]
    try ask("When?")
    check(text("In March.").waitForExistence(timeout: 20), "answer written")
    sleep(1)
    try openHome()

    try openSettingsPage("API usage")
    sleep(1)
    tapIf(any("label BEGINSWITH 'By task'"), timeout: 5, "By task")
    sleep(1)
    var seen = ""
    let wanted = ["Transcription · Muse Voice Transcribe", "Summary · Meta Muse Ember", "Chat · Meta Muse Ember", "Tagging · Meta Muse Ember"]
    for _ in 0..<5 where !wanted.allSatisfy(seen.contains) {
      seen += shownText()
      app.swipeUp()
      sleep(1)
    }
    for row in wanted { check(seen.contains(row), "usage lists \(row)") }
    check(seen.contains(title), "usage names the recording")
    check(seen.contains("$"), "usage shows what it cost")
    check(!seen.contains("No API usage yet"), "usage is not empty")
    shot("usage")
    try openHome()
    checkOnlyTheMockWasAsked()
  }

  // MARK: - Steps

  private func openCloudHome() throws {
    try launchHome()
    try requireMockBuild()
    try useMeta(forSummaries: true)
  }

  private func since(_ date: Date) -> String { String(format: "%.1f s", Date().timeIntervalSince(date)) }

  private static func summary(_ overview: String, point: String, action: String) -> [String: Any] {
    ["overview": overview, "points": [point], "decisions": ["Hold the launch in March"],
     "actions": [["owner": "Mike", "text": action]], "gist": overview]
  }

  private func waitForAutoTag() {
    let count = ai.requests("tags").count
    _ = waitUntil("auto-tag", timeout: 8, every: 1) { self.ai.requests("tags").count > count || self.ai.requests("tags").last?.finishedAt != nil }
    sleep(1)
  }

  /// Looks without a pause: a fast phone shows some progress for only about a
  /// second, and waitForExistence first looks after one.
  private func seenSoon(_ words: String, timeout: TimeInterval) -> Bool {
    let end = Date().addingTimeInterval(timeout)
    let shown = text(words)
    repeat { if shown.exists { return true } } while Date() < end
    return false
  }

  private func waitForToastToGo(_ title: String) {
    _ = waitUntil("\(title) gone", timeout: 15, every: 1) { !self.text(title).exists }
  }

  private func confirmDialog(_ title: String, button labels: [String]) throws {
    guard text(title).waitForExistence(timeout: 8) else {
      check(false, "\(title) asks first")
      throw XCTSkip("no dialog \(title)")
    }
    sleep(1)
    for label in labels {
      let found = app.buttons.matching(NSPredicate(format: "label == %@", label))
      if found.count > 0 {
        found.element(boundBy: found.count - 1).tap()
        return
      }
    }
    check(false, "\(title) has \(labels.joined(separator: " or "))")
    throw XCTSkip("no button in \(title)")
  }

  private func type(_ question: String) throws {
    let field = try XCTUnwrap(firstExisting([app.textViews.firstMatch, app.textFields.firstMatch], timeout: 15), "No question field")
    field.tap()
    sleep(1)
    dismissKeyboardTip()
    field.typeText(question)
  }

  private func openSummaryTab() throws {
    try tapOrStop(buttonStarting("Summary, tab 1 of 3"), "Summary tab")
    sleep(1)
  }

  /// Opens the tray with [start] and goes through its steps to the end.
  private func writeSummary(_ start: String) throws {
    let opener = firstExisting([button(start), buttonStarting("\(start) ")], timeout: 5) ?? button(start)
    scrollTo(opener)
    try tapOrStop(opener, start)
    let write = buttonStarting("Summarize · ")
    for _ in 0..<3 where !write.waitForExistence(timeout: 2) {
      guard tapIf(button("Next"), timeout: 3, "Next") else { break }
      sleep(1)
    }
    // Retry of a failed summary may start without the tray.
    if write.exists {
      waitUntilSettled(write)
      write.tap()
    } else if start != "Retry" {
      check(false, "\(start): Summarize button")
      dumpTree("tray")
      throw XCTSkip("no Summarize button")
    }
  }

  /// "Thinking · 24 s" as drawn on the screen.
  private func thinkingSecondsOnScreen() -> Int? {
    guard let image = XCUIScreen.main.screenshot().image.cgImage else { return nil }
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    try? VNImageRequestHandler(cgImage: image).perform([request])
    for line in (request.results ?? []).compactMap({ $0.topCandidates(1).first?.string }) {
      if let match = line.range(of: #"(?<=Thinking).*?\d+(?= ?s)"#, options: .regularExpression) {
        return Int(line[match].filter(\.isNumber))
      }
    }
    return nil
  }

  /// Re-tag all, confirmed; returns how many recordings it says it will do.
  @discardableResult
  private func startRetagAll() throws -> Int {
    if !button("Re-tag all recordings").exists {
      try openHome()
      try openSettingsPage("Tags")
    }
    scrollTo(button("Re-tag all recordings"))
    try tapOrStop(button("Re-tag all recordings"), "Re-tag all recordings")
    let title = any("label MATCHES %@", "(?s).*Re-tag [0-9]+ recordings?\\?.*")
    guard check(title.waitForExistence(timeout: 8), "Re-tag all asks first") else { throw XCTSkip("no dialog") }
    let count = title.label.range(of: #"(?<=Re-tag )\d+"#, options: .regularExpression).flatMap { Int(title.label[$0]) } ?? 0
    try confirmDialog("Re-tag \(count) recording", button: ["Re-tag all"])
    return count
  }

  // MARK: Files

  private var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

  private func clearDocuments() {
    for file in (try? FileManager.default.contentsOfDirectory(at: documents, includingPropertiesForKeys: nil)) ?? []
    where ["zip", "wav"].contains(file.pathExtension) {
      try? FileManager.default.removeItem(at: file)
    }
  }

  /// The backup saved since this test began.
  private func newestZip() -> URL? {
    let date = { (u: URL) in (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }
    return ([documents] + onMyPhone)
      .flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] }
      .filter { $0.pathExtension == "zip" && $0.lastPathComponent.hasPrefix("holo_backup_") && date($0) >= checkStart }
      .max { date($0) < date($1) }
  }

  /// The top folder of On My iPhone, readable only on a simulator. There iOS
  /// opens this test's folder in the folder picker but hands holo the top one.
  private var onMyPhone: [URL] {
    #if targetEnvironment(simulator)
    let groups = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SIMULATOR_SHARED_RESOURCES_DIRECTORY"] ?? "/")
      .appendingPathComponent("Containers/Shared/AppGroup")
    return ((try? FileManager.default.contentsOfDirectory(at: groups, includingPropertiesForKeys: nil)) ?? [])
      .map { $0.appendingPathComponent("File Provider Storage") }
    #else
    return []
    #endif
  }

  /// A 48 kHz stereo WAV of noise, which no zip makes smaller.
  private func makeNoise(named name: String, megabytes: Int) throws {
    clearDocuments()
    let size = UInt32(megabytes * 1_000_000)
    var header = Data()
    func add(_ text: String) { header.append(Data(text.utf8)) }
    func add<T: FixedWidthInteger>(_ number: T) { withUnsafeBytes(of: number.littleEndian) { header.append(contentsOf: $0) } }
    add("RIFF"); add(size + 36); add("WAVEfmt "); add(UInt32(16)); add(UInt16(1)); add(UInt16(2))
    add(UInt32(48_000)); add(UInt32(192_000)); add(UInt16(4)); add(UInt16(16)); add("data"); add(size)
    let url = documents.appendingPathComponent(name)
    try header.write(to: url)
    let file = try FileHandle(forWritingTo: url)
    try file.seekToEnd()
    var block = Data(count: 1_000_000)
    block.withUnsafeMutableBytes { arc4random_buf($0.baseAddress, $0.count) }
    for _ in 0..<megabytes { try file.write(contentsOf: block) }
    try file.close()
  }

  /// Settings › Storage › Restore from backup, up to the picked file.
  private func startRestore(of zip: URL) throws {
    try openHome()
    try openSettingsPage("Storage")
    scrollTo(button("Restore from backup"))
    try tapOrStop(button("Restore from backup"), "Restore from backup")
    guard check(text("Restore from a backup?").waitForExistence(timeout: 8), "restore asks first") else { throw XCTSkip("no dialog") }
    check(shows("will be replaced with the backup", timeout: 2), "says what is replaced")
    try tapOrStop(button("Choose backup file"), "Choose backup file")
    try pickFile(named: zip.deletingPathExtension().lastPathComponent)
  }

  /// iOS's folder picker: this test's own folder under On My iPhone.
  private func pickRunnerFolder() throws {
    let open = { [self] in firstExisting([app.buttons["Open"], picker.buttons["Open"]], timeout: 5) }
    guard open() != nil else {
      check(false, "folder picker opens")
      dumpTree("folder_picker")
      throw XCTSkip("no folder picker")
    }
    let runner = NSPredicate(format: "label BEGINSWITH 'RunnerUITests'")
    // Recents, then the list of places, then the folders of On My iPhone.
    for place in ["Browse", "On My iPhone"] {
      let named = NSPredicate(format: "label == %@ OR label BEGINSWITH %@", place, "\(place),")
      let next = firstExisting([app.cells.matching(named).firstMatch, picker.cells.matching(named).firstMatch,
                                app.buttons.matching(named).firstMatch, picker.buttons.matching(named).firstMatch], timeout: 3)
      next?.tap()
      mark("folder picker: \(place)\(next == nil ? " not shown" : "")")
      sleep(2)
    }
    let folders = [app.cells.matching(runner).firstMatch, picker.cells.matching(runner).firstMatch]
    // The tab bar covers the lowest folders.
    let inReach = { folders.first { $0.exists && $0.isHittable && $0.frame.midY < self.app.frame.height * 0.8 } }
    for _ in 0..<6 where inReach() == nil { app.swipeUp(); sleep(1) }
    guard let folder = inReach() else {
      check(false, "this test's folder is in the folder picker")
      dumpTree("folder_picker")
      throw XCTSkip("no folder to save in")
    }
    // A tap while the list still slides doesn't open the folder.
    for _ in 0..<3 where folder.exists {
      waitUntilSettled(folder)
      folder.tap()
      sleep(2)
    }
    guard check(!folder.exists, "the folder opens in the folder picker") else { throw XCTSkip("folder didn't open") }
    try tapOrStop(try XCTUnwrap(open(), "No Open in the folder picker"), "Open (folder picker)")
  }
}
