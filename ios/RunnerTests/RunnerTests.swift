import Flutter
import CoreText
import Testing
import UIKit

@testable import Runner

struct RunnerTests {
  @Test func monochromeAndMissingFontsCannotEnableSystemColorEmoji() {
    let text = CTFontCreateWithName("PingFangSC-Regular" as CFString, 17, nil)
    let missing = CTFontCreateWithName("JNext-Does-Not-Exist" as CFString, 17, nil)
    #expect(!PlatformActions.containsColorGlyphs(text))
    #expect(!PlatformActions.containsColorGlyphs(missing))
  }
  @Test func zipExportPreservesExistingFilesAndRejectsEscapes() throws {
    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? files.removeItem(at: directory) }
    let staging = directory.appendingPathComponent("private")
    let source = staging.appendingPathComponent("output-one")
    let destination = directory.appendingPathComponent("chosen")
    let existing = destination.appendingPathComponent("example")
    try files.createDirectory(at: source, withIntermediateDirectories: true)
    try files.createDirectory(at: existing, withIntermediateDirectories: true)
    let original = existing.appendingPathComponent("item")
    try Data([1]).write(to: original)
    try Data([2]).write(to: source.appendingPathComponent("item"))
    let saved = try ZipDocuments.export(
      source: source, staging: staging, to: destination, name: "example.zip")
    #expect(saved == "example (2)")
    #expect(try Data(contentsOf: original) == Data([1]))
    #expect(
      try Data(contentsOf: destination.appendingPathComponent(saved).appendingPathComponent("item"))
        == Data([2]))
    try files.createSymbolicLink(at: source.appendingPathComponent("link"), withDestinationURL: original)
    #expect(throws: (any Error).self) {
      try ZipDocuments.export(source: source, staging: staging, to: destination, name: "unsafe.zip")
    }
    #expect(throws: (any Error).self) {
      try ZipDocuments.export(source: existing, staging: staging, to: destination, name: "invalid.zip")
    }
    #expect(try files.contentsOfDirectory(atPath: destination.path).count == 2)
  }

  @Test func avatarJPEGsUsePixelSizesRegardlessOfDisplayScale() throws {
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 120))
    let photo = renderer.pngData { context in
      UIColor.red.setFill()
      context.fill(CGRect(x: 0, y: 0, width: 240, height: 120))
    }
    let variants = try #require(PlatformActions.avatarVariants(photo))
    for (key, size) in [("avatar1", 200), ("avatar2", 120), ("avatar3", 48)] {
      let data = try #require(variants[key]?.data)
      #expect(data.starts(with: [0xff, 0xd8]))
      let image = try #require(UIImage(data: data)?.cgImage)
      #expect(image.width == size && image.height == size)
    }
  }

  @Test func nativeLinkDispatchRejectsUnsupportedTargets() {
    let hash = String(repeating: "a", count: 40)
    let magnet = "magnet:?dn=sample&xt=urn%3Abtih%3A" + hash
    #expect(PlatformActions.validLink(magnet, scheme: "magnet", magnetOnly: true))
    #expect(!PlatformActions.validLink(magnet + "#fragment", scheme: "magnet", magnetOnly: true))
    for target in ["file:///private", "javascript:noop", "https://example.org/file"] {
      let link = "thunder://" + Data(("AA" + target + "ZZ").utf8).base64EncodedString()
      #expect(
        PlatformActions.validLink(link, scheme: "thunder", magnetOnly: false) == target.hasPrefix("https:"))
      #expect(!PlatformActions.validLink(link, scheme: "thunder", magnetOnly: true))
    }
  }
}
