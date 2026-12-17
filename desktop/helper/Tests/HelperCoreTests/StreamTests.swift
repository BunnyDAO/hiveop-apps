import Foundation
import Testing
@testable import HelperCore

final class FakeSource: FrameSource, @unchecked Sendable {
    var started: [StreamArgs] = []
    var stops = 0
    var refuse: String?
    var onFrame: (@Sendable (Data, Int, Int) -> Void)?
    var onEnd: (@Sendable (String) -> Void)?
    func start(_ a: StreamArgs, onFrame: @escaping @Sendable (Data, Int, Int) -> Void, onEnd: @escaping @Sendable (String) -> Void) async -> String? {
        if let refuse { return refuse }
        started.append(a); self.onFrame = onFrame; self.onEnd = onEnd
        return nil
    }
    func stop() async { stops += 1 }
}

final class Lines: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [[String: Any]] = []
    func add(_ s: String) { lock.withLock { items.append((try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any] ?? [:]) } }
    var all: [[String: Any]] { lock.withLock { items } }
}

private func ask(_ c: StreamController, _ o: [String: Any]) async -> [String: Any] {
    var o = o; o["id"] = "t"
    let line = String(decoding: try! JSONSerialization.data(withJSONObject: o), as: UTF8.self)
    guard let r = await c.handle(line: line) else { return ["handled": false] }
    return (try? JSONSerialization.jsonObject(with: Data(r.utf8))) as? [String: Any] ?? [:]
}

private func settle() async { for _ in 0..<20 { await Task.yield() }; try? await Task.sleep(nanoseconds: 20_000_000) }

struct StreamTests {
    @Test func argsAreClampedToOurCeiling() {
        let a = StreamArgs(fps: 60, maxWidth: 4000, quality: 1, display: nil)
        #expect(a.fps == 15 && a.maxWidth == 1280 && a.quality == 0.9)
        let b = StreamArgs(fps: 0, maxWidth: 10, quality: 0, display: 7)
        #expect(b.fps == 1 && b.maxWidth == 160 && b.quality == 0.1 && b.display == 7)
        #expect(StreamArgs(fps: nil, maxWidth: nil, quality: nil, display: nil) == StreamArgs(fps: 10, maxWidth: 1280, quality: 0.5, display: nil))
    }

    @Test func pacerKeepsOneInFlightAndOnlyTheNewestWaiting() {
        var p = StreamPacer<String>()
        #expect(p.offer(seq: 1, "a") == "a")
        #expect(p.offer(seq: 2, "b") == nil)
        #expect(p.offer(seq: 3, "c") == nil)
        #expect(p.ack(9) == nil)          // a stale ack changes nothing
        #expect(p.ack(1) == "c")          // b was replaced
        #expect(p.ack(3) == nil)
        #expect(p.offer(seq: 4, "d") == "d")
    }

    @Test func aStreamPushesAckGatedFramesAndStops() async {
        let src = FakeSource(); let out = Lines()
        let c = StreamController(source: src, system: TwoScreens(), send: { out.add($0) })
        let r = await ask(c, ["op": "stream-start", "fps": 15, "display": 7])
        #expect(r["ok"] as? Bool == true)
        #expect(r["display"] as? Int == 7)
        #expect(src.started.first?.fps == 15)
        for i in 1...5 { src.onFrame?(Data([UInt8(i)]), 1280, 720) }
        await settle()
        #expect(out.all.count == 1)
        #expect(out.all[0]["t"] as? String == "frame")
        #expect(out.all[0]["display"] as? Int == 7)
        _ = await ask(c, ["op": "stream-ack", "seq": out.all[0]["seq"] as? Int ?? -1])
        #expect(out.all.count == 2)
        #expect(out.all[1]["seq"] as? Int == 5) // newest wins
        _ = await ask(c, ["op": "stream-stop"])
        #expect(src.stops == 1)
        src.onFrame?(Data([9]), 1, 1)
        await settle()
        #expect(out.all.count == 2) // nothing after stop
    }

    @Test func refusalsAndTheSourceEnding() async {
        let src = FakeSource(); let out = Lines()
        let c = StreamController(source: src, system: TwoScreens(), send: { out.add($0) })
        #expect(await ask(c, ["op": "stream-start", "display": 99])["reason"] as? String == "bad-display")
        src.refuse = "capture-failed"
        #expect(await ask(c, ["op": "stream-start"])["reason"] as? String == "capture-failed")
        src.refuse = nil
        _ = await ask(c, ["op": "stream-start"])
        src.onEnd?("capture-failed")
        await settle()
        #expect(out.all.last?["t"] as? String == "stream-end")
        #expect(await c.isLive == false)
        #expect(await ask(c, ["op": "capture"])["handled"] as? Bool == false) // not ours: the Handler answers
        let noGrant = StreamController(source: FakeSource(), system: FakeSystem(screen: false), send: { _ in })
        #expect(await ask(noGrant, ["op": "stream-start"])["reason"] as? String == "not-granted")
    }
}
