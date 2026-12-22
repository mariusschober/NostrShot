import AppKit
import QuartzCore

/// The floating pane you write on.
///
/// It takes the keyboard without activating the app, as Spotlight does. The
/// window you came from stays active and has the keyboard back the moment the
/// pane closes.
final class ComposerPanel: NSPanel, NSDraggingDestination {
    /// Called when the panel loses key status (user clicked elsewhere).
    var onResignKey: (() -> Void)?
    var onImages: (([ImageInput]) -> Void)?
    private var lastHeight: CGFloat = 0
    var hasImages = false {
        didSet {
            if hasImages != oldValue { fitEditor(contentHeight: lastHeight) }
        }
    }

    init() {
        super.init(
            contentRect: NSRect(origin: .zero, size: AppConstants.composerSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        becomesKeyOnlyIfNeeded = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        animationBehavior = .none
        tabbingMode = .disallowed

        registerForDraggedTypes([.fileURL] + ImageIntake.pasteTypes)
    }

    func show(_ content: NSView) {
        content.frame = NSRect(origin: .zero, size: AppConstants.composerSize)
        contentView = Pane.wrap(content, cornerRadius: ComposerGeometry.cornerRadius)
        setContentSize(AppConstants.composerSize)
    }

    /// Appears within a tenth of a second. Typing works from the first moment.
    func fadeIn() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { alphaValue = 1; return }
        alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.09
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
        }
    }

    override var canBecomeKey: Bool { true }

    func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        ImageIntake.canRead(sender.draggingPasteboard) ? .copy : []
    }

    func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let inputs = ImageIntake.inputs(sender.draggingPasteboard)
        guard !inputs.isEmpty else { return false }
        onImages?(inputs)
        return true
    }

    /// Opens on the screen with the pointer, always at the same height.
    func place(on screen: NSScreen?) {
        guard let visible = screen?.visibleFrame else { return }
        let target = ComposerGeometry.opening(size: frame.size, on: visible)
        if frame != target { setFrame(target, display: false) }
    }

    func fitEditor(contentHeight: CGFloat) {
        lastHeight = contentHeight
        let target = ComposerGeometry.fittedFrame(
            for: contentHeight, hasImages: hasImages, currentFrame: frame,
            visibleFrame: (screen ?? NSScreen.main)?.visibleFrame
        )
        if target != frame { setFrame(target, display: isVisible, animate: false) }
    }

    /// Where the Publish button's mark sits on screen. The shot starts here.
    var launchPoint: CGPoint { CGPoint(x: frame.maxX - 62, y: frame.minY + ComposerGeometry.footer / 2) }

    override func resignKey() {
        super.resignKey()
        onResignKey?()
    }
}

extension AppConstants {
    static let composerSize = NSSize(width: 620, height: ComposerGeometry.height(for: 0, hasImages: false))
}

enum ComposerGeometry {
    static let cornerRadius: CGFloat = 28
    static let maximumHeight: CGFloat = 440
    /// Space above the first line and below the last.
    static let textTop: CGFloat = 21
    static let textBottom: CGFloat = 5
    /// Two lines fit before the pane grows.
    static let shortText: CGFloat = 48
    static let footer: CGFloat = 58
    static let images: CGFloat = 74

    static func height(for text: CGFloat, hasImages: Bool) -> CGFloat {
        let text = text.isFinite ? ceil(text) : 0
        return min(textTop + max(text, shortText) + textBottom + (hasImages ? images : 0) + footer, maximumHeight)
    }

    /// The top edge stays where it is, so the line being written never moves.
    static func fittedFrame(for text: CGFloat, hasImages: Bool, currentFrame: NSRect, visibleFrame: NSRect?) -> NSRect {
        let width = min(AppConstants.composerSize.width, visibleFrame?.width ?? .infinity)
        let height = min(height(for: text, hasImages: hasImages), visibleFrame?.height ?? .infinity)
        let frame = NSRect(x: currentFrame.midX - width / 2, y: currentFrame.maxY - height, width: width, height: height)
        return visibleFrame.map { keep(frame, inside: $0) } ?? frame
    }

    static func opening(size: NSSize, on visible: NSRect) -> NSRect {
        let top = visible.maxY - (visible.height * 0.24).rounded()
        return keep(NSRect(x: (visible.midX - size.width / 2).rounded(), y: top - size.height,
                           width: size.width, height: size.height), inside: visible)
    }

    private static func keep(_ frame: NSRect, inside visible: NSRect) -> NSRect {
        var frame = frame
        frame.origin.x = max(min(frame.minX, visible.maxX - frame.width), visible.minX)
        frame.origin.y = max(min(frame.minY, visible.maxY - frame.height), visible.minY)
        return frame
    }
}
