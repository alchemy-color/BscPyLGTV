import AppKit
import SwiftUI

/// Sends pointer input to the TV one request at a time. Movement that arrives while
/// a request is in flight is added up, so a slow network never builds up a backlog.
@MainActor
final class PointerSender: ObservableObject {
    private var move = CGSize.zero
    private var scroll = CGSize.zero
    private var clicks = 0
    private var isSending = false

    func move(by delta: CGSize, app: AppState) {
        move.width += delta.width
        move.height += delta.height
        send(app)
    }

    func scroll(by delta: CGSize, app: AppState) {
        scroll.width += delta.width
        scroll.height += delta.height
        send(app)
    }

    func click(app: AppState) {
        clicks += 1
        send(app)
    }

    private func send(_ app: AppState) {
        guard !isSending else { return }
        isSending = true
        Task {
            defer { isSending = false }
            do {
                // Movement goes first, so a click lands where the pointer was moved to.
                while true {
                    if let args = Self.takeWhole(&move) {
                        try await app.invokeList("move", args, timeout: 5)
                    } else if clicks > 0 {
                        clicks -= 1
                        try await app.invokeList("click", [], timeout: 5)
                    } else if let args = Self.takeWhole(&scroll) {
                        try await app.invokeList("scroll", args, timeout: 5)
                    } else {
                        return
                    }
                    try await Task.sleep(nanoseconds: 12_000_000)
                }
            } catch {
                move = .zero
                scroll = .zero
                clicks = 0
                app.appendLog("WARNING", "Trackpad input failed: "
                              + ((error as? BridgeFailure)?.shortMessage ?? error.localizedDescription))
            }
        }
    }

    /// Remove the whole-number part of a delta, keeping the fraction for later.
    private static func takeWhole(_ delta: inout CGSize) -> [JSONValue]? {
        let dx = delta.width.rounded(.towardZero)
        let dy = delta.height.rounded(.towardZero)
        guard dx != 0 || dy != 0 else { return nil }
        delta.width -= dx
        delta.height -= dy
        return [.int(Int(dx)), .int(Int(dy))]
    }
}

struct TrackpadView: View {
    @EnvironmentObject private var app: AppState
    @StateObject private var sender = PointerSender()
    @AppStorage("bscpylgtv.trackpadSpeed") private var speed = 2.0
    @State private var isCapturing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Trackpad")
                    .font(.headline)
                Spacer()
                Text("Speed")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Slider(value: $speed, in: 0.5...5)
                    .frame(width: 140)
                    .controlSize(.small)
                    .help("How far the TV pointer moves for the same hand movement")
                Button("Capture pointer") { isCapturing = true }
                    .controlSize(.small)
                    .disabled(isCapturing)
                    .help("Hand the whole mouse or trackpad to the TV until you press Esc")
            }
            TrackpadSurface(
                isCapturing: $isCapturing,
                onMove: { delta in
                    sender.move(by: CGSize(width: delta.width * speed,
                                           height: delta.height * speed), app: app)
                },
                onScroll: { sender.scroll(by: $0, app: app) },
                onClick: { sender.click(app: app) }
            )
            .aspectRatio(16 / 9, contentMode: .fit)  // the shape of the TV screen
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(isCapturing ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.12))
                    .overlay(RoundedRectangle(cornerRadius: 10)
                        .stroke(isCapturing ? Color.accentColor : Color.secondary.opacity(0.3)))
            )
            .overlay {
                Text(isCapturing
                     ? "Controlling the TV – press Esc to get your pointer back"
                     : "Move here to move the TV pointer · Click to select · Scroll with two fingers")
                    .font(isCapturing ? .headline : .caption)
                    .foregroundStyle(isCapturing ? .primary : .secondary)
                    .multilineTextAlignment(.center)
                    .padding()
                    .allowsHitTesting(false)
            }
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
    }
}

/// AppKit view, because SwiftUI has no relative mouse movement or scroll wheel events.
private struct TrackpadSurface: NSViewRepresentable {
    @Binding var isCapturing: Bool
    let onMove: (CGSize) -> Void
    let onScroll: (CGSize) -> Void
    let onClick: () -> Void

    func makeNSView(context: Context) -> SurfaceView { SurfaceView() }

    func updateNSView(_ view: SurfaceView, context: Context) {
        view.onMove = onMove
        view.onScroll = onScroll
        view.onClick = onClick
        view.onCaptureEnd = { isCapturing = false }
        if isCapturing { view.startCapture() }
    }

    static func dismantleNSView(_ view: SurfaceView, coordinator: ()) {
        view.endCapture()
    }

    final class SurfaceView: NSView {
        var onMove: (CGSize) -> Void = { _ in }
        var onScroll: (CGSize) -> Void = { _ in }
        var onClick: () -> Void = {}
        var onCaptureEnd: () -> Void = {}
        private var dragDistance: CGFloat = 0
        private var eventMonitor: Any?
        private var observers: [NSObjectProtocol] = []

        override init(frame: NSRect) {
            super.init(frame: frame)
            setAccessibilityElement(true)
            setAccessibilityRole(.button)
            setAccessibilityLabel("TV trackpad")
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func accessibilityPerformPress() -> Bool {
            onClick()
            return true
        }

        // MARK: capture

        /// Lock and hide the Mac pointer and send all mouse input to the TV.
        /// Ends on Esc, or as soon as this window stops being the active one.
        func startCapture() {
            guard eventMonitor == nil else { return }
            guard let window, window.isKeyWindow, NSApp.isActive else {
                DispatchQueue.main.async { self.onCaptureEnd() }
                return
            }
            eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [
                .mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp,
                .rightMouseDown, .rightMouseDragged, .rightMouseUp, .scrollWheel, .keyDown,
            ]) { [weak self] event in
                guard let self else { return event }
                return self.handleCaptured(event)
            }
            let center = NotificationCenter.default
            for (name, object) in [
                (NSWindow.didResignKeyNotification, window as Any),
                (NSApplication.didResignActiveNotification, NSApp as Any),
            ] {
                observers.append(center.addObserver(forName: name, object: object,
                                                    queue: .main) { [weak self] _ in
                    self?.endCapture()
                })
            }
            window.acceptsMouseMovedEvents = true
            CGAssociateMouseAndMouseCursorPosition(0)
            NSCursor.hide()
        }

        func endCapture() {
            guard let monitor = eventMonitor else { return }
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            CGAssociateMouseAndMouseCursorPosition(1)
            NSCursor.unhide()
            DispatchQueue.main.async { self.onCaptureEnd() }
        }

        /// Returns nil for events that were used, so the app does not see them too.
        private func handleCaptured(_ event: NSEvent) -> NSEvent? {
            switch event.type {
            case .keyDown:
                guard event.keyCode == 53 else { return event }  // Esc
                endCapture()
            case .mouseMoved: mouseMoved(with: event)
            case .leftMouseDown: mouseDown(with: event)
            case .leftMouseDragged: mouseDragged(with: event)
            case .leftMouseUp: mouseUp(with: event)
            case .scrollWheel: scrollWheel(with: event)
            default: break
            }
            return nil
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if newWindow == nil { endCapture() }
        }

        // MARK: events

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(
                rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
                owner: self))
        }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .crosshair)
        }

        override func mouseMoved(with event: NSEvent) {
            onMove(CGSize(width: event.deltaX, height: event.deltaY))
        }

        override func mouseDown(with event: NSEvent) {
            dragDistance = 0
        }

        override func mouseDragged(with event: NSEvent) {
            dragDistance += abs(event.deltaX) + abs(event.deltaY)
            mouseMoved(with: event)
        }

        override func mouseUp(with event: NSEvent) {
            // A press that moved is a drag, not a click.
            if dragDistance < 4 { onClick() }
        }

        override func scrollWheel(with event: NSEvent) {
            onScroll(CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY))
        }
    }
}
