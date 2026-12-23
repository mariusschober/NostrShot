import AppKit
import QuartzCore

/// The moment of posting: one light for each relay leaves the Publish button
/// and flies into the menu bar.
///
/// The lights are images on a transparent window that ignores the pointer and
/// exists only during the flight. Core Animation moves them, so your next app
/// already has the keyboard and nothing runs once they have landed.
@MainActor
final class Shot {
    private static let flight: CFTimeInterval = 0.5
    private static let gap: CFTimeInterval = 0.022
    private static let room: CGFloat = 130
    static var level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)

    func fire(lights count: Int, from start: CGPoint, to target: CGPoint, on screen: NSScreen,
              landed: @escaping @MainActor @Sendable () -> Void) {
        let count = min(max(count, 1), ShotMark.mostLights)
        let area = CGRect(x: min(start.x, target.x), y: min(start.y, target.y),
                          width: abs(start.x - target.x), height: abs(start.y - target.y))
            .insetBy(dx: -Self.room, dy: -Self.room).intersection(screen.frame).integral
        guard area.width > 1, area.height > 1 else { landed(); return }

        let window = NSWindow(contentRect: area, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = Self.level
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        window.animationBehavior = .none
        window.setAccessibilityElement(false)

        let host = NSView(frame: NSRect(origin: .zero, size: area.size))
        host.layer = CALayer()
        host.wantsLayer = true
        window.contentView = host

        let from = CGPoint(x: start.x - area.minX, y: start.y - area.minY)
        let to = CGPoint(x: target.x - area.minX, y: target.y - area.minY)
        let scale = window.backingScaleFactor
        let now = CACurrentMediaTime()

        CATransaction.begin()
        CATransaction.setCompletionBlock {
            MainActor.assumeIsolated {
                window.orderOut(nil)
                window.contentView = nil
            }
        }
        for index in 0..<count {
            let comet = Self.comet(for: ShotMark.fan(count).lights[index], scale: scale)
            comet.add(Self.path(index: index, of: count, from: from, to: to, now: now), forKey: "flight")
            host.layer?.addSublayer(comet)
        }
        CATransaction.commit()
        window.orderFrontRegardless()
        // What the lights bring fades in while they fade out.
        Task {
            try? await Task.sleep(for: .seconds(Self.flight * 0.74))
            landed()
        }
    }

    /// The lights spread like the mark, then bend towards the menu bar.
    private static func path(index: Int, of count: Int, from: CGPoint, to: CGPoint, now: CFTimeInterval) -> CAAnimation {
        let distance = hypot(to.x - from.x, to.y - from.y)
        let heading = atan2(to.y - from.y, to.x - from.x)
        let place = count == 1 ? 0 : CGFloat(index) / CGFloat(count - 1) * 2 - 1
        let leaving = heading - place * 0.85
        let first = CGPoint(x: from.x + cos(leaving) * distance * 0.44, y: from.y + sin(leaving) * distance * 0.44)
        let arriving = heading + place * 0.3
        let second = CGPoint(x: to.x - cos(arriving) * distance * 0.3, y: to.y - sin(arriving) * distance * 0.3)

        let path = CGMutablePath()
        path.move(to: from)
        path.addCurve(to: to, control1: first, control2: second)
        let move = CAKeyframeAnimation(keyPath: "position")
        move.path = path
        move.calculationMode = .paced
        move.rotationMode = .rotateAuto
        // Leaves at full speed.
        move.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 0.56, 0.5, 1)

        let size = CAKeyframeAnimation(keyPath: "transform.scale")
        size.values = [0.35, 1, 0.85, 0.2]
        size.keyTimes = [0, 0.2, 0.7, 1]
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1, 0]
        fade.keyTimes = [0, 0.06, 0.84, 1]

        let group = CAAnimationGroup()
        group.animations = [move, size, fade]
        group.duration = flight
        // The leader goes first, its neighbours follow.
        group.beginTime = now + 0.01 + Double(abs(index - count / 2)) * gap
        group.fillMode = .backwards
        group.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        return group
    }

    /// One light with its glow, pointing right, held at its bright head.
    private static func comet(for light: ShotMark.Light, scale: CGFloat) -> CALayer {
        let size = CGSize(width: 116, height: 30)
        let shape = ShotMark.path(.init(angle: 0, length: 92, bend: 0, width: 8.5, tail: light.tail, body: light.body,
                                        start: 0, tailWidth: 0.4, nose: 2.2))
            .moved(by: CGAffineTransform(translationX: 8, y: size.height / 2))
        let image = LightImage.make(size: size, scale: scale) { context in
            context.setShadow(offset: .zero, blur: 9 * scale, color: ShotMark.color(light.tail, alpha: 0.95))
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            context.addPath(shape)
            context.clip()
            let colors = [ShotMark.color(light.tail, alpha: 0), ShotMark.color(light.tail), ShotMark.color(light.body),
                          CGColor(gray: 1, alpha: 1)]
            if let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: [0, 0.55, 0.88, 1]) {
                context.drawLinearGradient(gradient, start: CGPoint(x: 8, y: 0), end: CGPoint(x: 104, y: 0),
                                           options: .drawsAfterEndLocation)
            }
            context.endTransparencyLayer()
        }
        let comet = CALayer()
        comet.contents = image
        comet.contentsScale = scale
        comet.bounds = CGRect(origin: .zero, size: size)
        comet.anchorPoint = CGPoint(x: 100 / size.width, y: 0.5)
        comet.opacity = 0
        return comet
    }
}
