import AppKit
import SwiftUI

// MARK: - Visual Effect Blur Helper

struct VisualEffectBlur: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode
    let state: NSVisualEffectView.State

    init(
        material: NSVisualEffectView.Material = .hudWindow,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow,
        state: NSVisualEffectView.State = .active
    ) {
        self.material = material
        self.blendingMode = blendingMode
        self.state = state
    }

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

// MARK: - Non-Activating Floating Pill Panel

final class FloatingPillPanel: NSPanel {
    init<Content: View>(rootView: Content) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 44),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        ignoresMouseEvents = false
        becomesKeyOnlyIfNeeded = true

        let hosting = NSHostingView(rootView: rootView)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        contentView = hosting
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - Floating Mini Chat Panel (Activatable for Typing, Draggable, Resizable)

final class ChatFloatingPanel: NSPanel {
    var onEscape: (() -> Void)?

    init<Content: View>(rootView: Content) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 430, height: 500),
            styleMask: [.borderless, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        minSize = NSSize(width: 360, height: 340)
        maxSize = NSSize(width: 820, height: 920)

        let hosting = NSHostingView(rootView: rootView)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        contentView = hosting
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

// MARK: - Full-Screen Region Selection Overlay Window

final class SelectionOverlayWindow: NSWindow {
    private let canvasView = SelectionCanvasView()

    /// Interactive left-drag mode (used when triggered via hotkey ⌥⇧S)
    var onInteractiveFinished: ((NSRect) -> Void)?
    var onInteractiveCancelled: (() -> Void)?

    init(screen: NSScreen) {
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true
        animationBehavior = .none

        canvasView.frame = NSRect(origin: .zero, size: screen.frame.size)
        canvasView.autoresizingMask = [.width, .height]
        contentView = canvasView
    }

    override var canBecomeKey: Bool { !ignoresMouseEvents }

    func updateSelection(globalRect: NSRect, frozen: Bool = false) {
        let localRect = NSRect(
            x: globalRect.origin.x - frame.origin.x,
            y: globalRect.origin.y - frame.origin.y,
            width: globalRect.width,
            height: globalRect.height
        )
        canvasView.selectionRect = localRect
        canvasView.isFrozen = frozen
        canvasView.needsDisplay = true
    }

    func enableInteractiveLeftDrag() {
        ignoresMouseEvents = false
        canvasView.interactiveMode = true
        canvasView.selectionRect = .zero
        canvasView.isFrozen = false
        canvasView.onFinished = { [weak self] localRect in
            guard let self else { return }
            let globalRect = NSRect(
                x: localRect.origin.x + self.frame.origin.x,
                y: localRect.origin.y + self.frame.origin.y,
                width: localRect.width,
                height: localRect.height
            )
            self.ignoresMouseEvents = true
            self.canvasView.interactiveMode = false
            self.canvasView.isFrozen = true
            self.canvasView.needsDisplay = true
            self.onInteractiveFinished?(globalRect)
        }
        canvasView.onCancelled = { [weak self] in
            self?.ignoresMouseEvents = true
            self?.canvasView.interactiveMode = false
            self?.onInteractiveCancelled?()
        }
        makeKeyAndOrderFront(nil)
        NSCursor.crosshair.push()
    }

    func resetInteractiveCursorIfNeeded() {
        if canvasView.interactiveMode {
            canvasView.interactiveMode = false
            NSCursor.pop()
        }
        ignoresMouseEvents = true
    }
}

private final class SelectionCanvasView: NSView {
    var selectionRect: NSRect = .zero
    var isFrozen: Bool = false
    var interactiveMode: Bool = false
    var onFinished: ((NSRect) -> Void)?
    var onCancelled: (() -> Void)?

    private var dragStart: NSPoint?

    override func mouseDown(with event: NSEvent) {
        guard interactiveMode else { return }
        dragStart = convert(event.locationInWindow, from: nil)
        selectionRect = .zero
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard interactiveMode, let start = dragStart else { return }
        let cur = convert(event.locationInWindow, from: nil)
        selectionRect = NSRect(
            x: min(start.x, cur.x),
            y: min(start.y, cur.y),
            width: abs(cur.x - start.x),
            height: abs(cur.y - start.y)
        )
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard interactiveMode, let start = dragStart else { return }
        let cur = convert(event.locationInWindow, from: nil)
        dragStart = nil
        NSCursor.pop()
        let rect = NSRect(
            x: min(start.x, cur.x),
            y: min(start.y, cur.y),
            width: abs(cur.x - start.x),
            height: abs(cur.y - start.y)
        )
        selectionRect = rect
        needsDisplay = true
        if rect.width >= 16 && rect.height >= 16 {
            onFinished?(rect)
        } else {
            onCancelled?()
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 && interactiveMode {
            NSCursor.pop()
            onCancelled?()
        }
    }

    override var acceptsFirstResponder: Bool { interactiveMode }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)

        // Dimmed scrim with clear cutout over selectionRect
        ctx.saveGState()
        let scrimPath = CGMutablePath()
        scrimPath.addRect(bounds)
        if selectionRect.width > 1 && selectionRect.height > 1 {
            scrimPath.addRoundedRect(in: selectionRect, cornerWidth: 6, cornerHeight: 6)
        }
        ctx.addPath(scrimPath)
        ctx.setFillColor(NSColor(calibratedRed: 0.03, green: 0.04, blue: 0.08, alpha: isFrozen ? 0.36 : 0.28).cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()

        guard selectionRect.width > 2 && selectionRect.height > 2 else {
            if interactiveMode {
                drawHintBanner(in: ctx)
            }
            return
        }

        // Crisp glowing selection border
        ctx.saveGState()
        let borderPath = CGPath(roundedRect: selectionRect, cornerWidth: 6, cornerHeight: 6, transform: nil)
        ctx.setShadow(offset: .zero, blur: 10, color: NSColor(calibratedRed: 0.38, green: 0.48, blue: 1.0, alpha: 0.65).cgColor)
        ctx.addPath(borderPath)
        ctx.setStrokeColor(NSColor(calibratedRed: 0.56, green: 0.68, blue: 1.0, alpha: 0.96).cgColor)
        ctx.setLineWidth(1.8)
        ctx.strokePath()
        ctx.restoreGState()

        // Subtle inner white hairline
        ctx.saveGState()
        let innerRect = selectionRect.insetBy(dx: 1, dy: 1)
        if innerRect.width > 2 && innerRect.height > 2 {
            let innerPath = CGPath(roundedRect: innerRect, cornerWidth: 5, cornerHeight: 5, transform: nil)
            ctx.addPath(innerPath)
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.35).cgColor)
            ctx.setLineWidth(0.75)
            ctx.strokePath()
        }
        ctx.restoreGState()

        // Corner accent dots
        let dotSize: CGFloat = 6
        let corners = [
            NSPoint(x: selectionRect.minX, y: selectionRect.minY),
            NSPoint(x: selectionRect.maxX, y: selectionRect.minY),
            NSPoint(x: selectionRect.minX, y: selectionRect.maxY),
            NSPoint(x: selectionRect.maxX, y: selectionRect.maxY)
        ]
        ctx.saveGState()
        ctx.setFillColor(NSColor.white.cgColor)
        for pt in corners {
            let dotRect = CGRect(x: pt.x - dotSize / 2, y: pt.y - dotSize / 2, width: dotSize, height: dotSize)
            ctx.fillEllipse(in: dotRect)
        }
        ctx.restoreGState()

        // Live dimensions badge
        let label = "\(Int(selectionRect.width.rounded())) × \(Int(selectionRect.height.rounded()))"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let textSize = (label as NSString).size(withAttributes: attrs)
        let padX: CGFloat = 8
        let padY: CGFloat = 4
        let badgeW = textSize.width + padX * 2
        let badgeH = textSize.height + padY * 2

        var badgeX = selectionRect.minX
        var badgeY = selectionRect.maxY + 8
        if badgeY + badgeH > bounds.maxY - 8 {
            badgeY = selectionRect.maxY - badgeH - 8
        }
        badgeX = min(max(badgeX, 8), bounds.maxX - badgeW - 8)

        let badgeRect = CGRect(x: badgeX, y: badgeY, width: badgeW, height: badgeH)
        ctx.saveGState()
        let badgePath = CGPath(roundedRect: badgeRect, cornerWidth: 6, cornerHeight: 6, transform: nil)
        ctx.addPath(badgePath)
        ctx.setFillColor(NSColor(calibratedWhite: 0.08, alpha: 0.88).cgColor)
        ctx.fillPath()
        ctx.addPath(badgePath)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.18).cgColor)
        ctx.setLineWidth(1)
        ctx.strokePath()
        ctx.restoreGState()

        (label as NSString).draw(
            at: NSPoint(x: badgeRect.origin.x + padX, y: badgeRect.origin.y + padY),
            withAttributes: attrs
        )
    }

    private func drawHintBanner(in ctx: CGContext) {
        let label = "Kéo để chọn vùng chụp màn hình · Nhấn Esc để hủy"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let textSize = (label as NSString).size(withAttributes: attrs)
        let pillW = textSize.width + 28
        let pillH = textSize.height + 14
        let rect = CGRect(
            x: (bounds.width - pillW) / 2,
            y: bounds.height - 90,
            width: pillW,
            height: pillH
        )
        let path = CGPath(roundedRect: rect, cornerWidth: pillH / 2, cornerHeight: pillH / 2, transform: nil)
        ctx.addPath(path)
        ctx.setFillColor(NSColor(calibratedWhite: 0.08, alpha: 0.86).cgColor)
        ctx.fillPath()
        ctx.addPath(path)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.18).cgColor)
        ctx.setLineWidth(1)
        ctx.strokePath()

        (label as NSString).draw(
            at: NSPoint(x: rect.origin.x + 14, y: rect.origin.y + 7),
            withAttributes: attrs
        )
    }
}
