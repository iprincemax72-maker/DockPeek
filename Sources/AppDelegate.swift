import Cocoa
import SwiftUI

class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var dockWatcher: DockWatcher!
    private var previewPanel: PreviewPanel!
    private let windowManager = WindowManager()
    private var hideTimer: Timer?
    private var trackingTimer: Timer?
    private var accessibilityTimer: Timer?
    private var queryID: Int = 0

    // MARK: - Lifecycle

    let logFile = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("DockPeek/debug.log")

    func log(_ msg: String) {
        let line = "\(Date()): \(msg)\n"
        if let data = line.data(using: .utf8) {
            if FileManager.default.fileExists(atPath: logFile.path) {
                if let fh = try? FileHandle(forWritingTo: logFile) {
                    fh.seekToEndOfFile()
                    fh.write(data)
                    fh.closeFile()
                }
            } else {
                try? data.write(to: logFile)
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        log("App launched")
        log("Accessibility: \(AXIsProcessTrusted())")
        requestAccessibility()
        log("Accessibility after request: \(AXIsProcessTrusted())")
        setupStatusBar()
        setupPreviewPanel()
        setupDockWatcher()
        startAccessibilityMonitor()
    }

    private func requestAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(opts) {
            print("DockPeek needs Accessibility permission. A dialog should appear.")
        }
    }

    // MARK: - Status bar

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let btn = statusItem.button {
            btn.image = NSImage(
                systemSymbolName: "rectangle.stack",
                accessibilityDescription: "DockPeek"
            )
            btn.action = #selector(statusBarClicked)
            btn.target = self
            btn.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    @objc private func statusBarClicked() {
        let menu = NSMenu()
        menu.addItem(withTitle: "About DockPeek", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        DispatchQueue.main.async { self.statusItem.menu = nil }
    }

    // MARK: - Preview panel

    private func setupPreviewPanel() {
        previewPanel = PreviewPanel()

        previewPanel.previewState.onClose = { [weak self] window in
            guard let self = self else { return }
            // Remove the card immediately from the UI
            self.previewPanel.previewState.windows.removeAll { $0.id == window.id }
            if self.previewPanel.previewState.windows.isEmpty {
                self.previewPanel.hidePreview()
            }
            // Then close the actual window
            self.windowManager.closeWindow(window)
        }

        previewPanel.previewState.onRaise = { [weak self] window in
            // Hide panel FIRST so it doesn't steal focus from the target app
            self?.previewPanel.orderOut(nil)
            // Short delay to let the panel fully dismiss, then raise
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                self?.windowManager.raiseWindow(window)
            }
        }
    }

    private func refreshPreview(for appName: String) {
        queryID += 1
        let qid = queryID

        Task { [weak self] in
            guard let self = self else { return }
            let wins = await self.windowManager.getWindows(for: appName)

            await MainActor.run {
                guard self.queryID == qid else { return }
                if wins.isEmpty {
                    self.previewPanel.hidePreview()
                } else {
                    self.previewPanel.previewState.windows = wins
                }
            }
        }
    }

    // MARK: - Dock watcher

    private func setupDockWatcher() {
        dockWatcher = DockWatcher()
        dockWatcher.logFn = { [weak self] msg in self?.log(msg) }
        dockWatcher.onHoverChanged = { [weak self] info in
            self?.log("Hover changed: \(info?.appName ?? "nil")")
            self?.handleDockHover(info)
        }
        dockWatcher.start()
    }

    private func handleDockHover(_ info: DockWatcher.DockIconInfo?) {
        hideTimer?.invalidate()
        hideTimer = nil

        guard let info = info else {
            hideTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: false) { [weak self] _ in
                guard let self = self else { return }
                let mouse = NSEvent.mouseLocation
                if self.previewPanel.isVisible, self.previewPanel.frame.insetBy(dx: -20, dy: -20).contains(mouse) {
                    self.startPreviewTracking()
                    return
                }
                self.previewPanel.hidePreview()
            }
            return
        }

        queryID += 1
        let qid = queryID

        log("Fetching windows for \(info.appName)...")

        Task { [weak self] in
            guard let self = self else { return }
            let windows = await self.windowManager.getWindows(for: info.appName)

            await MainActor.run {
                guard self.queryID == qid else {
                    self.log("Query \(qid) stale, ignoring \(windows.count) windows for \(info.appName)")
                    return
                }
                if windows.isEmpty {
                    self.log("No windows found for \(info.appName), hiding")
                    self.previewPanel.hidePreview()
                } else {
                    self.log("Showing preview for \(info.appName) with \(windows.count) window(s)")
                    self.previewPanel.showPreview(
                        appName: info.appName,
                        windows: windows,
                        iconFrame: info.frame
                    )
                }
            }
        }
    }

    // MARK: - Accessibility monitor (waits for user to grant permission)

    private func startAccessibilityMonitor() {
        accessibilityTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] timer in
            guard let self = self else { timer.invalidate(); return }
            let trusted = AXIsProcessTrusted()
            if trusted {
                self.log("Accessibility GRANTED! App is now trusted.")
                timer.invalidate()
                self.accessibilityTimer = nil
            }
        }
    }

    private func startPreviewTracking() {
        trackingTimer?.invalidate()
        trackingTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] timer in
            guard let self = self else { timer.invalidate(); return }
            let mouse = NSEvent.mouseLocation
            let overPreview = self.previewPanel.isVisible && self.previewPanel.frame.insetBy(dx: -20, dy: -20).contains(mouse)
            if !overPreview {
                timer.invalidate()
                self.trackingTimer = nil
                self.previewPanel.hidePreview()
            }
        }
    }
}
