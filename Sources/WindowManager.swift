import Cocoa
import ScreenCaptureKit

class WindowManager {

    // MARK: - Get windows (captures AX references at query time)

    func getWindows(for appName: String) async -> [WindowInfo] {
        let normalized = appName.lowercased().replacingOccurrences(of: " ", with: "")
        let regularApps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }

        // Find ALL matching processes (not just the first)
        let matchingApps = regularApps.filter {
            if $0.localizedName == appName { return true }
            let name = ($0.localizedName ?? "").lowercased().replacingOccurrences(of: " ", with: "")
            if name == normalized { return true }
            let bid = ($0.bundleIdentifier ?? "").lowercased()
            let lastPart = bid.components(separatedBy: ".").last ?? ""
            return lastPart == normalized
        }
        guard !matchingApps.isEmpty else { return [] }

        let matchingPIDs = Set(matchingApps.map { $0.processIdentifier })

        // 1. Get AX windows from ALL matching processes
        struct AXEntry {
            let element: AXUIElement
            let pos: CGPoint
            let size: CGSize
            let pid: pid_t
            var used: Bool = false
        }

        var axEntries: [AXEntry] = []
        for app in matchingApps {
            let appEl = AXUIElementCreateApplication(app.processIdentifier)
            var axWinsVal: AnyObject?
            AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute as CFString, &axWinsVal)
            let axWindows = axWinsVal as? [AXUIElement] ?? []

            for axWin in axWindows {
                var posVal: AnyObject?
                AXUIElementCopyAttributeValue(axWin, kAXPositionAttribute as CFString, &posVal)
                var sizeVal: AnyObject?
                AXUIElementCopyAttributeValue(axWin, kAXSizeAttribute as CFString, &sizeVal)

                var pos = CGPoint.zero
                var size = CGSize.zero
                if let pv = posVal, CFGetTypeID(pv) == AXValueGetTypeID() {
                    AXValueGetValue(pv as! AXValue, .cgPoint, &pos)
                }
                if let sv = sizeVal, CFGetTypeID(sv) == AXValueGetTypeID() {
                    AXValueGetValue(sv as! AXValue, .cgSize, &size)
                }
                axEntries.append(AXEntry(element: axWin, pos: pos, size: size, pid: app.processIdentifier))
            }
        }

        // 2. Get CG window list
        guard let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else { return [] }

        // 3. ScreenCaptureKit content (for thumbnails)
        let scContent = try? await SCShareableContent.excludingDesktopWindows(
            false, onScreenWindowsOnly: true
        )

        // First pass: collect window metadata (no thumbnails yet)
        struct WindowMeta {
            let wid: CGWindowID
            let title: String
            let bounds: CGRect
            let pid: pid_t
            let axElement: AXUIElement?
            let scWindow: SCWindow?
        }
        var metas: [WindowMeta] = []
        var usedWIDs: Set<CGWindowID> = []

        for info in list {
            guard
                let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                matchingPIDs.contains(pid),
                let wid = info[kCGWindowNumber as String] as? CGWindowID,
                let layer = info[kCGWindowLayer as String] as? Int,
                layer == 0,
                !usedWIDs.contains(wid)
            else { continue }

            let title = info[kCGWindowName as String] as? String ?? ""

            var bounds = CGRect.zero
            if let bd = info[kCGWindowBounds as String] as CFTypeRef?,
               CFGetTypeID(bd) == CFDictionaryGetTypeID() {
                CGRectMakeWithDictionaryRepresentation(bd as! CFDictionary, &bounds)
            }

            if bounds.width < 50 || bounds.height < 50 { continue }

            // Match this CG window to an AX window by PID + bounds
            var matchedAX: AXUIElement? = nil
            for i in 0..<axEntries.count {
                guard !axEntries[i].used, axEntries[i].pid == pid else { continue }
                if abs(axEntries[i].pos.x - bounds.origin.x) < 50 &&
                   abs(axEntries[i].pos.y - bounds.origin.y) < 50 &&
                   abs(axEntries[i].size.width - bounds.width) < 50 &&
                   abs(axEntries[i].size.height - bounds.height) < 50 {
                    matchedAX = axEntries[i].element
                    axEntries[i].used = true
                    break
                }
            }

            // Fallback: first unused AX window with same PID
            if matchedAX == nil {
                for i in 0..<axEntries.count {
                    if !axEntries[i].used && axEntries[i].pid == pid {
                        matchedAX = axEntries[i].element
                        axEntries[i].used = true
                        break
                    }
                }
            }

            let scWin = scContent?.windows.first(where: { $0.windowID == wid })

            usedWIDs.insert(wid)
            metas.append(WindowMeta(wid: wid, title: title, bounds: bounds,
                                    pid: pid, axElement: matchedAX, scWindow: scWin))

            if metas.count >= 7 { break }
        }

        // Second pass: capture thumbnails one at a time to avoid ScreenCaptureKit crashes
        var windows: [WindowInfo] = []
        for meta in metas {
            var thumb: NSImage? = nil
            if let scWin = meta.scWindow {
                thumb = await captureThumbnail(for: scWin, bounds: meta.bounds)
            }
            windows.append(WindowInfo(
                id: meta.wid, title: meta.title, bounds: meta.bounds,
                ownerPID: meta.pid, thumbnail: thumb,
                axElement: meta.axElement
            ))
        }

        return windows
    }

    // MARK: - Thumbnail

    private func captureThumbnail(for window: SCWindow, bounds: CGRect) async -> NSImage? {
        do {
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let config = SCStreamConfiguration()
            // Use the window's actual aspect ratio so there are no black bars
            let targetWidth: CGFloat = 480
            let aspect = bounds.height / max(bounds.width, 1)
            config.width = Int(targetWidth)
            config.height = max(Int(targetWidth * aspect), 1)
            config.showsCursor = false

            let cgImage = try await SCScreenshotManager.captureImage(
                contentFilter: filter, configuration: config
            )
            return NSImage(
                cgImage: cgImage,
                size: NSSize(width: cgImage.width, height: cgImage.height)
            )
        } catch {
            return nil
        }
    }

    // MARK: - Close window

    func closeWindow(_ info: WindowInfo) {
        guard let axWin = info.axElement else { return }
        var closeBtn: AnyObject?
        AXUIElementCopyAttributeValue(axWin, kAXCloseButtonAttribute as CFString, &closeBtn)
        if let btn = closeBtn {
            AXUIElementPerformAction(btn as! AXUIElement, kAXPressAction as CFString)
        }
    }

    // MARK: - Raise / focus a specific window

    func raiseWindow(_ info: WindowInfo) {
        // Use the stored AX reference directly — no matching needed
        if let axWin = info.axElement {
            AXUIElementPerformAction(axWin, kAXRaiseAction as CFString)
            AXUIElementSetAttributeValue(axWin, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementSetAttributeValue(axWin, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        }

        // Bring the app to front
        if let app = NSRunningApplication(processIdentifier: info.ownerPID) {
            app.activate()
        }
    }
}
