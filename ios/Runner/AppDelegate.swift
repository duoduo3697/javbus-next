import Flutter
import UIKit
import UniformTypeIdentifiers
import AVFoundation
import Photos

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let localMedia = LocalMediaDocuments()
  private let backupDocuments = BackupDocuments()
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    BackupScheduler.shared.register()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "JNextCache") {
      FlutterMethodChannel(name: "io.github.jnext/backup", binaryMessenger: registrar.messenger()).setMethodCallHandler { [weak self] call, result in
        guard let self = self else { result(FlutterMethodNotImplemented); return }
        let window = self.window ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }.first { $0.isKeyWindow }
        self.backupDocuments.handle(call, result: result, presenter: window?.rootViewController)
      }
      let mediaChannel = FlutterMethodChannel(name: "io.github.jnext/local-media", binaryMessenger: registrar.messenger())
      localMedia.channel = mediaChannel
      mediaChannel.setMethodCallHandler { [weak self] call, result in
          guard let self = self else { return }
          let window = self.window ?? UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }.first { $0.isKeyWindow }
          self.localMedia.handle(call, result: result, presenter: window?.rootViewController)
        }
      FlutterMethodChannel(name: "io.github.jnext/actions", binaryMessenger: registrar.messenger())
        .setMethodCallHandler { call, result in
          if call.method == "imageDirectory" {
            do { result(try BackupDocuments.images().path) } catch { result(FlutterError(code: "directory_failed", message: "无法读取收藏图片目录", details: nil)) }
            return
          }
          if call.method == "saveImage" {
            guard let data = call.arguments as? FlutterStandardTypedData,
                  data.data.count <= 16 * 1024 * 1024,
                  let image = UIImage(data: data.data) else {
              result(FlutterError(code: "invalid_image", message: "无法读取截图", details: nil)); return
            }
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
              guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { result(FlutterError(code: "photo_denied", message: "请允许保存图片到相册后重试", details: nil)) }; return
              }
              PHPhotoLibrary.shared().performChanges({ PHAssetChangeRequest.creationRequestForAsset(from: image) }) { success, error in
                DispatchQueue.main.async {
                  if success { result(nil) }
                  else { result(FlutterError(code: "save_failed", message: "截图未能保存，请检查相册权限和存储空间", details: nil)) }
                }
              }
            }
            return
          }
          if call.method == "cacheBytes" { result(0); return }
          if call.method == "clearCache" { result(nil); return }
          guard call.method == "cacheDirectory" else {
            result(FlutterMethodNotImplemented)
            return
          }
          do {
            let root = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
              .appendingPathComponent("jnext-content", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            result(root.path)
          } catch {
            result(FlutterError(code: "cache_failed", message: "Cannot open cache", details: nil))
          }
        }
    }
  }
}


/// Security-scoped bookmarks stay in native preferences; Dart retains directory IDs.
private final class LocalMediaDocuments: NSObject, UIDocumentPickerDelegate {
  var channel: FlutterMethodChannel?
  private var observers: [NSObjectProtocol] = []
  private var initialBrightness: CGFloat?
  override init() {
    super.init()
    observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] notification in
      if let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, type == AVAudioSession.InterruptionType.began.rawValue {
        self?.channel?.invokeMethod("pausePlayback", arguments: nil)
      }
    })
    observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] notification in
      if let reason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt, reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
        self?.channel?.invokeMethod("pausePlayback", arguments: nil)
      }
    })
  }
  private var pending: FlutterResult?
  private var pickingDirectory = false
  private var leases: [String: URL] = [:]
  private let worker = DispatchQueue(label: "io.github.jnext.local-media")
  private let extensions: Set<String> = ["mp4", "mkv", "avi", "mov", "m4v", "wmv", "ts", "m2ts", "webm"]

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult, presenter: UIViewController?) {
    if call.method == "getBrightness" {
      if initialBrightness == nil { initialBrightness = UIScreen.main.brightness }
      result(Double(UIScreen.main.brightness)); return
    }
    if call.method == "setBrightness", let value = call.arguments as? Double {
      if initialBrightness == nil { initialBrightness = UIScreen.main.brightness }
      UIScreen.main.brightness = CGFloat(min(1, max(0, value)))
      result(nil); return
    }
    if call.method == "resetBrightness" {
      if let value = initialBrightness { UIScreen.main.brightness = value }
      initialBrightness = nil
      result(nil); return
    }
    if call.method == "requestPlaybackFocus" {
      do {
        let audio = AVAudioSession.sharedInstance()
        try audio.setCategory(.playback, mode: .moviePlayback)
        try audio.setActive(true)
        result(true)
      } catch { result(failure(error)) }
      return
    }
    if call.method == "releasePlaybackFocus" {
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
      result(nil); return
    }
    if call.method == "pickDirectory" || call.method == "pickSubtitle" {
      guard pending == nil else { result(FlutterError(code: "busy", message: "文件选择器已打开", details: nil)); return }
      guard var host = presenter else { result(FlutterError(code: "picker_failed", message: "无法打开文件选择器", details: nil)); return }
      while let next = host.presentedViewController { host = next }
      pickingDirectory = call.method == "pickDirectory"
      let picker = UIDocumentPickerViewController(forOpeningContentTypes: pickingDirectory ? [.folder] : [.item], asCopy: false)
      picker.delegate = self
      picker.allowsMultipleSelection = false
      pending = result
      host.present(picker, animated: true)
      return
    }
    if call.method == "closeFile" {
      if let id = call.arguments as? String, let url = leases.removeValue(forKey: id) {
        url.stopAccessingSecurityScopedResource()
      }
      result(nil)
      return
    }
    if call.method == "forgetDirectory" {
      if let token = call.arguments as? String {
        UserDefaults.standard.removeObject(forKey: "jnext-media.bookmark/" + token)
      }
      result(nil); return
    }
    // Resolve and hold playback access on the main queue, matching closeFile.
    if call.method == "openFile" {
      do {
        guard let args = call.arguments as? [String: String], let token = args["directory"], let relative = args["file"] else { throw accessError() }
        let root = try resolve(token)
        guard root.startAccessingSecurityScopedResource() else { throw accessError() }
        do {
          let file = root.appendingPathComponent(relative).resolvingSymlinksInPath().standardizedFileURL
          guard file.path.hasPrefix(root.resolvingSymlinksInPath().standardizedFileURL.path + "/") else { throw accessError() }
          try requireLocal(file)
          let id = UUID().uuidString
          leases[id] = root
          result(["uri": file.absoluteString, "lease": id])
        } catch { root.stopAccessingSecurityScopedResource(); throw error }
      } catch { result(failure(error)) }
      return
    }
    if call.method == "thumbnail" {
      guard let args = call.arguments as? [String: String], let token = args["directory"], let relative = args["file"] else { result(failure(accessError())); return }
      worker.async {
        do {
          let root = try self.resolve(token)
          guard root.startAccessingSecurityScopedResource() else { throw self.accessError() }
          defer { root.stopAccessingSecurityScopedResource() }
          let file = root.appendingPathComponent(relative).resolvingSymlinksInPath().standardizedFileURL
          guard file.path.hasPrefix(root.resolvingSymlinksInPath().standardizedFileURL.path + "/") else { throw self.accessError() }
          try self.requireLocal(file)
          var coordinationError: NSError?
          var preview: Data?
          NSFileCoordinator().coordinate(readingItemAt: file, options: [], error: &coordinationError) { url in
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 512, height: 512)
            if let image = try? generator.copyCGImage(at: CMTime(seconds: 1, preferredTimescale: 600), actualTime: nil) {
              preview = UIImage(cgImage: image).jpegData(compressionQuality: 0.8)
            }
          }
          if let error = coordinationError { throw error }
          let data = preview.map { FlutterStandardTypedData(bytes: $0) }
          DispatchQueue.main.async { result(data) }
        } catch { DispatchQueue.main.async { result(self.failure(error)) } }
      }
      return
    }
    guard call.method == "scanDirectory", let token = call.arguments as? String else { result(FlutterMethodNotImplemented); return }
    worker.async {
      do {
        let root = try self.resolve(token)
        guard root.startAccessingSecurityScopedResource() else { throw self.accessError() }
        defer { root.stopAccessingSecurityScopedResource() }
        var coordinationError: NSError?
        var scanError: Error?
        var files: [[String: Any]] = []
        NSFileCoordinator().coordinate(readingItemAt: root, options: [], error: &coordinationError) { directory in
          let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
          var enumerationError: Error?
          guard let iterator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: keys, options: [], errorHandler: { _, error in
            enumerationError = error
            return false
          }) else { scanError = self.accessError(); return }
          do {
            var count = 0
            for case let url as URL in iterator {
              count += 1
              guard count <= 20000 else { throw NSError(domain: "JNext", code: 2, userInfo: [NSLocalizedDescriptionKey: "目录过大，请选择更小的目录"]) }
              let values = try url.resourceValues(forKeys: Set(keys))
              if values.isSymbolicLink == true { iterator.skipDescendants(); continue }
              guard values.isRegularFile == true, self.extensions.contains(url.pathExtension.lowercased()) else { continue }
              let relative = String(url.path.dropFirst(directory.path.count + 1))
              files.append(["file": relative, "name": url.lastPathComponent, "parent": url.deletingLastPathComponent().lastPathComponent, "bytes": values.fileSize ?? 0,
                            "modified": Int64((values.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000)])
            }
            if let error = enumerationError { throw error }
          } catch { scanError = error }
        }
        if let error = coordinationError { throw error }
        if let error = scanError { throw error }
        DispatchQueue.main.async { result(files) }
      } catch { DispatchQueue.main.async { result(self.failure(error)) } }
    }
  }
  private func resolve(_ token: String) throws -> URL {
    guard let data = UserDefaults.standard.data(forKey: "jnext-media.bookmark/" + token) else { throw accessError() }
    var stale = false
    let url = try URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale)
    guard !stale else { throw accessError() }
    return url
  }
  private func requireLocal(_ url: URL) throws {
    let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
    guard values.isRegularFile == true else { throw accessError() }
    if values.isUbiquitousItem == true && values.ubiquitousItemDownloadingStatus != .current && values.ubiquitousItemDownloadingStatus != .downloaded {
      throw NSError(domain: "JNext", code: 3, userInfo: [NSLocalizedDescriptionKey: "请先在“文件”中将影片下载到本机"])
    }
    guard FileManager.default.isReadableFile(atPath: url.path) else { throw accessError() }
  }
  private func accessError() -> NSError {
    NSError(domain: "JNext", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法读取目录或文件，请确认文件存在并重新授权"])
  }
  private func failure(_ error: Error) -> FlutterError {
    FlutterError(code: "media_access_failed", message: error.localizedDescription, details: nil)
  }
  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    let callback = pending; pending = nil; callback?(nil)
  }
  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let callback = pending else { return }
    pending = nil
    do {
      guard let url = urls.first, url.startAccessingSecurityScopedResource() else { throw accessError() }
      if pickingDirectory {
        defer { url.stopAccessingSecurityScopedResource() }
        let data = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        let token = url.standardizedFileURL.absoluteString
        UserDefaults.standard.set(data, forKey: "jnext-media.bookmark/" + token)
        callback(["token": token, "name": url.lastPathComponent])
      } else {
        do {
          guard ["srt", "ass", "ssa", "vtt", "sub"].contains(url.pathExtension.lowercased()) else {
            throw NSError(domain: "JNext", code: 4, userInfo: [NSLocalizedDescriptionKey: "请选择 SRT、ASS、SSA、VTT 或 SUB 字幕文件"])
          }
          try requireLocal(url)
          let id = UUID().uuidString
          leases[id] = url
          callback(["uri": url.absoluteString, "lease": id])
        } catch { url.stopAccessingSecurityScopedResource(); throw error }
      }
    } catch { callback(failure(error)) }
  }
  deinit {
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
    for url in leases.values { url.stopAccessingSecurityScopedResource() }
  }
}
