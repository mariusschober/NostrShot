import AppKit

/// The Android launcher mark in its original 48-point, y-down coordinates.
/// Keep the gap between the plane and trail even on the menu bar.
enum ShotMark {
    static func outline(in rect: CGRect, flipped: Bool) -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 3.3, y: 18.1))
        path.addLine(to: CGPoint(x: 40.3, y: 3.8))
        path.addCurve(to: CGPoint(x: 44.2, y: 7.7),
                      control1: CGPoint(x: 43.1, y: 2.7), control2: CGPoint(x: 45.3, y: 4.9))
        path.addLine(to: CGPoint(x: 29.9, y: 44.7))
        path.addCurve(to: CGPoint(x: 25.7, y: 44.5),
                      control1: CGPoint(x: 29.1, y: 46.6), control2: CGPoint(x: 26.4, y: 46.5))
        path.addLine(to: CGPoint(x: 20.3, y: 28.8))
        path.addLine(to: CGPoint(x: 34.7, y: 13.3))
        path.addLine(to: CGPoint(x: 17.5, y: 25))
        path.addLine(to: CGPoint(x: 3.5, y: 22.3))
        path.addCurve(to: CGPoint(x: 3.3, y: 18.1),
                      control1: CGPoint(x: 1.2, y: 21.8), control2: CGPoint(x: 1.1, y: 18.9))
        path.closeSubpath()
        path.move(to: CGPoint(x: 4.6, y: 39.1))
        path.addLine(to: CGPoint(x: 15.6, y: 30.1))
        path.addQuadCurve(to: CGPoint(x: 17.9, y: 30.1), control: CGPoint(x: 16.9, y: 29))
        path.addQuadCurve(to: CGPoint(x: 17.9, y: 32.4), control: CGPoint(x: 19, y: 31.1))
        path.addLine(to: CGPoint(x: 8.9, y: 43.4))
        path.addCurve(to: CGPoint(x: 4.6, y: 39.1),
                      control1: CGPoint(x: 5.9, y: 46.9), control2: CGPoint(x: 1.1, y: 42.1))
        path.closeSubpath()
        var transform = CGAffineTransform(translationX: rect.minX, y: flipped ? rect.minY : rect.maxY)
            .scaledBy(x: rect.width / 48, y: (flipped ? 1 : -1) * rect.height / 48)
        return path.copy(using: &transform)!
    }
}
