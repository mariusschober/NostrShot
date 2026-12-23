import AppKit
import SwiftUI

/// A small pane below the menu bar that shows each relay's answer as it comes in.
/// It never takes the keyboard and leaves by itself once the post is out.
@MainActor
final class Receipt {
    private let services: AppServices
    private var panel: NSPanel?
    private var flight: Flight?
    private var closing: Task<Void, Never>?
    private var hovering = false
    var onReview: ((Flight) -> Void)?

    static let size = NSSize(width: 312, height: 64)
    static var level = NSWindow.Level.statusBar

    init(services: AppServices) { self.services = services }

    func show(_ flight: Flight, below anchor: CGPoint, on screen: NSScreen) {
        self.flight = flight
        closing?.cancel()
        hovering = false
        let panel = panel ?? makePanel()
        self.panel = panel
        let view = ReceiptView(
            flight: flight,
            hover: { [weak self] in self?.hover($0) },
            settled: { [weak self] in self?.settled($0) },
            copy: { [weak self] in self?.copyLink(of: flight) },
            retry: { [weak self] in self?.retry(flight) },
            close: { [weak self] in self?.close() }
        )
        let hosting = NSHostingView(rootView: view)
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: Self.size)
        panel.contentView = Pane.wrap(hosting, cornerRadius: Self.size.height / 2)
        panel.setFrame(Self.frame(below: anchor, on: screen), display: true)
        reveal(panel)
    }

    static func frame(below anchor: CGPoint, on screen: NSScreen) -> NSRect {
        let visible = screen.visibleFrame
        let x = min(max(anchor.x - size.width / 2, visible.minX + 10), visible.maxX - size.width - 10)
        return NSRect(x: x.rounded(), y: visible.maxY - size.height - 8, width: size.width, height: size.height)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.level = Self.level
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .none
        return panel
    }

    private func reveal(_ panel: NSPanel) {
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !panel.isVisible, !still {
            let place = panel.frame
            panel.alphaValue = 0
            panel.setFrame(place.offsetBy(dx: 0, dy: 10), display: false)
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
                panel.animator().setFrame(place, display: true)
            }
        } else {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        }
    }

    // MARK: - Leaving

    private func hover(_ inside: Bool) {
        hovering = inside
        if inside { closing?.cancel() } else if let flight, flight.stage == .posted { leave(after: .seconds(1.2)) }
    }

    /// Everything is known. Success leaves by itself, trouble waits for you.
    private func settled(_ flight: Flight) {
        guard flight === self.flight, let panel else { return }
        NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [
            .announcement: flight.summary, .priority: NSAccessibilityPriorityLevel.medium.rawValue,
        ])
        if flight.stage == .posted, !hovering { leave(after: .seconds(2.6)) }
    }

    private func leave(after delay: Duration) {
        closing?.cancel()
        closing = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.close()
        }
    }

    func close() {
        closing?.cancel()
        flight = nil
        guard let panel else { return }
        self.panel = nil
        guard panel.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            panel.orderOut(nil)
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            panel.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated {
                panel.orderOut(nil)
                panel.contentView = nil
            }
        }
    }

    // MARK: - Actions

    private func copyLink(of flight: Flight) {
        guard let event = flight.note?.event, let link = Nip19.webLink(to: event) else { return }
        Clipboard.copy(link)
        leave(after: .seconds(1.1))
    }

    private func retry(_ flight: Flight) {
        if let note = flight.note, services.canResend(note) { services.resend(note) }
        else { close(); onReview?(flight) }
    }
}

extension Flight {
    /// The whole result in one short line.
    var summary: String {
        switch stage {
        case .uploading(let count): count == 1 ? "Uploading 1 image" : "Uploading \(count) images"
        case .sending: "Sending to \(relays.count == 1 ? "1 relay" : "\(relays.count) relays")"
        case .posted: "\(accepted) of \(relays.count == 1 ? "1 relay" : "\(relays.count) relays")"
        case .failed(let message): message
        }
    }
}

private struct ReceiptView: View {
    @ObservedObject var flight: Flight
    let hover: (Bool) -> Void
    let settled: (Flight) -> Void
    let copy: () -> Void
    let retry: () -> Void
    let close: () -> Void
    @State private var copied = false

    var body: some View {
        HStack(spacing: 12) {
            Lights(levels: flight.levels, small: true).frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(.soft).lineLimit(1)
            }
            Spacer(minLength: 4)
            switch flight.stage {
            case .posted:
                Button(copied ? "Copied" : "Copy Link") { copied = true; copy() }
                    .buttonStyle(PillButton()).disabled(copied)
            case .failed:
                Button("Try Again", action: retry).buttonStyle(PillButton())
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                    .buttonStyle(.plain).foregroundStyle(.soft).accessibilityLabel("Close")
            default:
                EmptyView()
            }
        }
        .padding(.leading, 18).padding(.trailing, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Capsule())
        .onHover(perform: hover)
        .onChange(of: state, initial: true) { _, state in if state.done { settled(flight) } }
        .accessibilityElement(children: .contain)
    }

    private struct Progress: Equatable { var done: Bool; var stage: Flight.Stage }
    private var state: Progress {
        let failed = if case .failed = flight.stage { true } else { false }
        return Progress(done: failed || (flight.stage == .posted && flight.isSettled), stage: flight.stage)
    }

    private var title: String {
        switch flight.stage {
        case .uploading: "Uploading"
        case .sending: "Sending"
        case .posted: "Posted"
        case .failed: "Not posted"
        }
    }

    private var detail: String {
        switch flight.stage {
        case .uploading(let count): count == 1 ? "1 image" : "\(count) images"
        case .sending: flight.relays.count == 1 ? "1 relay" : "\(flight.relays.count) relays"
        default: flight.summary
        }
    }
}

/// A flat button for use on glass.
struct PillButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(.primary.opacity(enabled ? 0.9 : 0.5))
            .padding(.horizontal, 13).frame(height: 30)
            .background(.primary.opacity(configuration.isPressed ? 0.2 : hovering && enabled ? 0.14 : 0.08), in: Capsule())
            .contentShape(Capsule())
            .onHover { hovering = $0 }
            .fixedSize()
    }
}
