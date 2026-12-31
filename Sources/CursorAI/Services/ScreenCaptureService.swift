import AppKit
import CoreGraphics
import Foundation
import ImageIO
@preconcurrency import ScreenCaptureKit
import UniformTypeIdentifiers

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

    static func screenContaining(appKitPoint: NSPoint) -> NSScreen? {
        NSScreen.screens.first(where: { $0.frame.contains(appKitPoint) }) ?? NSScreen.main ?? NSScreen.screens.first
    }
}

struct CapturedScreenshot {
    let cgImage: CGImage
    /// In points.
    let size: CGSize

    var image: NSImage { NSImage(cgImage: cgImage, size: size) }

    /// PNG for the chat and for saving, made off the main thread.
    func encodedPNG() async -> (data: Data, size: CGSize)? {
        let source = cgImage
        return await Task.detached(priority: .userInitiated) {
            source.pngData(maxDimension: 1600)
        }.value
    }
}

extension CGImage {
    /// Scales down to `maxDimension` when larger; never scales up.
    func pngData(maxDimension: CGFloat) -> (data: Data, size: CGSize)? {
        guard let output = scaledDown(to: maxDimension) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, output, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return (data as Data, CGSize(width: output.width, height: output.height))
    }

    private func scaledDown(to maxDimension: CGFloat) -> CGImage? {
        let scale = maxDimension / CGFloat(max(width, height))
        guard scale < 1 else { return self }
        // Keeping the screen's color space keeps the colors
        let space = colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(
            data: nil,
            width: max(1, Int((CGFloat(width) * scale).rounded())),
            height: max(1, Int((CGFloat(height) * scale).rounded())),
            bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(self, in: CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
        return ctx.makeImage()
    }
}

@MainActor
final class ScreenCaptureService {
    static let shared = ScreenCaptureService()
    private init() {}

    /// The screen list fetched ahead for the next capture.
    private var prepared: Task<SCShareableContent, Error>?

    /// Call when a capture is likely, so it does not have to wait for the screen list.
    func prepare() {
        // Without the permission the request itself would make macOS ask, before the user chose anything
        guard CGPreflightScreenCaptureAccess() else { return }
        prepared = Task { try await Self.fetchContent() }
    }

    private static func fetchContent() async throws -> SCShareableContent {
        try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    }

    /// Time WindowServer needs to clear our overlay when it cannot be left out of the picture.
    private func waitForOverlayToClear() async {
        try? await Task.sleep(nanoseconds: 60_000_000)
    }

    /// Captures a region specified in AppKit global screen coordinates.
    func capture(appKitRect: NSRect) async -> CapturedScreenshot? {
        let quartzRect = CoordinateBridge.appKitToQuartz(rect: appKitRect).integral
        guard quartzRect.width >= 4 && quartzRect.height >= 4 else { return nil }

        // Primary: ScreenCaptureKit (crisp, Retina-aware, excludes our own overlay windows)
        if let scShot = await captureWithScreenCaptureKit(quartzRect: quartzRect) {
            return scShot
        }

        // Fallback: macOS built-in screencapture CLI
        await waitForOverlayToClear()
        return await captureWithCLI(quartzRect: quartzRect)
    }

    private func captureWithScreenCaptureKit(quartzRect: CGRect) async -> CapturedScreenshot? {
        do {
            let center = CGPoint(x: quartzRect.midX, y: quartzRect.midY)
            let ahead = try? await prepared?.value
            prepared = nil
            let content: SCShareableContent
            // A display may have been plugged in or moved since
            if let ahead, ahead.displays.contains(where: { $0.frame.contains(center) && $0.frame == CGDisplayBounds($0.displayID) }) {
                content = ahead
            } else {
                content = try await Self.fetchContent()
            }
            guard let display = content.displays.first(where: { $0.frame.contains(center) }) ?? content.displays.first else {
                return nil
            }

            let ownBundleID = Bundle.main.bundleIdentifier
            let ownApps = content.applications.filter { app in
                if let ownBundleID, app.bundleIdentifier == ownBundleID { return true }
                return app.processID == ProcessInfo.processInfo.processIdentifier
            }

            if ownApps.isEmpty { await waitForOverlayToClear() }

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
            return CapturedScreenshot(cgImage: cgImage, size: localRect.size)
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
              let cgImage = NSBitmapImageRep(data: rawData)?.cgImage else {
            return nil
        }

        return CapturedScreenshot(cgImage: cgImage, size: quartzRect.size)
    }
}
