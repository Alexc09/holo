import Flutter
import Foundation
import LiteRTLM
import Metal
import os

/// Phone AI text on iPhone: one prompt on a local .litertlm model (the same
/// files Android downloads) with Google's LiteRT-LM Swift API, pinned to
/// 0.19.1 like Android, over the "holo/local_llm" channel. The iPhone side of
/// android/.../LocalLlm.kt: same methods, same answers.
///
/// - Every job gets a fresh Engine and Conversation, released after it:
///   LiteRT-LM 0.19.1 carries state between conversations on one engine
///   (#3165).
/// - CPU only, with the user's thread count (FP32, the CPU's default). The
///   GPU is not offered on iPhone until it is tested on a real iPhone:
///   gpuStatus says so ("iphoneNotTested"), and a "gpu" request runs on the CPU
///   without counting as a GPU failure.
/// - The XNNPack weight cache lives in Caches; it is written only with the
///   model's size + 1 GB free (TFLite aborts when that write hits a full
///   disk); one already written is always used.
/// - iOS has no separate process for the model: a native crash ends holo. A
///   "job running" marker is written before the engine loads and removed once
///   the answer is back. Still there at the next start: the job never
///   returned, kept as "lastJobStopped" for Dart to read (takeStoppedJob).
/// - A job starts only while iOS still lets holo use `minFreeMemoryMB`
///   (os_proc_available_memory); past its limit iOS ends the app.
/// - Cancel ends the message being written; the job returns {text: "",
///   cancelled: true}.
final class LocalLlm {
  private static var shared: LocalLlm?

  static func setUp(messenger: FlutterBinaryMessenger) {
    let llm = shared ?? LocalLlm()
    shared = llm
    let channel = FlutterMethodChannel(name: "holo/local_llm", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in llm.handle(call, result) }
  }

  private let log = Logger(subsystem: "com.holo.assistant", category: "LocalLlm")
  private let worker = DispatchQueue(label: "holo-local-llm")
  private let lock = NSLock()
  private let stateDir: URL
  private let cacheDir: URL
  private var runningCall: Int64?
  private var cancelledCalls = Set<Int64>()
  private var active: Conversation?

  private var marker: URL { stateDir.appendingPathComponent("job_running") }
  private var stopped: URL { stateDir.appendingPathComponent("last_job_stopped") }

  private init() {
    let fm = FileManager.default
    let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    stateDir = support.appendingPathComponent("local_llm", isDirectory: true)
    cacheDir = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    try? fm.createDirectory(at: stateDir, withIntermediateDirectories: true)
    // A marker left by the last run: its job never returned (a crash, or iOS
    // ended holo for memory; iOS doesn't say which).
    if fm.fileExists(atPath: marker.path) {
      try? fm.removeItem(at: stopped)
      try? fm.moveItem(at: marker, to: stopped)
    }
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "gpuStatus":
      result(gpuStatus())
    case "generate":
      let id = (args["callId"] as? NSNumber)?.int64Value
      worker.async {
        self.lock.withLock { self.runningCall = id }
        let answer: Any
        do {
          answer = try self.generate(args)
        } catch let e as JobError {
          self.log.error("\(e.message, privacy: .public)")
          answer = FlutterError(code: e.code, message: e.message, details: nil)
        } catch {
          self.log.error("\(String(describing: error), privacy: .public)")
          answer = FlutterError(code: "local_llm", message: String(describing: error), details: nil)
        }
        self.lock.withLock {
          self.runningCall = nil
          if let id { self.cancelledCalls = self.cancelledCalls.filter { $0 > id } }
        }
        DispatchQueue.main.async { result(answer) }
      }
    case "cancel":
      if let id = (args["callId"] as? NSNumber)?.int64Value {
        let (isRunning, conversation): (Bool, Conversation?) = lock.withLock {
          cancelledCalls.insert(id)
          return id == runningCall ? (true, active) : (false, nil)
        }
        try? conversation?.cancel()
        // The user stopped it: holo closing while it winds down is nothing
        // to tell at the next start.
        if isRunning { try? FileManager.default.removeItem(at: marker) }
      }
      result(nil)
    case "dropCaches":
      // A deleted model: its XNNPack caches go. On the worker, so it waits
      // for a job in progress and never deletes a cache in use.
      let file = args["file"] as? String ?? ""
      worker.async {
        let n = file.isEmpty ? 0 : self.dropCaches(file, keep: nil)
        DispatchQueue.main.async { result(n) }
      }
    case "clearCrash":
      try? FileManager.default.removeItem(at: stopped)
      result(nil)
    case "takeStoppedJob":
      // The model file of a job the last run never finished, once.
      let name = try? String(contentsOf: stopped, encoding: .utf8)
      try? FileManager.default.removeItem(at: stopped)
      result(name)
    case "availableMemory":
      result(Int64(os_proc_available_memory()))
    case "performanceCores":
      result(Self.sysctlInt("hw.perflevel0.logicalcpu"))
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Deletes the XNNPack caches (<file>_<mtime s>_<size>.xnnpack_cache) of
  /// the model file [fileName], except [keep]. Only on [worker]: no job runs
  /// meanwhile, so no cache in use goes. Returns how many went.
  private func dropCaches(_ fileName: String, keep: String?) -> Int {
    let fm = FileManager.default
    let prefix = fileName + "_"
    let suffix = ".xnnpack_cache"
    var n = 0
    for f in (try? fm.contentsOfDirectory(atPath: cacheDir.path)) ?? [] {
      guard f.hasPrefix(prefix), f.hasSuffix(suffix), f != keep else { continue }
      let middle = f.dropFirst(prefix.count).dropLast(suffix.count).split(separator: "_")
      guard middle.count == 2, middle.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else { continue }
      if (try? fm.removeItem(at: cacheDir.appendingPathComponent(f))) != nil { n += 1 }
    }
    return n
  }

  /// {available: false, reason: "iphoneNotTested"} plus what the page names:
  /// the GPU (Metal device name), the phone model and the core counts.
  private func gpuStatus() -> [String: Any?] {
    [
      "available": false,
      "reason": "iphoneNotTested",
      "renderer": MTLCreateSystemDefaultDevice()?.name,
      "openClVersion": nil,
      "socModel": nil,
      "hardware": Self.sysctlString("hw.machine"),
      "cpuCores": ProcessInfo.processInfo.activeProcessorCount,
      "fastCores": Self.sysctlInt("hw.perflevel0.logicalcpu"),
    ]
  }

  private var cancelRequested: Bool {
    lock.withLock { runningCall.map { cancelledCalls.contains($0) } ?? false }
  }

  private struct JobError: Error {
    let code: String
    let message: String
  }

  private static let cancelledReply: [String: Any?] = [
    "text": "", "cancelled": true, "backend": nil, "fellBackToCpu": false, "gpuError": nil,
  ]

  /// args as LocalLlm.kt: modelPath, backend, threads, maxTokens, prompt,
  /// system, maxOutput, callId; plus minFreeMemoryMB (iPhone).
  private func generate(_ args: [String: Any]) throws -> [String: Any?] {
    guard let modelPath = args["modelPath"] as? String, let prompt = args["prompt"] as? String else {
      throw JobError(code: "local_llm", message: "modelPath and prompt are needed")
    }
    let system = args["system"] as? String
    let maxOutput = (args["maxOutput"] as? NSNumber)?.intValue
    let threads = (args["threads"] as? NSNumber)?.intValue ?? 0
    let requested = (args["maxTokens"] as? NSNumber)?.intValue
    if cancelRequested { return Self.cancelledReply }

    // 0 means iOS gave no figure (the simulator): no check.
    let free = os_proc_available_memory()
    if let mb = (args["minFreeMemoryMB"] as? NSNumber)?.intValue, free > 0, free < mb << 20 {
      throw JobError(
        code: "low_memory",
        message: "Only \(free >> 20) MB of memory free for holo; the model needs \(mb) MB")
    }

    let fileCtx = ModelInfo(modelPath: modelPath)?.maxContextTokens()
    var maxTokens = requested
    if let r = requested, let c = fileCtx, c > 0, c < r { maxTokens = c }

    // LiteRT-LM names the cache <file>_<mtime s>_<size>.xnnpack_cache.
    let fm = FileManager.default
    let attrs = try? fm.attributesOfItem(atPath: modelPath)
    let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
    let mtime = Int64((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)
    let name = (modelPath as NSString).lastPathComponent
    let cached = cacheDir.appendingPathComponent("\(name)_\(mtime)_\(size).xnnpack_cache")
    // Caches of an older file of this model (another mtime or size) are
    // never read again: they go.
    _ = dropCaches(name, keep: cached.lastPathComponent)
    let cachedSize = ((try? fm.attributesOfItem(atPath: cached.path))?[.size] as? NSNumber)?.int64Value ?? 0
    let freeDisk = (try? cacheDir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
      .volumeAvailableCapacityForImportantUsage ?? 0
    let useCache = cachedSize > 0 || freeDisk > size + (1 << 30)

    let config = try EngineConfig(
      modelPath: modelPath,
      backend: .cpu(threadCount: threads > 0 ? threads : nil),
      maxNumTokens: maxTokens,
      cacheDir: useCache ? cacheDir.path : ":nocache",
      activationDataType: .float32)

    try? name.write(to: marker, atomically: true, encoding: .utf8)
    defer { try? fm.removeItem(at: marker) }
    // Cancelled just before the marker was written.
    if cancelRequested { return Self.cancelledReply }

    let started = Date()
    var loadSec = 0.0
    var wallSec = 0.0
    var text = ""
    var failure: Error?
    var wasCancelled = false
    let done = DispatchSemaphore(value: 0)
    Task.detached {
      do {
        let engine = Engine(engineConfig: config)
        try await engine.initialize()
        loadSec = Date().timeIntervalSince(started)
        if self.cancelRequested { wasCancelled = true; done.signal(); return }
        // Greedy, as in training and every eval; never another sampler.
        let conversation: Conversation
        do {
          let greedy = try SamplerConfig(topK: 1, topP: 1.0, temperature: 1.0, seed: 0)
          conversation = try await engine.createConversation(
            with: ConversationConfig(
              systemMessage: system.map { Message($0, role: .system) }, samplerConfig: greedy))
        } catch {
          throw JobError(code: "greedy_refused", message: "Greedy decoding refused: \(error)")
        }
        self.lock.withLock { self.active = conversation }
        defer { self.lock.withLock { self.active = nil } }
        if self.cancelRequested { wasCancelled = true; done.signal(); return }
        let t1 = Date()
        for try await chunk in conversation.sendMessageStream(Message(prompt), maxOutputTokens: maxOutput) {
          // Text parts only, joined as they come (Contents.toString would put
          // a space between parts of one chunk).
          for case .text(let part) in chunk.contents.contents { text += part }
        }
        wallSec = Date().timeIntervalSince(t1)
      } catch {
        failure = error
      }
      done.signal()
    }
    done.wait()
    if wasCancelled || cancelRequested { return Self.cancelledReply }
    if let failure { throw failure }
    return [
      "text": text,
      "backend": "cpu",
      "fellBackToCpu": false,
      "gpuError": nil,
      "loadSec": loadSec,
      "wallSec": wallSec,
      "cacheUsed": useCache,
    ]
  }

  private static func sysctlInt(_ name: String) -> Int? {
    var value: Int32 = 0
    var size = MemoryLayout<Int32>.size
    return sysctlbyname(name, &value, &size, nil, 0) == 0 && value > 0 ? Int(value) : nil
  }

  private static func sysctlString(_ name: String) -> String? {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
    var bytes = [CChar](repeating: 0, count: size)
    guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return nil }
    return String(cString: bytes)
  }
}
