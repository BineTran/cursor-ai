import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var settingsTabs: NSTabViewController?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu-bar resident app without Dock icon clutter
        NSApp.setActivationPolicy(.accessory)

        NSApp.mainMenu = Self.makeMainMenu()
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
                OverlayCoordinator.shared.showToast("CursorAI đang chạy. Bôi đen text để hỏi AI.")
            }
        } else {
            openSettingsWindow()
        }

        PermissionService.shared.startPolling {
            let ok = GlobalEventMonitor.shared.start()
            if ok {
                OverlayCoordinator.shared.showToast("Đã có quyền Trợ năng. Bôi đen text để hỏi AI.")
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
            button.image = Self.createMenuBarIcon()
            button.image?.isTemplate = true
            button.toolTip = "CursorAI"
        }
        self.statusItem = item
        rebuildStatusMenu()
    }

    private func rebuildStatusMenu() {
        guard let statusItem else { return }
        let menu = NSMenu()
        let settings = AppSettings.shared
        let discovery = AIDiscoveryService.shared

        // Active AI summary line
        let activeModel = discovery.activeModel()
        let profileSuffix: String
        if activeModel.provider == .claudeCCX, let p = discovery.activeCCXProfile() {
            profileSuffix = " · \(p.name) · \(p.statusText)"
        } else {
            profileSuffix = ""
        }
        let aiSummary = NSMenuItem(title: "\(activeModel.displayName)\(profileSuffix)", action: nil, keyEquivalent: "")
        aiSummary.isEnabled = false
        menu.addItem(aiSummary)

        menu.addItem(.separator())

        let openChat = NSMenuItem(title: "Mở khung chat", action: #selector(openQuickChat), keyEquivalent: " ")
        openChat.keyEquivalentModifierMask = [.option]
        openChat.target = self
        menu.addItem(openChat)

        let captureRegion = NSMenuItem(title: "Chụp một vùng màn hình", action: #selector(startScreenshot), keyEquivalent: "s")
        captureRegion.keyEquivalentModifierMask = [.option, .shift]
        captureRegion.target = self
        menu.addItem(captureRegion)

        menu.addItem(.separator())

        let toggleText = NSMenuItem(title: "Hiện thanh nổi khi bôi đen text", action: #selector(toggleTextSelection), keyEquivalent: "")
        toggleText.target = self
        toggleText.state = settings.enableTextSelectionPopup ? .on : .off
        menu.addItem(toggleText)

        let toggleRightDrag = NSMenuItem(title: "Kéo chuột phải để chụp", action: #selector(toggleRightDrag), keyEquivalent: "")
        toggleRightDrag.target = self
        toggleRightDrag.state = settings.enableRightDragScreenshot ? .on : .off
        menu.addItem(toggleRightDrag)

        // ccx account quick-switcher submenu
        if !discovery.ccxProfiles.isEmpty {
            let sub = NSMenu()
            for profile in discovery.ccxProfiles {
                let title = "\(profile.name) · \(profile.statusText)"
                let item = NSMenuItem(title: title, action: #selector(selectCCXProfile(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = profile.name
                item.state = (discovery.activeCCXProfile()?.name == profile.name) ? .on : .off
                sub.addItem(item)
            }
            let ccxMenu = NSMenuItem(title: "Tài khoản Claude", action: nil, keyEquivalent: "")
            ccxMenu.submenu = sub
            menu.addItem(ccxMenu)
        }

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Cài đặt…", action: #selector(openSettingsWindow), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let refreshAI = NSMenuItem(title: "Làm mới quota", action: #selector(refreshAIStatus), keyEquivalent: "r")
        refreshAI.target = self
        menu.addItem(refreshAI)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Thoát CursorAI", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        statusItem.menu = menu
    }

    /// Highlighted text with a cursor at its end: the gesture that starts everything in this app.
    static func createMenuBarIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: NSRect(x: 1, y: 3.5, width: 9.5, height: 4.6), xRadius: 1.2, yRadius: 1.2).fill()

            let points: [(CGFloat, CGFloat)] = [(0, 0), (0, 17), (4, 13.2), (6.6, 19.2), (9.2, 18.1), (6.7, 12.2), (12, 12.2)]
            let cursor = NSBezierPath()
            for (index, point) in points.enumerated() {
                let position = NSPoint(x: 8 + point.0 * 0.6, y: 5.4 + point.1 * 0.6)
                index == 0 ? cursor.move(to: position) : cursor.line(to: position)
            }
            cursor.close()
            // Cut a gap around the cursor so it reads as a separate shape in one color
            cursor.lineWidth = 1.8
            cursor.lineJoinStyle = .round
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            cursor.stroke()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            cursor.fill()
            return true
        }
        image.isTemplate = true
        return image
    }

    /// Never visible (accessory app), but ⌘C, ⌘V, ⌘A and ⌘Z only reach text views through a menu.
    static func makeMainMenu() -> NSMenu {
        let edit = NSMenu(title: "Sửa")
        edit.addItem(withTitle: "Hoàn tác", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Làm lại", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cắt", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Dán", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Chọn tất cả", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let window = NSMenu(title: "Cửa sổ")
        window.addItem(withTitle: "Đóng", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        let main = NSMenu()
        // The first item is always the app menu
        for submenu in [NSMenu(title: "CursorAI"), edit, window] {
            let item = NSMenuItem(title: submenu.title, action: nil, keyEquivalent: "")
            item.submenu = submenu
            main.addItem(item)
        }
        return main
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
            OverlayCoordinator.shared.showToast("Đã làm mới quota")
        }
    }

    @objc func openSettingsWindow() {
        PermissionService.shared.refresh()
        if settingsWindow == nil {
            let tabs = SettingsTab.makeController()
            let window = NSWindow(contentViewController: tabs)
            window.title = "CursorAI"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.toolbarStyle = .preference
            window.isReleasedWhenClosed = false
            window.center()
            settingsTabs = tabs
            settingsWindow = window
        }
        if !PermissionService.shared.accessibilityGranted {
            settingsTabs?.selectedTabViewItemIndex = SettingsTab.permissions.rawValue
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
