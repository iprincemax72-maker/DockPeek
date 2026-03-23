import Cocoa

struct WindowInfo: Identifiable {
    let id: CGWindowID
    let title: String
    let bounds: CGRect
    let ownerPID: pid_t
    let thumbnail: NSImage?
    let axElement: AXUIElement?   // direct reference captured at query time
}
