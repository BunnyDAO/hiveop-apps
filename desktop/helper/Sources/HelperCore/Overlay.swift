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
    case move(x: Double, y: Double)
    case hide

    static let maxLabel = 80
    static let bound = 20_000.0

    public static func parse(_ o: [String: Any]) -> OverlayCommand? {
        switch o["action"] as? String {
        case "hide": return .hide
        case "show":
            guard let (x, y) = point(o) else { return nil }
            let label = (o["label"] as? String).map { String($0.prefix(maxLabel)) }
            return .show(x: x, y: y, label: label)
        case "move":
            guard let (x, y) = point(o) else { return nil }
            return .move(x: x, y: y)
        default: return nil
        }
    }

    private static func point(_ o: [String: Any]) -> (Double, Double)? {
        guard let x = (o["x"] as? NSNumber)?.doubleValue, let y = (o["y"] as? NSNumber)?.doubleValue,
              o["x"] is NSNumber, !(o["x"] is String), x.isFinite, y.isFinite,
              abs(x) <= bound, abs(y) <= bound
        else { return nil }
        return (x, y)
    }
}
