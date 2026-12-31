import AppKit
import ApplicationServices
import Carbon
@preconcurrency import CoreGraphics
import Foundation

@MainActor
final class GlobalEventMonitor {
    static let shared = GlobalEventMonitor()
    static let syntheticEventMarker: Int64 = 0x43555253 // "CURS"

    // MARK: - Callbacks

    var onTextSelected: ((String, NSPoint) -> Void)?
    var onOutsideClick: ((NSPoint) -> Void)?
    var onEscapePressed: (() -> Void)?

    var onRegionDragStarted: ((NSPoint, NSPoint) -> Void)?
    var onRegionDragUpdated: ((NSPoint, NSPoint) -> Void)?
    var onRegionDragFinished: ((NSRect) -> Void)?
    var onRegionDragCancelled: (() -> Void)?

    var onQuickChatHotkey: (() -> Void)?
    var onQuickScreenshotHotkey: (() -> Void)?

    /// Optional closure to let the coordinator tell us whether a frozen screenshot overlay or pill is visible
    var isOverlayActiveProvider: (() -> Bool)?

    // MARK: - Tap State

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private(set) var isRunning = false

    // Left-click drag / multi-click text selection tracking
    private var leftDownQuartz: CGPoint?
    private var leftMaxDragDistance: CGFloat = 0
    private var leftClickCount: Int64 = 1
    private var pendingSelectionTask: Task<Void, Never>?

    // Smart right-click drag state machine
    private enum RightDragState {
        case idle
        case pending(startQuartz: CGPoint, flags: CGEventFlags)
        case dragging(startQuartz: CGPoint)
    }
    private var rightState: RightDragState = .idle

    private init() {}

    @discardableResult
    func start() -> Bool {
        if isRunning { return true }
        guard AXIsProcessTrusted() else { return false }

        let eventsMask: CGEventMask =
            (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.leftMouseDragged.rawValue) |
            (1 << CGEventType.leftMouseUp.rawValue) |
            (1 << CGEventType.rightMouseDown.rawValue) |
            (1 << CGEventType.rightMouseDragged.rawValue) |
            (1 << CGEventType.rightMouseUp.rawValue) |
            (1 << CGEventType.keyDown.rawValue)

        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: eventsMask,
            callback: { proxy, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let monitor = Unmanaged<GlobalEventMonitor>.fromOpaque(refcon).takeUnretainedValue()
                return MainActor.assumeIsolated {
                    monitor.handleEvent(proxy: proxy, type: type, event: event)
                }
            },
            userInfo: userInfo
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.eventTap = tap
        self.runLoopSource = source
        self.isRunning = true
        return true
    }

    func stop() {
        pendingSelectionTask?.cancel()
        pendingSelectionTask = nil
        rightState = .idle

        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
        isRunning = false
    }

    // MARK: - Event Dispatch

    private func handleEvent(
        proxy: CGEventTapProxy,
        type: CGEventType,
        event: CGEvent
    ) -> Unmanaged<CGEvent>? {
        // Re-enable automatically if macOS disabled the tap due to timeout
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            if case .dragging = rightState {
                // The mouse-up may be lost, which would leave the overlay on screen
                onRegionDragCancelled?()
            }
            rightState = .idle
            return Unmanaged.passUnretained(event)
        }

        // Never intercept our own re-posted synthetic events
        if event.getIntegerValueField(.eventSourceUserData) == Self.syntheticEventMarker {
            return Unmanaged.passUnretained(event)
        }

        switch type {
        case .keyDown:
            return handleKeyDown(event)

        case .leftMouseDown:
            handleLeftMouseDown(event)
            return Unmanaged.passUnretained(event)

        case .leftMouseDragged:
            handleLeftMouseDragged(event)
            return Unmanaged.passUnretained(event)

        case .leftMouseUp:
            handleLeftMouseUp(event)
            return Unmanaged.passUnretained(event)

        case .rightMouseDown:
            return handleRightMouseDown(event)

        case .rightMouseDragged:
            return handleRightMouseDragged(event)

        case .rightMouseUp:
            return handleRightMouseUp(event)

        default:
            return Unmanaged.passUnretained(event)
        }
    }

    // MARK: - Keyboard Handling

    private func handleKeyDown(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags

        // Escape cancels active region drag or dismisses floating UI
        if keyCode == kVK_Escape {
            if case .dragging = rightState {
                rightState = .idle
                onRegionDragCancelled?()
                return nil
            }
            if isOverlayActiveProvider?() == true {
                onEscapePressed?()
                return nil
            }
            onEscapePressed?()
            return Unmanaged.passUnretained(event)
        }

        // Option + Space -> Toggle Quick Mini Chat
        if keyCode == kVK_Space && flags.contains(.maskAlternate) && !flags.contains(.maskCommand) && !flags.contains(.maskControl) && !flags.contains(.maskShift) {
            DispatchQueue.main.async { [weak self] in
                self?.onQuickChatHotkey?()
            }
            return nil
        }

        // Option + Shift + S -> Quick Region Screenshot mode
        if keyCode == kVK_ANSI_S && flags.contains(.maskAlternate) && flags.contains(.maskShift) && !flags.contains(.maskCommand) {
            DispatchQueue.main.async { [weak self] in
                self?.onQuickScreenshotHotkey?()
            }
            return nil
        }

        return Unmanaged.passUnretained(event)
    }

    // MARK: - Left Mouse (Text Selection)

    private func handleLeftMouseDown(_ event: CGEvent) {
        let quartzPt = event.location
        let appKitPt = CoordinateBridge.quartzToAppKit(point: quartzPt)

        if isPointInsideOwnWindow(appKitPt) {
            leftDownQuartz = nil
            return
        }

        pendingSelectionTask?.cancel()
        onOutsideClick?(appKitPt)

        leftDownQuartz = quartzPt
        leftMaxDragDistance = 0
        leftClickCount = event.getIntegerValueField(.mouseEventClickState)
    }

    private func handleLeftMouseDragged(_ event: CGEvent) {
        guard let start = leftDownQuartz else { return }
        let dist = hypot(event.location.x - start.x, event.location.y - start.y)
        if dist > leftMaxDragDistance {
            leftMaxDragDistance = dist
        }
    }

    private func handleLeftMouseUp(_ event: CGEvent) {
        guard let start = leftDownQuartz else { return }
        let dist = max(leftMaxDragDistance, hypot(event.location.x - start.x, event.location.y - start.y))
        let clicks = leftClickCount
        leftDownQuartz = nil
        leftMaxDragDistance = 0

        let settings = AppSettings.shared
        guard settings.enableTextSelectionPopup else { return }
        guard !isFrontmostAppOwnOrIgnored() else { return }

        // Trigger on drag selection (>= 10pt) or double/triple-click word/paragraph selection
        guard dist >= 10 || clicks >= 2 else { return }

        let releaseAppKitPt = CoordinateBridge.quartzToAppKit(point: event.location)
        let allowFallback = settings.enableClipboardFallback

        pendingSelectionTask?.cancel()
        pendingSelectionTask = Task { @MainActor [weak self] in
            // Let the source app commit its selection range first
            try? await Task.sleep(nanoseconds: 95_000_000)
            guard !Task.isCancelled else { return }
            if let text = await TextSelectionService.shared.captureSelectedText(allowClipboardFallback: allowFallback),
               !Task.isCancelled {
                self?.onTextSelected?(text, releaseAppKitPt)
            }
        }
    }

    // MARK: - Smart Right Mouse Drag (Screenshot Region)

    private func handleRightMouseDown(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        let settings = AppSettings.shared
        guard settings.enableRightDragScreenshot else {
            return Unmanaged.passUnretained(event)
        }

        let quartzPt = event.location
        let appKitPt = CoordinateBridge.quartzToAppKit(point: quartzPt)

        // Never hijack right-click inside our own app windows or ignored apps
        if isPointInsideOwnWindow(appKitPt) || isFrontmostAppOwnOrIgnored() {
            return Unmanaged.passUnretained(event)
        }

        // Check optional modifier key
        guard settings.rightDragModifier.matches(flags: event.flags) else {
            return Unmanaged.passUnretained(event)
        }

        rightState = .pending(startQuartz: quartzPt, flags: event.flags)
        return nil // swallow until we know whether it's a normal click or a drag
    }

    private func handleRightMouseDragged(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        let quartzPt = event.location
        let threshold = CGFloat(AppSettings.shared.rightDragThreshold)

        switch rightState {
        case .idle:
            return Unmanaged.passUnretained(event)

        case .pending(let startQuartz, _):
            let dist = hypot(quartzPt.x - startQuartz.x, quartzPt.y - startQuartz.y)
            if dist >= threshold {
                rightState = .dragging(startQuartz: startQuartz)
                let startAppKit = CoordinateBridge.quartzToAppKit(point: startQuartz)
                let currentAppKit = CoordinateBridge.quartzToAppKit(point: quartzPt)
                onRegionDragStarted?(startAppKit, currentAppKit)
            }
            return nil

        case .dragging(let startQuartz):
            let startAppKit = CoordinateBridge.quartzToAppKit(point: startQuartz)
            let currentAppKit = CoordinateBridge.quartzToAppKit(point: quartzPt)
            onRegionDragUpdated?(startAppKit, currentAppKit)
            return nil
        }
    }

    private func handleRightMouseUp(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        let quartzPt = event.location

        switch rightState {
        case .idle:
            return Unmanaged.passUnretained(event)

        case .pending(_, let flags):
            // Normal right click without drag -> replay synthetic right-click so native context menu appears!
            rightState = .idle
            repostSyntheticRightClick(at: quartzPt, flags: flags)
            return nil

        case .dragging(let startQuartz):
            rightState = .idle
            let p1 = CoordinateBridge.quartzToAppKit(point: startQuartz)
            let p2 = CoordinateBridge.quartzToAppKit(point: quartzPt)
            let rect = NSRect(
                x: min(p1.x, p2.x),
                y: min(p1.y, p2.y),
                width: abs(p2.x - p1.x),
                height: abs(p2.y - p1.y)
            )
            if rect.width >= 16 && rect.height >= 16 {
                onRegionDragFinished?(rect)
            } else {
                onRegionDragCancelled?()
            }
            return nil
        }
    }

    private func repostSyntheticRightClick(at quartzPoint: CGPoint, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(mouseEventSource: source, mouseType: .rightMouseDown, mouseCursorPosition: quartzPoint, mouseButton: .right),
              let up = CGEvent(mouseEventSource: source, mouseType: .rightMouseUp, mouseCursorPosition: quartzPoint, mouseButton: .right) else {
            return
        }
        down.flags = flags
        up.flags = flags
        down.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventMarker)
        up.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventMarker)
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    // MARK: - Window / App Checks

    private func isPointInsideOwnWindow(_ appKitPoint: NSPoint) -> Bool {
        for win in NSApp.windows where win.isVisible && win.alphaValue > 0.01 {
            // Exclude non-interactive full-screen region overlay while not frozen
            if win is SelectionOverlayWindow {
                continue
            }
            if win.frame.contains(appKitPoint) {
                return true
            }
        }
        return false
    }

    private func isFrontmostAppOwnOrIgnored() -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication else { return false }
        if front.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            return true
        }
        if let bid = front.bundleIdentifier?.lowercased(),
           AppSettings.shared.ignoredBundleIDs.contains(bid) {
            return true
        }
        return false
    }
}
