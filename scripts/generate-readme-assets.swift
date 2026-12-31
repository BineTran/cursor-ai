#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

guard CommandLine.arguments.count >= 3 else {
    fputs("Usage: generate-readme-assets.swift <raw-snapshots-dir> <output-assets-dir>\n", stderr)
    exit(1)
}

let rawDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let outDir = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

struct Palette {
    let isDark: Bool
    let bgTop: NSColor
    let bgBottom: NSColor
    let winBg: NSColor
    let winBar: NSColor
    let winBorder: NSColor
    let textPrimary: NSColor
    let textMuted: NSColor
    let selection: NSColor
    let tableSep: NSColor
    let barColor: NSColor

    static let light = Palette(
        isDark: false,
        bgTop: NSColor(srgbRed: 0.85, green: 0.90, blue: 0.96, alpha: 1),
        bgBottom: NSColor(srgbRed: 0.93, green: 0.95, blue: 0.98, alpha: 1),
        winBg: .white,
        winBar: NSColor(srgbRed: 0.95, green: 0.96, blue: 0.97, alpha: 1),
        winBorder: NSColor(white: 0, alpha: 0.12),
        textPrimary: NSColor(srgbRed: 0.12, green: 0.13, blue: 0.15, alpha: 1),
        textMuted: NSColor(srgbRed: 0.40, green: 0.43, blue: 0.47, alpha: 1),
        selection: NSColor(srgbRed: 0.70, green: 0.84, blue: 1.0, alpha: 1),
        tableSep: NSColor(white: 0, alpha: 0.10),
        barColor: NSColor(srgbRed: 0.04, green: 0.52, blue: 1.0, alpha: 0.88)
    )

    static let dark = Palette(
        isDark: true,
        bgTop: NSColor(srgbRed: 0.11, green: 0.15, blue: 0.22, alpha: 1),
        bgBottom: NSColor(srgbRed: 0.07, green: 0.09, blue: 0.14, alpha: 1),
        winBg: NSColor(srgbRed: 0.12, green: 0.13, blue: 0.15, alpha: 1),
        winBar: NSColor(srgbRed: 0.16, green: 0.17, blue: 0.19, alpha: 1),
        winBorder: NSColor(white: 1, alpha: 0.14),
        textPrimary: NSColor(srgbRed: 0.94, green: 0.95, blue: 0.97, alpha: 1),
        textMuted: NSColor(srgbRed: 0.60, green: 0.63, blue: 0.68, alpha: 1),
        selection: NSColor(srgbRed: 0.16, green: 0.35, blue: 0.58, alpha: 1),
        tableSep: NSColor(white: 1, alpha: 0.10),
        barColor: NSColor(srgbRed: 0.04, green: 0.52, blue: 1.0, alpha: 0.92)
    )
}

func loadImage(_ name: String) -> NSImage {
    let url = rawDir.appendingPathComponent(name)
    guard let img = NSImage(contentsOf: url) else {
        fputs("Missing snapshot: \(url.path)\n", stderr)
        exit(1)
    }
    return img
}

/// Renders a flipped (top-left origin) 1x canvas of `width x height` pixels.
func renderCanvas(width: Int, height: Int, _ draw: (CGContext, CGRect) -> Void) -> CGImage {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    let rawCtx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    rawCtx.translateBy(x: 0, y: CGFloat(height))
    rawCtx.scaleBy(x: 1, y: -1)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: rawCtx, flipped: true)
    draw(rawCtx, CGRect(x: 0, y: 0, width: width, height: height))
    NSGraphicsContext.restoreGraphicsState()
    return rep.cgImage!
}

func drawBackdrop(_ ctx: CGContext, _ rect: CGRect, _ p: Palette) {
    let colors = [p.bgTop.cgColor, p.bgBottom.cgColor] as CFArray
    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: rect.width, y: rect.height), options: [])
}

func drawShadowedCard(_ ctx: CGContext, image: NSImage, in rect: CGRect, radius: CGFloat, alpha: CGFloat = 1, shadowBlur: CGFloat = 22) {
    ctx.saveGState()
    ctx.setAlpha(alpha)
    ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: shadowBlur, color: NSColor(white: 0, alpha: 0.28).cgColor)
    let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    NSColor.black.withAlphaComponent(0.01).setFill()
    path.fill()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.setAlpha(alpha)
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).addClip()
    image.draw(in: rect)
    ctx.restoreGState()
}

func drawMacWindow(_ ctx: CGContext, rect: CGRect, title: String, _ p: Palette) {
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: 24, color: NSColor(white: 0, alpha: p.isDark ? 0.45 : 0.16).cgColor)
    let bgPath = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
    p.winBg.setFill()
    bgPath.fill()
    ctx.restoreGState()

    ctx.saveGState()
    NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10).addClip()
    let barRect = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 28)
    p.winBar.setFill()
    NSBezierPath(rect: barRect).fill()

    // Traffic lights
    let dotColors: [NSColor] = [
        NSColor(srgbRed: 1.0, green: 0.37, blue: 0.34, alpha: 1),
        NSColor(srgbRed: 1.0, green: 0.74, blue: 0.18, alpha: 1),
        NSColor(srgbRed: 0.16, green: 0.78, blue: 0.25, alpha: 1)
    ]
    for (i, c) in dotColors.enumerated() {
        c.setFill()
        NSBezierPath(ovalIn: CGRect(x: rect.minX + 12 + CGFloat(i) * 16, y: rect.minY + 9, width: 10, height: 10)).fill()
    }
    drawText(title, at: CGPoint(x: rect.minX + 66, y: rect.minY + 7), font: .systemFont(ofSize: 11, weight: .semibold), color: p.textMuted)

    p.winBorder.setFill()
    NSBezierPath(rect: CGRect(x: rect.minX, y: rect.minY + 28, width: rect.width, height: 1)).fill()
    ctx.restoreGState()

    p.winBorder.setStroke()
    let border = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
    border.lineWidth = 1
    border.stroke()
}

func drawText(_ text: String, at point: CGPoint, font: NSFont, color: NSColor, maxWidth: CGFloat? = nil) {
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
    if let maxWidth {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        var a = attrs
        a[.paragraphStyle] = style
        (text as NSString).draw(with: CGRect(x: point.x, y: point.y, width: maxWidth, height: 200), options: [.usesLineFragmentOrigin], attributes: a)
    } else {
        (text as NSString).draw(at: point, withAttributes: attrs)
    }
}

func drawCursor(_ ctx: CGContext, at point: CGPoint, pressed: Bool = false) {
    let scale: CGFloat = pressed ? 0.92 : 1.05
    let pts: [(CGFloat, CGFloat)] = [(0, 0), (0, 17), (4, 13.2), (6.6, 19.2), (9.2, 18.1), (6.7, 12.2), (12, 12.2)]
    let path = NSBezierPath()
    for (i, pt) in pts.enumerated() {
        let p = CGPoint(x: point.x + pt.0 * scale, y: point.y + pt.1 * scale)
        i == 0 ? path.move(to: p) : path.line(to: p)
    }
    path.close()
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 3, color: NSColor(white: 0, alpha: 0.35).cgColor)
    NSColor.white.setStroke()
    path.lineWidth = 2.0
    path.lineJoinStyle = .round
    path.stroke()
    NSColor(white: 0.08, alpha: 1).setFill()
    path.fill()
    ctx.restoreGState()
}

func ease(_ t: CGFloat) -> CGFloat {
    let x = min(max(t, 0), 1)
    return x < 0.5 ? 2 * x * x : 1 - pow(-2 * x + 2, 2) / 2
}

func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

func writeGIF(frames: [(CGImage, Double)], to url: URL) {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, frames.count, nil) else {
        fputs("Failed to create GIF destination: \(url.path)\n", stderr)
        exit(1)
    }
    let fileProps: [CFString: Any] = [
        kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]
    ]
    CGImageDestinationSetProperties(dest, fileProps as CFDictionary)
    for (img, delay) in frames {
        let frameProps: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: delay]
        ]
        CGImageDestinationAddImage(dest, img, frameProps as CFDictionary)
    }
    guard CGImageDestinationFinalize(dest) else {
        fputs("Failed to finalize GIF: \(url.path)\n", stderr)
        exit(1)
    }
}

func writePNG(_ image: CGImage, to url: URL) {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        fputs("Failed to create PNG destination: \(url.path)\n", stderr)
        exit(1)
    }
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
}

// MARK: - Demo 1: Highlight Text -> Floating Pill -> Streaming Mini Chat

func buildTextDemo(suffix: String, palette p: Palette) {
    let W = 840, H = 500
    let pill = loadImage("readme-pill-text-\(suffix).png")
    let chatSteps = (0..<4).map { loadImage("readme-chat-step-\($0)-\(suffix).png") }
    let pillSize = CGSize(width: pill.size.width / 2, height: pill.size.height / 2)
    let chatRect = CGRect(x: 406, y: 30, width: 410, height: 440)
    let winRect = CGRect(x: 26, y: 42, width: 430, height: 320)
    let pillRect = CGRect(x: 84, y: 150, width: pillSize.width, height: pillSize.height)

    func frame(hlProgress: CGFloat, pillAlpha: CGFloat, chatStep: Int?, chatAlpha: CGFloat, cursor: CGPoint, pressed: Bool = false) -> CGImage {
        renderCanvas(width: W, height: H) { ctx, bounds in
            drawBackdrop(ctx, bounds, p)
            drawMacWindow(ctx, rect: winRect, title: "Release Notes — Q1", p)

            let x = winRect.minX + 22
            drawText("Checkout Launch Checklist", at: CGPoint(x: x, y: winRect.minY + 48), font: .systemFont(ofSize: 15, weight: .semibold), color: p.textPrimary)
            drawText("The team agreed to move the release to the second week of January while verifying payment idempotency.", at: CGPoint(x: x, y: winRect.minY + 76), font: .systemFont(ofSize: 13), color: p.textMuted, maxWidth: 384)

            // Highlighted paragraph (3 lines)
            let hlY = winRect.minY + 136
            if hlProgress > 0.01 {
                p.selection.setFill()
                let line1 = min(hlProgress * 2.2, 1.0)
                let line2 = min(max((hlProgress - 0.38) * 2.2, 0), 1.0)
                let line3 = min(max((hlProgress - 0.72) * 3.6, 0), 1.0)
                if line1 > 0 { NSBezierPath(roundedRect: CGRect(x: x - 2, y: hlY - 1, width: 378 * line1, height: 19), xRadius: 3, yRadius: 3).fill() }
                if line2 > 0 { NSBezierPath(roundedRect: CGRect(x: x - 2, y: hlY + 18, width: 370 * line2, height: 19), xRadius: 3, yRadius: 3).fill() }
                if line3 > 0 { NSBezierPath(roundedRect: CGRect(x: x - 2, y: hlY + 37, width: 228 * line3, height: 19), xRadius: 3, yRadius: 3).fill() }
            }
            drawText("Customers click the pay button again when the page responds slowly, creating a duplicate invoice. Confirmation emails arrive more than 10 minutes late.", at: CGPoint(x: x, y: hlY), font: .systemFont(ofSize: 13), color: p.textPrimary, maxWidth: 384)
            drawText("Owner: Billing & Platform · Priority: P0", at: CGPoint(x: x, y: winRect.minY + 218), font: .systemFont(ofSize: 11.5), color: p.textMuted)

            if pillAlpha > 0.01 {
                let offset = (1 - pillAlpha) * 6
                drawShadowedCard(ctx, image: pill, in: pillRect.offsetBy(dx: 0, dy: offset), radius: 10, alpha: pillAlpha, shadowBlur: 16)
            }
            if let step = chatStep, chatAlpha > 0.01 {
                let offset = (1 - chatAlpha) * 10
                drawShadowedCard(ctx, image: chatSteps[step], in: chatRect.offsetBy(dx: 0, dy: offset), radius: 12, alpha: chatAlpha, shadowBlur: 24)
            }
            drawCursor(ctx, at: cursor, pressed: pressed)
        }
    }

    var frames: [(CGImage, Double)] = []
    // 1. Initial rest
    frames.append((frame(hlProgress: 0, pillAlpha: 0, chatStep: nil, chatAlpha: 0, cursor: CGPoint(x: 48, y: 184)), 0.45))
    // 2. Drag highlight across text
    for i in 1...10 {
        let t = ease(CGFloat(i) / 10)
        let cx = lerp(48, 270, t)
        let cy = lerp(184, 224, t)
        frames.append((frame(hlProgress: t, pillAlpha: 0, chatStep: nil, chatAlpha: 0, cursor: CGPoint(x: cx, y: cy), pressed: true), 0.06))
    }
    // 3. Pill fades in
    for i in 1...4 {
        let t = ease(CGFloat(i) / 4)
        frames.append((frame(hlProgress: 1, pillAlpha: t, chatStep: nil, chatAlpha: 0, cursor: CGPoint(x: 270, y: 224)), 0.06))
    }
    // 4. Cursor glides to "Summarize" button on pill
    let sumPt = CGPoint(x: pillRect.maxX - 74, y: pillRect.midY)
    for i in 1...8 {
        let t = ease(CGFloat(i) / 8)
        frames.append((frame(hlProgress: 1, pillAlpha: 1, chatStep: nil, chatAlpha: 0, cursor: CGPoint(x: lerp(270, sumPt.x, t), y: lerp(224, sumPt.y, t))), 0.055))
    }
    // 5. Click Summarize
    frames.append((frame(hlProgress: 1, pillAlpha: 1, chatStep: nil, chatAlpha: 0, cursor: sumPt, pressed: true), 0.16))
    // 6. Mini Chat opens with waiting state
    for i in 1...4 {
        let t = ease(CGFloat(i) / 4)
        frames.append((frame(hlProgress: 1, pillAlpha: 0, chatStep: 0, chatAlpha: t, cursor: sumPt), 0.06))
    }
    frames.append((frame(hlProgress: 1, pillAlpha: 0, chatStep: 0, chatAlpha: 1, cursor: sumPt), 0.45))
    // 7. Progressive real Markdown streaming
    frames.append((frame(hlProgress: 1, pillAlpha: 0, chatStep: 1, chatAlpha: 1, cursor: sumPt), 0.42))
    frames.append((frame(hlProgress: 1, pillAlpha: 0, chatStep: 2, chatAlpha: 1, cursor: sumPt), 0.50))
    frames.append((frame(hlProgress: 1, pillAlpha: 0, chatStep: 3, chatAlpha: 1, cursor: sumPt), 2.60))

    writeGIF(frames: frames, to: outDir.appendingPathComponent("demo-text-\(suffix).gif"))
}

// MARK: - Demo 2: Right-Click Drag Region Screenshot -> Ask AI

func buildRegionDemo(suffix: String, palette p: Palette) {
    let W = 840, H = 500
    let pill = loadImage("readme-pill-shot-\(suffix).png")
    let chatWaiting = loadImage("readme-chat-img-0-\(suffix).png")
    let chatAnswer = loadImage("readme-chat-img-1-\(suffix).png")
    let pillSize = CGSize(width: pill.size.width / 2, height: pill.size.height / 2)
    let winRect = CGRect(x: 26, y: 42, width: 420, height: 320)
    let selOrigin = CGPoint(x: 42, y: 84)
    let selTarget = CGSize(width: 386, height: 224)
    let pillRect = CGRect(x: selOrigin.x + selTarget.width - pillSize.width, y: selOrigin.y + selTarget.height + 10, width: pillSize.width, height: pillSize.height)
    let chatRect = CGRect(x: 406, y: 35, width: 410, height: 430)

    func frame(selProgress: CGFloat, showOverlay: Bool, pillAlpha: CGFloat, chatImg: NSImage?, chatAlpha: CGFloat, cursor: CGPoint, pressed: Bool = false) -> CGImage {
        renderCanvas(width: W, height: H) { ctx, bounds in
            drawBackdrop(ctx, bounds, p)
            drawMacWindow(ctx, rect: winRect, title: "Monthly Revenue — Q4", p)

            let x = winRect.minX + 20
            let y0 = winRect.minY + 46
            let rows = [
                ("Channel", "Oct", "Nov", "Growth"),
                ("Partners", "120", "164", "+36.7%"),
                ("Website", "412", "538", "+30.6%"),
                ("Store", "295", "281", "−4.7%")
            ]
            for (idx, r) in rows.enumerated() {
                let ry = y0 + CGFloat(idx) * 28
                let font = idx == 0 ? NSFont.systemFont(ofSize: 12, weight: .semibold) : NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
                let col = idx == 0 ? p.textMuted : p.textPrimary
                drawText(r.0, at: CGPoint(x: x, y: ry), font: font, color: col)
                drawText(r.1, at: CGPoint(x: x + 150, y: ry), font: font, color: col)
                drawText(r.2, at: CGPoint(x: x + 225, y: ry), font: font, color: col)
                let gCol = idx == 0 ? p.textMuted : (r.3.hasPrefix("+") ? NSColor.systemGreen : NSColor.systemRed)
                drawText(r.3, at: CGPoint(x: x + 300, y: ry), font: font, color: gCol)
                p.tableSep.setFill()
                NSBezierPath(rect: CGRect(x: x, y: ry + 22, width: 376, height: 1)).fill()
            }

            // Simple bar chart
            let heights: [CGFloat] = [44, 82, 58, 102]
            for (i, bh) in heights.enumerated() {
                p.barColor.setFill()
                let bx = x + 24 + CGFloat(i) * 86
                let by = winRect.maxY - 26 - bh
                NSBezierPath(roundedRect: CGRect(x: bx, y: by, width: 52, height: bh), xRadius: 5, yRadius: 5).fill()
            }

            // Selection scrim + live W x H badge
            if showOverlay && selProgress > 0.02 {
                let rect = CGRect(x: selOrigin.x, y: selOrigin.y, width: selTarget.width * selProgress, height: selTarget.height * selProgress)
                let scrim = NSColor(white: 0, alpha: 0.34)
                scrim.setFill()
                NSBezierPath(rect: CGRect(x: 0, y: 0, width: bounds.width, height: rect.minY)).fill()
                NSBezierPath(rect: CGRect(x: 0, y: rect.maxY, width: bounds.width, height: bounds.height - rect.maxY)).fill()
                NSBezierPath(rect: CGRect(x: 0, y: rect.minY, width: rect.minX, height: rect.height)).fill()
                NSBezierPath(rect: CGRect(x: rect.maxX, y: rect.minY, width: bounds.width - rect.maxX, height: rect.height)).fill()

                NSColor(white: 0, alpha: 0.50).setStroke()
                let outer = NSBezierPath(rect: rect.insetBy(dx: -1.5, dy: -1.5))
                outer.lineWidth = 1
                outer.stroke()

                NSColor.white.setStroke()
                let inner = NSBezierPath(rect: rect.insetBy(dx: -0.5, dy: -0.5))
                inner.lineWidth = 1
                inner.stroke()

                // Live W x H badge
                let dimText = "\(Int(rect.width.rounded())) × \(Int(rect.height.rounded()))"
                let badgeRect = CGRect(x: rect.minX, y: rect.minY - 26, width: 76, height: 20)
                NSColor(white: 0.08, alpha: 0.88).setFill()
                NSBezierPath(roundedRect: badgeRect, xRadius: 5, yRadius: 5).fill()
                drawText(dimText, at: CGPoint(x: badgeRect.minX + 8, y: badgeRect.minY + 3), font: .monospacedDigitSystemFont(ofSize: 11, weight: .semibold), color: .white)
            }

            if pillAlpha > 0.01 {
                drawShadowedCard(ctx, image: pill, in: pillRect.offsetBy(dx: 0, dy: (1 - pillAlpha) * 6), radius: 10, alpha: pillAlpha, shadowBlur: 16)
            }
            if let chatImg, chatAlpha > 0.01 {
                drawShadowedCard(ctx, image: chatImg, in: chatRect.offsetBy(dx: 0, dy: (1 - chatAlpha) * 10), radius: 12, alpha: chatAlpha, shadowBlur: 24)
            }
            drawCursor(ctx, at: cursor, pressed: pressed)
        }
    }

    var frames: [(CGImage, Double)] = []
    frames.append((frame(selProgress: 0, showOverlay: false, pillAlpha: 0, chatImg: nil, chatAlpha: 0, cursor: selOrigin), 0.45))
    // Right-drag expand
    for i in 1...12 {
        let t = ease(CGFloat(i) / 12)
        let cur = CGPoint(x: selOrigin.x + selTarget.width * t, y: selOrigin.y + selTarget.height * t)
        frames.append((frame(selProgress: t, showOverlay: true, pillAlpha: 0, chatImg: nil, chatAlpha: 0, cursor: cur, pressed: true), 0.055))
    }
    let endPt = CGPoint(x: selOrigin.x + selTarget.width, y: selOrigin.y + selTarget.height)
    // Release -> pill fades in
    for i in 1...4 {
        let t = ease(CGFloat(i) / 4)
        frames.append((frame(selProgress: 1, showOverlay: true, pillAlpha: t, chatImg: nil, chatAlpha: 0, cursor: endPt), 0.06))
    }
    // Cursor moves to Ask AI
    let askPt = CGPoint(x: pillRect.minX + 34, y: pillRect.midY)
    for i in 1...7 {
        let t = ease(CGFloat(i) / 7)
        frames.append((frame(selProgress: 1, showOverlay: true, pillAlpha: 1, chatImg: nil, chatAlpha: 0, cursor: CGPoint(x: lerp(endPt.x, askPt.x, t), y: lerp(endPt.y, askPt.y, t))), 0.055))
    }
    frames.append((frame(selProgress: 1, showOverlay: true, pillAlpha: 1, chatImg: nil, chatAlpha: 0, cursor: askPt, pressed: true), 0.16))
    // Mini Chat appears with captured image
    for i in 1...4 {
        let t = ease(CGFloat(i) / 4)
        frames.append((frame(selProgress: 0, showOverlay: false, pillAlpha: 0, chatImg: chatWaiting, chatAlpha: t, cursor: askPt), 0.06))
    }
    frames.append((frame(selProgress: 0, showOverlay: false, pillAlpha: 0, chatImg: chatWaiting, chatAlpha: 1, cursor: askPt), 0.55))
    frames.append((frame(selProgress: 0, showOverlay: false, pillAlpha: 0, chatImg: chatAnswer, chatAlpha: 1, cursor: askPt), 2.60))

    writeGIF(frames: frames, to: outDir.appendingPathComponent("demo-region-\(suffix).gif"))
}

// MARK: - Static Showcases (Light & Dark)

func buildChatShowcase(suffix: String, palette p: Palette) {
    let ans = loadImage("chat-answer-\(suffix).png")
    let err = loadImage("chat-error-token-\(suffix).png")
    let img = renderCanvas(width: 960, height: 640) { ctx, bounds in
        drawBackdrop(ctx, bounds, p)
        drawShadowedCard(ctx, image: ans, in: CGRect(x: 36, y: 32, width: 424, height: 576), radius: 12, shadowBlur: 24)
        drawShadowedCard(ctx, image: err, in: CGRect(x: 496, y: 80, width: 428, height: 478), radius: 12, shadowBlur: 24)
    }
    writePNG(img, to: outDir.appendingPathComponent("showcase-chat-\(suffix).png"))
}

func buildSettingsShowcase(suffix: String, palette p: Palette) {
    let ai = loadImage("settings-ai-\(suffix).png")
    let trig = loadImage("settings-triggers-\(suffix).png")
    let img = renderCanvas(width: 960, height: 560) { ctx, bounds in
        drawBackdrop(ctx, bounds, p)
        let leftRect = CGRect(x: 32, y: 30, width: 436, height: 500)
        let rightRect = CGRect(x: 492, y: 30, width: 436, height: 500)
        for (rect, title, shot) in [(leftRect, "CursorAI — AI", ai), (rightRect, "CursorAI — Triggers", trig)] {
            drawMacWindow(ctx, rect: rect, title: title, p)
            let contentRect = CGRect(x: rect.minX + 1, y: rect.minY + 29, width: rect.width - 2, height: rect.height - 30)
            ctx.saveGState()
            NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10).addClip()
            shot.draw(in: contentRect)
            ctx.restoreGState()
        }
    }
    writePNG(img, to: outDir.appendingPathComponent("showcase-settings-\(suffix).png"))
}

for (suffix, palette) in [("light", Palette.light), ("dark", Palette.dark)] {
    buildTextDemo(suffix: suffix, palette: palette)
    buildRegionDemo(suffix: suffix, palette: palette)
    buildChatShowcase(suffix: suffix, palette: palette)
    buildSettingsShowcase(suffix: suffix, palette: palette)
}
print("Generated README assets in \(outDir.path)")
