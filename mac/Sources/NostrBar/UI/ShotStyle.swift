import AppKit
import SwiftUI

struct ShotGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        Path(ShotMark.outline(in: rect, flipped: true))
    }
}

enum ShotStyle {
    static let violet = Color(red: 0.42, green: 0.24, blue: 0.96)
    static let caret = NSColor(srgbRed: 0.53, green: 0.35, blue: 1, alpha: 1)
    /// For text we draw on glass ourselves. The system's label colours are meant to be blended
    /// there and come out dark on dark when they are simply painted.
    static let ink = NSColor(name: nil) { appearance in
        let dark = appearance.bestMatch(from: [.aqua, .darkAqua, .vibrantLight, .vibrantDark])
        return dark == .darkAqua || dark == .vibrantDark ? .white : NSColor(white: 0.08, alpha: 1)
    }
    /// The night behind the app icon.
    static let night = LinearGradient(colors: [Color(cgColor: ShotMark.color(0x4A22B8)), Color(cgColor: ShotMark.color(0x0B0520))],
                                      startPoint: .top, endPoint: .bottom)
}

extension ShapeStyle where Self == Color {
    /// Quieter text that still reads well on glass, whatever lies behind it.
    static var soft: Color { .primary.opacity(0.66) }
}

/// One pane of real glass behind a whole panel. What lies on it stays flat:
/// glass on glass turns muddy and costs a second blur.
@MainActor
enum Pane {
    static func wrap(_ content: NSView, cornerRadius: CGFloat) -> NSView {
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = cornerRadius
            glass.contentView = content
            return glass
        }
        let pane = NSVisualEffectView()
        pane.material = .popover
        pane.blendingMode = .behindWindow
        pane.state = .active
        pane.maskImage = mask(cornerRadius)
        content.frame = pane.bounds
        content.autoresizingMask = [.width, .height]
        pane.addSubview(content)
        return pane
    }

    /// Rounds the blur itself. A layer mask would leave square corners behind it.
    private static func mask(_ radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// A round symbol button that shows its shape only under the pointer.
struct QuietButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(.primary.opacity(enabled ? 0.78 : 0.28))
            .frame(width: 34, height: 34)
            .background(.primary.opacity(configuration.isPressed ? 0.16 : hovering && enabled ? 0.09 : 0), in: Circle())
            .contentShape(Circle())
            .onHover { hovering = $0 }
    }
}

/// The one bright thing on the glass.
struct ShotButton: ButtonStyle {
    var height: CGFloat = 36
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(enabled ? Color.white : Color.primary.opacity(0.45))
            .padding(.horizontal, height * 0.46)
            .frame(height: height)
            .background {
                Capsule().fill(.primary.opacity(0.08))
                Capsule()
                    .fill(LinearGradient(colors: [Color(cgColor: ShotMark.color(0x8E5BFF)), Color(cgColor: ShotMark.color(0x5A2BE6))],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay {
                        Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.5), .white.opacity(0.06)],
                                                              startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    }
                    .brightness(configuration.isPressed ? -0.07 : hovering ? 0.05 : 0)
                    .opacity(enabled ? 1 : 0)
            }
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed && !still ? 0.97 : 1)
            .animation(still ? nil : .easeOut(duration: 0.14), value: enabled)
            .onHover { hovering = $0 }
    }
}
