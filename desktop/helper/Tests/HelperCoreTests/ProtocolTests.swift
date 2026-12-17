import Foundation
import Testing
@testable import HelperCore

/// A Mac that answers whatever the test says.
final class GrantRecorder: HelperSystem, @unchecked Sendable {
    var asked: [Grant] = []
    func screenGranted() -> Bool { false }
    func accessibilityGranted() -> Bool { true }
    func macOSVersion() -> String { "15.0" }
    func captureAvailable() -> Bool { true }
    func captureJPEG(maxWidth: Int, quality: Double) async throws -> Data { Data() }
    func requestGrant(_ g: Grant) async { asked.append(g) }
}

struct FakeSystem: HelperSystem {
    var version = "15.2"
    var screen = true
    var accessibility = false
    var supportsCapture = true
    var jpeg: Data? = Data([0xFF, 0xD8, 0xFF])
    var lastCapture: (Int, Double)?
    func screenGranted() -> Bool { screen }
    func accessibilityGranted() -> Bool { accessibility }
    func macOSVersion() -> String { version }
    func captureAvailable() -> Bool { supportsCapture }
    func captureJPEG(maxWidth: Int, quality: Double) async throws -> Data {
        guard let jpeg else { throw HelperError.captureFailed("no display") }
        return jpeg
    }
}

func reply(_ line: String, _ sys: FakeSystem = FakeSystem()) async -> [String: Any] {
    let out = await Handler(system: sys).handle(line: line)
    return (try? JSONSerialization.jsonObject(with: Data(out.utf8))) as? [String: Any] ?? [:]
}

@Suite struct ProtocolTests {
    @Test func statusReportsGrantsAndVersion() async {
        let r = await reply(#"{"id":"1","op":"status"}"#)
        #expect(r["id"] as? String == "1")
        #expect(r["ok"] as? Bool == true)
        #expect(r["macos"] as? String == "15.2")
        #expect(r["screen"] as? Bool == true)
        #expect(r["accessibility"] as? Bool == false)
        #expect(r["capture"] as? Bool == true)
    }

    @Test func captureReturnsBase64JPEG() async {
        let r = await reply(#"{"id":"c","op":"capture","maxWidth":960,"quality":0.5}"#)
        #expect(r["ok"] as? Bool == true)
        #expect(r["jpeg"] as? String == Data([0xFF, 0xD8, 0xFF]).base64EncodedString())
    }

    @Test func captureWithoutTheGrantIsRefused() async {
        var sys = FakeSystem(); sys.screen = false
        let r = await reply(#"{"id":"c","op":"capture"}"#, sys)
        #expect(r["ok"] as? Bool == false)
        #expect(r["reason"] as? String == "not-granted")
    }

    @Test func captureOnAnOldMacIsUnsupported() async {
        var sys = FakeSystem(); sys.supportsCapture = false
        let r = await reply(#"{"id":"c","op":"capture"}"#, sys)
        #expect(r["reason"] as? String == "unsupported")
    }

    @Test func captureFailureCarriesItsReason() async {
        var sys = FakeSystem(); sys.jpeg = nil
        let r = await reply(#"{"id":"c","op":"capture"}"#, sys)
        #expect(r["reason"] as? String == "capture-failed")
    }

    @Test func captureClampsItsArguments() {
        #expect(CaptureArgs(maxWidth: 99_999, quality: 7).maxWidth == 3840)
        #expect(CaptureArgs(maxWidth: 1, quality: -1).maxWidth == 160)
        #expect(CaptureArgs(maxWidth: nil, quality: nil).maxWidth == 960)
        #expect(CaptureArgs(maxWidth: nil, quality: 7).quality == 1)
        #expect(CaptureArgs(maxWidth: nil, quality: nil).quality == 0.5)
    }

    @Test func requestAsksMacOSForOneGrantAndReturnsTheStatus() async {
        let sys = GrantRecorder()
        let out = await Handler(system: sys).handle(line: #"{"id":"g","op":"request","grant":"screen"}"#)
        let r = (try? JSONSerialization.jsonObject(with: Data(out.utf8))) as? [String: Any] ?? [:]
        #expect(r["ok"] as? Bool == true)
        #expect(r["screen"] as? Bool == false)
        #expect(r["accessibility"] as? Bool == true)
        _ = await Handler(system: sys).handle(line: #"{"id":"h","op":"request","grant":"accessibility"}"#)
        let bad = await Handler(system: sys).handle(line: #"{"id":"i","op":"request","grant":"microphone"}"#)
        #expect(bad.contains("bad-request"))
        #expect(sys.asked == [.screen, .accessibility])
    }

    @Test func unknownOpsAndBadLinesAreRefused() async {
        #expect((await reply(#"{"id":"x","op":"rm-rf"}"#))["reason"] as? String == "unknown-op")
        #expect((await reply("not json"))["reason"] as? String == "bad-request")
        #expect((await reply(#"{"op":"status"}"#))["reason"] as? String == "bad-request")
        let huge = #"{"id":"1","op":"status","pad":""# + String(repeating: "a", count: Handler.maxLineBytes) + #""}"#
        #expect((await reply(huge))["reason"] as? String == "too-large")
    }
}
