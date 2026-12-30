import AppKit

/// Hands over the newest value once per screen refresh. A mouse can report far more often than the screen
/// refreshes, and every extra update makes macOS composite the whole screen again, so the drag falls behind.
@MainActor
final class FrameThrottle<Value> {
    private let apply: (Value) -> Void
    private var pending: Value?
    private var link: CADisplayLink?

    init(apply: @escaping (Value) -> Void) {
        self.apply = apply
    }

    func submit(_ value: Value, on screen: @autoclosure () -> NSScreen) {
        pending = value
        guard link == nil else { return }
        let target = FrameTarget { [weak self] in self?.flush() }
        // The link keeps its target alive until it is invalidated
        let link = screen().displayLink(target: target, selector: #selector(FrameTarget.tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// Drops a value that was not handed over yet.
    func stop() {
        link?.invalidate()
        link = nil
        pending = nil
    }

    private func flush() {
        guard let value = pending else { return }
        pending = nil
        apply(value)
    }
}

@MainActor
private final class FrameTarget: NSObject {
    private let onTick: () -> Void

    init(onTick: @escaping () -> Void) {
        self.onTick = onTick
    }

    @objc func tick() { onTick() }
}
