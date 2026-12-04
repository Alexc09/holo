import Flutter
import Foundation
import UIKit
import os

/// Phone AI model downloads on iPhone, over the "holo/model_downloads"
/// channel: one background URLSession, so a download keeps going after holo
/// leaves the screen or is closed, and iOS hands the finished file back
/// (relaunching holo in the background if needed). Android fetches in Dart.
///
/// The Dart side (background_model_downloads.dart) keeps the same file
/// discipline as its own fetch: bytes go to `<file>.part`, resumed with an
/// HTTP Range request from the part's length; a finished file replaces or
/// extends the part and is renamed to `<file>` only at its expected size.
/// Each task carries its job (path, url, expected size, part length) in its
/// taskDescription, which survives a relaunch, so a later `start` for the
/// same file attaches to the running task instead of starting a second one.
///
/// - A failed or cancelled task's resume data is kept in `<file>.resume` and
///   used by the next start of that file (same url, part and cellular rule).
/// - Off screen, a dropped connection is retried here with its resume data
///   (`retries` times); on screen Dart's own quiet retries decide.
/// - Wi-Fi only unless the request allows cellular (the "Use mobile data"
///   switch when it started); a background session waits for a network.
final class ModelDownloads: NSObject, URLSessionDownloadDelegate {
  static let shared = ModelDownloads()
  static let sessionId = "com.holo.assistant.modelDownloads"

  private let log = Logger(subsystem: "com.holo.assistant", category: "ModelDownloads")
  private var channel: FlutterMethodChannel?
  /// Delegate callbacks and the start/cancel bookkeeping run here, one at a time.
  private let queue: OperationQueue = {
    let q = OperationQueue()
    q.maxConcurrentOperationCount = 1
    q.name = "holo.modelDownloads"
    return q
  }()
  private lazy var session: URLSession = {
    let config = URLSessionConfiguration.background(withIdentifier: ModelDownloads.sessionId)
    config.isDiscretionary = false
    config.sessionSendsLaunchEvents = true
    // Each request says whether it may use cellular (both must allow it).
    config.allowsCellularAccess = true
    config.waitsForConnectivity = true
    return URLSession(configuration: config, delegate: self, delegateQueue: queue)
  }()
  /// iOS's handler from handleEventsForBackgroundURLSession, called once
  /// every event is handled.
  private var backgroundEventsDone: (() -> Void)?
  private let activeLock = NSLock()
  private var appActive = false
  /// Tasks cancelled through `cancel`: their end is not a failure for Dart.
  private var cancelledTasks = Set<Int>()
  /// What didFinishDownloadingTo made of a task, reported when it completes.
  private var outcomes: [Int: [String: Any]] = [:]
  private var lastReport: [Int: (at: Date, bytes: Int64)] = [:]

  private static let reportEveryBytes: Int64 = 256 * 1024
  private static let reportEverySeconds: TimeInterval = 0.25
  private static let copyChunkBytes = 4 * 1024 * 1024

  /// Creates the session at launch, so events for tasks that ran while holo
  /// was closed are delivered.
  static func wake() {
    let me = shared
    _ = me.session
    let center = NotificationCenter.default
    center.addObserver(me, selector: #selector(becameActive), name: UIApplication.didBecomeActiveNotification, object: nil)
    center.addObserver(me, selector: #selector(resignedActive), name: UIApplication.willResignActiveNotification, object: nil)
  }

  static func setUp(messenger: FlutterBinaryMessenger) {
    let me = shared
    let channel = FlutterMethodChannel(name: "holo/model_downloads", binaryMessenger: messenger)
    me.channel = channel
    channel.setMethodCallHandler { call, result in me.handle(call, result) }
  }

  /// AppDelegate's handleEventsForBackgroundURLSession for this session.
  static func handleEvents(identifier: String, completionHandler: @escaping () -> Void) -> Bool {
    guard identifier == sessionId else { return false }
    shared.backgroundEventsDone = completionHandler
    _ = shared.session
    return true
  }

  @objc private func becameActive() { setActive(true) }
  @objc private func resignedActive() { setActive(false) }
  private func setActive(_ on: Bool) { activeLock.lock(); appActive = on; activeLock.unlock() }
  private var isActive: Bool { activeLock.lock(); defer { activeLock.unlock() }; return appActive }

  // MARK: Channel

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "start":
      guard let path = args["path"] as? String, let url = args["url"] as? String,
            let expected = (args["expected"] as? NSNumber)?.int64Value, URL(string: url) != nil
      else {
        result(FlutterError(code: "bad_args", message: "start needs path, url and expected", details: nil))
        return
      }
      let job = Job(
        path: path, url: url, expected: expected, have: 0,
        cellular: args["allowCellular"] as? Bool ?? false,
        userAgent: args["userAgent"] as? String ?? "holo",
        idleSeconds: (args["idleSeconds"] as? NSNumber)?.doubleValue ?? 60,
        retries: (args["retries"] as? NSNumber)?.intValue ?? 0)
      start(job) { answer in DispatchQueue.main.async { result(answer) } }
    case "cancel":
      guard let path = args["path"] as? String else { result(nil); return }
      cancel(path) { DispatchQueue.main.async { result(nil) } }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func send(_ method: String, _ args: [String: Any]) {
    DispatchQueue.main.async { self.channel?.invokeMethod(method, arguments: args) }
  }

  // MARK: Start, attach, cancel

  /// "attached" (a task for this file is running), "done" (the file is
  /// already there at its size) or "started".
  private func start(_ request: Job, answer: @escaping (Any) -> Void) {
    session.getAllTasks { tasks in
      self.queue.addOperation {
        if tasks.contains(where: { $0.state == .running && Job(task: $0)?.path == request.path }) {
          answer("attached")
          return
        }
        if Self.size(request.path) == request.expected {
          answer("done")
          return
        }
        let part = request.path + ".part"
        var job = request
        job.have = Self.size(part) ?? 0
        if job.have >= job.expected {
          try? FileManager.default.removeItem(atPath: part)
          job.have = 0
        }
        self.launch(job, resumeData: self.takeResume(for: job))
        answer("started")
      }
    }
  }

  /// On [queue]: starts [job]'s task, from [resumeData] when given.
  private func launch(_ job: Job, resumeData: Data?) {
    let task: URLSessionDownloadTask
    if let data = resumeData {
      task = session.downloadTask(withResumeData: data)
    } else {
      var req = URLRequest(url: URL(string: job.url)!)
      req.allowsCellularAccess = job.cellular
      req.timeoutInterval = job.idleSeconds
      req.setValue(job.userAgent, forHTTPHeaderField: "User-Agent")
      if job.have > 0 { req.setValue("bytes=\(job.have)-", forHTTPHeaderField: "Range") }
      task = session.downloadTask(with: req)
    }
    task.taskDescription = job.encoded
    task.resume()
  }

  private func cancel(_ path: String, done: @escaping () -> Void) {
    session.getAllTasks { tasks in
      self.queue.addOperation {
        let mine = tasks.compactMap { $0 as? URLSessionDownloadTask }
          .filter { $0.state == .running && Job(task: $0)?.path == path }
        guard !mine.isEmpty else { done(); return }
        let group = DispatchGroup()
        for task in mine {
          guard let job = Job(task: task) else { continue }
          self.cancelledTasks.insert(task.taskIdentifier)
          group.enter()
          task.cancel { data in
            self.queue.addOperation {
              if let data { self.keepResume(data, for: job) }
              group.leave()
            }
          }
        }
        group.notify(queue: .global()) { done() }
      }
    }
  }

  // MARK: Resume data (`<file>.resume`)

  private func keepResume(_ data: Data, for job: Job) {
    let dict: [String: Any] = ["url": job.url, "have": job.have, "cellular": job.cellular, "data": data]
    guard let plist = try? PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)
    else { return }
    // The folder is gone when the model was deleted: nothing to keep.
    try? plist.write(to: URL(fileURLWithPath: job.path + ".resume"), options: .atomic)
  }

  /// The kept resume data, when it was for this url, part length and
  /// cellular rule. Removed either way: one use only.
  private func takeResume(for job: Job) -> Data? {
    let file = job.path + ".resume"
    defer { try? FileManager.default.removeItem(atPath: file) }
    guard let plist = FileManager.default.contents(atPath: file),
          let dict = try? PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any],
          dict["url"] as? String == job.url,
          (dict["have"] as? NSNumber)?.int64Value == job.have,
          dict["cellular"] as? Bool == job.cellular
    else { return nil }
    return dict["data"] as? Data
  }

  // MARK: URLSessionDownloadDelegate (on [queue])

  func urlSession(
    _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
  ) {
    guard let job = Job(task: downloadTask) else { return }
    let id = downloadTask.taskIdentifier
    let now = Date()
    if let last = lastReport[id], totalBytesWritten - last.bytes < Self.reportEveryBytes,
       now.timeIntervalSince(last.at) < Self.reportEverySeconds {
      return
    }
    lastReport[id] = (now, totalBytesWritten)
    send("progress", ["path": job.path, "done": job.have + totalBytesWritten])
  }

  /// The file at [location] is deleted when this returns: it is moved now.
  func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
    guard let job = Job(task: downloadTask) else { return }
    outcomes[downloadTask.taskIdentifier] = place(location, job: job, response: downloadTask.response)
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    let id = task.taskIdentifier
    lastReport.removeValue(forKey: id)
    let outcome = outcomes.removeValue(forKey: id)
    let wasCancelled = cancelledTasks.remove(id) != nil
    guard let job = Job(task: task) else { return }
    if let error = error as NSError? {
      let resume = error.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
      // A cancel keeps its resume data itself; Dart already knows.
      if wasCancelled || error.code == NSURLErrorCancelled { return }
      log.error("download of \(job.url, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
      if let resume, job.retries > 0, !isActive {
        // Off screen: try again from where it stopped; Dart isn't running.
        var next = job
        next.retries -= 1
        launch(next, resumeData: resume)
        return
      }
      if let resume { keepResume(resume, for: job) }
      let fileError = error.code == NSURLErrorCannotCreateFile || error.code == NSURLErrorCannotWriteToFile
      send("failed", ["path": job.path, "kind": fileError ? "file" : "network", "message": error.localizedDescription])
      return
    }
    var answer = outcome ?? ["kind": "network", "message": "no file"]
    answer["path"] = job.path
    send(answer["kind"] == nil ? "finished" : "failed", answer)
  }

  func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
    DispatchQueue.main.async {
      self.backgroundEventsDone?()
      self.backgroundEventsDone = nil
    }
  }

  /// Moves a finished download into `<file>.part` (replacing it, or adding
  /// to it for a Range reply), then renames the part to `<file>` when it has
  /// the expected size. Empty on success, else {kind, message[, status]}.
  private func place(_ location: URL, job: Job, response: URLResponse?) -> [String: Any] {
    let fm = FileManager.default
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard status == 200 || status == 206 else {
      return ["kind": "http", "status": status, "message": "HTTP \(status)"]
    }
    let folder = (job.path as NSString).deletingLastPathComponent
    var isDir: ObjCBool = false
    // Deleted meanwhile: nothing to put back.
    guard fm.fileExists(atPath: folder, isDirectory: &isDir), isDir.boolValue else {
      return ["kind": "gone", "message": "folder deleted"]
    }
    let part = job.path + ".part"
    do {
      if status == 206 && job.have > 0 {
        guard Self.size(part) == job.have else {
          try? fm.removeItem(atPath: part)
          return ["kind": "size", "message": "the partial file changed"]
        }
        try Self.append(location, to: part)
      } else {
        try? fm.removeItem(atPath: part)
        try fm.moveItem(at: location, to: URL(fileURLWithPath: part))
      }
      let got = Self.size(part) ?? 0
      guard got == job.expected else {
        if got > job.expected { try? fm.removeItem(atPath: part) }
        return ["kind": "size", "message": "got \(got) of \(job.expected) bytes"]
      }
      try? fm.removeItem(atPath: job.path)
      try fm.moveItem(atPath: part, toPath: job.path)
      return [:]
    } catch {
      let nsError = error as NSError
      let noSpace = nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileWriteOutOfSpaceError
      return ["kind": noSpace ? "noSpace" : "file", "message": error.localizedDescription]
    }
  }

  private static func append(_ source: URL, to path: String) throws {
    let input = try FileHandle(forReadingFrom: source)
    defer { try? input.close() }
    let output = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
    defer { try? output.close() }
    try output.seekToEnd()
    while let chunk = try input.read(upToCount: copyChunkBytes), !chunk.isEmpty {
      try output.write(contentsOf: chunk)
    }
  }

  private static func size(_ path: String) -> Int64? {
    (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value
  }
}

/// One file's download, kept in its task's taskDescription.
private struct Job: Codable {
  var path: String
  var url: String
  var expected: Int64
  /// Bytes already in `<path>.part` when the task started (its Range start).
  var have: Int64
  var cellular: Bool
  var userAgent: String
  var idleSeconds: Double
  /// Quiet retries left while holo is off screen.
  var retries: Int

  init(path: String, url: String, expected: Int64, have: Int64, cellular: Bool, userAgent: String,
       idleSeconds: Double, retries: Int) {
    self.path = path
    self.url = url
    self.expected = expected
    self.have = have
    self.cellular = cellular
    self.userAgent = userAgent
    self.idleSeconds = idleSeconds
    self.retries = retries
  }

  init?(task: URLSessionTask) {
    guard let text = task.taskDescription, let data = text.data(using: .utf8),
          let job = try? JSONDecoder().decode(Job.self, from: data)
    else { return nil }
    self = job
    path = Self.inCurrentContainer(job.path)
  }

  /// iOS gives the app a new container folder (`…/Data/Application/<UUID>/`)
  /// on each reinstall and update, and a task can outlive that: [path] moved
  /// to the same place below the current container. Unchanged when it is
  /// already there or isn't in an app container.
  static func inCurrentContainer(_ path: String) -> String {
    let marker = "/Data/Application/"
    guard let at = path.range(of: marker) else { return path }
    let rest = path[at.upperBound...]
    guard let slash = rest.firstIndex(of: "/"), rest.distance(from: rest.startIndex, to: slash) == 36 else { return path }
    let home = NSHomeDirectory()
    guard home.contains(marker) else { return path }
    return home + String(rest[slash...])
  }

  var encoded: String {
    (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
  }
}
