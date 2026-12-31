import AppKit
@preconcurrency import ApplicationServices
import Combine
import CoreGraphics

@MainActor
final class PermissionService: ObservableObject {
    static let shared = PermissionService()

    @Published var accessibilityGranted: Bool = false
    @Published var screenRecordingGranted: Bool = false

    private var pollTimer: Timer?

    private init() {
        refresh()
    }

    var allGranted: Bool {
        accessibilityGranted && screenRecordingGranted
    }

    func refresh() {
        let ax = AXIsProcessTrusted()
        let sr = CGPreflightScreenCaptureAccess()
        if accessibilityGranted != ax {
            accessibilityGranted = ax
        }
        if screenRecordingGranted != sr {
            screenRecordingGranted = sr
        }
    }

    func startPolling(onAccessibilityBecameGranted: @escaping @MainActor @Sendable () -> Void) {
        pollTimer?.invalidate()
        var wasAX = accessibilityGranted
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.refresh()
                if !wasAX && self.accessibilityGranted {
                    onAccessibilityBecameGranted()
                }
                wasAX = self.accessibilityGranted
            }
        }
    }

    func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    func requestAccessibilityPrompt() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        openAccessibilitySettings()
    }

    func requestScreenRecordingPrompt() {
        _ = CGRequestScreenCaptureAccess()
        openScreenRecordingSettings()
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}
