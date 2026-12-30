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
            } else if self.chatPanel?.isVisible == true {
                self.hideChat()
            }
        }

        monitor.onRegionDragStarted = { [weak self] start, current in
            self?.handleRegionDrag(start: start, current: current)
        }

        monitor.onRegionDragUpdated = { [weak self] start, current in
            self?.handleRegionDrag(start: start, current: current)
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
            mode: .textSelection(previewCount: text.count),
            onTextAction: { [weak self] preset in
                guard let self, let capturedText = self.currentSelectedText else { return }
                let anchor = self.currentPillAnchor
                self.dismissPill()
                ChatSessionStore.shared.resetForText(capturedText, autoPrompt: preset.autoPrompt)
                self.showChat(near: anchor)
            },
            onScreenshotAskAI: {},
            onScreenshotCopy: {},
            onScreenshotSave: {},
            onDismiss: { [weak self] in
                self?.dismissPill()
            }
        )

        presentPill(view: view, preferredOriginBelow: false, anchor: point)
    }

    // MARK: - Right-Click Drag Region Selection

    private func handleRegionDrag(start: NSPoint, current: NSPoint) {
        dismissPill()

        let rect = NSRect(
            x: min(start.x, current.x),
            y: min(start.y, current.y),
            width: abs(current.x - start.x),
            height: abs(current.y - start.y)
        )

        let screen = CoordinateBridge.screenContaining(appKitPoint: current)
        if selectionWindow == nil || selectionWindow?.screen != screen {
            selectionWindow?.orderOut(nil)
            selectionWindow = SelectionOverlayWindow(screen: screen)
        }

        selectionWindow?.updateSelection(globalRect: rect, frozen: false)
        selectionWindow?.orderFrontRegardless()
    }

    private func handleRegionDragFinished(rect: NSRect) {
        frozenRegionRect = rect
        let screen = CoordinateBridge.screenContaining(appKitPoint: NSPoint(x: rect.midX, y: rect.midY))
        if selectionWindow == nil {
            selectionWindow = SelectionOverlayWindow(screen: screen)
        }
        selectionWindow?.updateSelection(globalRect: rect, frozen: true)
        selectionWindow?.orderFrontRegardless()

        let anchor = NSPoint(x: rect.maxX, y: rect.minY)
        currentPillAnchor = anchor

        let view = FloatingPillView(
            mode: .screenshotRegion(size: rect.size),
            onTextAction: { _ in },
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
    }

    // MARK: - Interactive Screenshot Mode (Hotkey ⌥⇧S or Button)

    func startInteractiveScreenshot() {
        dismissPill()
        dismissSelectionOverlay()

        let mousePt = NSEvent.mouseLocation
        let screen = CoordinateBridge.screenContaining(appKitPoint: mousePt)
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

    private func captureFrozenRegionAndAskAI() {
        guard let rect = frozenRegionRect else { return }
        let anchor = NSPoint(x: rect.midX, y: rect.midY)
        dismissPill()
        dismissSelectionOverlay()

        Task { @MainActor in
            // Let WindowServer finish clearing overlay before capturing
            try? await Task.sleep(nanoseconds: 60_000_000)
            guard let shot = await ScreenCaptureService.shared.capture(appKitRect: rect) else {
                showToast(
                    title: "Không chụp được màn hình",
                    subtitle: "Hãy cấp quyền Screen Recording trong Cài đặt → Quyền riêng tư",
                    icon: "exclamationmark.triangle.fill"
                )
                return
            }
            ChatSessionStore.shared.resetForImage(shot.pngData, size: shot.pixelSize)
            showChat(near: anchor)
        }
    }

    private func captureFrozenRegionAndCopy() {
        guard let rect = frozenRegionRect else { return }
        dismissPill()
        dismissSelectionOverlay()

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 60_000_000)
            guard let shot = await ScreenCaptureService.shared.capture(appKitRect: rect) else {
                showToast(title: "Không chụp được ảnh", subtitle: "Kiểm tra quyền Screen Recording", icon: "exclamationmark.triangle.fill")
                return
            }
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.writeObjects([shot.image])
            showToast(
                title: "Đã copy ảnh chụp",
                subtitle: "\(Int(shot.pixelSize.width)) × \(Int(shot.pixelSize.height)) px vào Clipboard",
                icon: "checkmark.circle.fill"
            )
        }
    }

    private func captureFrozenRegionAndSave() {
        guard let rect = frozenRegionRect else { return }
        dismissPill()
        dismissSelectionOverlay()

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 60_000_000)
            guard let shot = await ScreenCaptureService.shared.capture(appKitRect: rect) else {
                showToast(title: "Không chụp được ảnh", subtitle: "Kiểm tra quyền Screen Recording", icon: "exclamationmark.triangle.fill")
                return
            }
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd-HHmmss"
            let fileName = "CursorAI-\(formatter.string(from: Date())).png"
            let desktop = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
            let fileURL = desktop.appendingPathComponent(fileName)
            do {
                try shot.pngData.write(to: fileURL)
                showToast(title: "Đã lưu ảnh chụp", subtitle: "~/Desktop/\(fileName)", icon: "square.and.arrow.down.fill")
            } catch {
                showToast(title: "Lưu ảnh thất bại", subtitle: error.localizedDescription, icon: "exclamationmark.triangle.fill")
            }
        }
    }

    // MARK: - Pill Presentation & Dismissal

    private func presentPill(view: FloatingPillView, preferredOriginBelow: Bool, anchor: NSPoint) {
        pillPanel?.orderOut(nil)

        let panel = FloatingPillPanel(rootView: view)
        let fitting = panel.contentView?.fittingSize ?? NSSize(width: 340, height: 56)
        let size = NSSize(width: max(fitting.width, 220), height: max(fitting.height, 48))

        let screen = CoordinateBridge.screenContaining(appKitPoint: anchor)
        let visible = screen.visibleFrame

        var x = preferredOriginBelow ? (anchor.x - size.width + 10) : (anchor.x - size.width / 2)
        var y = preferredOriginBelow ? (anchor.y - size.height - 2) : (anchor.y + 10)

        // Flip vertically if outside screen bounds
        if y + size.height > visible.maxY - 6 {
            y = anchor.y - size.height - 12
        }
        if y < visible.minY + 6 {
            y = anchor.y + 12
        }

        x = min(max(x, visible.minX + 6), visible.maxX - size.width - 6)
        y = min(max(y, visible.minY + 6), visible.maxY - size.height - 6)

        panel.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: true)
        panel.orderFrontRegardless()
        pillPanel = panel
    }

    func dismissPill() {
        pillPanel?.orderOut(nil)
        pillPanel = nil
    }

    func dismissSelectionOverlay() {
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
        let screen = CoordinateBridge.screenContaining(appKitPoint: point)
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

    func showToast(title: String, subtitle: String, icon: String) {
        toastDismissTask?.cancel()
        toastPanel?.orderOut(nil)

        let toastView = HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color(red: 0.45, green: 0.72, blue: 1.0))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.68))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            ZStack {
                VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
                Color(red: 0.08, green: 0.09, blue: 0.13).opacity(0.84)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 12, x: 0, y: 5)
        .padding(10)

        let panel = FloatingPillPanel(rootView: toastView)
        let size = panel.contentView?.fittingSize ?? NSSize(width: 280, height: 64)
        let screen = CoordinateBridge.screenContaining(appKitPoint: NSEvent.mouseLocation)
        let visible = screen.visibleFrame
        let origin = NSPoint(
            x: visible.midX - size.width / 2,
            y: visible.maxY - size.height - 20
        )
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.orderFrontRegardless()
        toastPanel = panel

        toastDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            self?.toastPanel?.orderOut(nil)
            self?.toastPanel = nil
        }
    }
}
