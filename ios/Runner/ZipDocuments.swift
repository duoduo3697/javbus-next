import Flutter
import UIKit
import UniformTypeIdentifiers

/// Keep picker grants on iOS. Only a temporary input path and a one-use folder ID cross the channel.
final class ZipDocuments: NSObject, UIDocumentPickerDelegate {
  private let queue = DispatchQueue(label: "io.github.jnext.zip", qos: .userInitiated)
  private var pending: (folder: Bool, reply: FlutterResult)?
  private var destination: (id: String, url: URL)?
  private let files = FileManager.default
  private var prepared = false

  private func location() throws -> URL {
    try files.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
      .appendingPathComponent("jnext-zip", isDirectory: true)
  }

  func manageCache(clear: Bool, result: @escaping FlutterResult) {
    queue.async {
      do {
        let root = try self.location()
        var bytes = 0
        if self.files.fileExists(atPath: root.path) {
          if clear {
            try self.files.removeItem(at: root)
          } else if let entries = self.files.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey])
          {
            for case let item as URL in entries {
              bytes += try item.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            }
          }
        }
        let count = bytes
        DispatchQueue.main.async { result(clear ? nil : count) }
      } catch {
        DispatchQueue.main.async {
          result(FlutterError(code: "cache_failed", message: "无法管理临时文件", details: nil))
        }
      }
    }
  }

  private func staging() throws -> URL {
    let root = try location()
    if !prepared && files.fileExists(atPath: root.path) { try files.removeItem(at: root) }
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    prepared = true
    return root.resolvingSymlinksInPath()
  }

  func handle(_ call: FlutterMethodCall, presenter: UIViewController?, result: @escaping FlutterResult) {
    switch call.method {
    case "zipDirectory":
      perform(result) { try self.staging().path }
    case "pickZip", "pickZipFolder":
      guard let presenter, pending == nil else {
        result(FlutterError(code: "picker_failed", message: "无法打开文件选择器", details: nil))
        return
      }
      let folder = call.method == "pickZipFolder"
      let picker = UIDocumentPickerViewController(
        forOpeningContentTypes: [folder ? .folder : .zip], asCopy: false)
      picker.delegate = self
      destination = nil
      pending = (folder, result)
      presenter.present(picker, animated: true)
    case "exportZip":
      let target = destination
      destination = nil
      guard let target, let args = call.arguments as? [String: String], args["folder"] == target.id,
        let path = args["path"], let name = args["name"]
      else {
        result(Self.failed)
        return
      }
      perform(result) {
        try self.coordinated(target.url, writing: true) { directory in
          try Self.export(
            source: URL(fileURLWithPath: path), staging: self.staging(), to: directory, name: name)
        }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    let request = pending
    pending = nil
    request?.reply(nil)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let request = pending else { return }
    pending = nil
    guard let url = urls.first else {
      request.reply(nil)
      return
    }
    if request.folder {
      let id = UUID().uuidString
      destination = (id, url)
      request.reply(id)
    } else {
      perform(request.reply) {
        try self.coordinated(url, writing: false) { input in
          guard url.pathExtension.lowercased() == "zip" else { throw Invalid.archive }
          let target = try self.staging().appendingPathComponent("input-\(UUID().uuidString).zip")
          let handle = try FileHandle(forReadingFrom: input)
          defer { try? handle.close() }
          let limit = 32 * 1024 * 1024
          var data = Data()
          while let chunk = try handle.read(upToCount: 65536), !chunk.isEmpty {
            guard data.count + chunk.count <= limit else { throw Invalid.archive }
            data.append(chunk)
          }
          guard !data.isEmpty else { throw Invalid.archive }
          try data.write(to: target, options: .atomic)
          return ["path": target.path, "name": url.lastPathComponent]
        }
      }
    }
  }

  private enum Invalid: Error { case archive, partial }
  private static var failed: FlutterError {
    FlutterError(code: "zip_failed", message: "无法读取或保存 ZIP", details: nil)
  }

  private func perform(_ reply: @escaping FlutterResult, _ operation: @escaping () throws -> Any) {
    queue.async {
      let response: Any
      do { response = try operation() } catch Invalid.partial {
        response = FlutterError(code: "export_partial", message: "保存未完成", details: nil)
      } catch { response = Self.failed }
      DispatchQueue.main.async { reply(response) }
    }
  }

  private func coordinated<T>(_ url: URL, writing: Bool, _ work: (URL) throws -> T) throws -> T {
    guard url.startAccessingSecurityScopedResource() else { throw Invalid.archive }
    defer { url.stopAccessingSecurityScopedResource() }
    var error: NSError?
    var value: Result<T, Error>?
    let coordinator = NSFileCoordinator()
    if writing {
      coordinator.coordinate(writingItemAt: url, options: [], error: &error) { selected in
        value = Result { try work(selected) }
      }
    } else {
      coordinator.coordinate(readingItemAt: url, options: [], error: &error) { selected in
        value = Result { try work(selected) }
      }
    }
    if let error { throw error }
    guard let value else { throw Invalid.archive }
    return try value.get()
  }

  static func export(source: URL, staging root: URL, to directory: URL, name: String) throws -> String {
    let files = FileManager.default
    let folder = source.standardizedFileURL.resolvingSymlinksInPath()
    guard name.lowercased().hasSuffix(".zip"),
      try source.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
      folder.deletingLastPathComponent().path == root.resolvingSymlinksInPath().path,
      folder.lastPathComponent.hasPrefix("output-"),
      try folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
    else { throw Invalid.archive }

    let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
    var failed = false
    guard
      let items = files.enumerator(
        at: folder, includingPropertiesForKeys: Array(keys),
        errorHandler: { _, _ in
          failed = true
          return false
        })
    else { throw Invalid.archive }
    var bytes = 0
    for case let file as URL in items {
      let info = try file.resourceValues(forKeys: keys)
      guard info.isSymbolicLink != true, info.isDirectory == true || info.isRegularFile == true
      else { throw Invalid.archive }
      if info.isRegularFile == true { bytes += info.fileSize ?? 0 }
      guard bytes <= 64 * 1024 * 1024 else { throw Invalid.archive }
    }
    guard !failed else { throw Invalid.archive }
    let stem = String(name.dropLast(4)).replacingOccurrences(
      of: #"[\\/:[:cntrl:]]"#, with: "_", options: .regularExpression
    ).trimmingCharacters(in: .whitespacesAndNewlines)
    let base = stem.isEmpty || stem.hasPrefix(".") ? "解压文件" : String(stem.prefix(60))
    for n in 1...10000 {
      let label = n == 1 ? base : "\(base) (\(n))"
      let target = directory.appendingPathComponent(label, isDirectory: true)
      do { try files.createDirectory(at: target, withIntermediateDirectories: false) } catch CocoaError
        .fileWriteFileExists
      { continue }
      do {
        for item in try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
          try files.copyItem(at: item, to: target.appendingPathComponent(item.lastPathComponent))
        }
        return label
      } catch {
        do { try files.removeItem(at: target) } catch { throw Invalid.partial }
        throw error
      }
    }
    throw Invalid.archive
  }
}
