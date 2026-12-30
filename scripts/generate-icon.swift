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

    // Drawn on a 1024 grid with the origin at the top left
    ctx.scaleBy(x: s / 1024, y: s / 1024)
    ctx.translateBy(x: 0, y: 1024)
    ctx.scaleBy(x: 1, y: -1)

    func fill(_ rect: CGRect, radius: CGFloat, _ color: NSColor) {
        color.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }
    func color(_ hex: Int) -> NSColor {
        NSColor(
            srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: 1
        )
    }
    func cursor(x: CGFloat, y: CGFloat, scale: CGFloat, outline: CGFloat) {
        let points: [(CGFloat, CGFloat)] = [(0, 0), (0, 17), (4, 13.2), (6.6, 19.2), (9.2, 18.1), (6.7, 12.2), (12, 12.2)]
        let path = NSBezierPath()
        for (index, point) in points.enumerated() {
            let position = NSPoint(x: x + point.0 * scale, y: y + point.1 * scale)
            index == 0 ? path.move(to: position) : path.line(to: position)
        }
        path.close()
        path.lineJoinStyle = .round
        path.lineWidth = outline * scale
        NSColor.white.setStroke()
        path.stroke()
        color(0x111111).setFill()
        path.fill()
    }

    // Light plate with a hairline so it holds its edge on white
    fill(CGRect(x: 100, y: 100, width: 824, height: 824), radius: 185, color(0xf7f8fa))
    let edge = NSBezierPath(roundedRect: CGRect(x: 104, y: 104, width: 816, height: 816), xRadius: 181, yRadius: 181)
    edge.lineWidth = 8
    NSColor(white: 0, alpha: 0.12).setStroke()
    edge.stroke()

    if size <= 16 {
        // Text lines turn to mush at 16 px: keep only the highlight and the cursor
        fill(CGRect(x: 190, y: 270, width: 470, height: 230), radius: 30, color(0x0a6cff))
        cursor(x: 470, y: 370, scale: 24, outline: 3.4)
    } else {
        for line in [
            CGRect(x: 222, y: 262, width: 580, height: 54),
            CGRect(x: 222, y: 606, width: 250, height: 54),
            CGRect(x: 222, y: 736, width: 190, height: 54)
        ] {
            fill(line, radius: 27, color(0xc3c8cf))
        }
        fill(CGRect(x: 190, y: 388, width: 410, height: 146), radius: 16, color(0x0a6cff))
        fill(CGRect(x: 222, y: 434, width: 330, height: 54), radius: 27, .white)
        cursor(x: 560, y: 452, scale: 19.5, outline: 2.6)
    }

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
