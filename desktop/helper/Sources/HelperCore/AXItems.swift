import Foundation

/// The front window as text (owner 2026-12-18 "#1"): the buttons, fields, links
/// and labels the Mac's accessibility tree reports, with where they are, so a
/// cheap model can pick "the Submit button" without a screenshot. Coordinates
/// are global screen points, top-left origin (as `act` takes them).
public struct AXItem: Equatable, Sendable {
    public let role: String
    public let label: String
    public let value: String?
    public let x: Double, y: Double, w: Double, h: Double

    public init(role: String, label: String, value: String?, x: Double, y: Double, w: Double, h: Double) {
        self.role = role; self.label = label; self.value = value
        self.x = x; self.y = y; self.w = w; self.h = h
    }

    /// The roles worth naming, as short words. Everything else is skipped.
    public static let roles: [String: String] = [
        "AXButton": "button", "AXLink": "link", "AXTextField": "field", "AXTextArea": "textarea",
        "AXSearchField": "search", "AXCheckBox": "checkbox", "AXRadioButton": "radio", "AXPopUpButton": "popup",
        "AXMenuButton": "menu", "AXComboBox": "combo", "AXTabButton": "tab", "AXMenuItem": "menuitem",
        "AXStaticText": "text", "AXHeading": "heading", "AXImage": "image", "AXCell": "cell",
        "AXDisclosureTriangle": "disclosure", "AXSlider": "slider", "AXIncrementor": "stepper",
    ]

    static let maxLabel = 80

    /// Visible, named, deduped, reading order (top to bottom, left to right),
    /// interactive items first when there are too many. Pure.
    public static func compact(_ items: [AXItem], within frame: (x: Double, y: Double, w: Double, h: Double)?, max: Int) -> [AXItem] {
        var seen = Set<String>()
        var out: [AXItem] = []
        for it in items {
            guard it.w >= 2, it.h >= 2 else { continue }
            if let f = frame {
                let cx = it.x + it.w / 2, cy = it.y + it.h / 2
                guard cx >= f.x, cx <= f.x + f.w, cy >= f.y, cy <= f.y + f.h else { continue }
            }
            let label = it.label.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
            let isField = ["field", "textarea", "search", "combo"].contains(it.role)
            if label.isEmpty && !isField { continue }
            if (it.role == "text" || it.role == "image" || it.role == "cell") && label.count < 2 { continue }
            let key = "\(it.role)|\(label)|\(Int(it.x / 4))|\(Int(it.y / 4))"
            if seen.contains(key) { continue }
            seen.insert(key)
            out.append(AXItem(role: it.role, label: String(label.prefix(maxLabel)), value: it.value.map { String($0.prefix(60)) },
                              x: it.x.rounded(), y: it.y.rounded(), w: it.w.rounded(), h: it.h.rounded()))
        }
        let passive: Set<String> = ["text", "heading", "image", "cell"]
        if out.count > max {
            let act = out.filter { !passive.contains($0.role) }
            let rest = out.filter { passive.contains($0.role) }
            out = Array(act.prefix(max)) + Array(rest.prefix(Swift.max(0, max - act.count)))
        }
        return out.sorted { abs($0.y - $1.y) > 6 ? $0.y < $1.y : $0.x < $1.x }
    }

    public var json: [String: Any] {
        var o: [String: Any] = ["r": role, "l": label, "x": x, "y": y, "w": w, "h": h]
        if let value, !value.isEmpty { o["v"] = value }
        return o
    }
}

/// What `ax` answers: the front app and its window's items.
public struct AXSnapshot: Sendable {
    public let app: String
    public let bundle: String
    public let items: [AXItem]
    public init(app: String, bundle: String, items: [AXItem]) { self.app = app; self.bundle = bundle; self.items = items }
}

/// One window of an app (helper `windows`): its title and the labels of its
/// toolbar buttons — in Chrome that is where "Incognito" or the profile name shows.
public struct AppWindow: Equatable, Sendable {
    public let index: Int
    public let title: String
    public let main: Bool
    public let minimized: Bool
    public let toolbar: [String]
    public init(index: Int, title: String, main: Bool, minimized: Bool, toolbar: [String]) {
        self.index = index; self.title = title; self.main = main; self.minimized = minimized; self.toolbar = toolbar
    }
    public var json: [String: Any] {
        ["i": index, "title": String(title.prefix(120)), "main": main, "minimized": minimized, "toolbar": toolbar.map { String($0.prefix(60)) }]
    }
}
