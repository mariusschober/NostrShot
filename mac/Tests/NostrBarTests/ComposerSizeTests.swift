import Foundation
import Testing

@testable import NostrBar

struct ComposerSizeTests {
    private let screen = CGRect(x: 0, y: 0, width: 1000, height: 760)
    private var compact: CGRect { ComposerGeometry.opening(size: AppConstants.composerSize, on: screen) }

    @Test func twoLinesFitTheCompactFrame() {
        #expect(AppConstants.composerSize == CGSize(width: 620, height: 132))
        #expect(fit(0, from: compact) == compact)
        #expect(fit(48, from: compact) == compact)
        #expect(fit(.infinity, from: compact) == compact)
    }

    @Test func opensInTheUpperMiddle() {
        #expect(compact.midX == screen.midX)
        #expect(compact.maxY == 578)
    }

    @Test func growsDownwardSoTheTextStaysInPlace() {
        let expanded = fit(150.25, from: compact)
        #expect(expanded.height == 235)
        #expect(expanded.maxY == compact.maxY)
        #expect(expanded.minX == compact.minX)
        #expect(fit(150.25, from: expanded) == expanded)
        #expect(fit(48, from: expanded) == compact)
    }

    @Test func imagesAddOneRow() {
        #expect(fit(0, images: true, from: compact).height == compact.height + ComposerGeometry.images)
        #expect(fit(900, images: true, from: compact).height == ComposerGeometry.maximumHeight)
    }

    @Test func capsGrowthForLongTextAndSmallScreens() {
        #expect(fit(500, from: compact).height == 440)
        let small = CGRect(x: -520, y: 20, width: 500, height: 350)
        #expect(ComposerGeometry.fittedFrame(for: 500, hasImages: false, currentFrame: compact, visibleFrame: small) == small)
    }

    @Test func growthNearTheScreenEdgeStaysVisible() {
        let low = CGRect(x: 0, y: 0, width: 620, height: 132)
        let expanded = fit(300, from: low)
        #expect(expanded.minY == screen.minY)
        #expect(expanded.height == 384)
        #expect(expanded.minX == screen.minX)
    }

    private func fit(_ text: CGFloat, images: Bool = false, from frame: CGRect) -> CGRect {
        ComposerGeometry.fittedFrame(for: text, hasImages: images, currentFrame: frame, visibleFrame: screen)
    }
}
