import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit

enum CoordinateBridge {
    static var primaryScreenHeight: CGFloat {
        if let primary = NSScreen.screens.first(where: { $0.frame.origin == .zero }) {
            return primary.frame.height
        }
        return NSScreen.screens.first?.frame.height ?? NSScreen.main?.frame.height ?? 900
    }

    static func quartzToAppKit(point: CGPoint) -> NSPoint {
        NSPoint(x: point.x, y: primaryScreenHeight - point.y)
    }

    static func appKitToQuartz(point: NSPoint) -> CGPoint {
        CGPoint(x: point.x, y: primaryScreenHeight - point.y)
    }

    static func appKitToQuartz(rect: NSRect) -> CGRect {
        CGRect(
            x: rect.origin.x,
            y: primaryScreenHeight - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    static func screenContaining(appKitPoint: NSPoint) -> NSScreen {
        NSScreen.screens.first(where: { $0.frame.contains(appKitPoint) }) ?? NSScreen.main ?? NSScreen.screens[0]
    }
}

struct CapturedScreenshot {
    let pngData: Data
    let image: NSImage
    let pixelSize: CGSize
}

@MainActor
final class ScreenCaptureService {
    static let shared = ScreenCaptureService()
    private init() {}

    /// Captures a region specified in AppKit global screen coordinates.
    func capture(appKitRect: NSRect) async -> CapturedScreenshot? {
        let quartzRect = CoordinateBridge.appKitToQuartz(rect: appKitRect).integral
        guard quartzRect.width >= 4 && quartzRect.height >= 4 else { return nil }

        // Primary: ScreenCaptureKit (crisp, Retina-aware, excludes our own overlay windows)
        if let scShot = await captureWithScreenCaptureKit(quartzRect: quartzRect) {
            return scShot
        }

        // Fallback: macOS built-in screencapture CLI
        return await captureWithCLI(quartzRect: quartzRect)
    }

    private func captureWithScreenCaptureKit(quartzRect: CGRect) async -> CapturedScreenshot? {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let center = CGPoint(x: quartzRect.midX, y: quartzRect.midY)
            guard let display = content.displays.first(where: { $0.frame.contains(center) }) ?? content.displays.first else {
                return nil
            }

            let ownBundleID = Bundle.main.bundleIdentifier
            let ownApps = content.applications.filter { app in
                if let ownBundleID, app.bundleIdentifier == ownBundleID { return true }
                return app.processID == ProcessInfo.processInfo.processIdentifier
            }

            let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])

            // Source rect is relative to the target display's origin
            let localRect = CGRect(
                x: max(0, quartzRect.origin.x - display.frame.origin.x),
                y: max(0, quartzRect.origin.y - display.frame.origin.y),
                width: min(quartzRect.width, display.frame.width),
                height: min(quartzRect.height, display.frame.height)
            )
            guard localRect.width >= 4 && localRect.height >= 4 else { return nil }

            let scale = NSScreen.screens
                .first(where: {
                    let num = $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
                    return num == display.displayID
                })?.backingScaleFactor ?? 2.0

            let config = SCStreamConfiguration()
            config.sourceRect = localRect
            config.width = max(1, Int((localRect.width * scale).rounded()))
            config.height = max(1, Int((localRect.height * scale).rounded()))
            config.showsCursor = false
            config.scalesToFit = false

            let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: localRect.width, height: localRect.height))
            guard let encoded = nsImage.pngDataResized(maxDimension: 1600) else { return nil }
            return CapturedScreenshot(pngData: encoded.data, image: nsImage, pixelSize: encoded.size)
        } catch {
            return nil
        }
    }

    private func captureWithCLI(quartzRect: CGRect) async -> CapturedScreenshot? {
        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("cursorai-shot-\(UUID().uuidString).png")
        let rectArg = "\(Int(quartzRect.origin.x)),\(Int(quartzRect.origin.y)),\(Int(quartzRect.width)),\(Int(quartzRect.height))"

        let success: Bool = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                proc.arguments = ["-x", "-r", "-R", rectArg, tmpURL.path]
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    continuation.resume(returning: proc.terminationStatus == 0)
                } catch {
                    continuation.resume(returning: false)
                }
            }
        }

        defer { try? FileManager.default.removeItem(at: tmpURL) }
        guard success,
              let rawData = try? Data(contentsOf: tmpURL),
              let nsImage = NSImage(data: rawData),
              let encoded = nsImage.pngDataResized(maxDimension: 1600) else {
            return nil
        }

        return CapturedScreenshot(pngData: encoded.data, image: nsImage, pixelSize: encoded.size)
    }
}
