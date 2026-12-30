#!/usr/bin/env swift
import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate-icon.swift <output-resources-dir>\n", stderr)
    exit(1)
}

let outputDir = URL(fileURLWithPath: CommandLine.arguments[1])
let iconsetDir = outputDir.appendingPathComponent("AppIcon.iconset")
try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

func renderIcon(size: Int) -> Data {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    // Background macOS squircle with deep indigo -> electric cyan gradient
    let inset = s * 0.08
    let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = s * 0.22
    let bgPath = CGPath(roundedRect: cardRect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    let colors = [
        NSColor(calibratedRed: 0.11, green: 0.12, blue: 0.22, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.23, green: 0.25, blue: 0.62, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.17, green: 0.56, blue: 0.88, alpha: 1.0).cgColor
    ] as CFArray
    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 0.55, 1.0])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: s), end: CGPoint(x: s, y: 0), options: [])

    // Soft top-right radial glow
    let glowColors = [
        NSColor(calibratedRed: 0.58, green: 0.82, blue: 1.0, alpha: 0.45).cgColor,
        NSColor(calibratedRed: 0.58, green: 0.82, blue: 1.0, alpha: 0.0).cgColor
    ] as CFArray
    let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: glowColors, locations: [0, 1])!
    ctx.drawRadialGradient(
        glow,
        startCenter: CGPoint(x: s * 0.74, y: s * 0.74),
        startRadius: 0,
        endCenter: CGPoint(x: s * 0.74, y: s * 0.74),
        endRadius: s * 0.42,
        options: []
    )
    ctx.restoreGState()

    // Inner subtle border
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.24).cgColor)
    ctx.setLineWidth(max(1.0, s * 0.015))
    ctx.strokePath()
    ctx.restoreGState()

    // Crisp white cursor pointer
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.02), blur: s * 0.06, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    let cursor = CGMutablePath()
    cursor.move(to: CGPoint(x: s * 0.27, y: s * 0.77))
    cursor.addLine(to: CGPoint(x: s * 0.27, y: s * 0.27))
    cursor.addLine(to: CGPoint(x: s * 0.42, y: s * 0.41))
    cursor.addLine(to: CGPoint(x: s * 0.51, y: s * 0.22))
    cursor.addLine(to: CGPoint(x: s * 0.59, y: s * 0.26))
    cursor.addLine(to: CGPoint(x: s * 0.50, y: s * 0.45))
    cursor.addLine(to: CGPoint(x: s * 0.68, y: s * 0.47))
    cursor.closeSubpath()
    ctx.addPath(cursor)
    ctx.setFillColor(NSColor.white.cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // 4-point glowing AI sparkle
    ctx.saveGState()
    let cx = s * 0.71
    let cy = s * 0.71
    let rOut = s * 0.145
    let rIn = s * 0.042
    let spark = CGMutablePath()
    spark.move(to: CGPoint(x: cx, y: cy + rOut))
    spark.addLine(to: CGPoint(x: cx + rIn, y: cy + rIn))
    spark.addLine(to: CGPoint(x: cx + rOut, y: cy))
    spark.addLine(to: CGPoint(x: cx + rIn, y: cy - rIn))
    spark.addLine(to: CGPoint(x: cx, y: cy - rOut))
    spark.addLine(to: CGPoint(x: cx - rIn, y: cy - rIn))
    spark.addLine(to: CGPoint(x: cx - rOut, y: cy))
    spark.addLine(to: CGPoint(x: cx - rIn, y: cy + rIn))
    spark.closeSubpath()
    ctx.addPath(spark)
    ctx.setFillColor(NSColor(calibratedRed: 0.90, green: 0.97, blue: 1.0, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in specs {
    let data = renderIcon(size: px)
    try data.write(to: iconsetDir.appendingPathComponent(filename))
}
print("Generated iconset at \(iconsetDir.path)")
