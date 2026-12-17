/// mlv-01: one active display, as the helper reports it. Frame in global
/// points (origin top-left of the main display), the same space `act` uses.
public struct DisplayInfo: Sendable, Equatable {
    public var id: UInt32
    public var name: String
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var main: Bool
    public init(id: UInt32, name: String, x: Double, y: Double, width: Double, height: Double, main: Bool) {
        self.id = id; self.name = name; self.x = x; self.y = y; self.width = width; self.height = height; self.main = main
    }

    var json: [String: Any] {
        ["id": Int(id), "name": String(name.prefix(80)), "x": x, "y": y, "width": width, "height": height, "main": main]
    }

    /// Main first, then left to right, then top to bottom: the order the phone's chips show.
    public static func ordered(_ ds: [DisplayInfo]) -> [DisplayInfo] {
        ds.sorted { a, b in
            if a.main != b.main { return a.main }
            if a.x != b.x { return a.x < b.x }
            return a.y < b.y
        }
    }
}
