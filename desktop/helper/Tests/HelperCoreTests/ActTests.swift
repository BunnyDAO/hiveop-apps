import Foundation
import Testing
@testable import HelperCore

final class ActRecorder: HelperSystem, @unchecked Sendable {
    var state = ActState(accessibility: true, locked: false, secureInput: false, frontBundle: "com.google.Chrome", targetBundle: "com.google.Chrome")
    var done: [ActCommand] = []
    func screenGranted() -> Bool { true }
    func accessibilityGranted() -> Bool { state.accessibility }
    func macOSVersion() -> String { "15.0" }
    func captureAvailable() -> Bool { true }
    func captureJPEG(maxWidth: Int, quality: Double) async throws -> Data { Data() }
    func actState(for c: ActCommand) async -> ActState { state }
    func perform(_ c: ActCommand) async { done.append(c) }
}

func act(_ line: String, _ sys: ActRecorder) async -> [String: Any] {
    let out = await Handler(system: sys).handle(line: line)
    return (try? JSONSerialization.jsonObject(with: Data(out.utf8))) as? [String: Any] ?? [:]
}

@Suite struct ActTests {
    @Test func parsesEachPrimitive() {
        #expect(ActCommand.parse(["action": "click", "x": 1, "y": 2]) == .click(x: 1, y: 2, button: .left, count: 1))
        #expect(ActCommand.parse(["action": "click", "x": 1, "y": 2, "button": "right", "count": 2]) == .click(x: 1, y: 2, button: .right, count: 2))
        #expect(ActCommand.parse(["action": "move", "x": 5, "y": 6]) == .move(x: 5, y: 6))
        #expect(ActCommand.parse(["action": "type", "text": "hi"]) == .type(text: "hi"))
        #expect(ActCommand.parse(["action": "key", "key": "return"]) == .key(key: "return", modifiers: []))
        #expect(ActCommand.parse(["action": "key", "key": "a", "modifiers": ["cmd"]]) == .key(key: "a", modifiers: [.cmd]))
        #expect(ActCommand.parse(["action": "scroll", "x": 1, "y": 2, "dy": -3]) == .scroll(x: 1, y: 2, dx: 0, dy: -3))
    }

    @Test func refusesMalformedPrimitives() {
        #expect(ActCommand.parse(["action": "click", "x": 1]) == nil)
        #expect(ActCommand.parse(["action": "click", "x": 1, "y": 2, "count": 5]) == nil)
        #expect(ActCommand.parse(["action": "click", "x": 1, "y": 2, "button": "middle-ish"]) == nil)
        #expect(ActCommand.parse(["action": "type", "text": ""]) == nil)
        #expect(ActCommand.parse(["action": "type", "text": String(repeating: "x", count: 2001)]) == nil)
        #expect(ActCommand.parse(["action": "key", "key": "launch-missiles"]) == nil)
        #expect(ActCommand.parse(["action": "key", "key": "a", "modifiers": ["hyper"]]) == nil)
        #expect(ActCommand.parse(["action": "scroll", "x": 1, "y": 2, "dy": 999]) == nil)
        #expect(ActCommand.parse(["action": "teleport"]) == nil)
    }

    @Test func actsWhenAllowed() async {
        let sys = ActRecorder()
        let r = await act(#"{"id":"1","op":"act","action":"click","x":10,"y":20}"#, sys)
        #expect(r["ok"] as? Bool == true)
        #expect(sys.done == [.click(x: 10, y: 20, button: .left, count: 1)])
    }

    @Test func everyRefusalStopsTheEventAndSaysWhy() async {
        let cases: [(ActState, String)] = [
            (ActState(accessibility: false, locked: false, secureInput: false, frontBundle: "x", targetBundle: "x"), "not-granted"),
            (ActState(accessibility: true, locked: true, secureInput: false, frontBundle: "x", targetBundle: "x"), "locked"),
            (ActState(accessibility: true, locked: false, secureInput: true, frontBundle: "x", targetBundle: "x"), "secure-input"),
            (ActState(accessibility: true, locked: false, secureInput: false, frontBundle: "com.googlecode.iterm2", targetBundle: "x"), "denied-app"),
            (ActState(accessibility: true, locked: false, secureInput: false, frontBundle: "x", targetBundle: "com.apple.keychainaccess"), "denied-app"),
        ]
        for (state, reason) in cases {
            let sys = ActRecorder(); sys.state = state
            let r = await act(#"{"id":"1","op":"act","action":"type","text":"hi"}"#, sys)
            #expect(r["ok"] as? Bool == false)
            #expect(r["reason"] as? String == reason)
            #expect(sys.done.isEmpty)
        }
    }

    @Test func secureInputBlocksTheKeyboardOnly() async {
        let sys = ActRecorder()
        sys.state.secureInput = true
        #expect((await act(#"{"id":"1","op":"act","action":"type","text":"hi"}"#, sys))["reason"] as? String == "secure-input")
        #expect((await act(#"{"id":"2","op":"act","action":"key","key":"return"}"#, sys))["reason"] as? String == "secure-input")
        #expect((await act(#"{"id":"3","op":"act","action":"click","x":1,"y":2}"#, sys))["ok"] as? Bool == true)
        #expect(sys.done == [.click(x: 1, y: 2, button: .left, count: 1)])
    }

    @Test func aClickRefusesWhenADifferentAppIsNowAtThatSpot() async {
        let sys = ActRecorder()
        sys.state.targetBundle = "com.microsoft.Word"
        let r = await act(#"{"id":"1","op":"act","action":"click","x":1,"y":2,"expect":"com.google.Chrome"}"#, sys)
        #expect(r["reason"] as? String == "target-changed")
        #expect(r["found"] as? String == "com.microsoft.Word")
        #expect(sys.done.isEmpty)
        sys.state.targetBundle = "com.google.Chrome"
        #expect((await act(#"{"id":"2","op":"act","action":"click","x":1,"y":2,"expect":"com.google.Chrome"}"#, sys))["ok"] as? Bool == true)
    }

    @Test func typingChecksTheFrontApp() async {
        let sys = ActRecorder()
        sys.state.frontBundle = "com.microsoft.Word"; sys.state.targetBundle = "com.microsoft.Word"
        let r = await act(#"{"id":"1","op":"act","action":"type","text":"hi","expect":"com.google.Chrome"}"#, sys)
        #expect(r["reason"] as? String == "target-changed")
        #expect(sys.done.isEmpty)
    }

    @Test func theDenyListCoversTheAdr0061Apps() {
        for b in ["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.microsoft.VSCode",
                  "com.todesktop.230313mzl4w4u92", "io.hiveop.desktop", "com.apple.keychainaccess",
                  "com.apple.systempreferences", "com.1password.1password", "com.bitwarden.desktop", "com.apple.Passwords"] {
            #expect(ActGuard.denied(b), "\(b) must be denied")
        }
        #expect(!ActGuard.denied("com.google.Chrome"))
        #expect(!ActGuard.denied(nil))
    }

    @Test func badActRequestsAreRefused() async {
        let sys = ActRecorder()
        #expect((await act(#"{"id":"1","op":"act","action":"teleport"}"#, sys))["reason"] as? String == "bad-request")
        #expect(sys.done.isEmpty)
    }
}
