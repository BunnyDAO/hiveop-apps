import Foundation

/// cch-03: the only things the helper can do to the Mac. Coordinates are
/// CoreGraphics global points (top-left of the main display).
public enum ActCommand: Equatable, Sendable {
    public enum Button: String, Sendable { case left, right }
    public enum Modifier: String, Sendable { case cmd, shift, option, control }

    case click(x: Double, y: Double, button: Button, count: Int)
    case move(x: Double, y: Double)
    case type(text: String)
    case key(key: String, modifiers: [Modifier])
    case scroll(x: Double, y: Double, dx: Int, dy: Int)

    static let maxText = 2000
    /// Named keys; single letters and digits are allowed too.
    public static let namedKeys: Set<String> = [
        "return", "tab", "escape", "delete", "forwarddelete", "space",
        "left", "right", "up", "down", "home", "end", "pageup", "pagedown",
    ]

    public static func parse(_ o: [String: Any]) -> ActCommand? {
        switch o["action"] as? String {
        case "click":
            guard let (x, y) = point(o) else { return nil }
            guard let button = Button(rawValue: (o["button"] as? String) ?? "left") else { return nil }
            let count = (o["count"] as? Int) ?? 1
            guard (1...2).contains(count) else { return nil }
            return .click(x: x, y: y, button: button, count: count)
        case "move":
            guard let (x, y) = point(o) else { return nil }
            return .move(x: x, y: y)
        case "type":
            guard let t = o["text"] as? String, !t.isEmpty, t.count <= maxText else { return nil }
            return .type(text: t)
        case "key":
            guard let k = (o["key"] as? String)?.lowercased(), isKey(k) else { return nil }
            let raw = (o["modifiers"] as? [String]) ?? []
            let mods = raw.compactMap(Modifier.init(rawValue:))
            guard mods.count == raw.count, mods.count <= 3 else { return nil }
            return .key(key: k, modifiers: mods)
        case "scroll":
            guard let (x, y) = point(o) else { return nil }
            let dx = (o["dx"] as? Int) ?? 0, dy = (o["dy"] as? Int) ?? 0
            guard abs(dx) <= 50, abs(dy) <= 50 else { return nil }
            return .scroll(x: x, y: y, dx: dx, dy: dy)
        default:
            return nil
        }
    }

    static func isKey(_ k: String) -> Bool {
        if namedKeys.contains(k) { return true }
        guard k.count == 1, let c = k.unicodeScalars.first else { return false }
        return CharacterSet.alphanumerics.contains(c) && c.isASCII
    }

    /// Typing and keys: secure input shields exactly these.
    public var isKeyboard: Bool {
        switch self {
        case .type, .key: return true
        case .click, .move, .scroll: return false
        }
    }

    var point: (Double, Double)? {
        switch self {
        case let .click(x, y, _, _), let .move(x, y), let .scroll(x, y, _, _): return (x, y)
        case .type, .key: return nil
        }
    }

    private static func point(_ o: [String: Any]) -> (Double, Double)? {
        guard o["x"] is NSNumber, o["y"] is NSNumber,
              let x = (o["x"] as? NSNumber)?.doubleValue, let y = (o["y"] as? NSNumber)?.doubleValue,
              x.isFinite, y.isFinite, abs(x) <= 20_000, abs(y) <= 20_000
        else { return nil }
        return (x, y)
    }
}

/// What the Mac looks like right before an event.
public struct ActState: Equatable, Sendable {
    public var accessibility: Bool
    public var locked: Bool
    public var secureInput: Bool
    /// The frontmost app.
    public var frontBundle: String?
    /// The app owning the window under the event's point (clicks, scrolls, moves).
    public var targetBundle: String?
    public init(accessibility: Bool, locked: Bool, secureInput: Bool, frontBundle: String?, targetBundle: String?) {
        self.accessibility = accessibility; self.locked = locked; self.secureInput = secureInput
        self.frontBundle = frontBundle; self.targetBundle = targetBundle
    }
}

/// ADR-0061 §6 / ADR-0062 §5: checked before EVERY event, not once per task.
public enum ActGuard {
    /// Apps where an event could run code as the user or touch secrets.
    public static let deniedBundles: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "dev.warp.Warp",
        "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.todesktop.230313mzl4w4u92", // Cursor
        "com.exafunction.windsurf", "dev.zed.Zed", "com.mitchellh.ghostty", "net.kovidgoyal.kitty", "io.alacritty",
        "io.hiveop.desktop", "com.apple.keychainaccess", "com.apple.systempreferences", "com.apple.Passwords",
        "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop", "com.lastpass.LastPass",
        "com.apple.ScriptEditor2", "com.apple.Automator",
    ]

    public static func denied(_ bundle: String?) -> Bool {
        guard let bundle else { return false }
        return deniedBundles.contains(bundle)
    }

    /// nil = go; otherwise the refusal word.
    public static func check(_ s: ActState, for c: ActCommand) -> String? {
        if !s.accessibility { return "not-granted" }
        if s.locked { return "locked" }
        if s.secureInput && c.isKeyboard { return "secure-input" }
        if denied(s.frontBundle) || denied(s.targetBundle) { return "denied-app" }
        return nil
    }
}
