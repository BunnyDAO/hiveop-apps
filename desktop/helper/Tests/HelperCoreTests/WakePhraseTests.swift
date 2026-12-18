import XCTest
@testable import HelperCore

final class WakePhraseTests: XCTestCase {
    func testCueAloneWakes() {
        XCTAssertEqual(WakePhrase.find(in: "HiveOp"), .init(rest: ""))
        XCTAssertEqual(WakePhrase.find(in: "Hey hive op"), .init(rest: ""))
        XCTAssertEqual(WakePhrase.find(in: "hive-op."), .init(rest: ""))
    }
    func testWordsAfterTheCueAreTheCommand() {
        XCTAssertEqual(WakePhrase.find(in: "HiveOp, open Chrome"), .init(rest: "open Chrome"))
        XCTAssertEqual(WakePhrase.find(in: "hey Hive Op open slack"), .init(rest: "open slack"))
        XCTAssertEqual(WakePhrase.find(in: "high VOP where is the Wi-Fi menu?"), .init(rest: "where is the Wi-Fi menu"))
    }
    func testOtherSpeechDoesNotWake() {
        XCTAssertNil(WakePhrase.find(in: "the bees went back to the hive"))
        XCTAssertNil(WakePhrase.find(in: "open Chrome"))
        XCTAssertNil(WakePhrase.find(in: "archive operations"))
    }
    func testLastCueWins() {
        XCTAssertEqual(WakePhrase.find(in: "hive op stop. hive op open mail"), .init(rest: "open mail"))
    }
}
