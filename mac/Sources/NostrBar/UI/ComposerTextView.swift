import AppKit
import SwiftUI

/// SwiftUI bridge to the composer's AppKit text view: exact insets, native
/// undo/redo/copy/paste, immediate first responder.
struct ComposerTextEditor: NSViewRepresentable {
    var readText: () -> String
    var onEdit: (String) -> Void
    /// External edits can request a new selection and focus.
    var focusToken: Int
    var requestedSelection: NSRange
    var onReady: (ComposerTextView) -> Void
    var onSelectionChange: (NSRange) -> Void
    var readOnly: Bool
    var trackingSpeech: Bool

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.contentView = FirstLineOnTop()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.scrollerStyle = .overlay
        scrollView.verticalScrollElasticity = .none

        let textView = Self.makeTextView()
        textView.isEditable = !readOnly
        textView.delegate = context.coordinator
        let text = readText()
        textView.string = text
        context.coordinator.lastReportedText = text
        context.coordinator.selectionHandler = onSelectionChange
        scrollView.documentView = textView

        // The text view is the source of truth while the user types: report
        // upward, never write back into it here.
        let coordinator = context.coordinator
        textView.onTextChange = { value in
            coordinator.lastReportedText = value
            onEdit(value)
        }

        DispatchQueue.main.async { [weak scrollView] in
            scrollView?.window?.makeFirstResponder(textView)
        }
        applySelection(to: textView)
        onReady(textView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? ComposerTextView else { return }
        context.coordinator.selectionHandler = onSelectionChange
        if textView.isEditable == readOnly {
            textView.isEditable = !readOnly
        }

        // Only apply changes that did not originate from the text view itself
        // (dictation, prefill, draft restore, clear-after-publish). Writing a
        // stale render back over newer keystrokes would eat input.
        let text = readText()
        let textChanged = text != context.coordinator.lastReportedText
        if textChanged {
            context.coordinator.lastReportedText = text
            textView.string = text
        }
        let refocus = context.coordinator.lastFocusToken != focusToken
        if refocus {
            context.coordinator.lastFocusToken = focusToken
            scrollView.window?.makeFirstResponder(textView)
        }
        if refocus || (textChanged && trackingSpeech) { applySelection(to: textView) }
        if textChanged { textView.invalidateMeasurement() }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(lastFocusToken: focusToken)
    }

    // MARK: - Internals

    private func applySelection(to textView: ComposerTextView) {
        let end = textView.string.utf16.count
        let location = min(max(requestedSelection.location, 0), end)
        let range = NSRange(location: location, length: min(requestedSelection.length, end - location))
        if textView.selectedRange() != range { textView.setSelectedRange(range) }
        textView.scrollRangeToVisible(range)
    }

    private static func makeTextView() -> ComposerTextView {
        let view = ComposerTextView()
        view.isRichText = false
        view.registerForDraggedTypes(view.registeredDraggedTypes + [.fileURL] + ImageIntake.pasteTypes)
        view.allowsUndo = true
        view.usesFontPanel = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isGrammarCheckingEnabled = false
        view.font = .systemFont(ofSize: 20)
        view.insertionPointColor = ShotStyle.caret
        view.textColor = ShotStyle.ink
        view.drawsBackground = false
        // The inset counts twice, above and below. `textContainerOrigin` puts all of it above.
        view.textContainerInset = NSSize(width: 0, height: ComposerGeometry.textTop / 2)
        view.textContainer?.lineFragmentPadding = 4
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        return view
    }
}

/// While the pane grows and shrinks, the text is sometimes shorter than its frame for a moment.
/// AppKit would then push it down and leave it there.
private final class FirstLineOnTop: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var bounds = super.constrainBoundsRect(proposed)
        bounds.origin.y = max(bounds.origin.y, 0)
        return bounds
    }
}

/// Representable state: focus token bookkeeping and cursor reporting.
final class Coordinator: NSObject, NSTextViewDelegate {
    var lastFocusToken: Int
    var selectionHandler: ((NSRange) -> Void)?
    /// The most recent text the text view itself reported; used to distinguish
    /// user edits from external binding changes.
    var lastReportedText: String?

    init(lastFocusToken: Int) {
        self.lastFocusToken = lastFocusToken
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        guard let textView = notification.object as? NSTextView else { return }
        let selection = textView.selectedRange
        selectionHandler?(selection)
    }
}

/// NSTextView that reports changes, tracks its scroll view's width, and draws
/// its own placeholder exactly where the first letter will appear.
final class ComposerTextView: NSTextView {
    var onTextChange: ((String) -> Void)?
    var placeholder = "What’s on your mind?"

    override var textContainerOrigin: NSPoint {
        NSPoint(x: super.textContainerOrigin.x, y: ComposerGeometry.textTop)
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(paste(_:)), isEditable, ImageIntake.canRead(.general) { return true }
        return super.validateMenuItem(menuItem)
    }

    @discardableResult
    func receiveImages(from board: NSPasteboard) -> Bool {
        guard isEditable, let panel = window as? ComposerPanel, ImageIntake.canRead(board) else { return false }
        let inputs = ImageIntake.inputs(board)
        guard !inputs.isEmpty else { return false }
        panel.onImages?(inputs)
        return true
    }

    override func paste(_ sender: Any?) {
        if !receiveImages(from: .general) { super.paste(sender) }
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if isEditable, ImageIntake.canRead(sender.draggingPasteboard) { return .copy }
        return super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if isEditable, ImageIntake.canRead(sender.draggingPasteboard) { return .copy }
        return super.draggingUpdated(sender)
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        if isEditable, ImageIntake.canRead(sender.draggingPasteboard) { return true }
        return super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        if receiveImages(from: sender.draggingPasteboard) { return true }
        return super.performDragOperation(sender)
    }

    override func selectAll(_ sender: Any?) {
        // Undoing a replacement must preserve what was typed before ⌘A.
        breakUndoCoalescing()
        super.selectAll(sender)
    }

    override func didChangeText() {
        needsMeasurement = true
        super.didChangeText()
        onTextChange?(string)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        // A blinking insertion point does not change glyph metrics.
        if needsMeasurement || enclosingScrollView?.contentSize != measuredViewport {
            fillScrollView()
            measure()
        }
        super.draw(dirtyRect)
        guard string.isEmpty else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font ?? NSFont.systemFont(ofSize: 20),
            .foregroundColor: ShotStyle.ink.withAlphaComponent(0.45),
        ]
        let origin = NSPoint(
            x: textContainerOrigin.x + (textContainer?.lineFragmentPadding ?? 0),
            y: textContainerOrigin.y
        )
        (placeholder as NSString).draw(at: origin, withAttributes: attributes)
    }

    /// The pane is usually hidden when the Mac turns dark. Nothing else would repaint a waiting draft.
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        if frame.size != newSize { needsMeasurement = true }
        super.setFrameSize(newSize)
        fillScrollView()
        measure()
    }

    /// As wide as the scroll view and never shorter, so the first line stays at the top.
    private func fillScrollView() {
        guard let visible = enclosingScrollView?.contentSize else { return }
        minSize.height = visible.height
        let size = NSSize(width: visible.width, height: max(frame.height, visible.height))
        if frame.size != size { super.setFrameSize(size) }
    }

    private var needsMeasurement = true
    private var measuredViewport: NSSize = .zero
    func invalidateMeasurement() {
        needsMeasurement = true
        needsDisplay = true
    }

    private var measuredHeight: CGFloat = -1
    private var resizeQueued = false

    private func requestFit(_ height: CGFloat) {
        guard let panel = window as? ComposerPanel, height != measuredHeight else { return }
        measuredHeight = height
        guard !resizeQueued else { return }
        resizeQueued = true
        // TextKit may be in the middle of drawing or layout. Coalesce each
        // burst of changes and resize outside that pass.
        DispatchQueue.main.async { [weak self, weak panel] in
            guard let self else { return }
            self.resizeQueued = false
            panel?.fitEditor(contentHeight: self.measuredHeight)
        }
    }

    /// Tells the panel how tall the text is.
    private func measure() {
        guard let scrollView = enclosingScrollView,
              scrollView.contentSize.height > 0,
              let layoutManager,
              let container = textContainer
        else { return }
        measuredViewport = scrollView.contentSize
        needsMeasurement = false
        requestFit(layoutManager.usedRect(for: container).height)
    }

    override var acceptsFirstResponder: Bool { true }
}
