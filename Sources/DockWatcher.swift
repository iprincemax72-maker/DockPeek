import Cocoa
import ApplicationServices

class DockWatcher {

    struct DockIconInfo {
        let appName: String
        let frame: NSRect
    }

    var onHoverChanged: ((DockIconInfo?) -> Void)?

    private var dockPID: pid_t = 0
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var lastQueryTime: CFTimeInterval = 0
    private var currentIcon: String?

    // Cached Dock icon positions (refreshed periodically)
    private var cachedIcons: [(name: String, axFrame: CGRect)] = []
    private var cacheTime: CFTimeInterval = 0
    private var nilCount: Int = 0  // debounce: require multiple nil readings before switching off

    init() {
        if let dock = NSRunningApplication.runningApplications(
            withBundleIdentifier: "com.apple.dock"
        ).first {
            dockPID = dock.processIdentifier
        }
    }

    var logFn: ((String) -> Void)?
    private var moveCount = 0

    func start() {
        logFn?("DockWatcher starting. Dock PID: \(dockPID)")
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
            guard let self = self else { return }
            self.moveCount += 1
            if self.moveCount == 1 { self.logFn?("First global mouse move detected") }
            self.checkHover()
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
            self?.checkHover()
            return event
        }
        logFn?("Monitors installed")
    }

    func stop() {
        if let m = globalMonitor { NSEvent.removeMonitor(m) }
        if let m = localMonitor  { NSEvent.removeMonitor(m) }
        globalMonitor = nil
        localMonitor = nil
    }

    // MARK: - Hover detection

    private func checkHover() {
        let now = CACurrentMediaTime()
        guard now - lastQueryTime >= 0.05 else { return }
        lastQueryTime = now

        let mouse = NSEvent.mouseLocation

        if let info = dockIconAtPosition(mouse) {
            nilCount = 0
            if info.appName != currentIcon {
                currentIcon = info.appName
                onHoverChanged?(info)
            }
        } else {
            if currentIcon != nil {
                nilCount += 1
                // Require 2 consecutive nil readings (~160ms) before triggering nil
                if nilCount >= 2 {
                    currentIcon = nil
                    onHoverChanged?(nil)
                }
            }
        }
    }

    // MARK: - Iterate Dock AX children to find icon under mouse

    private func dockIconAtPosition(_ point: NSPoint) -> DockIconInfo? {
        guard let screen = NSScreen.main else { return nil }
        let h = screen.frame.height

        // Only check if mouse is near the Dock (bottom 90px of screen)
        guard point.y < 90 else { return nil }

        // Mouse in AX coordinates (top-left origin)
        let axMouse = CGPoint(x: point.x, y: h - point.y)

        // Refresh cache every 1 second (faster to track magnification changes)
        let now = CACurrentMediaTime()
        if now - cacheTime > 1.0 {
            refreshDockIconCache()
            cacheTime = now
        }

        // Find which icon the mouse is over (shrink horizontally to avoid triggering on empty Dock space)
        for icon in cachedIcons {
            let shrunk = icon.axFrame.insetBy(dx: icon.axFrame.width * 0.15, dy: 0)
            if shrunk.contains(axMouse) {
                let nsFrame = NSRect(
                    x: icon.axFrame.origin.x,
                    y: h - icon.axFrame.origin.y - icon.axFrame.height,
                    width: icon.axFrame.width,
                    height: icon.axFrame.height
                )
                return DockIconInfo(appName: icon.name, frame: nsFrame)
            }
        }

        return nil
    }

    private func refreshDockIconCache() {
        cachedIcons = []

        logFn?("Refreshing dock icon cache for PID \(dockPID)")
        let dockApp = AXUIElementCreateApplication(dockPID)
        var childrenVal: AnyObject?
        AXUIElementCopyAttributeValue(dockApp, kAXChildrenAttribute as CFString, &childrenVal)
        guard let children = childrenVal as? [AXUIElement] else { return }

        for child in children {
            var itemsVal: AnyObject?
            AXUIElementCopyAttributeValue(child, kAXChildrenAttribute as CFString, &itemsVal)
            guard let items = itemsVal as? [AXUIElement] else { continue }

            for item in items {
                var titleVal: AnyObject?
                AXUIElementCopyAttributeValue(item, kAXTitleAttribute as CFString, &titleVal)
                guard let name = titleVal as? String, !name.isEmpty else { continue }

                var posVal: AnyObject?
                AXUIElementCopyAttributeValue(item, kAXPositionAttribute as CFString, &posVal)
                var sizeVal: AnyObject?
                AXUIElementCopyAttributeValue(item, kAXSizeAttribute as CFString, &sizeVal)

                var pos = CGPoint.zero
                var size = CGSize.zero
                if let pv = posVal, CFGetTypeID(pv) == AXValueGetTypeID() {
                    AXValueGetValue(pv as! AXValue, .cgPoint, &pos)
                }
                if let sv = sizeVal, CFGetTypeID(sv) == AXValueGetTypeID() {
                    AXValueGetValue(sv as! AXValue, .cgSize, &size)
                }

                guard size.width > 0 && size.height > 0 else { continue }
                cachedIcons.append((name: name, axFrame: CGRect(origin: pos, size: size)))
            }
        }
        logFn?("Cached \(cachedIcons.count) dock icons: \(cachedIcons.map { $0.name }.joined(separator: ", "))")
    }
}
