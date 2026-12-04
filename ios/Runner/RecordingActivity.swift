import ActivityKit
import AVFAudio
import Flutter
import Foundation

/// The iPhone side of the "holo/recording_activity" channel: the Live
/// Activity (lock screen and Dynamic Island) shown while holo records, the
/// iPhone's version of Android's "Taking notes..." notification. Its
/// buttons come back to Dart as "action" with Android's button ids.
/// Also opens the holo:// links the widgets and the activity use.
final class RecordingActivity {
  private static var channel: FlutterMethodChannel?
  private static var holo: HoloChannel?
  private static var activity: Activity<RecordingActivityAttributes>?
  private static var dartReady = false
  private static var pendingActions: [String] = []
  /// A link that arrived before the channels existed (cold start).
  private static var pendingURL: URL?

  static func setUp(messenger: FlutterBinaryMessenger, holo: HoloChannel) {
    self.holo = holo
    let channel = FlutterMethodChannel(name: "holo/recording_activity", binaryMessenger: messenger)
    self.channel = channel
    channel.setMethodCallHandler { call, result in handle(call, result) }
    NotificationCenter.default.addObserver(
      forName: HoloRecordingActions.notification, object: nil, queue: .main
    ) { note in
      if let id = note.userInfo?["id"] as? String { send(id) }
    }
    // A recording never outlives holo's process (Android:
    // stopIfRestartedBySystem), so an activity left from one is stale.
    endAll()
    _ = HoloShared.linkToken
    if let url = pendingURL {
      pendingURL = nil
      open(url)
    }
  }

  private static func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "ready":
      saveLabels(args)
      dartReady = true
      let actions = pendingActions
      pendingActions = []
      actions.forEach(send)
      result(nil)
    case "start":
      result(start(args))
    case "update":
      update(args)
      result(nil)
    case "end":
      endAll()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private static func send(_ id: String) {
    guard let channel, dartReady else {
      pendingActions.append(id)
      return
    }
    channel.invokeMethod("action", arguments: id)
  }

  private static func state(_ args: [String: Any]) -> RecordingActivityAttributes.ContentState {
    let elapsed = (args["elapsedMs"] as? NSNumber)?.doubleValue ?? 0
    return .init(
      startedAt: Date().addingTimeInterval(-elapsed / 1000),
      paused: args["paused"] as? Bool ?? false,
      pausedText: args["pausedText"] as? String ?? "",
      toggleLabel: args["toggleLabel"] as? String ?? "")
  }

  /// True once iOS shows the activity; false when Live Activities are off
  /// for holo (Dart then keeps a plain notification).
  private static func start(_ args: [String: Any]) -> Bool {
    saveLabels(args)
    // The Record widget already started it (widgetRecord): take it over.
    if widgetActivityPending, let activity {
      widgetActivityPending = false
      Task { await activity.update(.init(state: state(args), staleDate: nil)) }
      return true
    }
    endAll()
    guard ActivityAuthorizationInfo().areActivitiesEnabled else { return false }
    let attributes = RecordingActivityAttributes(
      title: args["title"] as? String ?? "",
      stopLabel: args["stopLabel"] as? String ?? "",
      deleteLabel: args["deleteLabel"] as? String ?? "",
      openURL: HoloShared.link("recorder"))
    do {
      activity = try Activity.request(
        attributes: attributes, content: .init(state: state(args), staleDate: nil))
      return true
    } catch {
      NSLog("holo: Live Activity not started: \(error)")
      return false
    }
  }

  /// Dart calls this every second; the activity's own timer counts, so iOS
  /// only hears of a pause or resume.
  private static func update(_ args: [String: Any]) {
    guard let activity else { return }
    let next = state(args)
    let current = activity.content.state
    if next.paused == current.paused && next.toggleLabel == current.toggleLabel { return }
    Task { await activity.update(.init(state: next, staleDate: nil)) }
  }

  private static func endAll() {
    activity = nil
    widgetActivityPending = false
    for running in Activity<RecordingActivityAttributes>.activities {
      Task { await running.end(nil, dismissalPolicy: .immediate) }
    }
  }

  // MARK: Record widget (WidgetRecordIntent in HoloShared.swift)

  /// Labels Dart last sent ("ready" or "start"), kept across launches so
  /// the Record widget can start the activity before Dart is running.
  private static let labelsKey = "holo_activity_labels"
  /// An activity the Record widget started that Dart's "start" takes over.
  private static var widgetActivityPending = false

  /// Called at launch, before the Flutter engine exists.
  @MainActor
  static func setUpWidgetRecord() {
    HoloWidgetRecord.handler = { await widgetRecord() }
    HoloWidgetRecord.inForeground = { outcome in
      if outcome == .openAndToggle {
        // Same as the old holo://toggle link; queued until Dart is ready.
        if let holo { holo.toggleRecording() } else { pendingURL = HoloShared.link("toggle") }
      } else {
        send("rec_notification_pressed")
      }
    }
  }

  private static func saveLabels(_ args: [String: Any]) {
    let keys = ["title", "stopLabel", "deleteLabel", "pausedText", "toggleLabel"]
    let labels = args.filter { keys.contains($0.key) && $0.value is String }
    if labels.count == keys.count { UserDefaults.standard.set(labels, forKey: labelsKey) }
  }

  /// A Record widget tap, with holo possibly still in the background.
  /// Stop: hands Android's widget toggle to Dart (stop, save, transcribe).
  /// Start: only with the microphone allowed, Live Activities on and Dart
  /// ready; the Live Activity starts first, as iOS requires for recording
  /// from an AudioRecordingIntent, then Dart starts recording and takes the
  /// activity over. Anything else opens holo (see Outcome).
  @MainActor
  private static func widgetRecord() async -> HoloWidgetRecord.Outcome {
    let recording = !Activity<RecordingActivityAttributes>.activities.isEmpty
    var labels: [String: Any] = [:]
    if !recording {
      guard AVAudioApplication.shared.recordPermission == .granted else {
        NSLog("holo: widget record: microphone not allowed yet")
        return .openAndToggle
      }
      guard ActivityAuthorizationInfo().areActivitiesEnabled else {
        NSLog("holo: widget record: Live Activities off")
        return .openAndToggle
      }
      guard let saved = UserDefaults.standard.dictionary(forKey: labelsKey) else {
        NSLog("holo: widget record: no activity labels yet")
        return .openAndToggle
      }
      labels = saved
    }
    guard await waitForDart(seconds: 5), let holo else {
      NSLog("holo: widget record: Dart not ready in time")
      return .openAndToggle
    }
    if !recording {
      labels["elapsedMs"] = 0
      labels["paused"] = false
      guard start(labels) else { return .openAndToggle }
      widgetActivityPending = true
    }
    let answer = await askDart(holo, seconds: 10)
    NSLog("holo: widget record: Dart answered \(String(describing: answer))")
    switch answer {
    case true?:
      return .done
    case false?:
      endWidgetActivity()
      return .openAndToggle
    case nil:
      endWidgetActivity()
      return .openOnly
    }
  }

  @MainActor
  private static func waitForDart(seconds: Double) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while !(holo?.isDartReady ?? false) {
      if Date() > deadline { return false }
      try? await Task.sleep(nanoseconds: 100_000_000)
    }
    return true
  }

  /// Sends the toggle and waits for Dart's toggleDone (app.dart
  /// _onRecordToggle): true once it stopped or started recording, false
  /// when the start failed, nil when no answer came in time.
  @MainActor
  private static func askDart(_ holo: HoloChannel, seconds: Double) async -> Bool? {
    await withCheckedContinuation { (done: CheckedContinuation<Bool?, Never>) in
      var finished = false
      let finish: (Bool?) -> Void = { answer in
        if finished { return }
        finished = true
        holo.onToggleDone = nil
        done.resume(returning: answer)
      }
      holo.onToggleDone = { finish($0) }
      holo.toggleRecording()
      DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { finish(nil) }
    }
  }

  /// Ends the widget's activity if Dart never took it over (a running
  /// recording keeps its own).
  @MainActor
  private static func endWidgetActivity() {
    if widgetActivityPending { endAll() }
  }

  // MARK: holo:// links (widgets and the Live Activity)

  /// Handles a holo:// link; false for any other URL. Links without the
  /// shared token are ignored (a web page can't start the microphone).
  @discardableResult
  static func open(_ url: URL) -> Bool {
    guard url.scheme == "holo" else { return false }
    guard let holo else {
      pendingURL = url
      return true
    }
    let token = URLComponents(url: url, resolvingAgainstBaseURL: false)?
      .queryItems?.first { $0.name == "t" }?.value
    guard token == HoloShared.linkToken else { return true }
    switch url.host {
    case "toggle":
      holo.toggleRecording()
    case "recording":
      let id = String(url.path.dropFirst())
      if !id.isEmpty { holo.openRecording(id) }
    case "recorder":
      send("rec_notification_pressed")
    default:
      break
    }
    return true
  }
}
