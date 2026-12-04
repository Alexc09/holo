// Compiled into both Runner and the HoloWidgets extension: the Live
// Activity's data, its buttons (App Intents) and the links the widgets open.
// No wording here: labels come from Dart (Live Activity) or the extension's
// Localizable.strings (widget gallery).

import ActivityKit
import AppIntents
import Foundation

/// The App Group holo and its widgets share (home_widget's saved data and
/// the link token).
enum HoloShared {
  static let appGroup = "group.com.holo.assistant"
  static var defaults: UserDefaults? { UserDefaults(suiteName: appGroup) }

  /// A secret only holo and its widgets know. Every holo:// link carries
  /// it, so a web page or another app can't start the microphone through
  /// holo://toggle (Android: IntentToken).
  static var linkToken: String {
    let key = "holo_link_token"
    if let token = defaults?.string(forKey: key), !token.isEmpty { return token }
    let token = UUID().uuidString
    defaults?.set(token, forKey: key)
    return token
  }

  /// holo://toggle, holo://recorder, holo://recording/<id>.
  static func link(_ path: String) -> URL {
    var parts = URLComponents()
    parts.scheme = "holo"
    parts.host = path
    parts.queryItems = [URLQueryItem(name: "t", value: linkToken)]
    return parts.url!
  }

  static func recordingLink(_ id: String) -> URL {
    var parts = URLComponents(url: link("recording"), resolvingAgainstBaseURL: false)!
    parts.path = "/" + id
    return parts.url!
  }
}

/// The recording Live Activity (Android: the "Taking notes..." notification).
struct RecordingActivityAttributes: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    /// When the timer would have started with no pauses (now - elapsed).
    var startedAt: Date
    var paused: Bool
    /// Shown instead of the running timer while paused ("Paused  01:23").
    var pausedText: String
    /// "Pause" or "Resume".
    var toggleLabel: String
  }

  var title: String
  var stopLabel: String
  var deleteLabel: String
  /// Tapping the activity opens the recorder (Android: notification tap).
  var openURL: URL
}

/// A Live Activity button reached the app: Runner's RecordingActivity hands
/// [id] to Dart, the same ids Android's notification buttons send.
enum HoloRecordingActions {
  static let notification = Notification.Name("holo.recordingAction")

  static func send(_ id: String) {
    NotificationCenter.default.post(name: notification, object: nil, userInfo: ["id": id])
  }
}

// The buttons run in holo's own process (LiveActivityIntent), where Dart
// handles them like Android's notification buttons (rec_toggle, rec_stop,
// rec_delete in recording_notification.dart). They are not offered in
// Shortcuts, so their titles are never shown.

struct RecordingToggleIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Pause or resume recording"
  static let isDiscoverable = false
  func perform() async throws -> some IntentResult {
    HoloRecordingActions.send("rec_toggle")
    return .result()
  }
}

struct RecordingStopIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Stop recording"
  static let isDiscoverable = false
  func perform() async throws -> some IntentResult {
    HoloRecordingActions.send("rec_stop")
    return .result()
  }
}

struct RecordingDeleteIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Delete recording"
  static let isDiscoverable = false
  func perform() async throws -> some IntentResult {
    HoloRecordingActions.send("rec_delete")
    return .result()
  }
}

// MARK: Record widget

/// The Record widget's button. iOS runs it in holo's process, started in the
/// background if needed (AudioRecordingIntent), so a tap can start or stop
/// recording without bringing holo forward. Runner's RecordingActivity does
/// the work through [HoloWidgetRecord.handler]; whenever it can't (no
/// microphone permission yet, Live Activities off, Dart not ready in time,
/// recording failed to start), holo comes to the front and handles the tap
/// as the old holo://toggle link did, so a tap never silently does nothing.
struct WidgetRecordIntent: AudioRecordingIntent, LiveActivityIntent {
  static let title: LocalizedStringResource = "Start or stop recording"
  static let isDiscoverable = false
  static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]

  @MainActor
  func perform() async throws -> some IntentResult {
    guard let handler = HoloWidgetRecord.handler else {
      // Not in holo's process (the widget extension): open holo instead.
      NSLog("holo: widget record ran outside holo, opening holo")
      try await continueInForeground(nil, alwaysConfirm: false)
      return .result()
    }
    let outcome = await handler()
    NSLog("holo: widget record outcome \(outcome)")
    guard outcome != .done else { return .result() }
    try await continueInForeground(nil, alwaysConfirm: false)
    HoloWidgetRecord.inForeground?(outcome)
    return .result()
  }
}

/// How Runner's RecordingActivity answers a Record widget tap.
enum HoloWidgetRecord {
  enum Outcome {
    /// Recording started (with its Live Activity) or stopped in the background.
    case done
    /// Nothing reached Dart: open holo and toggle there.
    case openAndToggle
    /// Dart has the tap but didn't answer in time: open holo, toggle no more.
    case openOnly
  }

  /// Set by Runner when holo launches; nil in the widget extension.
  @MainActor static var handler: (() async -> Outcome)?
  /// Runs once holo is in front for an outcome other than [Outcome.done].
  @MainActor static var inForeground: ((Outcome) -> Void)?
}
