import Flutter
import Foundation
import UIKit

/// One pick's files, copied from where they are stored into
/// <Caches>/picked/<n>/<name> (Android: MainActivity onDocumentsPicked). The
/// picker hands holo the files in place, so the copy can say how far it is
/// and be cancelled, also while iCloud Drive still downloads a file.
///
/// Dart's DocumentPicker hears `onPickCopying` {total}, then `onPickProgress`
/// {copied, total}; the result is [{name, size, path}], or an error with
/// Android's codes: CANCELLED, NO_SPACE or COPY_FAILED, details {name,
/// needed, free}. After an error nothing of the copy is left.
final class PickedFileCopy {
  private struct Cancelled: Error {}
  private struct NoSpace: LocalizedError {
    var errorDescription: String? { "No space left on device" }
  }

  private static let blockBytes = 1 << 18
  private static let secondsBetweenReports: TimeInterval = 0.2

  private let urls: [URL]
  private let freeBytes: () -> Int64?
  /// Both are called on the main thread.
  private let tell: (_ method: String, _ arguments: [String: Any]) -> Void
  private let done: (Any) -> Void

  /// Guards [isCancelled] and [coordinator]: Cancel comes from the main thread.
  private let lock = NSLock()
  private var isCancelled = false
  private var coordinator: NSFileCoordinator?

  private var copied: Int64 = 0
  private var needed: Int64?
  private var currentName: String?
  private var reportedAt = Date.distantPast

  init(
    urls: [URL], freeBytes: @escaping () -> Int64?,
    tell: @escaping (_ method: String, _ arguments: [String: Any]) -> Void,
    done: @escaping (Any) -> Void
  ) {
    self.urls = urls
    self.freeBytes = freeBytes
    self.tell = tell
    self.done = done
  }

  /// Copies off the main thread; [done] gets the result on it.
  func start() {
    // A few seconds more when holo is left, so iOS doesn't suspend it in the
    // middle of a coordinated read. A longer copy goes on when holo is back.
    var background = UIBackgroundTaskIdentifier.invalid
    let endBackground = {
      guard background != .invalid else { return }
      UIApplication.shared.endBackgroundTask(background)
      background = .invalid
    }
    background = UIApplication.shared.beginBackgroundTask(withName: "holo file copy") { endBackground() }
    DispatchQueue.global(qos: .userInitiated).async {
      let answer = self.copyAll()
      DispatchQueue.main.async {
        endBackground()
        self.done(answer)
      }
    }
  }

  /// Stops at the next block, or ends the wait for iCloud's download.
  func cancel() {
    lock.lock()
    isCancelled = true
    let waiting = coordinator
    lock.unlock()
    waiting?.cancel()
  }

  private func copyAll() -> Any {
    let opened = urls.filter { $0.startAccessingSecurityScopedResource() }
    defer { opened.forEach { $0.stopAccessingSecurityScopedResource() } }
    let sizes = urls.map { (try? $0.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init) }
    needed = sizes.contains(nil) ? nil : sizes.reduce(0) { $0 + ($1 ?? 0) }
    say("onPickCopying", ["total": needed])
    var folders: [URL] = []
    do {
      if let needed, let free = freeBytes(), needed > free { throw NoSpace() }
      let root = try FileManager.default
        .url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        .appendingPathComponent("picked", isDirectory: true)
      return try urls.map { url -> [String: Any] in
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        folders.append(folder)
        let name = url.lastPathComponent
        currentName = name
        let target = folder.appendingPathComponent(name)
        let size = try coordinatedCopy(of: url, to: target)
        return ["name": name, "size": size, "path": target.path]
      }
    } catch {
      for folder in folders { try? FileManager.default.removeItem(at: folder) }
      if error is Cancelled {
        return FlutterError(code: "CANCELLED", message: "The copy was cancelled", details: nil)
      }
      return FlutterError(
        code: PickedFileCopy.isNoSpace(error) ? "NO_SPACE" : "COPY_FAILED",
        message: error.localizedDescription,
        details: PickedFileCopy.channelMap(["name": currentName, "needed": needed, "free": freeBytes()]))
    }
  }

  /// A coordinated read: a file still in iCloud (or another app's cloud) is
  /// downloaded first, and nobody writes to it meanwhile.
  private func coordinatedCopy(of url: URL, to target: URL) throws -> Int64 {
    let reader = NSFileCoordinator()
    lock.lock()
    let isOver = isCancelled
    if !isOver { coordinator = reader }
    lock.unlock()
    if isOver { throw Cancelled() }
    defer {
      lock.lock()
      coordinator = nil
      lock.unlock()
    }
    var refused: NSError?
    var copy: Result<Int64, Error>?
    reader.coordinate(readingItemAt: url, options: [], error: &refused) { readable in
      copy = Result { try self.copyBlocks(from: readable, to: target) }
    }
    if let copy { return try copy.get() }
    try checkCancelled()
    throw refused ?? CocoaError(.fileReadUnknown)
  }

  private func copyBlocks(from source: URL, to target: URL) throws -> Int64 {
    let input = try FileHandle(forReadingFrom: source)
    defer { try? input.close() }
    try Data().write(to: target, options: .withoutOverwriting)
    let output = try FileHandle(forWritingTo: target)
    defer { try? output.close() }
    var size: Int64 = 0
    var isAtEnd = false
    while !isAtEnd {
      try checkCancelled()
      // Each block is freed at once, not when the whole copy ends.
      try autoreleasepool {
        guard let block = try input.read(upToCount: PickedFileCopy.blockBytes), !block.isEmpty else {
          isAtEnd = true
          return
        }
        try output.write(contentsOf: block)
        size += Int64(block.count)
        copied += Int64(block.count)
      }
      if Date().timeIntervalSince(reportedAt) >= PickedFileCopy.secondsBetweenReports {
        reportedAt = Date()
        say("onPickProgress", ["copied": copied, "total": needed])
      }
    }
    return size
  }

  private func checkCancelled() throws {
    lock.lock()
    defer { lock.unlock() }
    if isCancelled { throw Cancelled() }
  }

  private func say(_ method: String, _ arguments: [String: Any?]) {
    DispatchQueue.main.async { self.tell(method, PickedFileCopy.channelMap(arguments)) }
  }

  /// Without the values that aren't known: Dart reads a missing one as null.
  private static func channelMap(_ values: [String: Any?]) -> [String: Any] {
    values.compactMapValues { $0 }
  }

  /// A full disk, anywhere in the chain of causes.
  private static func isNoSpace(_ error: Error) -> Bool {
    if error is NoSpace { return true }
    var next: NSError? = error as NSError
    while let cause = next {
      if cause.domain == NSCocoaErrorDomain, cause.code == NSFileWriteOutOfSpaceError { return true }
      if cause.domain == NSPOSIXErrorDomain, cause.code == Int(ENOSPC) { return true }
      next = cause.userInfo[NSUnderlyingErrorKey] as? NSError
    }
    return false
  }
}
