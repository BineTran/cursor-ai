import AppKit
import SwiftUI

@MainActor
final class OverlayCoordinator {
    static let shared = OverlayCoordinator()

    var onOpenSettings: (() -> Void)?

    private var pillPanel: FloatingPillPanel?
    private var chatPanel: ChatFloatingPanel?
    private var selectionWindow: SelectionOverlayWindow?
    private var toastPanel: NSPanel?
    private var toastDismissTask: Task<Void, Never>?

    private var currentSelectedText: String?
    private var currentPillAnchor: NSPoint = .zero
    private var frozenRegionRect: NSRect?
    private lazy var dragFrames = FrameThrottle<(start: NSPoint, current: NSPoint)> { [weak self] drag in
        self?.handleRegionDrag(start: drag.start, current: drag.current)
    }

    private init() {}

    var hasActiveOverlayOrPill: Bool {
        (pillPanel?.isVisible == true) || (selectionWindow?.isVisible == true)
    }

    // MARK: - Bind Global Event Monitor

    func bind(to monitor: GlobalEventMonitor) {
        monitor.isOverlayActiveProvider = { [weak self] in
            self?.hasActiveOverlayOrPill ?? false
        }

        monitor.onTextSelected = { [weak self] text, releasePoint in
            self?.showTextActionPill(text: text, near: releasePoint)
        }

        monitor.onOutsideClick = { [weak self] _ in
            guard let self else { return }
            self.dismissPill()
            self.dismissSelectionOverlay()
            if !ChatSessionStore.shared.isPinned {
                self.hideChat()
            }
        }

        monitor.onEscapePressed = { [weak self] in
            guard let self else { return }
            if self.selectionWindow?.isVisible == true || self.pillPanel?.isVisible == true {
                self.dismissPill()
                self.dismissSelectionOverlay()
            } else if let chat = self.chatPanel, chat.isVisible, !chat.isKeyWindow,
                      !ChatSessionStore.shared.isPinned {
                // A focused chat handles Esc itself, so an input method can cancel its composition first
                self.hideChat()
            }
        }

        monitor.onRegionDragStarted = { [weak self] start, current in
            self?.dismissPill()
            self?.handleRegionDrag(start: start, current: current)
        }

        monitor.onRegionDragUpdated = { [weak self] start, current in
            guard let screen = CoordinateBridge.screenContaining(appKitPoint: current) else { return }
            self?.dragFrames.submit((start, current), on: screen)
        }

        monitor.onRegionDragFinished = { [weak self] rect in
            self?.handleRegionDragFinished(rect: rect)
        }

        monitor.onRegionDragCancelled = { [weak self] in
            self?.dismissSelectionOverlay()
            self?.dismissPill()
        }

        monitor.onQuickChatHotkey = { [weak self] in
            self?.toggleQuickChat()
        }

        monitor.onQuickScreenshotHotkey = { [weak self] in
            self?.startInteractiveScreenshot()
        }
    }

    // MARK: - Text Selection Pill

    func showTextActionPill(text: String, near point: NSPoint) {
        dismissSelectionOverlay()
        currentSelectedText = text
        currentPillAnchor = point
        frozenRegionRect = nil

        let view = FloatingPillView(
            mode: .textSelection,
            onTextAction: { [weak self] preset in
                guard let self, let capturedText = self.currentSelectedText else { return }
                let anchor = self.currentPillAnchor
                self.dismissPill()
                ChatSessionStore.shared.resetForText(capturedText, autoPrompt: preset.autoPrompt)
                self.showChat(near: anchor)
            },
            onDismiss: { [weak self] in
                self?.dismissPill()
            }
        )

        presentPill(view: view, preferredOriginBelow: false, anchor: point)
    }

    // MARK: - Right-Click Drag Region Selection

    /// Runs once per screen refresh during a drag.
    private func handleRegionDrag(start: NSPoint, current: NSPoint) {
        let rect = NSRect(
            x: min(start.x, current.x),
            y: min(start.y, current.y),
            width: abs(current.x - start.x),
            height: abs(current.y - start.y)
        )

        guard let screen = CoordinateBridge.screenContaining(appKitPoint: current) else { return }
        let window = overlayWindow(on: screen)
        window.updateSelection(globalRect: rect, frozen: false)
        if !window.isVisible { window.orderFrontRegardless() }
    }

    private func overlayWindow(on screen: NSScreen) -> SelectionOverlayWindow {
        if let window = selectionWindow, window.frame == screen.frame { return window }
        selectionWindow?.orderOut(nil)
        let window = SelectionOverlayWindow(screen: screen)
        selectionWindow = window
        return window
    }

    private func handleRegionDragFinished(rect: NSRect) {
        dragFrames.stop()
        frozenRegionRect = rect
        guard let screen = CoordinateBridge.screenContaining(appKitPoint: NSPoint(x: rect.midX, y: rect.midY)) else {
            dismissSelectionOverlay()
            return
        }
        let window = overlayWindow(on: screen)
        window.updateSelection(globalRect: rect, frozen: true)
        window.orderFrontRegardless()

        let anchor = NSPoint(x: rect.maxX, y: rect.minY)
        currentPillAnchor = anchor

        let view = FloatingPillView(
            mode: .screenshotRegion,
            onScreenshotAskAI: { [weak self] in
                self?.captureFrozenRegionAndAskAI()
            },
            onScreenshotCopy: { [weak self] in
                self?.captureFrozenRegionAndCopy()
            },
            onScreenshotSave: { [weak self] in
                self?.captureFrozenRegionAndSave()
            },
            onDismiss: { [weak self] in
                self?.dismissPill()
                self?.dismissSelectionOverlay()
            }
        )

        presentPill(view: view, preferredOriginBelow: true, anchor: anchor)
        // After the overlay and the bar are on screen, so the list includes this app
        ScreenCaptureService.shared.prepare()
    }

    // MARK: - Interactive Screenshot Mode (Hotkey ⌥⇧S or Button)

    func startInteractiveScreenshot() {
        dismissPill()
        dismissSelectionOverlay()

        let mousePt = NSEvent.mouseLocation
        guard let screen = CoordinateBridge.screenContaining(appKitPoint: mousePt) else { return }
        let win = SelectionOverlayWindow(screen: screen)
        win.onInteractiveFinished = { [weak self] rect in
            self?.handleRegionDragFinished(rect: rect)
        }
        win.onInteractiveCancelled = { [weak self] in
            self?.dismissSelectionOverlay()
        }
        selectionWindow = win
        NSApp.activate(ignoringOtherApps: true)
        win.enableInteractiveLeftDrag()
    }

    // MARK: - Screenshot Actions

    /// Closes the selection, captures it and hands over the picture.
    private func captureFrozenRegion(_ use: @escaping @MainActor (CapturedScreenshot, NSRect) async -> Void) {
        guard let rect = frozenRegionRect else { return }
        dismissPill()
        dismissSelectionOverlay()

        Task { @MainActor in
            guard let shot = await ScreenCaptureService.shared.capture(appKitRect: rect) else {
                showCaptureFailedToast()
                return
            }
            await use(shot, rect)
        }
    }

    private func captureFrozenRegionAndAskAI() {
        captureFrozenRegion { [weak self] shot, rect in
            guard let self else { return }
            guard let png = await shot.encodedPNG(), let image = ChatImage(png: png.data, size: png.size) else {
                self.showCaptureFailedToast()
                return
            }
            ChatSessionStore.shared.resetForImage(image)
            self.showChat(near: NSPoint(x: rect.midX, y: rect.midY))
        }
    }

    private func captureFrozenRegionAndCopy() {
        captureFrozenRegion { [weak self] shot, _ in
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.writeObjects([shot.image])
            self?.showToast("Image copied to clipboard")
        }
    }

    private func captureFrozenRegionAndSave() {
        captureFrozenRegion { [weak self] shot, _ in
            guard let self else { return }
            guard let png = await shot.encodedPNG() else {
                self.showCaptureFailedToast()
                return
            }
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd-HHmmss"
            let fileName = "CursorAI-\(formatter.string(from: Date())).png"
            let desktop = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
            do {
                try png.data.write(to: desktop.appendingPathComponent(fileName))
                self.showToast("Image saved to Desktop")
            } catch {
                self.showToast("Couldn't save image. \(error.localizedDescription)", kind: .warning)
            }
        }
    }

    // MARK: - Pill Presentation & Dismissal

    private func presentPill(view: FloatingPillView, preferredOriginBelow: Bool, anchor: NSPoint) {
        pillPanel?.orderOut(nil)

        let panel = FloatingPillPanel(rootView: view)
        let size = panel.contentView?.fittingSize ?? NSSize(width: 300, height: 34)

        guard let screen = CoordinateBridge.screenContaining(appKitPoint: anchor) else { return }
        let visible = screen.visibleFrame

        // The panel is exactly as big as the visible bar, so these gaps are what the user sees
        var x = preferredOriginBelow ? (anchor.x - size.width) : (anchor.x - size.width / 2)
        var y = preferredOriginBelow ? (anchor.y - size.height - 8) : (anchor.y + 14)

        // Flip vertically if outside screen bounds
        if y + size.height > visible.maxY - 6 {
            y = anchor.y - size.height - 20
        }
        if y < visible.minY + 6 {
            y = anchor.y + 12
        }

        x = min(max(x, visible.minX + 6), visible.maxX - size.width - 6)
        y = min(max(y, visible.minY + 6), visible.maxY - size.height - 6)

        panel.present(in: NSRect(origin: NSPoint(x: x, y: y), size: size))
        pillPanel = panel
    }

    func dismissPill() {
        pillPanel?.orderOut(nil)
        pillPanel = nil
    }

    func dismissSelectionOverlay() {
        dragFrames.stop()
        selectionWindow?.resetInteractiveCursorIfNeeded()
        selectionWindow?.orderOut(nil)
        selectionWindow = nil
        frozenRegionRect = nil
    }

    // MARK: - Mini Chat Window

    func toggleQuickChat() {
        if let panel = chatPanel, panel.isVisible {
            hideChat()
        } else {
            showChat(near: NSEvent.mouseLocation)
        }
    }

    func showChat(near point: NSPoint) {
        dismissPill()

        if chatPanel == nil {
            let root = MiniChatView(
                session: ChatSessionStore.shared,
                discovery: AIDiscoveryService.shared,
                settings: AppSettings.shared,
                onClose: { [weak self] in
                    self?.hideChat()
                },
                onOpenSettings: { [weak self] in
                    self?.onOpenSettings?()
                },
                onStartScreenshot: { [weak self] in
                    self?.startInteractiveScreenshot()
                }
            )
            let panel = ChatFloatingPanel(rootView: root)
            panel.onEscape = { [weak self] in
                self?.hideChat()
            }
            chatPanel = panel
        }

        guard let panel = chatPanel else { return }

        let size = panel.frame.size
        guard let screen = CoordinateBridge.screenContaining(appKitPoint: point) else { return }
        let visible = screen.visibleFrame

        var x = point.x - size.width / 2
        var y = point.y - size.height - 14
        if y < visible.minY + 12 {
            y = point.y + 18
        }
        x = min(max(x, visible.minX + 12), visible.maxX - size.width - 12)
        y = min(max(y, visible.minY + 12), visible.maxY - size.height - 12)

        panel.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: true)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func hideChat() {
        chatPanel?.orderOut(nil)
    }

    // MARK: - Toast HUD

    func showToast(_ message: String, kind: ToastKind = .success) {
        toastDismissTask?.cancel()
        toastPanel?.orderOut(nil)

        let panel = FloatingPillPanel(rootView: ToastView(message: message, kind: kind))
        let size = panel.contentView?.fittingSize ?? NSSize(width: 280, height: 34)
        guard let screen = CoordinateBridge.screenContaining(appKitPoint: NSEvent.mouseLocation) else { return }
        let visible = screen.visibleFrame
        let origin = NSPoint(
            x: visible.midX - size.width / 2,
            y: visible.maxY - size.height - 24
        )
        panel.ignoresMouseEvents = true
        panel.present(in: NSRect(origin: origin, size: size))
        toastPanel = panel

        NSAccessibility.post(
            element: NSApp as Any,
            notification: .announcementRequested,
            userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue]
        )

        let duration: Duration = kind == .warning ? .seconds(4) : .seconds(2.2)
        toastDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.toastPanel?.orderOut(nil)
            self?.toastPanel = nil
        }
    }

    private func showCaptureFailedToast() {
        PermissionService.shared.refresh()
        showToast(
            PermissionService.shared.screenRecordingGranted
                ? "Couldn't capture screen. Try again."
                : "Screen Recording permission required",
            kind: .warning
        )
    }
}
