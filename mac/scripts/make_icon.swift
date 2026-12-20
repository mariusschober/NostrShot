// Generates build/AppIcon.icns from a programmatically drawn icon.
// The packaging script prepends ShotMark.swift so the menu and app share one vector.
import AppKit

let outputDir = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "build/icon.iconset"

func renderIcon(size: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: size, height: size)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(size)

    let rect = NSRect(x: s * 0.095, y: s * 0.095, width: s * 0.81, height: s * 0.81)
    let radius = rect.width * 0.225
    let shape = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    let cg = NSGraphicsContext.current!.cgContext
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -s * 0.019), blur: s * 0.033,
                 color: NSColor.black.withAlphaComponent(0.27).cgColor)
    NSColor.black.setFill()
    shape.fill()
    cg.restoreGState()
    shape.addClip()

    func violet(_ rgb: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
    let gradient = NSGradient(colors: [0xAFABFF, 0x7954FF, 0x5237E5, 0x241795].map(violet))!
    gradient.draw(in: shape, angle: -58)
    func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
        NSPoint(x: rect.minX + x * rect.width, y: rect.maxY - y * rect.height)
    }
    let sheen = NSBezierPath()
    sheen.move(to: point(0, 0.64))
    sheen.curve(to: point(1, 0.08), controlPoint1: point(0.32, 0.26), controlPoint2: point(0.67, 0.32))
    sheen.line(to: point(1, 0))
    sheen.line(to: point(0, 0))
    sheen.close()
    NSGradient(starting: .white.withAlphaComponent(0.39), ending: .white.withAlphaComponent(0.03))!
        .draw(in: sheen, angle: -60)
    let reflection = NSBezierPath()
    reflection.move(to: point(0.12, 1))
    reflection.curve(to: point(1, 0.47), controlPoint1: point(0.54, 0.91), controlPoint2: point(0.79, 0.84))
    reflection.line(to: point(1, 1))
    reflection.close()
    violet(0x54BAFF).withAlphaComponent(0.19).setFill()
    reflection.fill()
    shape.lineWidth = s * 0.008
    NSColor.white.withAlphaComponent(0.35).setStroke()
    shape.stroke()
    let margin = rect.width * (size <= 32 ? 0.135 : 0.166)
    cg.addPath(ShotMark.outline(in: rect.insetBy(dx: margin, dy: margin), flipped: false))
    cg.setShadow(offset: CGSize(width: 0, height: -s * 0.009), blur: s * 0.017,
                 color: violet(0x312498).withAlphaComponent(0.34).cgColor)
    cg.setFillColor(NSColor.white.cgColor)
    cg.fillPath()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

try? FileManager.default.createDirectory(atPath: outputDir, withIntermediateDirectories: true)

let entries: [(name: String, size: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for entry in entries {
    let rep = renderIcon(size: entry.size)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        FileHandle.standardError.write("failed to render \(entry.name)\n".data(using: .utf8)!)
        continue
    }
    try data.write(to: URL(fileURLWithPath: "\(outputDir)/\(entry.name)"))
}
print("iconset written to \(outputDir)")

// Modern ICNS entries store PNGs. Keep both standard and Retina representations,
// including the sizes that share a pixel count but have different point sizes.
if CommandLine.arguments.count > 2 {
    func chunk(_ kind: String, _ bytes: Data) -> Data {
        var length = UInt32(bytes.count + 8).bigEndian
        return Data(kind.utf8) + withUnsafeBytes(of: &length) { Data($0) } + bytes
    }
    let kinds = ["icp4", "ic11", "icp5", "ic12", "ic07", "ic13", "ic08", "ic14", "ic09", "ic10"]
    var body = Data()
    for (kind, entry) in zip(kinds, entries) {
        let data = try Data(contentsOf: URL(fileURLWithPath: outputDir).appendingPathComponent(entry.name))
        body.append(chunk(kind, data))
    }
    try chunk("icns", body).write(to: URL(fileURLWithPath: CommandLine.arguments[2]), options: .atomic)
}
