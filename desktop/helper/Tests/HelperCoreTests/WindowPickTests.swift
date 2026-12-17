import CoreGraphics
import Testing
@testable import HelperCore

struct WindowPickTests {
    let screen = CGRect(x: 0, y: 0, width: 1800, height: 1169)
    let p = CGPoint(x: 444, y: 225)

    @Test func aFullScreenClickThroughOverlayIsSkipped() {
        // Exactly what the owner's Mac reported: Skydive at layer 102 over the display, then the real window.
        let ws = [
            WindowInfo(pid: 10, layer: 102, alpha: 1, bounds: screen),
            WindowInfo(pid: 11, layer: 3, alpha: 0.02, bounds: screen),
            WindowInfo(pid: 12, layer: 0, alpha: 1, bounds: CGRect(x: 200, y: 120, width: 700, height: 600)),
        ]
        #expect(WindowPick.owner(at: p, windows: ws, displays: [screen], selfPid: 1) == 12)
    }

    @Test func aMenuOrPopoverStillCounts() {
        let ws = [
            WindowInfo(pid: 20, layer: 101, alpha: 1, bounds: CGRect(x: 400, y: 200, width: 200, height: 300)),
            WindowInfo(pid: 12, layer: 0, alpha: 1, bounds: CGRect(x: 200, y: 120, width: 700, height: 600)),
        ]
        #expect(WindowPick.owner(at: p, windows: ws, displays: [screen], selfPid: 1) == 20)
    }

    @Test func ourOwnCursorAndInvisibleWindowsNeverCount() {
        let ws = [
            WindowInfo(pid: 1, layer: 25, alpha: 1, bounds: CGRect(x: 400, y: 200, width: 100, height: 100)),
            WindowInfo(pid: 30, layer: 0, alpha: 0, bounds: screen),
            WindowInfo(pid: 12, layer: 0, alpha: 1, bounds: screen),
        ]
        #expect(WindowPick.owner(at: p, windows: ws, displays: [screen], selfPid: 1) == 12)
    }

    @Test func aNormalFullScreenAppWindowCounts() {
        // A maximised app window is layer 0: it takes the click.
        #expect(WindowPick.owner(at: p, windows: [WindowInfo(pid: 40, layer: 0, alpha: 1, bounds: screen)], displays: [screen], selfPid: 1) == 40)
    }
}
