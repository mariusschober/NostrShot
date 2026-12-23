import CoreGraphics
import Foundation

/// One point sends out many independent lights: you, and the relays you chose.
///
/// This is the only definition of the mark. The app icon, the menu bar, the
/// Publish button, the shot itself and the Android app are all drawn from it.
enum ShotMark {
    /// A light leaves the origin at `angle` degrees (0 = right, 90 = up).
    struct Light: Sendable {
        let angle, length, bend, width: CGFloat
        /// Saturated tail and pale body, as 0xRRGGBB. The tip is always white.
        let tail, body: UInt32
        var start: CGFloat = 14
        var tailWidth: CGFloat = 0.5
        var nose: CGFloat = 3
    }

    /// A drawable version of the mark. Its outlines are built once and reused.
    struct Cut: @unchecked Sendable {
        let origin: CGFloat
        let lights: [Light]
        let dot: CGPath
        let paths: [CGPath]
        let bounds: CGRect

        init(origin: CGFloat, lights: [Light]) {
            self.origin = origin
            self.lights = lights
            dot = CGPath(ellipseIn: CGRect(x: -origin, y: -origin, width: 2 * origin, height: 2 * origin), transform: nil)
            paths = lights.map(ShotMark.path)
            bounds = paths.reduce(dot.boundingBoxOfPath) { $0.union($1.boundingBoxOfPath) }
        }
    }

    /// The full mark, for 24 points and up.
    static let full = Cut(origin: 6.6, lights: [
        Light(angle: 86, length: 50, bend: -5, width: 8.5, tail: 0x5B4BFF, body: 0xBDB6FF),
        Light(angle: 68, length: 72, bend: -7, width: 11, tail: 0x8A3DFF, body: 0xD6BCFF),
        Light(angle: 47, length: 122, bend: -7, width: 16, tail: 0xB835FF, body: 0xEDBEFF),
        Light(angle: 29, length: 78, bend: -6, width: 11, tail: 0xF03BD0, body: 0xFFC4F1),
        Light(angle: 10, length: 54, bend: -4, width: 8.5, tail: 0x3E7BFF, body: 0xB9DCFF),
    ])

    /// Fewer, stronger lights that stay separate on an 18-point menu bar. None
    /// stands upright: a stroke above the point would read as an exclamation mark.
    static let small = Cut(origin: 11, lights: [
        Light(angle: 73, length: 84, bend: -8, width: 18, tail: 0x8A3DFF, body: 0xD6BCFF, start: 24, tailWidth: 5, nose: 1.6),
        Light(angle: 45, length: 122, bend: -8, width: 21, tail: 0xB835FF, body: 0xEDBEFF, start: 24, tailWidth: 5, nose: 1.6),
        Light(angle: 17, length: 86, bend: -6, width: 18, tail: 0x3E7BFF, body: 0xB9DCFF, start: 24, tailWidth: 5, nose: 1.6),
    ])

    private static let palette: [(tail: UInt32, body: UInt32)] = [
        (0x5B4BFF, 0xBDB6FF), (0x8A3DFF, 0xD6BCFF), (0xB835FF, 0xEDBEFF), (0xF03BD0, 0xFFC4F1), (0x3E7BFF, 0xB9DCFF),
    ]

    /// The most lights that still read as single ones.
    static let mostLights = 12
    private static let fans = (1...mostLights).map { makeFan($0, small: false) }
    private static let smallFans = (1...mostLights).map { makeFan($0, small: true) }

    /// The mark with one light for each relay. Five relays give the app icon.
    static func fan(_ count: Int, small: Bool = false) -> Cut {
        (small ? smallFans : fans)[min(max(count, 1), mostLights) - 1]
    }

    private static func makeFan(_ count: Int, small: Bool) -> Cut {
        if count == 5, !small { return full }
        if count == 3, small { return self.small }
        let leader = count / 2
        // Two lights across the whole quarter would look like the hands of a clock.
        let first: CGFloat = count == 2 ? 74 : small ? 80 : 88, last: CGFloat = count == 2 ? 38 : small ? 12 : 8
        let step = count == 1 ? 0 : (first - last) / CGFloat(count - 1)
        return Cut(origin: small ? 11 : 6.6, lights: (0..<count).map { index in
            let distance = abs(index - leader)
            // Neighbours alternate in length, so that many lights still read as single ones.
            let length: CGFloat = distance == 0 ? 122 : max(54, 94 - 9 * CGFloat(distance)) + (distance.isMultiple(of: 2) ? 9 : -9)
            let room = step == 0 ? 21 : step * .pi / 180 * length * 0.72
            let place = count == 1 ? 0.5 : count == 2 ? 0.25 + 0.5 * CGFloat(index) : CGFloat(index) / CGFloat(count - 1)
            let color = palette[Int((place * 4).rounded())]
            return Light(angle: count == 1 ? 47 : first - step * CGFloat(index), length: length, bend: -5.5,
                         width: min(distance == 0 ? (small ? 21 : 16) : (small ? 18 : 11), room),
                         tail: color.tail, body: color.body, start: small ? 24 : 14, tailWidth: small ? 4 : 0.5,
                         nose: small ? 1.6 : 3)
        })
    }

    /// Everything in one path, fitted into `rect` and centred.
    static func outline(in rect: CGRect, flipped: Bool, cut: Cut = small) -> CGPath {
        let path = CGMutablePath()
        let place = fit(cut, into: rect, flipped: flipped)
        path.addPath(cut.dot, transform: place)
        for light in cut.paths { path.addPath(light, transform: place) }
        return path
    }

    /// Maps the mark's own space (origin at zero, y up) into `rect`.
    static func fit(_ cut: Cut, into rect: CGRect, flipped: Bool) -> CGAffineTransform {
        let scale = min(rect.width / cut.bounds.width, rect.height / cut.bounds.height)
        return CGAffineTransform(translationX: rect.midX, y: rect.midY)
            .scaledBy(x: scale, y: flipped ? -scale : scale)
            .translatedBy(x: -cut.bounds.midX, y: -cut.bounds.midY)
    }

    /// Start and tip of a light, for gradients and animations.
    static func axis(_ light: Light) -> (tail: CGPoint, tip: CGPoint) {
        let radians = light.angle * .pi / 180
        let direction = CGPoint(x: cos(radians), y: sin(radians))
        return (CGPoint(x: direction.x * light.start, y: direction.y * light.start),
                CGPoint(x: direction.x * light.length, y: direction.y * light.length))
    }

    /// A stroke that widens along a bent line and ends in a streamlined nose.
    static func path(_ light: Light) -> CGPath {
        let (tail, tip) = axis(light)
        let radians = light.angle * .pi / 180
        let reach = (light.length - light.start) * 0.52
        let bend = CGPoint(x: tail.x + reach * cos(radians) + light.bend * sin(radians),
                           y: tail.y + reach * sin(radians) - light.bend * cos(radians))

        func point(_ t: CGFloat) -> CGPoint {
            let u = 1 - t
            return CGPoint(x: u * u * tail.x + 2 * u * t * bend.x + t * t * tip.x,
                           y: u * u * tail.y + 2 * u * t * bend.y + t * t * tip.y)
        }
        func direction(_ t: CGFloat) -> CGPoint {
            let u = 1 - t
            let dx = 2 * u * (bend.x - tail.x) + 2 * t * (tip.x - bend.x)
            let dy = 2 * u * (bend.y - tail.y) + 2 * t * (tip.y - bend.y)
            let length = max(hypot(dx, dy), 1e-6)
            return CGPoint(x: dx / length, y: dy / length)
        }
        func radius(_ t: CGFloat) -> CGFloat {
            let eased = pow(t * t * (3 - 2 * t), 1.25)
            return (light.tailWidth + (light.width - light.tailWidth) * eased) / 2
        }
        /// One edge of the stroke; `side` is 1 or -1.
        func edge(_ t: CGFloat, _ side: CGFloat) -> CGPoint {
            let center = point(t), along = direction(t), r = radius(t)
            return CGPoint(x: center.x - side * along.y * r, y: center.y + side * along.x * r)
        }
        func slope(_ t: CGFloat, _ side: CGFloat) -> CGPoint {
            let a = max(t - 1e-4, 0), b = min(t + 1e-4, 1)
            let p = edge(a, side), q = edge(b, side)
            return CGPoint(x: (q.x - p.x) / (b - a), y: (q.y - p.y) / (b - a))
        }

        let path = CGMutablePath()
        let steps = 5
        func follow(_ side: CGFloat, from a: CGFloat, to b: CGFloat) {
            let p = edge(a, side), q = edge(b, side), s = slope(a, side), e = slope(b, side), k = (b - a) / 3
            path.addCurve(to: q, control1: CGPoint(x: p.x + s.x * k, y: p.y + s.y * k),
                          control2: CGPoint(x: q.x - e.x * k, y: q.y - e.y * k))
        }
        /// Half an ellipse around the end at `t`, stretched by `stretch` along the stroke.
        func cap(_ t: CGFloat, from a: CGPoint, to b: CGPoint, forward: CGFloat, stretch: CGFloat) {
            let center = point(t), along = direction(t), reach = radius(t) * stretch * forward, k: CGFloat = 0.5523
            let u = CGPoint(x: along.x * reach, y: along.y * reach)
            let v = CGPoint(x: a.x - center.x, y: a.y - center.y)
            let top = CGPoint(x: center.x + u.x, y: center.y + u.y)
            path.addCurve(to: top, control1: CGPoint(x: a.x + u.x * k, y: a.y + u.y * k),
                          control2: CGPoint(x: top.x + v.x * k, y: top.y + v.y * k))
            path.addCurve(to: b, control1: CGPoint(x: top.x - v.x * k, y: top.y - v.y * k),
                          control2: CGPoint(x: b.x + u.x * k, y: b.y + u.y * k))
        }

        path.move(to: edge(0, 1))
        for i in 0..<steps { follow(1, from: CGFloat(i) / CGFloat(steps), to: CGFloat(i + 1) / CGFloat(steps)) }
        cap(1, from: edge(1, 1), to: edge(1, -1), forward: 1, stretch: light.nose)
        for i in (0..<steps).reversed() {
            follow(-1, from: CGFloat(i + 1) / CGFloat(steps), to: CGFloat(i) / CGFloat(steps))
        }
        cap(0, from: edge(0, -1), to: edge(0, 1), forward: -1, stretch: 1)
        path.closeSubpath()
        return path
    }

    static func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}
