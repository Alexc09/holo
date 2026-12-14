import Flutter
import UIKit
import UniformTypeIdentifiers
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var holoChannel: HoloChannel?
  /// A job notification tapped before the channel existed (cold start).
  private var pendingRecordingId: String?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Set before launch ends, so a tap that cold-starts holo reaches us.
    // FlutterAppDelegate forwards notification calls to plugins
    // (flutter_foreground_task); holo's own job notifications are handled here.
    UNUserNotificationCenter.current().delegate = self
    RecordingActivity.setUpWidgetRecord()
    ModelDownloads.wake()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = HoloChannel(messenger: engineBridge.applicationRegistrar.messenger())
    holoChannel = channel
    BackgroundWork.setUp(messenger: engineBridge.applicationRegistrar.messenger())
    LocalLlm.setUp(messenger: engineBridge.applicationRegistrar.messenger())
    ModelDownloads.setUp(messenger: engineBridge.applicationRegistrar.messenger())
    RecordingActivity.setUp(messenger: engineBridge.applicationRegistrar.messenger(), holo: channel)
    if let id = pendingRecordingId {
      pendingRecordingId = nil
      channel.openRecording(id)
    }
  }

  /// Phone AI model downloads finished or failed while holo was away.
  override func application(
    _ application: UIApplication,
    handleEventsForBackgroundURLSession identifier: String,
    completionHandler: @escaping () -> Void
  ) {
    if !ModelDownloads.handleEvents(identifier: identifier, completionHandler: completionHandler) {
      super.application(application, handleEventsForBackgroundURLSession: identifier, completionHandler: completionHandler)
    }
  }

  // MARK: Job notifications (Android: MainActivity OPEN_RECORDING intent)

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    guard HoloChannel.isJob(notification) else {
      super.userNotificationCenter(center, willPresent: notification, withCompletionHandler: completionHandler)
      return
    }
    // Dart posts only while holo is off screen; if it comes back meanwhile,
    // show it as Android would.
    completionHandler([.banner, .list, .sound])
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    guard HoloChannel.isJob(response.notification) else {
      super.userNotificationCenter(center, didReceive: response, withCompletionHandler: completionHandler)
      return
    }
    // Without a recording the tap just brings holo forward.
    if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
       let id = HoloChannel.recordingId(of: response.notification) {
      if let channel = holoChannel {
        channel.openRecording(id)
      } else {
        pendingRecordingId = id
      }
    }
    completionHandler()
  }
}

/// The iPhone side of the "holo/hotkey" channel (Android: MainActivity.kt).
/// Every method the Dart code calls gets an answer, so none throws
/// MissingPluginException. Android-only ones (keep-alive, splash theme,
/// widget toggle, restart) do nothing.
final class HoloChannel: NSObject, UIDocumentPickerDelegate {
  private let channel: FlutterMethodChannel
  private var pendingPick: FlutterResult?
  /// Dart's handler is registered ("dartReady"); until then a tapped
  /// notification's recording waits here (MainActivity.deliverPending).
  private var dartReady = false
  private var pendingRecordingId: String?

  static let jobPrefix = "holo.job."
  static let recordingIdKey = "holoRecordingId"

  /// A job notification holo posted (not another plugin's).
  static func isJob(_ notification: UNNotification) -> Bool {
    notification.request.identifier.hasPrefix(jobPrefix)
  }

  /// The recording a job notification opens, if it names one.
  static func recordingId(of notification: UNNotification) -> String? {
    notification.request.content.userInfo[recordingIdKey] as? String
  }

  /// A widget's record button (Android: HOTKEY_TOGGLE), now or once Dart is ready.
  private var pendingToggle = false
  var isDartReady: Bool { dartReady }
  /// Dart's answer to a toggle (toggleDone): true = stopped, or started and
  /// may hide (RecordingActivity.widgetRecord waits for it).
  var onToggleDone: ((Bool) -> Void)?
  func toggleRecording() {
    if dartReady { channel.invokeMethod("onHotkeyToggle", arguments: nil) } else { pendingToggle = true }
  }

  /// Opens a recording in Dart now, or once Dart says it is ready.
  func openRecording(_ id: String) {
    if dartReady {
      channel.invokeMethod("onOpenRecording", arguments: id)
    } else {
      pendingRecordingId = id
    }
  }

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "holo/hotkey", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result)
    }
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "androidVersion":
      result("iOS \(UIDevice.current.systemVersion)")
    case "sendEmail":
      guard let uri = args["uri"] as? String, let url = URL(string: uri) else {
        result(false)
        return
      }
      UIApplication.shared.open(url) { opened in result(opened) }
    case "pickDocuments":
      pickDocuments(
        type: args["type"] as? String ?? "*/*",
        mimeTypes: args["mimeTypes"] as? [String],
        multiple: args["multiple"] as? Bool ?? false,
        result: result)
    case "dartReady":
      dartReady = true
      if let id = pendingRecordingId {
        pendingRecordingId = nil
        channel.invokeMethod("onOpenRecording", arguments: id)
      }
      if pendingToggle { pendingToggle = false; channel.invokeMethod("onHotkeyToggle", arguments: nil) }
      result(nil)
    case "postJobNotification":
      postJobNotification(
        id: (args["id"] as? NSNumber)?.intValue ?? 0,
        title: args["title"] as? String ?? "holo",
        text: args["text"] as? String ?? "",
        recordingId: args["recordingId"] as? String)
      result(nil)
    case "openNotificationSettings":
      guard let url = URL(string: UIApplication.openNotificationSettingsURLString) else {
        result(false)
        return
      }
      UIApplication.shared.open(url) { opened in result(opened) }
    case "toggleDone":
      onToggleDone?(call.arguments as? Bool ?? false)
      result(nil)
    case "restartApp":
      result(false)
    case "getFreeSpace":
      result(freeSpace())
    case "pickExportFolder":
      pickFolder(initial: (args["initialUri"] as? String).flatMap(resolveFolder)) { url in
        result(url.map { ["uri": $0.path, "name": self.folderName($0)] })
      }
    case "exportFolderName":
      result((args["uri"] as? String).flatMap(reachableFolderName))
    case "writeExportFile":
      writeExportFile(
        folder: args["uri"] as? String ?? "",
        name: args["name"] as? String ?? "export",
        bytes: (args["bytes"] as? FlutterStandardTypedData)?.data ?? Data(),
        result: result)
    case "pickSaveFolder":
      pickFolder(initial: nil) { url in result(url.map { ["path": $0.path, "name": self.folderName($0)] }) }
    case "openSaveFolder":
      result((args["path"] as? String).flatMap(openFolder)?.path)
    case "closeSaveFolder":
      if let path = args["path"] as? String { closeFolder(path) }
      result(nil)
    default:
      // setKeepAlive, setSplashTheme, moveToBackground and
      // sdkInt: nothing to do on iOS yet.
      result(nil)
    }
  }

  // MARK: Free space (Android: StatFs in MainActivity getFreeSpace)

  /// {free, total} in bytes for the volume holding holo's files, like
  /// Android's StatFs answer. Free is what iOS would make room for an
  /// important save (it can clear caches), the figure Settings › iPhone
  /// Storage shows. Nil when iOS doesn't say: Dart then hides the banner.
  private func freeSpace() -> [String: Int64]? {
    let home = URL(fileURLWithPath: NSHomeDirectory())
    guard let values = try? home.resourceValues(
      forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]),
      let free = values.volumeAvailableCapacityForImportantUsage,
      let total = values.volumeTotalCapacity
    else { return nil }
    return ["free": free, "total": Int64(total)]
  }

  // MARK: Job notifications (Android: MainActivity.postJobNotification)

  /// "Transcript ready" / "Couldn't transcribe … · Tap to retry": a normal,
  /// dismissable notification; the same id replaces the earlier one. Dropped
  /// when holo's notifications are not allowed. A tap opens the recording.
  private func postJobNotification(id: Int, title: String, text: String, recordingId: String?) {
    let center = UNUserNotificationCenter.current()
    center.getNotificationSettings { settings in
      switch settings.authorizationStatus {
      case .authorized, .provisional, .ephemeral: break
      default: return
      }
      let content = UNMutableNotificationContent()
      content.title = title
      content.body = text
      content.sound = .default
      if let recordingId { content.userInfo = [HoloChannel.recordingIdKey: recordingId] }
      let request = UNNotificationRequest(
        identifier: "\(HoloChannel.jobPrefix)\(id)", content: content, trigger: nil)
      center.add(request) { error in
        if let error { NSLog("[holo] job notification failed: \(error.localizedDescription)") }
      }
    }
  }

  // MARK: Import (Android: ACTION_OPEN_DOCUMENT in MainActivity.pickDocuments)

  /// Copies each picked file to <Caches>/picked/<n>/<name> and answers with
  /// [{name, size, path}], or nil when cancelled (DocumentPicker.pick).
  private func pickDocuments(type: String, mimeTypes: [String]?, multiple: Bool, result: @escaping FlutterResult) {
    guard pendingPick == nil, let presenter = topViewController() else {
      result(nil)
      return
    }
    let types = contentTypes(mimeTypes?.isEmpty == false ? mimeTypes! : [type])
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
    picker.allowsMultipleSelection = multiple
    picker.delegate = self
    pendingPick = result
    presenter.present(picker, animated: true)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    if let done = pendingFolderPick {
      pendingFolderPick = nil
      done(urls.first.flatMap(rememberFolder))
      return
    }
    guard let result = pendingPick else { return }
    pendingPick = nil
    let fm = FileManager.default
    do {
      let caches = try fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
      let root = caches.appendingPathComponent("picked", isDirectory: true)
      var picked: [[String: Any]] = []
      for url in urls {
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(url.lastPathComponent)
        try fm.moveItem(at: url, to: target)
        let size = (try fm.attributesOfItem(atPath: target.path)[.size] as? NSNumber)?.int64Value ?? 0
        picked.append(["name": url.lastPathComponent, "size": size, "path": target.path])
      }
      result(picked)
    } catch {
      // DocumentPicker (Dart) shows a toast naming the cause; a full disk
      // gets the same code as on Android.
      let full = (error as NSError).domain == NSCocoaErrorDomain
        && (error as NSError).code == NSFileWriteOutOfSpaceError
      result(FlutterError(code: full ? "NO_SPACE" : "COPY_FAILED", message: error.localizedDescription, details: nil))
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    if let done = pendingFolderPick {
      pendingFolderPick = nil
      done(nil)
      return
    }
    pendingPick?(nil)
    pendingPick = nil
  }

  // MARK: Save folders (Android: MainActivity pickExportFolder / writeExportFile)

  // Export › Save to device and Save to phone (backup, settings file, voice
  // profile file) remember a folder the user picked in Files. iOS only lets
  // holo back into it through a security-scoped bookmark, kept here per
  // folder path (the key Dart stores). Later saves resolve it: no picker.

  private static let bookmarksKey = "holo.folderBookmarks"
  private var pendingFolderPick: ((URL?) -> Void)?
  /// Folders opened by openSaveFolder, until closeSaveFolder.
  private var openFolders: [String: URL] = [:]

  /// The Files folder picker, starting in [initial] when given.
  private func pickFolder(initial: URL?, done: @escaping (URL?) -> Void) {
    guard pendingPick == nil, pendingFolderPick == nil, let presenter = topViewController() else {
      done(nil)
      return
    }
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
    picker.directoryURL = initial
    picker.delegate = self
    pendingFolderPick = done
    presenter.present(picker, animated: true)
  }

  /// Keeps a bookmark for a picked folder; nil when iOS gives no access.
  private func rememberFolder(_ url: URL) -> URL? {
    guard url.startAccessingSecurityScopedResource() else { return nil }
    defer { url.stopAccessingSecurityScopedResource() }
    guard let data = try? url.bookmarkData() else { return nil }
    var all = UserDefaults.standard.dictionary(forKey: HoloChannel.bookmarksKey) ?? [:]
    all[url.path] = data
    UserDefaults.standard.set(all, forKey: HoloChannel.bookmarksKey)
    return url
  }

  /// The folder a stored path's bookmark points to now (it may have moved).
  private func resolveFolder(_ path: String) -> URL? {
    guard let data = (UserDefaults.standard.dictionary(forKey: HoloChannel.bookmarksKey) ?? [:])[path] as? Data
    else { return nil }
    var stale = false
    guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
    else { return nil }
    if stale, url.startAccessingSecurityScopedResource() {
      defer { url.stopAccessingSecurityScopedResource() }
      if let fresh = try? url.bookmarkData() {
        var all = UserDefaults.standard.dictionary(forKey: HoloChannel.bookmarksKey) ?? [:]
        all[path] = fresh
        UserDefaults.standard.set(all, forKey: HoloChannel.bookmarksKey)
      }
    }
    return url
  }

  /// Starts access to a remembered folder; nil when it is gone or refused.
  private func openFolder(_ path: String) -> URL? {
    if let open = openFolders[path] { return open }
    guard let url = resolveFolder(path), url.startAccessingSecurityScopedResource() else { return nil }
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
      url.stopAccessingSecurityScopedResource()
      return nil
    }
    openFolders[path] = url
    return url
  }

  private func closeFolder(_ path: String) {
    openFolders.removeValue(forKey: path)?.stopAccessingSecurityScopedResource()
  }

  /// The folder's name while holo can still write there, else nil.
  private func reachableFolderName(_ path: String) -> String? {
    guard let url = openFolder(path) else { return nil }
    closeFolder(path)
    return folderName(url)
  }

  /// The name Files shows for a folder. The two top folders' real names
  /// aren't what Files shows, and iOS gives no localized name for them
  /// (checked on the simulator: localizedName is "File Provider Storage").
  private func folderName(_ url: URL) -> String {
    switch url.lastPathComponent {
    case "File Provider Storage": return "On My \(UIDevice.current.model)"
    case "com~apple~CloudDocs": return "iCloud Drive"
    default:
      return (try? url.resourceValues(forKeys: [.localizedNameKey]))?.localizedName ?? url.lastPathComponent
    }
  }

  /// Writes a new file, never replacing one: "name (1).ext" when taken.
  /// Answers with the name used.
  private func writeExportFile(folder: String, name: String, bytes: Data, result: @escaping FlutterResult) {
    guard let dir = openFolder(folder) else {
      result(FlutterError(code: "WRITE_FAILED", message: "holo can’t reach that folder any more", details: nil))
      return
    }
    DispatchQueue.global(qos: .userInitiated).async {
      let base = (name as NSString).deletingPathExtension
      let ext = (name as NSString).pathExtension
      var answer: Any = FlutterError(code: "WRITE_FAILED", message: "Couldn’t create the file", details: nil)
      for i in 0..<100 {
        let candidate = i == 0 ? name : "\(base) (\(i))" + (ext.isEmpty ? "" : ".\(ext)")
        do {
          try bytes.write(to: dir.appendingPathComponent(candidate), options: .withoutOverwriting)
          answer = candidate
          break
        } catch CocoaError.fileWriteFileExists {
          continue
        } catch {
          answer = FlutterError(code: "WRITE_FAILED", message: error.localizedDescription, details: nil)
          break
        }
      }
      DispatchQueue.main.async {
        self.closeFolder(folder)
        result(answer)
      }
    }
  }

  private func contentTypes(_ mimeTypes: [String]) -> [UTType] {
    let types = mimeTypes.compactMap { mime -> UTType? in
      switch mime {
      case "*/*": return .item
      case "audio/*": return .audio
      case "video/*": return .movie
      default: return UTType(mimeType: mime)
      }
    }
    return types.isEmpty ? [.item] : types
  }

  private func topViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    var top = scenes.flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController
    while let presented = top?.presentedViewController { top = presented }
    return top
  }
}
