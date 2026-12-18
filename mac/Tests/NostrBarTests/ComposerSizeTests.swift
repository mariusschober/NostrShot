import Foundation
import Testing

@testable import NostrBar

struct ComposerSizeTests {
    private let compact = CGRect(x: 220, y: 306, width: 560, height: 148)
    private let screen = CGRect(x: 0, y: 0, width: 1000, height: 760)

    @Test func shortTextKeepsTheCompactFrame() {
        #expect(fit(0, from: compact, on: screen) == compact)
        #expect(fit(63, from: compact, on: screen) == compact)
    }

    @Test func growingAndShrinkingPreserveTheCenter() {
        let expanded = fit(150.25, from: compact, on: screen)
        #expect(expanded.height == 231)
        #expect(expanded.midX == compact.midX)
        #expect(expanded.midY == compact.midY)
        #expect(fit(150.25, from: expanded, on: screen) == expanded)
        #expect(fit(63, from: expanded, on: screen) == compact)
    }

    @Test func capsGrowthForLongTextAndSmallScreens() {
        #expect(fit(500, from: compact, on: screen).height == 440)

        let smallScreen = CGRect(x: -520, y: 20, width: 500, height: 350)
        #expect(fit(500, from: compact, on: smallScreen) == smallScreen)
    }

    @Test func growthNearScreenEdgeStaysVisible() {
        let atTop = CGRect(x: 0, y: 612, width: 560, height: 148)
        let expanded = fit(300, from: atTop, on: screen)
        #expect(expanded.height == 380)
        #expect(expanded.maxY == screen.maxY)
        #expect(fit(300, from: expanded, on: screen) == expanded)
    }

    private func fit(_ contentHeight: CGFloat, from frame: CGRect, on screen: CGRect) -> CGRect {
        ComposerGeometry.fittedFrame(
            for: contentHeight,
            currentFrame: frame,
            compactSize: compact.size,
            visibleFrame: screen
        )
    }
}
