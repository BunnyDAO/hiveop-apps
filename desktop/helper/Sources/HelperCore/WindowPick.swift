import CoreGraphics

/// One on-screen window, front to back, as CGWindowListCopyWindowInfo reports it.
public struct WindowInfo: Sendable, Equatable {
    public var pid: Int32
    public var layer: Int
    public var alpha: Double
    public var bounds: CGRect
    public init(pid: Int32, layer: Int, alpha: Double, bounds: CGRect) {
        self.pid = pid; self.layer = layer; self.alpha = alpha; self.bounds = bounds
    }
}

/// Which window a click at a point lands in (cch-03 guard).
///
/// Apps like Skydive and Freefall keep a see-through, click-through window over
/// a whole display above everything (owner's Mac, 2026-12-17). Counting it made
/// every click `target-changed`. Such a window is skipped when it is raised
/// (layer ≠ 0) AND covers a whole display — a window that did take clicks
/// there would block the entire screen. A raised window that is smaller (a menu,
/// a popover, a notification) still counts: the click would hit it.
public enum WindowPick {
    public static func owner(at p: CGPoint, windows: [WindowInfo], displays: [CGRect], selfPid: Int32) -> Int32? {
        for w in windows {
            if w.pid == selfPid || w.alpha <= 0.05 || !w.bounds.contains(p) { continue }
            if w.layer != 0 && displays.contains(where: { w.bounds.contains($0) }) { continue }
            return w.pid
        }
        return nil
    }
}
