import Foundation

/// mlv-02: what a viewer asks a stream for, clamped to what we allow.
/// ≤15 fps, ≤1280 px wide (Pocketdive's ceiling, our own code), JPEG quality 0.1–0.9.
public struct StreamArgs: Equatable, Sendable {
    public static let maxFps = 15
    public static let maxWidthCap = 1280
    public let fps: Int
    public let maxWidth: Int
    public let quality: Double
    public let display: UInt32?
    public init(fps: Int?, maxWidth: Int?, quality: Double?, display: UInt32?) {
        self.fps = min(Self.maxFps, max(1, fps ?? 10))
        self.maxWidth = min(Self.maxWidthCap, max(160, maxWidth ?? Self.maxWidthCap))
        self.quality = min(0.9, max(0.1, quality ?? 0.5))
        self.display = display
    }
}

/// Keep-newest, ack-gated: one frame in flight, at most one waiting (the newest).
public struct StreamPacer<F> {
    public private(set) var inFlight: Int?
    private var waiting: (Int, F)?
    public init() {}
    /// A new frame. Returns it when it may go now; otherwise it waits (replacing an older one).
    public mutating func offer(seq: Int, _ f: F) -> F? {
        if inFlight == nil { inFlight = seq; return f }
        waiting = (seq, f)
        return nil
    }
    /// The viewer decoded `seq`. Returns the waiting frame, if any, to send now.
    public mutating func ack(_ seq: Int) -> F? {
        guard inFlight == seq else { return nil }
        inFlight = nil
        guard let w = waiting else { return nil }
        waiting = nil
        inFlight = w.0
        return w.1
    }
    public mutating func reset() { inFlight = nil; waiting = nil }
}

/// The Mac side of a stream (ScreenCaptureKit in the app; fakes in tests).
public protocol FrameSource: AnyObject, Sendable {
    /// Start capturing. nil = started; otherwise a reason word (capture-failed, bad-display, unsupported).
    func start(_ a: StreamArgs, onFrame: @escaping @Sendable (Data, Int, Int) -> Void, onEnd: @escaping @Sendable (String) -> Void) async -> String?
    func stop() async
}

/// One connection's stream: `stream-start` / `stream-ack` / `stream-stop`.
/// Frames are pushed as `{t:'frame', seq, jpeg, width, height, display?}`; an end as `{t:'stream-end', reason}`.
public actor StreamController {
    private let source: FrameSource
    private let send: @Sendable (String) -> Void
    private let system: HelperSystem
    private var pacer = StreamPacer<String>()
    private var seq = 0
    private var live = false
    private var generation = 0
    private var display: UInt32?

    public init(source: FrameSource, system: HelperSystem, send: @escaping @Sendable (String) -> Void) {
        self.source = source
        self.system = system
        self.send = send
    }

    public static let ops: Set<String> = ["stream-start", "stream-ack", "stream-stop"]

    /// A request line: nil when it is not a stream op (the Handler answers it), else the reply line.
    public func handle(line: String) async -> String? {
        guard line.utf8.count <= Handler.maxLineBytes,
              let obj = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
              let op = obj["op"] as? String, Self.ops.contains(op),
              let id = obj["id"] as? String, !id.isEmpty, id.count <= 64
        else { return nil }
        var out = await handle(op: op, obj)
        out["id"] = id
        return Handler.encode(out)
    }

    func handle(op: String, _ obj: [String: Any]) async -> [String: Any] {
        switch op {
        case "stream-start":
            guard system.captureAvailable() else { return ["ok": false, "reason": "unsupported"] }
            guard system.screenGranted() else { return ["ok": false, "reason": "not-granted"] }
            var display: UInt32?
            if let raw = obj["display"] {
                guard let n = raw as? Int, n > 0, n <= Int(UInt32.max),
                      await system.displays().contains(where: { $0.id == UInt32(n) })
                else { return ["ok": false, "reason": "bad-display"] }
                display = UInt32(n)
            }
            let a = StreamArgs(fps: obj["fps"] as? Int, maxWidth: obj["maxWidth"] as? Int, quality: obj["quality"] as? Double, display: display)
            await stopSource()
            generation += 1
            let gen = generation
            self.display = display
            let failed = await source.start(a,
                onFrame: { [weak self] jpeg, w, h in Task { await self?.frame(gen, jpeg, w, h) } },
                onEnd: { [weak self] reason in Task { await self?.ended(gen, reason) } })
            if let failed { return ["ok": false, "reason": failed] }
            live = true
            var r: [String: Any] = ["ok": true, "fps": a.fps, "maxWidth": a.maxWidth, "quality": a.quality]
            if let display { r["display"] = Int(display) }
            return r
        case "stream-ack":
            if let s = obj["seq"] as? Int, let next = pacer.ack(s) { send(next) }
            return ["ok": true]
        case "stream-stop":
            await stopSource()
            return ["ok": true]
        default:
            return ["ok": false, "reason": "unknown-op"]
        }
    }

    /// The connection closed: stop capturing.
    public func close() async { await stopSource() }

    public var isLive: Bool { live }

    private func stopSource() async {
        guard live else { return }
        live = false
        generation += 1
        pacer.reset()
        await source.stop()
    }

    private func frame(_ gen: Int, _ jpeg: Data, _ w: Int, _ h: Int) {
        guard live, gen == generation else { return }
        seq += 1
        var o: [String: Any] = ["t": "frame", "seq": seq, "jpeg": jpeg.base64EncodedString(), "width": w, "height": h]
        if let display { o["display"] = Int(display) }
        if let now = pacer.offer(seq: seq, Handler.encode(o)) { send(now) }
    }

    private func ended(_ gen: Int, _ reason: String) async {
        guard live, gen == generation else { return }
        live = false
        generation += 1
        pacer.reset()
        await source.stop()
        send(Handler.encode(["t": "stream-end", "reason": reason]))
    }
}
