// Draws every icon from ShotMark.swift, so no surface can drift from another.
//
//   scripts/make_icon.sh            writes Resources/AppIcon.icon and AppIcon.icns
//
// AppIcon.icon is an ordinary Icon Composer document: macOS 26 and later light
// its layers as Liquid Glass and derive the dark, clear and tinted versions.
import AppKit
import CoreImage

let output = URL(fileURLWithPath: CommandLine.arguments[1])
let side: CGFloat = 1024
let night: (top: UInt32, bottom: UInt32) = (0x4A22B8, 0x0B0520)

func number(_ value: CGFloat) -> String { String(format: "%.2f", value) }

func svgPath(_ path: CGPath) -> String {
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

func hex(_ value: UInt32) -> String { String(format: "#%06X", value) }

func srgb(_ value: UInt32) -> String {
    let parts = [value >> 16 & 0xFF, value >> 8 & 0xFF, value & 0xFF].map { String(format: "%.5f", Double($0) / 255) }
    return "srgb:" + parts.joined(separator: ",") + ",1.00000"
}

func svg(_ body: String) -> Data {
    let open = #"<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">"#
    return Data((open + body + "</svg>\n").utf8)
}

func shape(_ path: CGPath, fill: String) -> String {
    "<path fill=\"\(fill)\" d=\"\(svgPath(path))\"/>"
}

/// SVG counts y downwards. The leader points into the corner, so the mark sits
/// slightly towards the point it starts from.
let place = ShotMark.fit(ShotMark.full, into: CGRect(x: 158, y: 168, width: 696, height: 696), flipped: true)

func placed(_ path: CGPath) -> CGPath {
    var transform = place
    return path.copy(using: &transform)!
}

let assets = output.appending(path: "Assets")
try? FileManager.default.removeItem(at: output)
try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)

// The dark version would paint a white layer in the background colour, and the
// point everything starts from would disappear. Keep it white there too.
var layers: [[String: Any]] = [[
    "image-name": "you.svg", "name": "you", "glass": true,
    "fill-specializations": [["value": "automatic"], ["appearance": "dark", "value": ["solid": srgb(0xFFFFFF)]]],
]]
try svg(shape(placed(ShotMark.full.dot), fill: hex(0xFFFFFF)))
    .write(to: assets.appending(path: "you.svg"))

for (index, light) in ShotMark.full.lights.enumerated() {
    let axis = ShotMark.axis(light)
    let from = axis.tail.applying(place)
    let end = CGPoint(x: axis.tip.x + (axis.tip.x - axis.tail.x) * 0.05, y: axis.tip.y + (axis.tip.y - axis.tail.y) * 0.05)
    let to = end.applying(place)
    let name = "light\(index + 1)"
    let gradient = """
    <defs><linearGradient id="g" gradientUnits="userSpaceOnUse" x1="\(number(from.x))" y1="\(number(from.y))" \
    x2="\(number(to.x))" y2="\(number(to.y))"><stop offset="0" stop-color="\(hex(light.tail))" stop-opacity="0.85"/>\
    <stop offset="0.55" stop-color="\(hex(light.tail))"/><stop offset="0.9" stop-color="\(hex(light.body))"/>\
    <stop offset="1" stop-color="#FFFFFF"/></linearGradient></defs>
    """
    try svg(gradient + shape(placed(ShotMark.path(light)), fill: "url(#g)"))
        .write(to: assets.appending(path: name + ".svg"))
    layers.append(["image-name": name + ".svg", "name": name, "glass": true])
}

// The light that falls on the glass behind the mark. It is blurred, so a
// quarter of the resolution is enough.
let small = 256
let context = CGContext(data: nil, width: small, height: small, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
context.translateBy(x: 0, y: CGFloat(small))
context.scaleBy(x: CGFloat(small) / side, y: -CGFloat(small) / side)
for light in ShotMark.full.lights {
    context.addPath(placed(ShotMark.path(light)))
    context.setFillColor(ShotMark.color(light.tail))
    context.fillPath()
}
let sharp = CIImage(cgImage: context.makeImage()!)
let soft = sharp.applyingGaussianBlur(sigma: 11.5).cropped(to: sharp.extent)
let glow = CIContext().createCGImage(soft, from: sharp.extent)!
try NSBitmapImageRep(cgImage: glow).representation(using: .png, properties: [:])!
    .write(to: assets.appending(path: "glow.png"))

let document: [String: Any] = [
    "fill": [
        "linear-gradient": [srgb(night.top), srgb(night.bottom)],
        "orientation": ["start": ["x": 0.0, "y": 1.0], "stop": ["x": 0.85, "y": 0.05]],
    ],
    "groups": [
        [
            "layers": layers, "lighting": "individual", "specular": true,
            "shadow": ["kind": "none", "opacity": 0.5],
            "translucency": ["enabled": true, "value": 0.16], "blur-material": NSNull(),
        ],
        [
            "layers": [["image-name": "glow.png", "name": "glow", "glass": false, "opacity": 0.9,
                        "position": ["scale": 4, "translation-in-points": [0, 0]]]],
            "specular": false, "shadow": ["kind": "none", "opacity": 0.5],
            "translucency": ["enabled": false, "value": 0.5],
        ],
    ],
    "supported-platforms": ["squares": ["macOS", "iOS"]],
]
try JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    .write(to: output.appending(path: "icon.json"))
print("wrote \(output.path)")
