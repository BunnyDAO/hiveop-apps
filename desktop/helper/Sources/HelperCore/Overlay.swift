import Foundation

/// HiveOp's brand accent, so control is always visibly HiveOp's (ADR-0062 §1).
public enum Brand {
    public static let accentHex: UInt32 = 0x00D4FF
}

/// What the overlay should do. Coordinates are global screen points with the
/// origin at the top-left of the main display (CoreGraphics), as computer-use
/// actions name them.
public enum OverlayCommand: Equatable, Sendable {
    case show(x: Double, y: Double, label: String?)
    /// A labelled box around a region (pointing: "here is the Share button").
    case box(x: Double, y: Double, w: Double, h: Double, label: String?)
    case move(x: Double, y: Double)
    case hide
    /// A short message on the screen, next to the HiveOp cursor or a target
    /// (owner 2026-12-18: "the text on the page to talk to me"). Anchored at
    /// (x, y) when given, else at the pointer. Stays `seconds`, or until the
    /// next message / `unsay`. Not removed by `hide` (a finished task's last
    /// words stay readable while the cursor goes away).
    case say(text: String, x: Double?, y: Double?, seconds: Double)
    case unsay

    static let maxLabel = 80
    static let maxSay = 240
    static let bound = 20_000.0

    public static func parse(_ o: [String: Any]) -> OverlayCommand? {
        switch o["action"] as? String {
        case "hide": return .hide
        case "unsay": return .unsay
        case "say":
            guard let raw = o["text"] as? String else { return nil }
            let text = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxSay))
            guard !text.isEmpty else { return nil }
            let at = (o["x"] == nil && o["y"] == nil) ? nil : point(o)
            if (o["x"] != nil || o["y"] != nil) && at == nil { return nil }
            let words = Double(text.split(whereSeparator: { $0 == " " }).count)
            var secs = max(2.5, words * 0.3 + 1.0)
            if let n = o["seconds"] as? NSNumber, !(o["seconds"] is String), n.doubleValue.isFinite { secs = n.doubleValue }
            return .say(text: text, x: at?.0, y: at?.1, seconds: min(max(secs, 0.5), 30))
        case "show":
            guard let (x, y) = point(o) else { return nil }
            let label = (o["label"] as? String).map { String($0.prefix(maxLabel)) }
            if o["w"] != nil || o["h"] != nil {
                guard let w = size(o["w"]), let h = size(o["h"]) else { return nil }
                return .box(x: x, y: y, w: w, h: h, label: label)
            }
            return .show(x: x, y: y, label: label)
        case "move":
            guard let (x, y) = point(o) else { return nil }
            return .move(x: x, y: y)
        default: return nil
        }
    }

    private static func size(_ v: Any?) -> Double? {
        guard let n = v as? NSNumber, !(v is String), n.doubleValue.isFinite, n.doubleValue >= 4, n.doubleValue <= bound else { return nil }
        return n.doubleValue
    }

    private static func point(_ o: [String: Any]) -> (Double, Double)? {
        guard let x = (o["x"] as? NSNumber)?.doubleValue, let y = (o["y"] as? NSNumber)?.doubleValue,
              o["x"] is NSNumber, !(o["x"] is String), x.isFinite, y.isFinite,
              abs(x) <= bound, abs(y) <= bound
        else { return nil }
        return (x, y)
    }
}
