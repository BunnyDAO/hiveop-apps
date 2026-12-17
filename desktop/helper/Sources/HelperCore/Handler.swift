import Foundation

/// What the helper needs from the Mac. Real one in the executable; fakes in tests.
public protocol HelperSystem: Sendable {
    func screenGranted() -> Bool
    func accessibilityGranted() -> Bool
    func macOSVersion() -> String
    func captureAvailable() -> Bool
    func captureJPEG(maxWidth: Int, quality: Double) async throws -> Data
    /// cch-02: draw, move or hide the HiveOp cursor.
    func overlay(_ c: OverlayCommand) async
    /// cch-04: ask macOS for a grant (shows its prompt / opens the right Settings pane).
    func requestGrant(_ g: Grant) async
    /// cch-03: the Mac right before this event (grants, lock, secure input, apps).
    func actState(for c: ActCommand) async -> ActState
    /// cch-03: post the event. Called only after ActGuard said go.
    func perform(_ c: ActCommand) async
}

extension HelperSystem {
    public func overlay(_ c: OverlayCommand) async {}
    public func requestGrant(_ g: Grant) async {}
    public func actState(for c: ActCommand) async -> ActState {
        ActState(accessibility: false, locked: true, secureInput: false, frontBundle: nil, targetBundle: nil)
    }
    public func perform(_ c: ActCommand) async {}
}

/// The two macOS grants HiveOp ever asks for (ADR-0062).
public enum Grant: String, Sendable { case screen, accessibility }

public enum HelperError: Error {
    case captureFailed(String)
}

public struct CaptureArgs: Equatable {
    public let maxWidth: Int
    public let quality: Double
    public init(maxWidth: Int?, quality: Double?) {
        self.maxWidth = min(3840, max(160, maxWidth ?? 960))
        self.quality = min(1, max(0.1, quality ?? 0.5))
    }
}

/// One request line in, one reply line out. Never throws; every failure is
/// `{id, ok:false, reason}` with a fixed reason word.
public struct Handler: Sendable {
    public static let maxLineBytes = 16 * 1024
    let system: HelperSystem
    public init(system: HelperSystem) { self.system = system }

    public func handle(line: String) async -> String {
        guard line.utf8.count <= Self.maxLineBytes else { return Self.encode(["ok": false, "reason": "too-large"]) }
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
              let id = obj["id"] as? String, !id.isEmpty, id.count <= 64,
              let op = obj["op"] as? String
        else { return Self.encode(["ok": false, "reason": "bad-request"]) }

        var out: [String: Any]
        switch op {
        case "request":
            guard let g = (obj["grant"] as? String).flatMap(Grant.init(rawValue:)) else {
                out = ["ok": false, "reason": "bad-request"]
                break
            }
            await system.requestGrant(g)
            out = ["ok": true, "screen": system.screenGranted(), "accessibility": system.accessibilityGranted()]
        case "status":
            out = [
                "ok": true,
                "macos": system.macOSVersion(),
                "screen": system.screenGranted(),
                "accessibility": system.accessibilityGranted(),
                "capture": system.captureAvailable(),
            ]
        case "capture":
            out = await capture(CaptureArgs(maxWidth: obj["maxWidth"] as? Int, quality: obj["quality"] as? Double))
        case "act":
            if let c = ActCommand.parse(obj) {
                let state = await system.actState(for: c)
                let expected = (obj["expect"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                if let refusal = ActGuard.check(state, for: c) {
                    out = ["ok": false, "reason": refusal]
                } else if let expected, state.targetBundle != expected {
                    // The screen moved on since the model looked: never act on whatever is there now.
                    out = ["ok": false, "reason": "target-changed", "found": state.targetBundle ?? ""]
                } else {
                    await system.perform(c)
                    out = ["ok": true]
                }
            } else {
                out = ["ok": false, "reason": "bad-request"]
            }
        case "overlay":
            if let c = OverlayCommand.parse(obj) {
                await system.overlay(c)
                out = ["ok": true]
            } else {
                out = ["ok": false, "reason": "bad-request"]
            }
        default:
            out = ["ok": false, "reason": "unknown-op"]
        }
        out["id"] = id
        return Self.encode(out)
    }

    private func capture(_ a: CaptureArgs) async -> [String: Any] {
        guard system.captureAvailable() else { return ["ok": false, "reason": "unsupported"] }
        guard system.screenGranted() else { return ["ok": false, "reason": "not-granted"] }
        do {
            let jpeg = try await system.captureJPEG(maxWidth: a.maxWidth, quality: a.quality)
            return ["ok": true, "jpeg": jpeg.base64EncodedString()]
        } catch {
            return ["ok": false, "reason": "capture-failed"]
        }
    }

    static func encode(_ o: [String: Any]) -> String {
        let d = (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: d, as: UTF8.self)
    }
}
