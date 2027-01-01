import XCTest
@testable import TitanDeck

/// The cart's screen (`TitanDeckPi`) reads these names, so they can't change here alone.
final class CartKeysTests: XCTestCase {
    func testWritesWhatTheCartReads() throws {
        let keys = CartKeys(profile: .makeDefault(), groupSets: DeckGroups.Settings(),
                            flashFadeRules: [FlashFadeRule(from: 1, to: 99, seconds: 5)], heldColour: "#FFB300")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(keys)) as? [String: Any])
        XCTAssertEqual(json["heldColour"] as? String, "#FFB300")
        XCTAssertEqual((json["groupSets"] as? [String: Any])?["firstPage"] as? Int, 2)
        XCTAssertEqual((json["flashFadeRules"] as? [[String: Any]])?.first?["seconds"] as? Double, 5)

        let profile = try XCTUnwrap(json["profile"] as? [String: Any])
        XCTAssertEqual(profile["keyCount"] as? Int, 15)
        XCTAssertNotNil(profile["orientation"] as? String)
        let pages = try XCTUnwrap(profile["pages"] as? [[String: Any]])
        let first = try XCTUnwrap((pages.first?["keys"] as? [[String: Any]])?.first { $0["label"] as? String == "1" })
        XCTAssertEqual(((first["action"] as? [String: Any])?["keypadDigit"] as? [String: Any])?["_0"] as? Int, 1)
    }
}
