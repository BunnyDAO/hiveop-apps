import Foundation
import Testing
@testable import HelperCore

final class OverlayRecorder: HelperSystem, @unchecked Sendable {
    var shown: [OverlayCommand] = []
    func screenGranted() -> Bool { true }
    func accessibilityGranted() -> Bool { true }
    func macOSVersion() -> String { "15.0" }
    func captureAvailable() -> Bool { true }
    func captureJPEG(maxWidth: Int, quality: Double) async throws -> Data { Data() }
    func overlay(_ c: OverlayCommand) async { shown.append(c) }
}

func send(_ line: String, _ sys: OverlayRecorder) async -> [String: Any] {
    let out = await Handler(system: sys).handle(line: line)
    return (try? JSONSerialization.jsonObject(with: Data(out.utf8))) as? [String: Any] ?? [:]
}

@Suite struct OverlayTests {
    @Test func showMoveHide() async {
        let sys = OverlayRecorder()
        #expect((await send(#"{"id":"1","op":"overlay","action":"show","x":10,"y":20,"label":"HiveOp · drafting"}"#, sys))["ok"] as? Bool == true)
        #expect((await send(#"{"id":"2","op":"overlay","action":"move","x":30.5,"y":40}"#, sys))["ok"] as? Bool == true)
        #expect((await send(#"{"id":"3","op":"overlay","action":"hide"}"#, sys))["ok"] as? Bool == true)
        #expect(sys.shown == [
            .show(x: 10, y: 20, label: "HiveOp · drafting"),
            .move(x: 30.5, y: 40),
            .hide,
        ])
    }

    @Test func refusesBadOverlayRequests() async {
        let sys = OverlayRecorder()
        for bad in [
            #"{"id":"1","op":"overlay"}"#,
            #"{"id":"1","op":"overlay","action":"dance"}"#,
            #"{"id":"1","op":"overlay","action":"move","x":1}"#,
            #"{"id":"1","op":"overlay","action":"show","x":"a","y":2}"#,
        ] {
            #expect((await send(bad, sys))["reason"] as? String == "bad-request")
        }
        #expect(sys.shown.isEmpty)
    }

    @Test func labelsAreShortAndOptional() {
        #expect(OverlayCommand.parse(["action": "show", "x": 1, "y": 2]) == .show(x: 1, y: 2, label: nil))
        // Pointing at a region: w and h make it a box; a bad or tiny size is refused.
        #expect(OverlayCommand.parse(["action": "show", "x": 10, "y": 20, "w": 90, "h": 45, "label": "Share"]) == .box(x: 10, y: 20, w: 90, h: 45, label: "Share"))
        #expect(OverlayCommand.parse(["action": "show", "x": 10, "y": 20, "w": 90]) == nil)
        #expect(OverlayCommand.parse(["action": "show", "x": 10, "y": 20, "w": 2, "h": 45]) == nil)
        #expect(OverlayCommand.parse(["action": "show", "x": 10, "y": 20, "w": "90", "h": 45]) == nil)
        let long = String(repeating: "x", count: 200)
        #expect(OverlayCommand.parse(["action": "show", "x": 1, "y": 2, "label": long]) == .show(x: 1, y: 2, label: String(long.prefix(80))))
    }

    @Test func coordinatesMustBeFiniteAndOnAPlausibleScreen() {
        #expect(OverlayCommand.parse(["action": "move", "x": Double.infinity, "y": 2]) == nil)
        #expect(OverlayCommand.parse(["action": "move", "x": -100_000, "y": 2]) == nil)
        #expect(OverlayCommand.parse(["action": "move", "x": 100_000, "y": 2]) == nil)
    }

    @Test func theAccentIsHiveOpCyan() {
        #expect(Brand.accentHex == 0x00D4FF)
    }

    @Test func sayParsesTextAnchorAndReadingTime() {
        #expect(OverlayCommand.parse(["action": "say", "text": "  Done.  "]) == .say(text: "Done.", x: nil, y: nil, seconds: 2.5))
        #expect(OverlayCommand.parse(["action": "say", "text": "Say next for the rest", "x": 100, "y": 200, "seconds": 4]) == .say(text: "Say next for the rest", x: 100, y: 200, seconds: 4))
        #expect(OverlayCommand.parse(["action": "say", "text": "   "]) == nil)
        #expect(OverlayCommand.parse(["action": "say", "text": "hi", "x": "1", "y": 2]) == nil)
        #expect(OverlayCommand.parse(["action": "say", "text": "hi", "seconds": 999]) == .say(text: "hi", x: nil, y: nil, seconds: 30))
        #expect(OverlayCommand.parse(["action": "unsay"]) == .unsay)
        if case let .say(t, _, _, _)? = OverlayCommand.parse(["action": "say", "text": String(repeating: "a", count: 500)]) { #expect(t.count == 240) } else { Issue.record("no say") }
    }
}
