import BackgroundTasks
import Flutter
import UIKit
import os

/// The iPhone side of the "holo/background_work" channel (Dart:
/// lib/core/services/ios_background_work.dart). Android keeps long jobs
/// (transcripts, summaries, tags, imports) and every cloud answer alive with a
/// foreground service;
/// here Dart's "start" ... "stop" span (any job registered) holds:
///
/// - one BGContinuedProcessingTask, submitted while holo is on
///   screen (Apple: the request must come from the foreground, from a
///   person's action; the user's tap that started the first job). iOS shows
///   its title, subtitle and progress in a Live Activity with a stop button.
///   Follow-on jobs (tags, summary after a transcript) start before the job
///   they follow ends, so they stay inside the same task. Brief work (an
///   answer; Dart sends `delaySeconds`) is often done in seconds, so its
///   task is submitted only once it has lasted that long, or as holo is
///   about to leave the screen, whichever comes first.
/// - always, a UIApplication background task, the only cover while the continued task waits to launch or for a job started with
///   holo off screen. iOS gives it about 30 seconds after leaving holo.
///
/// When iOS ends the continued task (the user's stop, or iOS needing the
/// resources), Dart gets "stopRequested" and stops every job as Android's
/// notification Stop does. Dart starts no new task until the stopped jobs
/// have ended. A swipe from the app switcher ends the task and the process
/// without telling us.
final class BackgroundWork: NSObject {
  static let channelName = "holo/background_work"
  private static var shared: BackgroundWork?
  private static let log = Logger(subsystem: "com.holo.assistant", category: "BackgroundWork")

  /// One line in AppDelegate.didInitializeImplicitFlutterEngine.
  static func setUp(messenger: FlutterBinaryMessenger) {
    shared = BackgroundWork(messenger: messenger)
  }

  private let channel: FlutterMethodChannel
  /// Dart has jobs: between "start" and "stop".
  private var holding = false
  /// iOS ended the continued task, until Dart's "stop" or next "start".
  private var stoppedByIos = false
  /// The launched BGContinuedProcessingTask.
  private var task: BGTask?
  /// Submitted, its launch handler not run yet.
  private var pendingId: String?
  private var backgroundTaskId: UIBackgroundTaskIdentifier = .invalid
  private var title = "holo"
  private var subtitle = ""
  /// The last progress the job text gave ("2 of 4", "42%"); nil until one does.
  private var fraction: Double?
  /// What iOS's bar shows; never goes back within one span.
  private var shownUnits: Int64 = 0
  /// When Dart's "start" began this span (the slow fill counts from here).
  private var heldSince = Date()
  /// Brief work whose task isn't submitted yet.
  private var isDelayed = false
  /// Submits it once it has lasted long enough.
  private var delayTimer: Timer?
  /// Moves the bar while no job text has given a number.
  private var fillTimer: Timer?

  /// Progress steps iOS gets (0.1%).
  private static let units: Int64 = 1000
  /// With no number from the job ("Summarizing…"), the bar fills slowly
  /// toward [fillCap]: about a quarter after a minute, half after three. Apple:
  /// iOS ends the tasks that show little or no progress first.
  private static let fillSeconds: Double = 180
  private static let fillCap: Double = 0.9

  private init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: BackgroundWork.channelName, binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
    // The last moment in the foreground: from the background iOS refuses
    // the continued task.
    NotificationCenter.default.addObserver(
      forName: UIApplication.willResignActiveNotification, object: nil, queue: .main
    ) { [weak self] _ in
      guard let self, self.isDelayed else { return }
      self.submitContinuedTask()
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "start":
      // Work that began after iOS stopped the last task is a new span.
      if stoppedByIos { finish() }
      let delaySeconds = read(call.arguments)
      if !holding { heldSince = Date() }
      holding = true
      beginFallback()
      submit(after: delaySeconds)
      result(true)
    case "update":
      let delaySeconds = read(call.arguments)
      // A long job joined brief work that was still waiting.
      if isDelayed, delaySeconds == 0 { submit(after: 0) }
      show()
      result(nil)
    case "stop":
      finish()
      result(nil)
    case "isRunning":
      result(holding && !stoppedByIos)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Takes over the title, subtitle and progress; returns `delaySeconds`.
  private func read(_ arguments: Any?) -> Double {
    guard let args = arguments as? [String: Any] else { return 0 }
    if let t = args["title"] as? String { title = t }
    if let s = args["subtitle"] as? String { subtitle = s }
    if let p = args["progress"] as? Double { fraction = min(max(p, 0), 1) }
    return (args["delaySeconds"] as? NSNumber)?.doubleValue ?? 0
  }

  // MARK: BGContinuedProcessingTask

  private func submit(after delaySeconds: Double) {
    guard delaySeconds > 0 else {
      stopDelay()
      submitContinuedTask()
      return
    }
    guard !isDelayed else { return }
    isDelayed = true
    delayTimer = Timer.scheduledTimer(withTimeInterval: delaySeconds, repeats: false) { [weak self] _ in
      self?.submitContinuedTask()
    }
  }

  private func stopDelay() {
    isDelayed = false
    delayTimer?.invalidate()
    delayTimer = nil
  }

  private func submitContinuedTask() {
    guard task == nil, pendingId == nil else { return }
    // Apple: submitted from the foreground. A job that starts with holo off
    // screen (follow-on work after the task ended) has only the fallback.
    guard UIApplication.shared.applicationState != .background else { return }
    // Info.plist permits "<bundle id>.work.*"; each submission gets its own
    // id, registered once (continued-processing registrations may come
    // after launch; a second registration of one id kills the app).
    let bundleId = Bundle.main.bundleIdentifier ?? "com.holo.assistant"
    let id = "\(bundleId).work.\(UUID().uuidString)"
    let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { [weak self] launched in
      self?.launched(launched, id: id)
    }
    guard registered else {
      BackgroundWork.log.error("continued task id not permitted: \(id, privacy: .public)")
      return
    }
    let request = BGContinuedProcessingTaskRequest(identifier: id, title: title, subtitle: subtitle)
    do {
      try BGTaskScheduler.shared.submit(request)
      pendingId = id
      stopDelay()
      BackgroundWork.log.info("continued task submitted")
    } catch {
      BackgroundWork.log.error("continued task not submitted: \(error.localizedDescription, privacy: .public)")
    }
  }

  private func launched(_ launchedTask: BGTask, id: String) {
    guard id == pendingId, holding, !stoppedByIos else {
      // The jobs ended (or iOS stopped them) before iOS launched it.
      launchedTask.setTaskCompleted(success: true)
      return
    }
    pendingId = nil
    task = launchedTask
    launchedTask.expirationHandler = { [weak self, weak launchedTask] in
      DispatchQueue.main.async {
        guard let self, let launchedTask else { return }
        self.expired(launchedTask)
      }
    }
    if let continued = launchedTask as? BGContinuedProcessingTask {
      continued.progress.totalUnitCount = BackgroundWork.units
    }
    BackgroundWork.log.info("continued task launched")
    show()
    startFill()
  }

  private func show() {
    guard let continued = task as? BGContinuedProcessingTask else { return }
    continued.updateTitle(title, subtitle: subtitle)
    showProgress()
  }

  /// The job's own number when it gave one, else the slow fill; never less
  /// than what the bar already shows.
  private func showProgress() {
    guard let continued = task as? BGContinuedProcessingTask else { return }
    let target: Double
    if let fraction {
      target = fraction
    } else {
      let seconds = Date().timeIntervalSince(heldSince)
      target = BackgroundWork.fillCap * (1 - exp(-seconds / BackgroundWork.fillSeconds))
    }
    shownUnits = max(shownUnits, Int64((target * Double(BackgroundWork.units)).rounded()))
    continued.progress.completedUnitCount = shownUnits
  }

  private func startFill() {
    fillTimer?.invalidate()
    fillTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
      guard let self, self.fraction == nil else { return }
      self.showProgress()
    }
  }

  private func stopFill() {
    fillTimer?.invalidate()
    fillTimer = nil
  }

  /// The user's stop in iOS's progress UI, or iOS ending the task.
  private func expired(_ expiredTask: BGTask) {
    guard task === expiredTask else { return }
    task = nil
    stopFill()
    expiredTask.setTaskCompleted(success: false)
    stoppedByIos = true
    BackgroundWork.log.info("continued task stopped by iOS")
    // The fallback stays until Dart's "stop", so the stopping jobs can put
    // back what was there.
    channel.invokeMethod("stopRequested", arguments: nil)
  }

  // MARK: Every iOS version: a short background task

  private func beginFallback() {
    guard backgroundTaskId == .invalid else { return }
    backgroundTaskId = UIApplication.shared.beginBackgroundTask(withName: "holo work") { [weak self] in
      self?.endFallback()
    }
  }

  private func endFallback() {
    guard backgroundTaskId != .invalid else { return }
    UIApplication.shared.endBackgroundTask(backgroundTaskId)
    backgroundTaskId = .invalid
  }

  /// Every job ended: the task ends as done and iOS removes its progress.
  private func finish() {
    if let id = pendingId {
      BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: id)
      pendingId = nil
    }
    task?.setTaskCompleted(success: true)
    task = nil
    stopDelay()
    stopFill()
    // The next span starts from an empty bar, not this one's last number.
    fraction = nil
    shownUnits = 0
    holding = false
    stoppedByIos = false
    endFallback()
  }
}
