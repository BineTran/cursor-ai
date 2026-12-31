import AppKit
import SwiftUI

// MARK: - Visual Effect Blur Helper

struct VisualEffectBlur: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode
    let state: NSVisualEffectView.State
    let cornerRadius: CGFloat

    init(
        material: NSVisualEffectView.Material = .popover,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow,
        state: NSVisualEffectView.State = .active,
        cornerRadius: CGFloat = 0
    ) {
        self.material = material
        self.blendingMode = blendingMode
        self.state = state
        self.cornerRadius = cornerRadius
    }

    /// Behind-window blur ignores layer clipping; only `maskImage` rounds it and the window shadow.
    private var maskImage: NSImage? {
        guard cornerRadius > 0 else { return nil }
        let radius = cornerRadius
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        view.maskImage = maskImage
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
        hasShadow = true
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

    /// Shows the panel in `frame` with a short fade.
    func present(in frame: NSRect) {
        setFrame(frame, display: true)
        guard !Theme.reduceMotion else {
            orderFrontRegardless()
            invalidateShadow()
            return
        }
        alphaValue = 0
        orderFrontRegardless()
        invalidateShadow()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
        }
    }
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

    /// ⌘W: a borderless panel has no close button, so AppKit would only beep.
    override func performClose(_ sender: Any?) {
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
        canvasView.show(localRect, frozen: frozen)
    }

    func enableInteractiveLeftDrag() {
        ignoresMouseEvents = false
        canvasView.interactiveMode = true
        canvasView.show(.zero, frozen: false)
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
            self.canvasView.show(localRect, frozen: true)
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

/// Draws with layers: a drag only moves them, so nothing on the full-screen canvas is painted again.
private final class SelectionCanvasView: NSView {
    var interactiveMode: Bool = false
    var onFinished: ((NSRect) -> Void)?
    var onCancelled: (() -> Void)?

    private var dragStart: NSPoint?

    /// Below, above, left and right of the selection.
    private let scrims = (0..<4).map { _ in CALayer() }
    private let outerBorder = CALayer()
    private let innerBorder = CALayer()
    private let badge = CapsuleLabelLayer(
        font: .monospacedDigitSystemFont(ofSize: 11, weight: .semibold), cornerRadius: 6, alpha: 0.88
    )
    private let hint = CapsuleLabelLayer(font: .systemFont(ofSize: 13, weight: .medium), cornerRadius: 8, alpha: 0.86)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        // White 1pt border plus a dark line outside it, visible on any background
        outerBorder.borderWidth = 1
        outerBorder.borderColor = NSColor.black.withAlphaComponent(0.45).cgColor
        innerBorder.borderWidth = 1
        innerBorder.borderColor = NSColor.white.cgColor
        hint.setText("Drag to select a region. Press Esc to cancel.", padding: NSSize(width: 14, height: 7), scale: 2)
        for item in scrims + [outerBorder, innerBorder, badge, hint] {
            layer?.addSublayer(item)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(_ rect: NSRect, frozen: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let hasSelection = rect.width > 2 && rect.height > 2
        let hole = hasSelection ? rect.intersection(bounds) : .zero
        scrims[0].frame = hasSelection
            ? NSRect(x: 0, y: 0, width: bounds.width, height: hole.minY)
            : bounds
        scrims[1].frame = NSRect(x: 0, y: hole.maxY, width: bounds.width, height: bounds.height - hole.maxY)
        scrims[2].frame = NSRect(x: 0, y: hole.minY, width: hole.minX, height: hole.height)
        scrims[3].frame = NSRect(x: hole.maxX, y: hole.minY, width: bounds.width - hole.maxX, height: hole.height)
        let scrimColor = NSColor.black.withAlphaComponent(frozen ? 0.38 : 0.30).cgColor
        for (index, scrim) in scrims.enumerated() {
            scrim.backgroundColor = scrimColor
            scrim.isHidden = !hasSelection && index > 0
        }

        outerBorder.isHidden = !hasSelection
        innerBorder.isHidden = !hasSelection
        badge.isHidden = !hasSelection
        hint.isHidden = hasSelection || !interactiveMode

        let scale = window?.backingScaleFactor ?? 2
        guard hasSelection else {
            hint.setScale(scale)
            hint.frame.origin = NSPoint(x: (bounds.width - hint.frame.width) / 2, y: bounds.height - 90)
            return
        }

        outerBorder.frame = rect.insetBy(dx: -2, dy: -2)
        innerBorder.frame = rect.insetBy(dx: -1, dy: -1)

        // Live dimensions badge
        badge.setText(
            "\(Int(rect.width.rounded())) × \(Int(rect.height.rounded()))",
            padding: NSSize(width: 8, height: 4), scale: scale
        )
        let size = badge.frame.size
        var y = rect.maxY + 8
        if y + size.height > bounds.maxY - 8 {
            y = rect.maxY - size.height - 8
        }
        badge.frame.origin = NSPoint(x: min(max(rect.minX, 8), bounds.maxX - size.width - 8), y: y)
    }

    override func mouseDown(with event: NSEvent) {
        guard interactiveMode else { return }
        dragStart = convert(event.locationInWindow, from: nil)
        show(.zero, frozen: false)
    }

    override func mouseDragged(with event: NSEvent) {
        guard interactiveMode, let start = dragStart else { return }
        let cur = convert(event.locationInWindow, from: nil)
        show(NSRect(
            x: min(start.x, cur.x),
            y: min(start.y, cur.y),
            width: abs(cur.x - start.x),
            height: abs(cur.y - start.y)
        ), frozen: false)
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
        show(rect, frozen: false)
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
}

/// White text on a dark rounded bar.
private final class CapsuleLabelLayer: CALayer {
    private let label = CATextLayer()
    private let font: NSFont
    private var text = ""

    init(font: NSFont, cornerRadius: CGFloat, alpha: CGFloat) {
        self.font = font
        super.init()
        self.cornerRadius = cornerRadius
        backgroundColor = NSColor(calibratedWhite: 0.08, alpha: alpha).cgColor
        borderWidth = 1
        borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        addSublayer(label)
    }

    /// Core Animation copies layers through this.
    override init(layer: Any) {
        font = (layer as? CapsuleLabelLayer)?.font ?? .systemFont(ofSize: 11)
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setScale(_ scale: CGFloat) {
        label.contentsScale = scale
    }

    func setText(_ text: String, padding: NSSize, scale: CGFloat) {
        setScale(scale)
        guard text != self.text else { return }
        self.text = text
        let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white])
        let size = string.size()
        label.string = string
        label.frame = NSRect(x: padding.width, y: padding.height, width: ceil(size.width), height: ceil(size.height))
        frame.size = NSSize(width: size.width + padding.width * 2, height: size.height + padding.height * 2)
    }
}
