import SwiftUI

struct ShotGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        Path(ShotMark.outline(in: rect, flipped: true))
    }
}

enum ShotStyle {
    static let violet = Color(red: 0.39, green: 0.26, blue: 0.94)
    static let lilac = Color(red: 0.65, green: 0.56, blue: 1)
    static let ink = Color(red: 0.095, green: 0.09, blue: 0.16)
}

struct ShotBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            if !opaque { VisualEffectBackground() }
            (dark ? ShotStyle.ink : Color.white).opacity(opaque ? 1 : (dark ? 0.75 : 0.71))
            LinearGradient(colors: [
                ShotStyle.lilac.opacity(dark ? 0.22 : 0.29),
                .clear,
                ShotStyle.violet.opacity(dark ? 0.26 : 0.17)
            ], startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [.cyan.opacity(dark ? 0.095 : 0.14), .clear],
                           center: .topTrailing, startRadius: 0, endRadius: 265)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension View {
    @ViewBuilder func shotGlass() -> some View {
        if #available(macOS 26, *) {
            background { Capsule().fill(.clear).glassEffect(.regular, in: .capsule) }
                .overlay(Capsule().strokeBorder(.primary.opacity(0.13)).allowsHitTesting(false))
        } else {
            background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.32)).allowsHitTesting(false))
        }
    }

    @ViewBuilder func shotPrimary() -> some View {
        if #available(macOS 26, *) {
            buttonStyle(.glassProminent).tint(ShotStyle.violet).buttonBorderShape(.capsule)
        } else {
            buttonStyle(.borderedProminent).tint(ShotStyle.violet).buttonBorderShape(.capsule)
        }
    }
}

struct ShotIdentity: View {
    let title: String
    let subtitle: String
    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable().frame(width: 56, height: 56).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 19, weight: .semibold))
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}
