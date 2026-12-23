import AppKit
import SwiftUI

/// The mark as something alive: one point, and one light for each relay.
///
/// Every light is drawn once into a small image. After that Core Animation only
/// moves and fades the images, so a relay that connects costs no drawing at all.
final class LightsView: NSView {
    enum Tone { case spectrum, white }

    struct Look: Equatable {
        var count = 5
        var tone = Tone.spectrum
        /// Stronger strokes for sizes below 24 points.
        var small = false
    }

    private var look = Look()
    private var levels: [Float] = []
    private var extended = true
    private var drawn: (look: Look, size: CGSize, scale: CGFloat, dark: Bool)?
    private let resting = CALayer()
    private var lights: [CALayer] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = CALayer()
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer?.addSublayer(resting)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used") }

    /// - Parameters:
    ///   - levels: brightness of each light, from 0 to 1.
    ///   - extended: false keeps the lights inside the point, ready to go. A small mark
    ///     still shows its faint outline: a lone point would read as a full stop.
    func show(_ look: Look, levels: [Float], extended: Bool, animated: Bool) {
        let isNew = self.look != look
        self.look = look
        if isNew { redraw() }
        let moves = extended != self.extended
        self.levels = levels
        self.extended = extended
        CATransaction.begin()
        CATransaction.setDisableActions(!animated || isNew)
        CATransaction.setAnimationDuration(0.28)
        for (index, light) in lights.enumerated() {
            light.opacity = extended ? level(index) : 0
            if moves, animated, !isNew { shoot(light, index: index) }
            light.transform = reach(index)
        }
        resting.opacity = extended || look.small ? 1 : 0
        CATransaction.commit()
    }

    private func level(_ index: Int) -> Float { index < levels.count ? min(max(levels[index], 0), 1) : 0 }
    private func reach(_ index: Int) -> CATransform3D {
        extended ? CATransform3DIdentity : CATransform3DMakeScale(0.2, 0.2, 1)
    }

    /// The lights leave the point one after the other.
    private func shoot(_ light: CALayer, index: Int) {
        let spring = CASpringAnimation(keyPath: "transform.scale")
        spring.fromValue = light.presentation()?.value(forKeyPath: "transform.scale") ?? (extended ? 0.2 : 1)
        spring.toValue = extended ? 1 : 0.2
        spring.mass = 1
        spring.stiffness = 420
        spring.damping = extended ? 20 : 40
        spring.beginTime = CACurrentMediaTime() + (extended ? Double(index) * 0.018 : 0)
        spring.duration = spring.settlingDuration
        spring.fillMode = .backwards
        light.add(spring, forKey: "shoot")
    }

    override func layout() {
        super.layout()
        redraw()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        redraw()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        redraw()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func redraw() {
        let size = bounds.size
        guard size.width > 0, size.height > 0 else { return }
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        if let drawn, drawn == (look, size, scale, dark) { return }
        drawn = (look, size, scale, dark)

        let cut = ShotMark.fan(look.count, small: look.small)
        let place = ShotMark.fit(cut, into: bounds, flipped: false)
        let origin = CGPoint.zero.applying(place)
        let ink = look.tone == .white ? CGColor(gray: 1, alpha: 1)
            : dark ? CGColor(gray: 1, alpha: 0.95) : ShotMark.color(0x3B1FA3)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        layer?.sublayers?.filter { $0 !== resting }.forEach { $0.removeFromSuperlayer() }
        lights.removeAll()

        func add(_ image: CGImage?, to layer: CALayer) {
            layer.contents = image
            layer.contentsScale = scale
            // Scaling keeps the point still, so a light grows out of it.
            layer.anchorPoint = CGPoint(x: origin.x / size.width, y: origin.y / size.height)
            layer.bounds = CGRect(origin: .zero, size: size)
            layer.position = origin
        }
        add(LightImage.make(size: size, scale: scale) { context in
            for path in cut.paths { context.addPath(path.moved(by: place)) }
            context.setFillColor(look.tone == .white ? CGColor(gray: 1, alpha: 0.3)
                                 : dark ? CGColor(gray: 1, alpha: 0.2) : ShotMark.color(0x2A1670, alpha: 0.17))
            context.fillPath()
        }, to: resting)

        for (index, light) in cut.lights.enumerated() {
            let sprite = CALayer()
            add(LightImage.make(size: size, scale: scale) { context in
                LightImage.fill(cut.paths[index].moved(by: place), light: light, place: place, in: context,
                                tone: look.tone, dark: dark)
            }, to: sprite)
            sprite.opacity = extended ? level(index) : 0
            sprite.transform = reach(index)
            layer?.addSublayer(sprite)
            lights.append(sprite)
        }
        let point = CALayer()
        add(LightImage.make(size: size, scale: scale) { context in
            context.addPath(cut.dot.moved(by: place))
            context.setFillColor(ink)
            context.fillPath()
        }, to: point)
        layer?.addSublayer(point)
    }
}

enum LightImage {
    static func make(size: CGSize, scale: CGFloat, _ draw: (CGContext) -> Void) -> CGImage? {
        let width = Int((size.width * scale).rounded(.up)), height = Int((size.height * scale).rounded(.up))
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                        | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        draw(context)
        return context.makeImage()
    }

    /// Bright at the tip in the dark, saturated at the tip on light glass.
    static func fill(_ path: CGPath, light: ShotMark.Light, place: CGAffineTransform, in context: CGContext,
                     tone: LightsView.Tone, dark: Bool) {
        let axis = ShotMark.axis(light)
        let colors: [CGColor] = switch (tone, dark) {
        case (.white, _): [CGColor(gray: 1, alpha: 0.75), CGColor(gray: 1, alpha: 1)]
        case (_, true): [ShotMark.color(light.tail), ShotMark.color(light.body)]
        case (_, false): [ShotMark.color(light.tail, alpha: 0.55), ShotMark.color(light.tail)]
        }
        guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray,
                                        locations: [0.1, 0.85]) else { return }
        context.saveGState()
        context.addPath(path)
        context.clip()
        context.drawLinearGradient(gradient, start: axis.tail.applying(place), end: axis.tip.applying(place),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }
}

extension CGPath {
    func moved(by transform: CGAffineTransform) -> CGPath {
        var transform = transform
        return copy(using: &transform) ?? self
    }
}

/// The live mark in SwiftUI.
struct Lights: NSViewRepresentable {
    var levels: [Float]
    var extended = true
    var tone = LightsView.Tone.spectrum
    var small = false
    @Environment(\.accessibilityReduceMotion) private var still

    func makeNSView(context: Context) -> LightsView { LightsView() }

    func updateNSView(_ view: LightsView, context: Context) {
        view.show(.init(count: max(levels.count, 1), tone: tone, small: small),
                  levels: levels, extended: extended, animated: !still)
    }
}
