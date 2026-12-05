// Run on macOS: swift tool/generate_app_icons.swift (from the repository root).
import AppKit

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let files = FileManager.default
func url(_ path: String) -> URL { root.appendingPathComponent(path) }
func write(_ text: String, _ path: String) throws {
    try files.createDirectory(at: url(path).deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: url(path), atomically: true, encoding: .utf8)
}
let source = try String(contentsOf: url("assets/branding/jnext-mark.svg"), encoding: .utf8)
let pathData = source.components(separatedBy: "<path d=\"")[1].components(separatedBy: "\"")[0]
let coordinates = pathData.replacingOccurrences(of: "M", with: "")
    .replacingOccurrences(of: "L", with: " ").replacingOccurrences(of: "Z", with: "")
    .split { $0 == " " || $0 == "," }.map { Double($0)! }
assert(coordinates.count >= 160 && coordinates.count.isMultiple(of: 2))
let mark = CGMutablePath()
for i in stride(from: 0, to: coordinates.count, by: 2) {
    let point = CGPoint(x: coordinates[i], y: coordinates[i + 1])
    if i == 0 { mark.move(to: point) } else { mark.addLine(to: point) }
}
mark.closeSubpath()
assert(abs(mark.boundingBox.height - 66) < 0.01)
// Adaptive layers use a 108 dp canvas; the visible mask is approximately 72 dp.
// Keep the whole mark inside the centered 66 dp safe circle.
for i in stride(from: 0, to: coordinates.count, by: 2) {
    assert(hypot((coordinates[i] - 54) * 2 / 3, (coordinates[i + 1] - 54) * 2 / 3) < 33)
}

let space = CGColorSpace(name: CGColorSpace.sRGB)!
func render(_ size: Int, radius: Double, round: Bool = false, dark: Bool = false,
            transparentBackground: Bool = false) -> Data {
    let colors = dark
        ? [CGColor(srgbRed: 37/255, green: 33/255, blue: 38/255, alpha: 1),
           CGColor(srgbRed: 21/255, green: 20/255, blue: 22/255, alpha: 1)]
        : [CGColor(srgbRed: 196/255, green: 58/255, blue: 78/255, alpha: 1),
           CGColor(srgbRed: 190/255, green: 51/255, blue: 71/255, alpha: 1)]
    let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: [0, 1])!
    // Supersample small legacy icons for clean curves at launcher sizes.
    let side = max(size, 768)
    let alpha: CGImageAlphaInfo = radius == 0 && !round && !transparentBackground ? .noneSkipLast : .premultipliedLast
    let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
        bytesPerRow: side * 4, space: space, bitmapInfo: alpha.rawValue)!
    context.translateBy(x: 0, y: CGFloat(side))
    context.scaleBy(x: CGFloat(side)/108, y: -CGFloat(side)/108)
    let bounds = CGRect(x: 0, y: 0, width: 108, height: 108)
    context.addPath(round ? CGPath(ellipseIn: bounds, transform: nil)
        : CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
    context.clip()
    if !transparentBackground {
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: 108), options: [])
    }
    context.addPath(mark)
    context.setFillColor(dark
        ? CGColor(srgbRed: 1, green: 134/255, blue: 150/255, alpha: 1)
        : CGColor(gray: 1, alpha: 1))
    context.fillPath()
    let output = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
        bytesPerRow: size * 4, space: space, bitmapInfo: alpha.rawValue)!
    output.interpolationQuality = .high
    output.draw(context.makeImage()!, in: CGRect(x: 0, y: 0, width: size, height: size))
    return NSBitmapImageRep(cgImage: output.makeImage()!).representation(using: .png, properties: [:])!
}

let res = "android/app/src/main/res"
for dark in [false, true] {
    let suffix = dark ? "_dark" : ""
    try write("""
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp" android:height="108dp"
    android:viewportWidth="108" android:viewportHeight="108">
    <group android:scaleX="0.6666667" android:scaleY="0.6666667"
        android:pivotX="54" android:pivotY="54">
        <path android:fillColor="\(dark ? "#FF8696" : "#FFFFFF")" android:pathData="\(pathData)" />
    </group>
</vector>

""", "\(res)/drawable/jnext_launcher_foreground\(suffix).xml")
    try write("""
<shape xmlns:android="http://schemas.android.com/apk/res/android" android:shape="rectangle">
    <gradient android:angle="270" android:startColor="\(dark ? "#252126" : "#C43A4E")" android:endColor="\(dark ? "#151416" : "#BE3347")" />
</shape>

""", "\(res)/drawable/jnext_launcher_background\(suffix).xml")
    for version in [26, 33] {
        let mono = version == 33 ? "    <monochrome android:drawable=\"@drawable/jnext_launcher_foreground\" />\n" : ""
        let xml = """
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@drawable/jnext_launcher_background\(suffix)" />
    <foreground android:drawable="@drawable/jnext_launcher_foreground\(suffix)" />
\(mono)</adaptive-icon>

"""
        for name in ["ic_launcher", "ic_launcher_round"] {
            try write(xml, "\(res)/mipmap-anydpi-v\(version)/\(name)\(suffix).xml")
        }
    }
    try render(192, radius: 23, dark: dark)
        .write(to: url("assets/branding/jnext-icon\(suffix).png"))
    for (density, size) in [("mdpi",48), ("hdpi",72), ("xhdpi",96), ("xxhdpi",144), ("xxxhdpi",192)] {
        try render(size, radius: 23, dark: dark)
            .write(to: url("\(res)/mipmap-\(density)/ic_launcher\(suffix).png"))
        try render(size, radius: 0, round: true, dark: dark)
            .write(to: url("\(res)/mipmap-\(density)/ic_launcher_round\(suffix).png"))
    }
}
let ios = "ios/Runner/Assets.xcassets/AppIcon.appiconset"
let contents = try JSONSerialization.jsonObject(with: Data(contentsOf: url("\(ios)/Contents.json"))) as! [String: Any]
for image in contents["images"] as! [[String: Any]] {
    guard let filename = image["filename"] as? String else { continue }
    let points = Double((image["size"] as! String).components(separatedBy: "x")[0])!
    let scale = Double((image["scale"] as? String ?? "1x").replacingOccurrences(of: "x", with: ""))!
    let appearances = image["appearances"] as? [[String: String]] ?? []
    let dark = appearances.contains { $0["appearance"] == "luminosity" && $0["value"] == "dark" }
    // Apple supplies the dark background; preserve only the colored mark in this variant.
    try render(Int(points * scale), radius: 0, dark: dark, transparentBackground: dark)
        .write(to: url("\(ios)/\(filename)"))
}
print("Generated Android adaptive / legacy icons and iOS icons from the approved C mark.")
