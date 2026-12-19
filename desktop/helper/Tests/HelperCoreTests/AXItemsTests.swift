import Foundation
import Testing
@testable import HelperCore

@Suite struct AXItemsTests {
    func it(_ r: String, _ l: String, _ x: Double, _ y: Double, w: Double = 80, h: Double = 24, v: String? = nil) -> AXItem {
        AXItem(role: r, label: l, value: v, x: x, y: y, w: w, h: h)
    }

    @Test func keepsVisibleNamedItemsInReadingOrder() {
        let out = AXItem.compact([
            it("button", "Send", 300, 500), it("field", "", 100, 100, v: "hi"), it("button", "", 10, 10),
            it("button", "Off screen", 5000, 5000), it("text", "x", 50, 50), it("link", "Docs", 20, 100.5),
            it("button", "Send", 301, 501),
        ], within: (0, 0, 1000, 800), max: 50)
        #expect(out.map(\.label) == ["Docs", "", "Send"])
        #expect(out[1].value == "hi")
    }

    @Test func interactiveItemsWinWhenThereAreTooMany() {
        var items: [AXItem] = (0..<10).map { it("text", "para \($0)", 0, Double($0) * 30) }
        items.append(it("button", "Submit", 0, 900))
        let out = AXItem.compact(items, within: nil, max: 3)
        #expect(out.count == 3)
        #expect(out.contains { $0.label == "Submit" })
    }

    @Test func handlerAnswersAxOnlyWithTheGrant() async {
        final class Sys: HelperSystem, @unchecked Sendable {
            var granted = true
            func screenGranted() -> Bool { true }
            func accessibilityGranted() -> Bool { granted }
            func macOSVersion() -> String { "26.0" }
            func captureAvailable() -> Bool { true }
            func captureJPEG(maxWidth: Int, quality: Double) async throws -> Data { Data() }
            func axSnapshot(max: Int) async -> AXSnapshot? {
                AXSnapshot(app: "Safari", bundle: "com.apple.Safari", items: [AXItem(role: "button", label: "Go", value: nil, x: 1, y: 2, w: 3, h: 4)])
            }
        }
        let sys = Sys()
        let ok = await Handler(system: sys).handle(line: #"{"id":"1","op":"ax"}"#)
        #expect(ok.contains(#""l":"Go""#) && ok.contains(#""app":"Safari""#))
        sys.granted = false
        let no = await Handler(system: sys).handle(line: #"{"id":"2","op":"ax"}"#)
        #expect(no.contains("not-granted"))
    }
}
