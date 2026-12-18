import Foundation

/// The spoken cue that wakes HiveOp: "HiveOp" or "Hey HiveOp" (owner 2026-12-18).
/// Apple's recognizer writes it many ways ("hive op", "Hive-Op", "hiveop",
/// "high VOP"), so match the sound, not one spelling. Pure: the listener feeds
/// it each partial transcript.
public enum WakePhrase {
    /// What a transcript holds after normalizing: did it say the cue, and what came after it.
    public struct Hit: Equatable {
        public let rest: String
        public init(rest: String) { self.rest = rest }
    }

    // "hive op" / "hiveop" / "hive-op" / "hive up" / "high v op" / "hi vop", optionally after "hey"/"hi"/"ok".
    private static let pattern = try! NSRegularExpression(
        pattern: #"(?:\b(?:hey|hi|ok|okay)\s+)?\b(?:hive\s*-?\s*op|hive\s+up|hi\s*-?\s*v\s*op|high\s*-?\s*v\s*op|hyv\s*op)\b[\s,.!?:;-]*"#,
        options: [.caseInsensitive]
    )

    /// The LAST cue in the transcript and the words after it, or nil.
    public static func find(in transcript: String) -> Hit? {
        let ns = transcript as NSString
        let matches = pattern.matches(in: transcript, range: NSRange(location: 0, length: ns.length))
        guard let m = matches.last else { return nil }
        let after = ns.substring(from: m.range.location + m.range.length)
        let rest = after.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        return Hit(rest: rest)
    }
}
