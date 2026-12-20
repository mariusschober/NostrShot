import AppKit
import SwiftUI

/// SwiftUI bridge to the composer's AppKit text view: exact control over
/// insets and vertical balance, native undo/redo/copy/paste, immediate
/// first responder.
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
        view.font = .systemFont(ofSize: 19)
        view.insertionPointColor = NSColor(srgbRed: 0.53, green: 0.39, blue: 1, alpha: 1)
        view.textColor = .labelColor
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 4
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        return view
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
/// its own placeholder so it stays aligned with dynamically centered text.
final class ComposerTextView: NSTextView {
    var onTextChange: ((String) -> Void)?
    var placeholder = "What's on your mind?"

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

    override var textContainerInset: NSSize {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        // A blinking insertion point does not change glyph metrics.
        if needsMeasurement || enclosingScrollView?.contentSize != measuredViewport {
            trackScrollViewWidth()
            recenterIfNeeded()
        }
        super.draw(dirtyRect)
        guard string.isEmpty else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font ?? NSFont.systemFont(ofSize: 19),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        let origin = NSPoint(
            x: textContainerOrigin.x + (textContainer?.lineFragmentPadding ?? 0),
            y: textContainerOrigin.y
        )
        (placeholder as NSString).draw(at: origin, withAttributes: attributes)
    }

    override func setFrameSize(_ newSize: NSSize) {
        if frame.size != newSize { needsMeasurement = true }
        super.setFrameSize(newSize)
        trackScrollViewWidth()
        recenterIfNeeded()
    }

    private func trackScrollViewWidth() {
        if let scrollView = enclosingScrollView, frame.width != scrollView.contentSize.width {
            frame.size.width = scrollView.contentSize.width
        }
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

    /// Vertically balances short text inside the visible area.
    func recenterIfNeeded() {
        guard let scrollView = enclosingScrollView,
              scrollView.contentSize.height > 0,
              let layoutManager,
              let container = textContainer
        else { return }
        measuredViewport = scrollView.contentSize
        needsMeasurement = false
        let visible = measuredViewport.height
        let content = layoutManager.usedRect(for: container).height
        requestFit(content)
        let inset = max(0, (visible - content - 2) / 2)
        if textContainerInset.height != inset {
            textContainerInset = NSSize(width: 0, height: inset)
        }
    }

    override var acceptsFirstResponder: Bool { true }
}
