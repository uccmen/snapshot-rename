import AppKit

@MainActor
final class RegionPicker {
    private var panels: [NSPanel] = []
    private var completion: ((RecordingArea?) -> Void)?

    func select() async -> RecordingArea? {
        await withCheckedContinuation { continuation in
            completion = { continuation.resume(returning: $0) }
            let screens = NSScreen.screens
            for screen in screens {
                let panel = RegionPanel(
                    contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                    backing: .buffered, defer: false, screen: screen
                )
                panel.setFrame(screen.frame, display: false)
                panel.isOpaque = false
                panel.backgroundColor = .clear
                panel.hasShadow = false
                panel.level = .screenSaver
                panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
                panel.contentView = RegionView { [weak self] rect in
                    self?.finish(rect.flatMap { RecordingArea(screen: screen, crop: $0) })
                }
                panels.append(panel)
                panel.orderFrontRegardless()
            }
            let pointer = NSEvent.mouseLocation
            if let panel = panels.first(where: { $0.frame.contains(pointer) }) ?? panels.first {
                panel.makeKey()
                panel.makeFirstResponder(panel.contentView)
            } else {
                finish(nil)
            }
        }
    }

    func cancel() {
        finish(nil)
    }

    private func finish(_ area: RecordingArea?) {
        panels.forEach { $0.orderOut(nil) }
        panels.removeAll()
        let resolve = completion
        completion = nil
        resolve?(area)
    }
}

private final class RegionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class RegionView: NSView {
    private let complete: (CGRect?) -> Void
    private var origin: CGPoint?
    private var selection = CGRect.zero

    init(complete: @escaping (CGRect?) -> Void) {
        self.complete = complete
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            complete(nil)
        } else {
            super.keyDown(with: event)
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        origin = point(for: event)
        selection = .zero
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin else { return }
        let end = point(for: event)
        selection = CGRect(x: min(origin.x, end.x), y: min(origin.y, end.y),
                           width: abs(origin.x - end.x), height: abs(origin.y - end.y)).integral
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        origin = nil
        if selection.width >= 12, selection.height >= 12 {
            complete(selection.intersection(bounds))
        } else {
            selection = .zero
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.34).setFill()
        let shade = NSBezierPath(rect: bounds)
        if !selection.isEmpty {
            shade.appendRect(selection)
        }
        shade.windingRule = .evenOdd
        shade.fill()

        if !selection.isEmpty {
            NSColor.white.setStroke()
            NSBezierPath(rect: selection).stroke()
        } else if origin == nil {
            let text = NSAttributedString(string: "Drag to record an area  ·  Esc to cancel", attributes: [
                .font: NSFont.systemFont(ofSize: 15, weight: .medium),
                .foregroundColor: NSColor.white
            ])
            let size = text.size()
            let label = CGRect(x: bounds.midX - size.width / 2, y: bounds.minY + 72,
                               width: size.width, height: size.height)
            NSColor.black.withAlphaComponent(0.74).setFill()
            NSBezierPath(roundedRect: label.insetBy(dx: -15, dy: -9), xRadius: 8, yRadius: 8).fill()
            text.draw(in: label)
        }
    }

    private func point(for event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(x: min(max(0, point.x), bounds.width), y: min(max(0, point.y), bounds.height))
    }
}
