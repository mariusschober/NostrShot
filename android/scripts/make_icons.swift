// Writes the Android icons from the Mac's ShotMark.swift, so both apps carry the same mark.
//
//   android/scripts/make_icons.sh
import CoreGraphics
import Foundation
import ImageIO

let output = URL(fileURLWithPath: CommandLine.arguments[1])

func number(_ value: CGFloat) -> String { String(format: "%.2f", value) }
func hex(_ value: UInt32, alpha: UInt32 = 0xFF) -> String { String(format: "#%02X%06X", alpha, value) }

func pathData(_ path: CGPath) -> String {
    var out = ""
    path.applyWithBlock { pointer in
        let element = pointer.pointee, p = element.points
        func add(_ command: String, _ count: Int) {
            out += command + (0..<count).map { number(p[$0].x) + "," + number(p[$0].y) }.joined(separator: " ")
        }
        switch element.type {
        case .moveToPoint: add("M", 1)
        case .addLineToPoint: add("L", 1)
        case .addQuadCurveToPoint: add("Q", 2)
        case .addCurveToPoint: add("C", 3)
        case .closeSubpath: out += "Z"
        @unknown default: break
        }
    }
    return out
}

func placed(_ path: CGPath, _ place: CGAffineTransform) -> CGPath {
    var place = place
    return path.copy(using: &place)!
}

func write(_ name: String, size: Int, viewport: Int, _ body: String) throws {
    let xml = """
    <!-- Drawn by android/scripts/make_icons.sh. Change ShotMark.swift, not this file. -->
    <vector xmlns:android="http://schemas.android.com/apk/res/android"
        xmlns:aapt="http://schemas.android.com/aapt"
        android:width="\(size)dp" android:height="\(size)dp"
        android:viewportWidth="\(viewport)" android:viewportHeight="\(viewport)">
    \(body)</vector>

    """
    try Data(xml.utf8).write(to: output.appending(path: name + ".xml"))
}

func plain(_ path: CGPath) -> String {
    "    <path android:fillColor=\"#FFFFFFFF\" android:pathData=\"\(pathData(path))\"/>\n"
}

func gradient(_ path: CGPath, _ attributes: String, _ stops: [(CGFloat, String)]) -> String {
    let items = stops.map { "                <item android:offset=\"\($0.0)\" android:color=\"\($0.1)\"/>\n" }.joined()
    return """
        <path android:pathData="\(pathData(path))">
            <aapt:attr name="android:fillColor">
                <gradient \(attributes)>
    \(items)            </gradient>
            </aapt:attr>
        </path>

    """
}

// Buttons, tile, widgets and the notification-sized places.
let glyph = ShotMark.fit(ShotMark.small, into: CGRect(x: 2, y: 2, width: 20, height: 20), flipped: true)
try write("ic_shot", size: 24, viewport: 24,
          plain(placed(ShotMark.small.dot, glyph)) + ShotMark.small.paths.map { plain(placed($0, glyph)) }.joined())

// Launchers cut a circle of 72 out of 108 and only promise to show the inner 66.
let place = ShotMark.fit(ShotMark.full, into: CGRect(x: 30.2, y: 29.8, width: 48.4, height: 48.4), flipped: true)

/// The colour of a light fades up to its very end, which the nose carries past the tip.
let fade: [(at: CGFloat, color: KeyPath<ShotMark.Light, UInt32>?)] = [(0, \.tail), (0.42, \.tail), (0.74, \.body), (0.97, nil)]
func reach(_ light: ShotMark.Light) -> (from: CGPoint, to: CGPoint) {
    let axis = ShotMark.axis(light), past = 1 + light.width / 2 * light.nose / light.length
    return (axis.tail, CGPoint(x: axis.tip.x * past, y: axis.tip.y * past))
}

func inColor(_ place: CGAffineTransform) -> String {
    ShotMark.full.lights.map { light in
        let from = reach(light).from.applying(place), to = reach(light).to.applying(place)
        return gradient(
            placed(ShotMark.path(light), place),
            "android:startX=\"\(number(from.x))\" android:startY=\"\(number(from.y))\" android:endX=\"\(number(to.x))\" android:endY=\"\(number(to.y))\"",
            fade.map { ($0.at, hex($0.color.map { light[keyPath: $0] } ?? 0xFFFFFF)) })
    }.joined() + plain(placed(ShotMark.full.dot, place))
}

let dot = plain(placed(ShotMark.full.dot, place))
try write("ic_launcher_foreground", size: 108, viewport: 108, inColor(place))
// The same without the wide margin, for the smallest widget.
try write("ic_shot_lights", size: 48, viewport: 48,
          inColor(ShotMark.fit(ShotMark.full, into: CGRect(x: 1, y: 1, width: 46, height: 46), flipped: true)))
try write("ic_launcher_monochrome", size: 108, viewport: 108,
          dot + ShotMark.full.paths.map { plain(placed($0, place)) }.joined())

// The night, and the light that falls on it.
let all = CGPath(rect: CGRect(x: 0, y: 0, width: 108, height: 108), transform: nil)
let night = gradient(all, "android:startX=\"24\" android:startY=\"14\" android:endX=\"82\" android:endY=\"98\"",
                     [(0, hex(0x4A22B8)), (1, hex(0x0B0520))])
let violet = gradient(all, "android:type=\"radial\" android:centerX=\"53\" android:centerY=\"55\" android:gradientRadius=\"42\"",
                      [(0, hex(0x9A3DFF, alpha: 0x80)), (0.5, hex(0x8A3DFF, alpha: 0x38)), (1, hex(0x8A3DFF, alpha: 0))])
let pink = gradient(all, "android:type=\"radial\" android:centerX=\"67\" android:centerY=\"41\" android:gradientRadius=\"24\"",
                    [(0, hex(0xD545F0, alpha: 0x66)), (1, hex(0xD545F0, alpha: 0))])
try write("ic_shot_background", size: 108, viewport: 108, night + violet + pink)

// The store and the guides show the same icon as one flat picture.
let side: CGFloat = 512
let picture = CGContext(data: nil, width: Int(side), height: Int(side), bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func shade(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
    CGGradient(colorsSpace: nil, colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
}
picture.drawLinearGradient(shade([(0, ShotMark.color(0x4A22B8)), (1, ShotMark.color(0x0B0520))]),
                           start: CGPoint(x: 0, y: side), end: CGPoint(x: side * 0.85, y: side * 0.05),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
let wide = ShotMark.fit(ShotMark.full, into: CGRect(x: 79, y: 88, width: 348, height: 348), flipped: false)
for (light, path) in zip(ShotMark.full.lights, ShotMark.full.paths) {
    // Each light first falls on the night behind it, then shines itself.
    picture.saveGState()
    picture.setShadow(offset: .zero, blur: 58, color: ShotMark.color(light.tail, alpha: 0.95))
    picture.addPath(placed(path, wide))
    picture.setFillColor(ShotMark.color(light.tail))
    picture.fillPath()
    picture.restoreGState()
}
for (light, path) in zip(ShotMark.full.lights, ShotMark.full.paths) {
    picture.saveGState()
    picture.addPath(placed(path, wide))
    picture.clip()
    picture.drawLinearGradient(shade(fade.map { ($0.at, ShotMark.color($0.color.map { light[keyPath: $0] } ?? 0xFFFFFF)) }),
                               start: reach(light).from.applying(wide), end: reach(light).to.applying(wide),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    picture.restoreGState()
}
picture.addPath(placed(ShotMark.full.dot, wide))
picture.setFillColor(ShotMark.color(0xFFFFFF))
picture.fillPath()
let listing = URL(fileURLWithPath: CommandLine.arguments[2])
let file = CGImageDestinationCreateWithURL(listing as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(file, picture.makeImage()!, nil)
guard CGImageDestinationFinalize(file) else { fatalError("Could not write \(listing.path)") }
print("wrote ic_shot, ic_shot_lights, ic_launcher_foreground, ic_launcher_monochrome, ic_shot_background and the listing icon")
