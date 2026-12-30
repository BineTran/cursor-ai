import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu-bar resident app without Dock icon clutter
        NSApp.setActivationPolicy(.accessory)

        setupStatusBar()
        AIDiscoveryService.shared.start()

        OverlayCoordinator.shared.onOpenSettings = { [weak self] in
            self?.openSettingsWindow()
        }
        OverlayCoordinator.shared.bind(to: GlobalEventMonitor.shared)

        // Start event tap if Accessibility already granted; otherwise guide user & auto-start once granted
        PermissionService.shared.refresh()
        if PermissionService.shared.accessibilityGranted {
            let started = GlobalEventMonitor.shared.start()
            if started {
                OverlayCoordinator.shared.showToast(
                    title: "CursorAI đang hoạt động",
                    subtitle: "Bôi đen text hoặc nhấn chuột phải kéo để hỏi AI",
                    icon: "sparkles"
                )
            }
        } else {
            openSettingsWindow()
        }

        PermissionService.shared.startPolling {
            let ok = GlobalEventMonitor.shared.start()
            if ok {
                OverlayCoordinator.shared.showToast(
                    title: "Đã kích hoạt CursorAI",
                    subtitle: "Bôi đen text hoặc chuột phải kéo bất kỳ đâu",
                    icon: "checkmark.circle.fill"
                )
            }
        }

        // Rebuild menu bar summary whenever AI discovery or settings change
        AIDiscoveryService.shared.$ccxProfiles
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildStatusMenu() }
            .store(in: &cancellables)

        AppSettings.shared.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.rebuildStatusMenu() }
            }
            .store(in: &cancellables)
    }

    func applicationWillTerminate(_ notification: Notification) {
        GlobalEventMonitor.shared.stop()
        PermissionService.shared.stopPolling()
        ChatSessionStore.shared.stopStreaming()
    }

    // MARK: - Menu Bar

    private func setupStatusBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = createMenuBarIcon()
            button.image?.isTemplate = true
            button.toolTip = "CursorAI — Floating AI Assistant"
        }
        self.statusItem = item
        rebuildStatusMenu()
    }

    private func rebuildStatusMenu() {
        guard let statusItem else { return }
        let menu = NSMenu()
        let settings = AppSettings.shared
        let discovery = AIDiscoveryService.shared

        let header = NSMenuItem(title: "CursorAI — Trợ lý tại con trỏ", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        // Active AI summary line
        let activeModel = discovery.activeModel()
        let profileSuffix: String
        if activeModel.provider == .claudeCCX, let p = discovery.activeCCXProfile() {
            profileSuffix = " (\(p.name) · \(p.shortQuotaBadge))"
        } else {
            profileSuffix = ""
        }
        let aiSummary = NSMenuItem(title: "Model: \(activeModel.displayName)\(profileSuffix)", action: nil, keyEquivalent: "")
        aiSummary.isEnabled = false
        menu.addItem(aiSummary)

        menu.addItem(.separator())

        let openChat = NSMenuItem(title: "Mở khung Chat AI", action: #selector(openQuickChat), keyEquivalent: " ")
        openChat.keyEquivalentModifierMask = [.option]
        openChat.target = self
        menu.addItem(openChat)

        let captureRegion = NSMenuItem(title: "Chụp vùng màn hình hỏi AI", action: #selector(startScreenshot), keyEquivalent: "s")
        captureRegion.keyEquivalentModifierMask = [.option, .shift]
        captureRegion.target = self
        menu.addItem(captureRegion)

        menu.addItem(.separator())

        let toggleText = NSMenuItem(title: "Bật popup khi bôi đen text", action: #selector(toggleTextSelection), keyEquivalent: "")
        toggleText.target = self
        toggleText.state = settings.enableTextSelectionPopup ? .on : .off
        menu.addItem(toggleText)

        let toggleRightDrag = NSMenuItem(title: "Bật chuột phải kéo chụp ảnh", action: #selector(toggleRightDrag), keyEquivalent: "")
        toggleRightDrag.target = self
        toggleRightDrag.state = settings.enableRightDragScreenshot ? .on : .off
        menu.addItem(toggleRightDrag)

        // ccx account quick-switcher submenu
        if !discovery.ccxProfiles.isEmpty {
            let sub = NSMenu()
            for profile in discovery.ccxProfiles {
                let mark = profile.isHealthy ? "●" : "○"
                let title = "\(mark) \(profile.name) · \((profile.plan ?? "").uppercased()) · \(profile.shortQuotaBadge)"
                let item = NSMenuItem(title: title, action: #selector(selectCCXProfile(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = profile.name
                item.state = (settings.selectedCCXProfile == profile.name) ? .on : .off
                sub.addItem(item)
            }
            let ccxMenu = NSMenuItem(title: "Tài khoản Claude (ccx)", action: nil, keyEquivalent: "")
            ccxMenu.submenu = sub
            menu.addItem(ccxMenu)
        }

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Cài đặt & Quyền hệ thống…", action: #selector(openSettingsWindow), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let refreshAI = NSMenuItem(title: "Làm mới trạng thái AI / ccx", action: #selector(refreshAIStatus), keyEquivalent: "r")
        refreshAI.target = self
        menu.addItem(refreshAI)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Thoát CursorAI", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        statusItem.menu = menu
    }

    private func createMenuBarIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size, flipped: false) { rect in
            NSColor.labelColor.setStroke()
            NSColor.labelColor.setFill()

            // Crisp cursor arrow
            let cursor = NSBezierPath()
            cursor.move(to: NSPoint(x: 3.5, y: 15.2))
            cursor.line(to: NSPoint(x: 3.5, y: 3.8))
            cursor.line(to: NSPoint(x: 7.2, y: 7.0))
            cursor.line(to: NSPoint(x: 9.4, y: 2.6))
            cursor.line(to: NSPoint(x: 11.1, y: 3.4))
            cursor.line(to: NSPoint(x: 8.9, y: 7.8))
            cursor.line(to: NSPoint(x: 13.0, y: 8.3))
            cursor.close()
            cursor.fill()

            // Tiny 4-point AI sparkle at top-right
            let spark = NSBezierPath()
            let cx: CGFloat = 14.0
            let cy: CGFloat = 13.6
            let rOut: CGFloat = 3.1
            let rIn: CGFloat = 0.9
            spark.move(to: NSPoint(x: cx, y: cy + rOut))
            spark.line(to: NSPoint(x: cx + rIn, y: cy + rIn))
            spark.line(to: NSPoint(x: cx + rOut, y: cy))
            spark.line(to: NSPoint(x: cx + rIn, y: cy - rIn))
            spark.line(to: NSPoint(x: cx, y: cy - rOut))
            spark.line(to: NSPoint(x: cx - rIn, y: cy - rIn))
            spark.line(to: NSPoint(x: cx - rOut, y: cy))
            spark.line(to: NSPoint(x: cx - rIn, y: cy + rIn))
            spark.close()
            spark.fill()

            return true
        }
        img.isTemplate = true
        return img
    }

    // MARK: - Actions

    @objc private func openQuickChat() {
        OverlayCoordinator.shared.showChat(near: NSEvent.mouseLocation)
    }

    @objc private func startScreenshot() {
        OverlayCoordinator.shared.startInteractiveScreenshot()
    }

    @objc private func toggleTextSelection() {
        AppSettings.shared.enableTextSelectionPopup.toggle()
    }

    @objc private func toggleRightDrag() {
        AppSettings.shared.enableRightDragScreenshot.toggle()
    }

    @objc private func selectCCXProfile(_ sender: NSMenuItem) {
        if let name = sender.representedObject as? String {
            AppSettings.shared.selectedCCXProfile = name
        }
    }

    @objc private func refreshAIStatus() {
        Task {
            await AIDiscoveryService.shared.refreshAll(forceCCXRefresh: true)
            OverlayCoordinator.shared.showToast(
                title: "Đã cập nhật trạng thái AI",
                subtitle: "\(AIDiscoveryService.shared.ccxProfiles.count) tài khoản ccx · \(AIDiscoveryService.shared.availableModels.count) model",
                icon: "arrow.clockwise.circle.fill"
            )
        }
    }

    @objc func openSettingsWindow() {
        if let existing = settingsWindow {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let hosting = NSHostingController(rootView: SettingsView())
        let win = NSWindow(contentViewController: hosting)
        win.title = "CursorAI — Cài đặt"
        win.styleMask = [.titled, .closable, .miniaturizable]
        win.center()
        win.isReleasedWhenClosed = false
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
        self.settingsWindow = win
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
