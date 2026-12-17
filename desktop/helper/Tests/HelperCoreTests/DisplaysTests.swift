import Foundation
import Testing
@testable import HelperCore

final class TwoScreens: HelperSystem, @unchecked Sendable {
    var captured: [UInt32?] = []
    func screenGranted() -> Bool { true }
    func accessibilityGranted() -> Bool { true }
    func macOSVersion() -> String { "15.0" }
    func captureAvailable() -> Bool { true }
    func captureJPEG(maxWidth: Int, quality: Double) async throws -> Data { Data([1]) }
    func displays() async -> [DisplayInfo] {
        [DisplayInfo(id: 7, name: "Studio Display", x: 1800, y: -200, width: 2560, height: 1440, main: false),
         DisplayInfo(id: 1, name: "Built-in Retina Display", x: 0, y: 0, width: 1800, height: 1169, main: true)]
    }
    func captureJPEG(display: UInt32?, maxWidth: Int, quality: Double) async throws -> Data { captured.append(display); return Data([2]) }
}

private func reply(_ line: String, _ sys: HelperSystem) async -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: Data(await Handler(system: sys).handle(line: line).utf8))) as? [String: Any] ?? [:]
}

struct DisplaysTests {
    @Test func displaysAreListedMainFirstWithTheirFrames() async {
        let r = await reply(#"{"id":"1","op":"displays"}"#, TwoScreens())
        let ds = r["displays"] as? [[String: Any]] ?? []
        #expect(ds.map { $0["id"] as? Int } == [1, 7])
        #expect(ds[1]["name"] as? String == "Studio Display")
        #expect(ds[1]["x"] as? Double == 1800)
        #expect(ds[0]["main"] as? Bool == true)
    }

    @Test func captureTakesOnlyADisplayTheMacLists() async {
        let sys = TwoScreens()
        let ok = await reply(#"{"id":"1","op":"capture","display":7}"#, sys)
        #expect(ok["ok"] as? Bool == true)
        #expect(ok["display"] as? Int == 7)
        for bad in [#""9""#, "99", "0", "-1", "1.5"] {
            let r = await reply(#"{"id":"2","op":"capture","display":"# + bad + "}", sys)
            #expect(r["reason"] as? String == "bad-display", "display \(bad)")
        }
        _ = await reply(#"{"id":"3","op":"capture"}"#, sys)
        #expect(sys.captured == [7, nil])
    }
}
