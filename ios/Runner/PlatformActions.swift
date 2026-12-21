import Flutter
import CoreText
import ImageIO
import PhotosUI
import UIKit
import UniformTypeIdentifiers

final class PlatformActions: NSObject, PHPickerViewControllerDelegate {
  private let zip = ZipDocuments()
  private let queue = DispatchQueue(label: "io.github.jnext.images", qos: .userInitiated)
  private var imageReply: FlutterResult?
  private static let imageLimit = 16 * 1024 * 1024

  func handle(_ call: FlutterMethodCall, presenter: UIViewController?, result: @escaping FlutterResult) {
    switch call.method {
    case "hasColorEmojiFont":
      result(Self.hasColorEmojiFont())
    case "pickZip", "pickZipFolder", "zipDirectory", "exportZip":
      zip.handle(call, presenter: presenter, result: result)
    case "systemInfo":
      let bundle = Bundle.main
      let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
      let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
      let device = UIDevice.current
      result([
        "version": "\(version)+\(build)", "system": "\(device.systemName) \(device.systemVersion)",
        "device": device.model,
      ])
    case "cacheDirectory", "imageDirectory":
      let saved = call.method == "imageDirectory"
      do {
        let files = FileManager.default
        let root = try files.url(
          for: saved ? .applicationSupportDirectory : .cachesDirectory,
          in: .userDomainMask, appropriateFor: nil, create: true
        )
        .appendingPathComponent(saved ? "saved-images" : "jnext-content", isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        result(root.path)
      } catch {
        result(FlutterError(code: "directory_failed", message: "无法打开应用目录", details: nil))
      }
    case "cacheBytes", "clearCache":
      // Dart manages jnext-content separately. Only count native staging files.
      zip.manageCache(clear: call.method == "clearCache", result: result)
    case "openExternal", "openDownloadLink", "openMagnet":
      open(call, result: result)
    case "pickImage":
      guard let presenter, imageReply == nil else {
        result(FlutterError(code: "picker_failed", message: "无法打开照片选择器", details: nil))
        return
      }
      var configuration = PHPickerConfiguration()
      configuration.filter = .images
      configuration.selectionLimit = 1
      configuration.preferredAssetRepresentationMode = .compatible
      let picker = PHPickerViewController(configuration: configuration)
      picker.delegate = self
      imageReply = result
      presenter.present(picker, animated: true)
    case "avatarVariants", "saveImage":
      guard let input = call.arguments as? FlutterStandardTypedData,
        !input.data.isEmpty, input.data.count <= Self.imageLimit
      else {
        result(Self.imageError)
        return
      }
      if call.method == "saveImage" {
        saveImage(input.data, result: result)
      } else {
        queue.async {
          let variants = Self.avatarVariants(input.data)
          DispatchQueue.main.async {
            if let variants { result(variants) } else { result(Self.imageError) }
          }
        }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  static func hasColorEmojiFont() -> Bool {
    let font = CTFontCreateWithName("AppleColorEmoji" as CFString, 17, nil)
    return containsColorGlyphs(font)
  }

  static func containsColorGlyphs(_ font: CTFont) -> Bool {
    // A missing simulator font can silently resolve to LastResort.
    guard CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs) else { return false }
    guard let tables = CTFontCopyAvailableTables(font, []) else { return false }
    for index in 0..<CFArrayGetCount(tables) {
      let tag = UInt(bitPattern: CFArrayGetValueAtIndex(tables, index))
      if [0x73626978, 0x434F4C52, 0x53564720].contains(tag) { return true }
    }
    return false
  }

  private func open(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let web = call.method == "openExternal"
    guard let raw = call.arguments as? String, let url = URL(string: raw),
      let scheme = url.scheme?.lowercased(),
      web
        ? (["http", "https"].contains(scheme) && url.host?.isEmpty == false)
        : Self.validLink(raw, scheme: scheme, magnetOnly: call.method == "openMagnet")
    else {
      result(FlutterError(code: "invalid_url", message: "无效链接", details: nil))
      return
    }
    UIApplication.shared.open(url) { opened in
      if opened {
        result(nil)
      } else {
        result(FlutterError(code: "no_handler", message: "没有可打开此链接的应用", details: nil))
      }
    }
  }

  static func validLink(_ raw: String, scheme: String, magnetOnly: Bool) -> Bool {
    guard raw.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil else {
      return false
    }
    if scheme == "magnet" {
      guard raw.lowercased().hasPrefix("magnet:?"), !raw.contains("#"),
        let items = URLComponents(string: raw)?.queryItems
      else { return false }
      let hash = #"^urn:(btih:([a-f0-9]{40}|[a-z2-7]{32})|btmh:1220[a-f0-9]{64})$"#
      return items.contains {
        $0.name == "xt" && $0.value?.range(of: hash, options: [.regularExpression, .caseInsensitive]) != nil
      }
    }
    guard !magnetOnly else { return false }
    if scheme == "ed2k" {
      let file =
        #"^ed2k://\|file\|[^|?#]+\|[0-9]+\|[a-f0-9]{32}\|(?:h=[a-z2-7]{32}\|)?/(?:\|sources,[^|?#]+\|/)?$"#
      return raw.range(of: file, options: [.regularExpression, .caseInsensitive]) != nil
    }
    guard scheme == "thunder", raw.utf8.count <= 65536, raw.lowercased().hasPrefix("thunder://") else {
      return false
    }
    var encoded = String(raw.dropFirst(10)).replacingOccurrences(of: "-", with: "+")
      .replacingOccurrences(of: "_", with: "/")
    while !encoded.utf8.count.isMultiple(of: 4) { encoded += "=" }
    guard let data = Data(base64Encoded: encoded), let text = String(data: data, encoding: .utf8),
      text.hasPrefix("AA"), text.hasSuffix("ZZ"),
      text.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
      let target = URL(string: String(text.dropFirst(2).dropLast(2))),
      let protocolName = target.scheme?.lowercased()
    else { return false }
    return ["http", "https", "ftp"].contains(protocolName) && target.host?.isEmpty == false
      && target.fragment == nil
  }

  private static var imageError: FlutterError {
    FlutterError(code: "invalid_image", message: "无法读取图片，请选择 16 MB 以内的图片", details: nil)
  }

  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    let reply = imageReply
    imageReply = nil
    picker.dismiss(animated: true)
    guard let provider = results.first?.itemProvider else {
      reply?(nil)
      return
    }
    provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { url, _ in
      // The system removes its temporary copy as soon as this callback returns.
      guard let url, let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
        size > 0, size <= Self.imageLimit, let data = try? Data(contentsOf: url),
        let source = CGImageSourceCreateWithData(data as CFData, nil),
        let type = CGImageSourceGetType(source)
      else {
        DispatchQueue.main.async { reply?(Self.imageError) }
        return
      }
      let bytes: Data?
      if [UTType.png, .jpeg, .webP].contains(where: { $0.identifier == type as String }) {
        bytes = data
      } else {
        bytes = Self.thumbnail(source, maxSide: 4096)?.jpegData(compressionQuality: 0.9)
      }
      DispatchQueue.main.async {
        guard let bytes, bytes.count <= Self.imageLimit else {
          reply?(Self.imageError)
          return
        }
        reply?(FlutterStandardTypedData(bytes: bytes))
      }
    }
  }

  private static func thumbnail(_ source: CGImageSource, maxSide: Int) -> UIImage? {
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: maxSide,
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
      return nil
    }
    return UIImage(cgImage: image)
  }

  static func avatarVariants(_ data: Data) -> [String: FlutterStandardTypedData]? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
      let photo = thumbnail(source, maxSide: 2048)?.cgImage
    else { return nil }
    let side = min(photo.width, photo.height)
    let square = CGRect(x: (photo.width - side) / 2, y: (photo.height - side) / 2, width: side, height: side)
    guard let cropped = photo.cropping(to: square) else { return nil }
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    var variants = [String: FlutterStandardTypedData]()
    for (index, pixels) in [200, 120, 48].enumerated() {
      let rect = CGRect(x: 0, y: 0, width: pixels, height: pixels)
      let renderer = UIGraphicsImageRenderer(size: rect.size, format: format)
      let bytes = renderer.jpegData(withCompressionQuality: 0.9) { _ in
        UIImage(cgImage: cropped).draw(in: rect)
      }
      variants["avatar\(index + 1)"] = FlutterStandardTypedData(bytes: bytes)
    }
    return variants
  }

  private func saveImage(_ data: Data, result: @escaping FlutterResult) {
    guard CGImageSourceCreateWithData(data as CFData, nil) != nil else {
      result(Self.imageError)
      return
    }
    PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
      guard status == .authorized || status == .limited else {
        DispatchQueue.main.async {
          result(FlutterError(code: "photo_denied", message: "请允许保存图片到相册后重试", details: nil))
        }
        return
      }
      PHPhotoLibrary.shared().performChanges({
        PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
      }) { success, _ in
        DispatchQueue.main.async {
          if success {
            result(nil)
          } else {
            result(FlutterError(code: "save_failed", message: "保存失败，请检查相册权限和存储空间", details: nil))
          }
        }
      }
    }
  }
}
