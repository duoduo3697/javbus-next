import Flutter
import UIKit
import UniformTypeIdentifiers
import CryptoKit
import BackgroundTasks
import Darwin

/// The only writable external roots are explicitly selected bookmarks. The
/// backup staging area is independent of activation/cache cleanup.
final class BackupDocuments: NSObject, UIDocumentPickerDelegate {
  private let worker = DispatchQueue(label: "io.github.jnext.backup.io")
  private let defaults = UserDefaults.standard
  private let background: Bool
  init(background: Bool = false) { self.background = background; super.init() }
  private var pending: FlutterResult?
  private var pickingFolder = false
  private var pendingCancel: String?
  private var leases: [String: URL] = [:]
  private var lockFD: Int32 = -1
  private var lockID: String?
  static func support() throws -> URL { try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true) }
  static func images() throws -> URL {
    let url = try support().appendingPathComponent("saved-images", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }
  private func root() throws -> URL {
    var url = try Self.support().appendingPathComponent("backup-work", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    var values = URLResourceValues(); values.isExcludedFromBackup = true
    try url.setResourceValues(values)
    return url
  }
  private func failure(_ text: String) -> NSError { NSError(domain: "JNextBackup", code: 1, userInfo: [NSLocalizedDescriptionKey: text]) }
  private func free() throws -> Int64 { (try FileManager.default.attributesOfFileSystem(forPath: root().path)[.systemFreeSize] as? NSNumber)?.int64Value ?? 0 }
  private func staged(_ path: String) throws -> URL {
    let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
    guard url.path.hasPrefix(try root().resolvingSymlinksInPath().path + "/"), FileManager.default.fileExists(atPath: url.path) else { throw failure("暂存文件无效") }
    return url
  }
  private func displayFolder(_ url: URL) -> String {
    var parts = url.pathComponents
    if parts.last == "Downloads" {
      parts[parts.count - 1] = "下载"
    }
    if let i = parts.lastIndex(of: "com~apple~CloudDocs") {
      return (["iCloud 云盘"] + parts.dropFirst(i + 1)).joined(separator: " / ")
    }
    for marker in ["File Provider Storage", "Documents"] {
      if let i = parts.lastIndex(of: marker), i + 1 < parts.count {
        let label = "文件"
        return ([label] + parts.dropFirst(i + 1)).joined(separator: " / ")
      }
    }
    return url.lastPathComponent
  }
  private func savedFile(_ action: String, _ a: [String: Any]) throws -> [String: Any] {
    let key = a["file"] as! String, plan = a["plan"] as! String
    var entry = try owned(plan, key)
    let folder = action == "relocate" ? a["folder"] as! String : entry["folder"]!
    let name = entry["name"]!
    return try access(folder) { root in
      let url = root.appendingPathComponent(name)
      let label = displayFolder(root)
      let values: URLResourceValues
      do { values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]) }
      catch let error as CocoaError where error.code == .fileReadNoSuchFile && action == "fileStatus" {
        return ["state":"missing","folder":label]
      }
      guard values.isRegularFile == true, values.isSymbolicLink != true, let size = values.fileSize else { throw failure("文件不可读取") }
      guard (a["bytes"] as? NSNumber)?.intValue == size else {
        if action == "fileStatus" { return ["state":"changed","folder":label] }
        throw failure("文件已改变，请重新选择")
      }
      if action == "fileStatus" { return ["state":"ready","folder":label,"bytes":size] }
      if let expected = a["digest"] as? String {
        guard try hash(url) == expected else { throw failure("文件校验不匹配") }
      }
      if action == "relocate" {
        entry["folder"] = folder
        defaults.set(entry, forKey:"jnext-backup.output/" + key)
      } else if action == "deleteVerified" {
        try coordinate(root) { parent in try FileManager.default.removeItem(at:parent.appendingPathComponent(name)) }
        defaults.removeObject(forKey:"jnext-backup.output/" + key)
      }
      return ["state":"ready"]
    }
  }
  private func safeName(_ name: String) -> String {
    let clean = name.components(separatedBy: CharacterSet(charactersIn: "/\\:").union(.controlCharacters)).joined(separator: "_")
    let visible = String(clean.drop(while: { $0 == "." }).prefix(100))
    return visible.isEmpty ? "JNext-backup" : visible
  }
  private func mediaName(_ value: String) throws -> String {
    let path = value as NSString, ext = path.pathExtension.lowercased()
    guard ext.range(of: "^[a-z0-9]{1,5}$", options: .regularExpression) != nil else { throw failure("影片扩展名无效") }
    let clean = path.deletingPathExtension.components(separatedBy: CharacterSet(charactersIn: "/\\:").union(.controlCharacters)).joined(separator: "_")
    var stem = ""
    for character in clean { if (stem + String(character)).utf8.count > 200 { break }; stem.append(character) }
    return (stem.isEmpty ? "video" : stem) + "." + ext
  }
  private func resolve(_ token: String, media: Bool = false) throws -> URL {
    let key = (media ? "jnext-media.bookmark/" : "jnext-backup.bookmark/") + token
    guard let data = defaults.data(forKey: key) else { throw failure("目录授权已失效，请重新选择") }
    var stale = false
    let url = try URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale)
    guard !stale else { throw failure("目录授权已失效，请重新选择") }
    return url
  }
  private func access<T>(_ token: String, _ operation: (URL) throws -> T) throws -> T {
    let url = try resolve(token)
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    return try operation(url)
  }
  private func coordinate<T>(_ url: URL, _ operation: (URL) throws -> T) throws -> T {
    var coordinationError: NSError?, operationError: Error?, result: T?
    NSFileCoordinator().coordinate(writingItemAt: url, options: .forMerging, error: &coordinationError) { coordinated in
      do { result = try operation(coordinated) } catch { operationError = error }
    }
    if let error = coordinationError ?? operationError as NSError? { throw error }
    guard let result = result else { throw failure("文件提供器未完成操作") }
    return result
  }
  private func hash(_ url: URL, copyTo target: URL? = nil, cancel: String? = nil) throws -> String {
    guard let input = InputStream(url: url) else { throw failure("文件不可读取") }
    let output = target.flatMap { OutputStream(url: $0, append: false) }
    if target != nil && output == nil { throw failure("无法创建输出文件") }
    input.open(); output?.open()
    defer { input.close(); output?.close() }
    let capacity = 1024 * 1024, buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 1024 * 1024)
    defer { buffer.deallocate() }
    var digest = SHA256()
    while true {
      if let cancel = cancel, FileManager.default.fileExists(atPath: cancel) { throw failure("任务已取消") }
      let n = input.read(buffer, maxLength: capacity)
      if n < 0 { throw input.streamError ?? failure("文件读取失败") }
      if n == 0 { break }
      digest.update(bufferPointer: UnsafeRawBufferPointer(start: buffer, count: n))
      if let output = output {
        var offset = 0
        while offset < n {
          let count = output.write(buffer.advanced(by: offset), maxLength: n - offset)
          if count <= 0 { throw output.streamError ?? failure("文件写入失败，请检查空间") }
          offset += count
        }
      }
    }
    return digest.finalize().map { String(format: "%02x", $0) }.joined()
  }
  private func owned(_ plan: String, _ token: String) throws -> [String: String] {
    guard let entry = defaults.dictionary(forKey: "jnext-backup.output/" + token) as? [String: String], entry["plan"] == plan else { throw failure("此文件不是该方案创建的备份") }
    return entry
  }
  private func copyInput(_ url: URL, cancel: String? = nil) throws -> [String: Any] {
    guard url.pathExtension.lowercased() == "jnext" else { throw failure("请选择 .jnext 文件") }
    let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
    guard values.isRegularFile == true else { throw failure("备份文件不可读取") }
    if values.isUbiquitousItem == true && values.ubiquitousItemDownloadingStatus != .current && values.ubiquitousItemDownloadingStatus != .downloaded { throw failure("请先在“文件”中下载这份备份到本机") }
    guard try free() > Int64(values.fileSize ?? 0) + 64 * 1024 * 1024 else { throw failure("本机空间不足，无法暂存备份") }
    let target = try root().appendingPathComponent("input-\(UUID().uuidString).jnext")
    do {
      var readError: NSError?, copyError: Error?
      NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &readError) { source in
        do { _ = try hash(source, copyTo: target, cancel: cancel) } catch { copyError = error }
      }
      if let error = readError ?? copyError as NSError? { throw error }
      let size = (try FileManager.default.attributesOfItem(atPath: target.path)[.size] as? NSNumber)?.int64Value ?? 0
      guard values.fileSize == nil || size == Int64(values.fileSize!) else { throw failure("备份读取不完整") }
      return ["path": target.path, "name": url.lastPathComponent, "bytes": size]
    } catch { try? FileManager.default.removeItem(at: target); throw error }
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult, presenter: UIViewController? = nil) {
    if call.method == "pickFolder" || call.method == "pickBackup" {
      guard pending == nil, let presenter = presenter else { result(FlutterError(code: "picker_unavailable", message: "请在前台选择文件", details: nil)); return }
      pickingFolder = call.method == "pickFolder"; pending = result
      pendingCancel = (call.arguments as? [String: Any])?["cancel"] as? String
      let picker = UIDocumentPickerViewController(forOpeningContentTypes: pickingFolder ? [.folder] : [.item], asCopy: false)
      picker.delegate = self; picker.allowsMultipleSelection = false; presenter.present(picker, animated: true)
      return
    }
    if call.method == "shareBackup" {
      do {
        guard let a = call.arguments as? [String: Any], let presenter = presenter else { throw failure("请在前台分享") }
        let entry = try owned(a["plan"] as! String, a["file"] as! String)
        let root = try resolve(entry["folder"]!)
        let granted = root.startAccessingSecurityScopedResource()
        let file = root.appendingPathComponent(entry["name"]!)
        guard FileManager.default.isReadableFile(atPath:file.path) else {
          if granted { root.stopAccessingSecurityScopedResource() }
          throw failure("文件无法读取")
        }
        let share = UIActivityViewController(activityItems:[file],applicationActivities:nil)
        share.popoverPresentationController?.sourceView = presenter.view
        share.popoverPresentationController?.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width:1,height:1)
        share.completionWithItemsHandler = { _,_,_,_ in if granted { root.stopAccessingSecurityScopedResource() } }
        presenter.present(share,animated:true); result([:])
      } catch { result(FlutterError(code:"share",message:error.localizedDescription,details:nil)) }
      return
    }
    if call.method == "schedule" {
      do { try BackupScheduler.shared.schedule((call.arguments as? [String: Any])?["plans"] as? [[String: Any]] ?? []); result(nil) }
      catch { result(FlutterError(code: "schedule_failed", message: "自动备份安排未保存，请重试", details: nil)) }
      return
    }
    worker.async {
      do {
        let a = call.arguments as? [String: Any] ?? [:]
        let value: Any?
        switch call.method {
        case "workspace": value = ["path": try self.root().path, "imagesPath": try Self.images().path, "freeBytes": try self.free(), "automatic": true, "background": self.background, "appVersion": "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown")+\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown")"]
        case "acquire":
          let fd = Darwin.open(try self.root().appendingPathComponent("task.lock").path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
          if fd < 0 || flock(fd, LOCK_EX | LOCK_NB) != 0 { if fd >= 0 { Darwin.close(fd) }; value = nil }
          else { self.lockFD = fd; self.lockID = UUID().uuidString; value = self.lockID }
        case "release":
          if call.arguments as? String == self.lockID { self.release() }; value = nil
        case "openMedia", "probeMedia":
          guard let token = a["directory"] as? String, let relative = a["file"] as? String else { throw self.failure("影片引用无效") }
          let directory = try self.resolve(token, media: true)
          let scoped = directory.startAccessingSecurityScopedResource()
          let url = directory.appendingPathComponent(relative).resolvingSymlinksInPath()
          guard url.path.hasPrefix(directory.resolvingSymlinksInPath().path + "/"), (try url.resourceValues(forKeys: [.isRegularFileKey])).isRegularFile == true else { if scoped { directory.stopAccessingSecurityScopedResource() }; throw self.failure("影片不在所选目录内") }
          if call.method == "probeMedia" {
            defer { if scoped { directory.stopAccessingSecurityScopedResource() } }
            let input = try FileHandle(forReadingFrom: url); defer { try? input.close() }; _ = try input.read(upToCount: 1)
            value = ["available": true]; break
          }
          let lease = UUID().uuidString
          if scoped { self.leases[lease] = directory }
          value = ["path": url.path, "lease": lease]
        case "closeMedia": if let lease = call.arguments as? String { self.leases.removeValue(forKey: lease)?.stopAccessingSecurityScopedResource() }; value = nil
        case "readExisting":
          let entry = try self.owned(a["plan"] as! String, a["file"] as! String)
          value = try self.access(entry["folder"]!) { try self.copyInput($0.appendingPathComponent(entry["name"]!), cancel: a["cancel"] as? String) }
        case "fileStatus":
          do { value = try self.savedFile(call.method,a) }
          catch { value = ["state":"denied"] }
        case "relocate","deleteVerified": value = try self.savedFile(call.method,a)
        case "publish": value = try self.publish(a)
        case "commitPublication": try self.finishPublication(a["plan"] as! String, committed: a["file"] as? String); value = nil
        case "recoverPublications":
          for key in self.defaults.dictionaryRepresentation().keys where key.hasPrefix("jnext-backup.publication/") {
            let plan = String(key.dropFirst("jnext-backup.publication/".count))
            try self.finishPublication(plan, committed: a[plan] as? String)
          }; value = nil
        case "removeOwned":
          let token = a["file"] as! String, entry = try self.owned(a["plan"] as! String, token)
          try self.access(entry["folder"]!) { url in try self.coordinate(url) { try FileManager.default.removeItem(at: $0.appendingPathComponent(entry["name"]!)) } }
          self.defaults.removeObject(forKey: "jnext-backup.output/" + token); value = nil
        case "beginRestore": value = try self.beginRestore(a)
        case "restoreVideo": value = try self.restoreVideo(a)
        case "finishRestore":
          self.defaults.removeObject(forKey: "jnext-backup.restore/" + (a["directory"] as! String)); value = nil
        case "rollbackRestore": try self.rollbackRestore(a["directory"] as! String); value = nil
        case "recoverRestores":
          let committed = Set(call.arguments as? [String] ?? [])
          for key in self.defaults.dictionaryRepresentation().keys where key.hasPrefix("jnext-backup.restore/") {
            let id = String(key.dropFirst("jnext-backup.restore/".count))
            let group = self.defaults.dictionary(forKey: key) as? [String: String] ?? [:]
            if !committed.contains(group["task"] ?? "") { try self.rollbackRestore(id) } else { self.defaults.removeObject(forKey: key) }
          }; value = nil
        default: DispatchQueue.main.async { result(FlutterMethodNotImplemented) }; return
        }
        DispatchQueue.main.async { result(value) }
      } catch { DispatchQueue.main.async { result(FlutterError(code: "backup_io", message: error.localizedDescription, details: nil)) } }
    }
  }

  private func publish(_ a: [String: Any]) throws -> [String: Any] {
    let plan = a["plan"] as! String, folder = a["folder"] as! String, hashValue = a["sha256"] as! String
    let source = try staged(a["path"] as! String), previousToken = a["previous"] as? String
    let old = try previousToken.map { try owned(plan, $0) }
    let name = old?["name"] ?? safeName(a["name"] as! String) + "-" + String(UUID().uuidString.prefix(8)) + ".jnext"
    let token = UUID().uuidString
    var journal = ["folder": folder, "name": name, "token": token, "previous": previousToken ?? "", "pendingName": ".jnext-pending-\(UUID().uuidString)", "rollbackName": ".jnext-previous-\(UUID().uuidString)", "phase": "creating"]
    func log() { defaults.set(journal, forKey: "jnext-backup.publication/" + plan); defaults.synchronize() }
    log()
    do {
      let saved: [String: Any] = try access(folder) { url in try coordinate(url) { parent in
        let temp = parent.appendingPathComponent(journal["pendingName"]!), target = parent.appendingPathComponent(name), rollback = parent.appendingPathComponent(journal["rollbackName"]!)
        guard try hash(source, copyTo: temp, cancel: a["cancel"] as? String) == hashValue, try hash(temp, cancel: a["cancel"] as? String) == hashValue else { throw failure("目标文件校验失败") }
        if old != nil { journal["phase"] = "movingPrevious"; log(); try FileManager.default.moveItem(at: target, to: rollback) }
        journal["phase"] = "completing"; log()
        try FileManager.default.moveItem(at: temp, to: target)
        journal["phase"] = "completed"; log()
        defaults.set(["plan": plan, "folder": folder, "name": name], forKey: "jnext-backup.output/" + token); defaults.synchronize()
        return ["file": token, "name": name, "bytes": (try FileManager.default.attributesOfItem(atPath: target.path)[.size] as? NSNumber)?.int64Value ?? 0, "warning": ""]
      } }
      // Reopen through the persisted bookmark after leaving the coordinated write.
      try access(folder) { root in
        let file = root.appendingPathComponent(name)
        guard try hash(file, cancel: a["cancel"] as? String) == hashValue else { throw failure("最终文件未通过校验") }
      }
      return saved
    } catch { try? finishPublication(plan, committed: nil); throw error }
  }
  private func finishPublication(_ plan: String, committed: String?) throws {
    guard let journal = defaults.dictionary(forKey: "jnext-backup.publication/" + plan) as? [String: String] else { return }
    try access(journal["folder"]!) { url in try coordinate(url) { parent in
      let target = parent.appendingPathComponent(journal["name"]!), pending = parent.appendingPathComponent(journal["pendingName"]!), rollback = parent.appendingPathComponent(journal["rollbackName"]!)
      let hasRollback = FileManager.default.fileExists(atPath: rollback.path)
      if committed == journal["token"] {
        guard FileManager.default.fileExists(atPath: target.path) else { throw failure("未找到已保存的文件，保留上一份备份") }
        if hasRollback { try FileManager.default.removeItem(at: rollback) }
        defaults.removeObject(forKey: "jnext-backup.output/" + journal["previous"]!)
      } else {
        if (hasRollback || journal["previous"]!.isEmpty) && ["completing", "completed"].contains(journal["phase"]!) && FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
        if hasRollback { try FileManager.default.moveItem(at: rollback, to: target) }
        defaults.removeObject(forKey: "jnext-backup.output/" + journal["token"]!)
      }
      if FileManager.default.fileExists(atPath: pending.path) { try FileManager.default.removeItem(at: pending) }
    } }
    defaults.removeObject(forKey: "jnext-backup.publication/" + plan); defaults.synchronize()
  }
  private func beginRestore(_ a: [String: Any]) throws -> [String: Any] {
    let folder = a["folder"] as! String, id = UUID().uuidString, name = "JNext-restored-\(UUID().uuidString)"
    return try access(folder) { parent in try coordinate(parent) { url in
      let target = url.appendingPathComponent(name, isDirectory: true), mediaToken = target.standardizedFileURL.absoluteString
      defaults.set(["folder": folder, "name": name, "mediaToken": mediaToken, "task": a["name"] as! String], forKey: "jnext-backup.restore/" + id); defaults.synchronize()
      try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
      defaults.set(try target.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil), forKey: "jnext-media.bookmark/" + mediaToken)
      return ["token": mediaToken, "directory": id, "name": name]
    } }
  }
  private func rollbackRestore(_ id: String) throws {
    guard let group = defaults.dictionary(forKey: "jnext-backup.restore/" + id) as? [String: String] else { return }
    try access(group["folder"]!) { parent in try coordinate(parent) { url in
      let target = url.appendingPathComponent(group["name"]!)
      if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
    } }
    defaults.removeObject(forKey: "jnext-media.bookmark/" + group["mediaToken"]!)
    defaults.removeObject(forKey: "jnext-backup.restore/" + id)
  }
  private func restoreVideo(_ a: [String: Any]) throws -> [String: Any] {
    let supplied = a["group"] as! [String: Any], id = supplied["directory"] as! String
    guard let group = defaults.dictionary(forKey: "jnext-backup.restore/" + id) as? [String: String], group["mediaToken"] == supplied["token"] as? String else { throw failure("恢复目录已失效") }
    let source = try staged(a["path"] as! String)
    return try access(group["folder"]!) { parent in try coordinate(parent) { url in
      let directory = url.appendingPathComponent(group["name"]!), originalName = try self.mediaName(a["name"] as! String)
      var name = originalName, suffix = 1
      while FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path) {
        suffix += 1
        let path = originalName as NSString
        name = "\(path.deletingPathExtension) (\(suffix)).\(path.pathExtension)"
      }
      let target = directory.appendingPathComponent(name)
      do {
        guard try hash(source, copyTo: target, cancel: a["cancel"] as? String) == a["sha256"] as? String, try hash(target, cancel: a["cancel"] as? String) == a["sha256"] as? String else { throw failure("影片恢复校验失败") }
        return ["directory": group["mediaToken"]!, "file": name, "name": a["name"]!, "bytes": (try FileManager.default.attributesOfItem(atPath: target.path)[.size] as? NSNumber)?.int64Value ?? 0]
      } catch { try? FileManager.default.removeItem(at: target); throw error }
    } }
  }
  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { let callback = pending; pending = nil; callback?(nil) }
  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let callback = pending else { return }; pending = nil
    guard let url = urls.first else { callback(nil); return }
    let scoped = url.startAccessingSecurityScopedResource()
    let folder = pickingFolder
    let cancel = pendingCancel; pendingCancel = nil
    worker.async {
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      do {
        let result: [String: Any]
        if folder {
          let id = UUID().uuidString
          self.defaults.set(try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil), forKey: "jnext-backup.bookmark/" + id)
          result = ["token": id, "name": self.displayFolder(url)]
        } else { result = try self.copyInput(url, cancel: cancel) }
        DispatchQueue.main.async { callback(result) }
      } catch { DispatchQueue.main.async { callback(FlutterError(code: "backup_selection", message: error.localizedDescription, details: nil)) } }
    }
  }
  private func release() { if lockFD >= 0 { flock(lockFD, LOCK_UN); Darwin.close(lockFD) }; lockFD = -1; lockID = nil }
  func dispose() { release(); leases.values.forEach { $0.stopAccessingSecurityScopedResource() }; leases.removeAll() }
}

final class BackupScheduler {
  static let shared = BackupScheduler()
  static let identifier = "io.github.jnext.backup"
  private var engine: FlutterEngine?
  private var bridge: FlutterMethodChannel?
  private var documents: BackupDocuments?
  private var task: BGProcessingTask?
  private var expired = false
  private var deferredPlans: [[String: Any]]?
  func register() {
    BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.identifier, using: .main) { [weak self] task in
      guard let processing = task as? BGProcessingTask else { task.setTaskCompleted(success: false); return }
      self?.run(processing)
    }
  }
  func schedule(_ plans: [[String: Any]]) throws {
    if engine != nil { if !expired { deferredPlans = plans }; return }
    guard plans.count <= 20 else { throw NSError(domain: "JNextBackup", code: 2) }
    UserDefaults.standard.set(plans, forKey: "jnext-backup.schedules")
    BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.identifier)
    guard let first = plans.sorted(by: { (($0["at"] as? NSNumber)?.doubleValue ?? 0) < (($1["at"] as? NSNumber)?.doubleValue ?? 0) }).first else { return }
    let request = BGProcessingTaskRequest(identifier: Self.identifier)
    request.earliestBeginDate = Date(timeIntervalSince1970: ((first["at"] as? NSNumber)?.doubleValue ?? 0) / 1000)
    request.requiresExternalPower = first["charging"] as? Bool ?? false
    request.requiresNetworkConnectivity = false
    try BGTaskScheduler.shared.submit(request)
  }
  private func run(_ task: BGProcessingTask) {
    let plans = UserDefaults.standard.array(forKey: "jnext-backup.schedules") as? [[String: Any]] ?? []
    guard engine == nil, let plan = plans.sorted(by: { (($0["at"] as? NSNumber)?.doubleValue ?? 0) < (($1["at"] as? NSNumber)?.doubleValue ?? 0) }).first, ((plan["at"] as? NSNumber)?.doubleValue ?? 0) <= Date().timeIntervalSince1970 * 1000 else { task.setTaskCompleted(success: false); try? schedule(plans); return }
    self.task = task; expired = false
    let engine = FlutterEngine(name: "jnext-backup", project: nil, allowHeadlessExecution: true)
    self.engine = engine
    guard engine.run(withEntrypoint: "backupBackgroundMain", libraryURI: "package:jnext/features/backup/backup_background.dart") else { expired = true; finish(); return }
    GeneratedPluginRegistrant.register(with: engine)
    let io = BackupDocuments(background: true); documents = io
    let bridge = FlutterMethodChannel(name: "io.github.jnext/backup", binaryMessenger: engine.binaryMessenger)
    self.bridge = bridge
    bridge.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(FlutterMethodNotImplemented); return }
      if call.method == "backgroundRequest" { result(plan["id"]); return }
      if call.method == "backgroundComplete" { result(nil); DispatchQueue.main.async { self.finish() }; return }
      io.handle(call, result: result)
    }
    task.expirationHandler = { [weak self] in DispatchQueue.main.async {
      guard let self = self else { return }; self.expired = true; self.deferredPlans = nil
      self.bridge?.invokeMethod("cancelBackup", arguments: nil)
      DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in if self?.expired == true { self?.finish() } }
    } }
  }
  private func finish() {
    let wasExpired = expired, next = deferredPlans
    deferredPlans = nil; documents?.dispose(); documents = nil
    bridge?.setMethodCallHandler(nil); bridge = nil; engine?.destroyContext(); engine = nil
    task?.setTaskCompleted(success: !wasExpired); task = nil; expired = false
    if let next = next { try? schedule(next) }
    else if wasExpired { try? schedule(UserDefaults.standard.array(forKey: "jnext-backup.schedules") as? [[String: Any]] ?? []) }
  }
}
