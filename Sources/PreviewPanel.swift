import Cocoa
import SwiftUI

class PreviewPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    let previewState = PreviewState()
    private var lastIconFrame: NSRect = .zero

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        level = .floating
        becomesKeyOnlyIfNeeded = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        animationBehavior = .utilityWindow
        acceptsMouseMovedEvents = true

        let vfx = NSVisualEffectView(frame: .zero)
        vfx.material = .hudWindow
        vfx.blendingMode = .behindWindow
        vfx.state = .active
        vfx.wantsLayer = true
        vfx.layer?.cornerRadius = 12
        vfx.layer?.masksToBounds = true
        contentView = vfx

        let hosting = NSHostingView(rootView: PreviewView(state: previewState))
        hosting.translatesAutoresizingMaskIntoConstraints = false
        vfx.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.topAnchor.constraint(equalTo: vfx.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: vfx.bottomAnchor),
            hosting.leadingAnchor.constraint(equalTo: vfx.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: vfx.trailingAnchor),
        ])
    }

    // MARK: - Handle clicks at AppKit level (SwiftUI buttons don't work in nonactivating panels)

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseUp {
            let windows = previewState.windows
            if !windows.isEmpty, let idx = cardIndex(at: event.locationInWindow, count: windows.count) {
                let pt = event.locationInWindow
                let cardStartX: CGFloat = 10 + CGFloat(idx) * 250
                let cardLocalX = pt.x - cardStartX
                let cardAreaTop = frame.height - 36
                let cardLocalY = pt.y - 10 // from bottom padding

                // Close button: top-right 35x35 of the card
                if cardLocalX > 205 && cardLocalY > (cardAreaTop - 10 - 35) {
                    previewState.onClose?(windows[idx])
                } else {
                    previewState.onRaise?(windows[idx])
                }
                return
            }
        }
        super.sendEvent(event)
    }

    private func cardIndex(at point: NSPoint, count: Int) -> Int? {
        let headerHeight: CGFloat = 36
        let bottomPad: CGFloat = 10
        let leftPad: CGFloat = 10
        let cardWidth: CGFloat = 240
        let spacing: CGFloat = 10

        guard point.y >= bottomPad && point.y < (frame.height - headerHeight) else { return nil }
        guard point.x >= leftPad else { return nil }

        let x = point.x - leftPad
        let idx = Int(x / (cardWidth + spacing))
        let cardLocalX = x - CGFloat(idx) * (cardWidth + spacing)

        // Must be within the card, not in the spacing
        guard idx >= 0 && idx < count && cardLocalX <= cardWidth else { return nil }
        return idx
    }

    // MARK: - Show / hide

    func showPreview(appName: String, windows: [WindowInfo], iconFrame: NSRect) {
        previewState.appName = appName
        previewState.windows = windows
        lastIconFrame = iconFrame

        layoutIfNeeded()
        if let hosting = contentView?.subviews.first as? NSHostingView<PreviewView> {
            let fit = hosting.fittingSize
            let w = max(fit.width, 220)
            let h = max(fit.height, 80)

            let x = iconFrame.midX - w / 2
            let y = iconFrame.maxY + 8

            var rect = NSRect(x: x, y: y, width: w, height: h)
            if let screen = NSScreen.main {
                let sf = screen.visibleFrame
                if rect.maxX > sf.maxX { rect.origin.x = sf.maxX - w }
                if rect.minX < sf.minX { rect.origin.x = sf.minX }
            }

            setFrame(rect, display: true)
        }

        if !isVisible {
            alphaValue = 0
            orderFront(nil)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.15
                animator().alphaValue = 1
            }
        }
    }

    func hidePreview() {
        orderOut(nil)
    }
}
