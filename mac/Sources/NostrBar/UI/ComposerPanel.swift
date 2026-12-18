import AppKit

/// Borderless-feeling floating panel that hosts the composer.
final class ComposerPanel: NSPanel, NSWindowDelegate, NSDraggingDestination {
    /// Called when the panel loses key status (user clicked elsewhere).
    var onResignKey: (() -> Void)?
    var onImages: (([ImageInput]) -> Void)?
    private var lastHeight: CGFloat = 0
    var hasImages = false {
        didSet {
            if hasImages != oldValue { fitEditor(contentHeight: lastHeight) }
        }
    }

    init(content: NSView) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: AppConstants.composerSize.width, height: AppConstants.composerSize.height),
            styleMask: [.titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        standardWindowButton(.closeButton)?.isHidden = true
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true

        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        becomesKeyOnlyIfNeeded = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        animationBehavior = .utilityWindow
        tabbingMode = .disallowed

        contentView = content
        delegate = self
        registerForDraggedTypes([.fileURL] + ImageIntake.pasteTypes)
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

    func fitEditor(contentHeight: CGFloat) {
        lastHeight = contentHeight
        let compactFrame = frameRect(forContentRect: NSRect(origin: .zero, size: AppConstants.composerSize))
        let target = ComposerGeometry.fittedFrame(
            for: hasImages ? max(68, contentHeight) + 70 : contentHeight,
            currentFrame: frame,
            compactSize: compactFrame.size,
            visibleFrame: (screen ?? NSScreen.main)?.visibleFrame
        )
        if target != frame {
            setFrame(target, display: isVisible, animate: false)
        }
    }

    override func resignKey() {
        super.resignKey()
        onResignKey?()
    }
}

extension AppConstants {
    static let composerSize = NSSize(width: 560, height: 148)
}

enum ComposerGeometry {
    private static let maximumHeight: CGFloat = 440
    // Editor padding, footer, and a little space around the laid-out text.
    private static let editorOverhead: CGFloat = 80

    static func fittedFrame(
        for contentHeight: CGFloat,
        currentFrame: NSRect,
        compactSize: NSSize,
        visibleFrame: NSRect?
    ) -> NSRect {
        let textHeight = contentHeight.isFinite ? ceil(contentHeight) : 0
        let growth = max(0, textHeight + editorOverhead - AppConstants.composerSize.height)
        let width = min(compactSize.width, visibleFrame?.width ?? compactSize.width)
        let height = min(compactSize.height + growth, maximumHeight, visibleFrame?.height ?? maximumHeight)
        let centeredX = currentFrame.midX - width / 2
        let centeredY = currentFrame.midY - height / 2
        guard let visibleFrame else {
            return NSRect(x: centeredX, y: centeredY, width: width, height: height)
        }
        return NSRect(
            x: min(max(centeredX, visibleFrame.minX), visibleFrame.maxX - width),
            y: min(max(centeredY, visibleFrame.minY), visibleFrame.maxY - height),
            width: width,
            height: height
        )
    }
}
