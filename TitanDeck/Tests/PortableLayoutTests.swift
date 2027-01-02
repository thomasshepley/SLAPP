import XCTest
@testable import TitanDeck

/// Layouts other devices can read: the format number, and something to show
/// in place of Apple's symbols.
final class PortableLayoutTests: XCTestCase {
    private func json(_ value: some Encodable) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
    }

    /// As 0.51.1 wrote one: no version, no symbolFallback.
    private let old = ##"""
    {"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Show A","keyCount":15,"isBuiltInDefault":false,
     "orientation":"portraitClockwise","cueSlots":[],"pages":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FE","name":"Go","keys":[
       {"id":"6F9619FF-8B86-D011-B42D-00C04FC964FD","index":0,"label":"GO","colorHex":"#1E7D32","sfSymbol":"play.fill",
        "action":{"playbackGo":{"userNumber":3}},"pressedStyle":{"mode":"held","sfSymbol":"bolt.fill"}},
       {"id":"6F9619FF-8B86-D011-B42D-00C04FC964FC","index":1,"label":"1","colorHex":"#000000","action":{"keypadDigit":{"_0":1}}}]}]}
    """##

    func testLayoutsFromBeforeTheNumberStillLoad() throws {
        let read = try ProfileCoding.read(Data(old.utf8))
        XCTAssertEqual(read.reading.version, 0)
        XCTAssertFalse(read.reading.losesSomething)
        XCTAssertNil(read.reading.notice)
        let keys = read.profile.pages[0].keys
        XCTAssertEqual(keys.map(\.action), [.playbackGo(userNumber: 3), .keypadDigit(1)])
        XCTAssertEqual(keys[0].sfSymbol, "play.fill")
        XCTAssertNil(keys[0].symbolFallback, "nobody chose one")
        XCTAssertEqual(read.profile.orientation, .portraitClockwise)
    }

    func testWritesTheNumberAndAStandInForEverySymbol() throws {
        let profile = try json(ProfileCoding.read(Data(old.utf8)).profile)
        XCTAssertEqual(profile["version"] as? Int, 1)
        let pages = try XCTUnwrap(profile["pages"] as? [[String: Any]])
        let keys = try XCTUnwrap(pages[0]["keys"] as? [[String: Any]])
        XCTAssertEqual(keys[0]["symbolFallback"] as? String, "▶️")
        XCTAssertEqual((keys[0]["pressedStyle"] as? [String: Any])?["symbolFallback"] as? String, "⚡️")
        XCTAssertNil(keys[1]["symbolFallback"], "no symbol, nothing to stand in for")
    }

    /// Every symbol TitanDeck puts on a key itself, or offers in the editor.
    func testOurOwnSymbolsAllHaveAnEmoji() {
        let shipped = DeckProfile.makeDefault().pages.flatMap(\.keys).compactMap(\.sfSymbol)
        for symbol in Set(shipped + KeyInspectorView.symbols) {
            XCTAssertNotNil(SymbolFallback.emoji(for: symbol), symbol)
        }
    }

    func testPicksTheClosestName() {
        XCTAssertEqual(SymbolFallback.emoji(for: "play.circle.fill"), "▶️")
        XCTAssertEqual(SymbolFallback.emoji(for: "lightbulb.slash.fill"), "🌑")
        XCTAssertEqual(SymbolFallback.emoji(for: "lightbulb.fill"), "💡")
        XCTAssertEqual(SymbolFallback.emoji(for: "arrow.right.square"), "➡️")
        XCTAssertNil(SymbolFallback.emoji(for: "playground"), "whole words only")
    }

    func testAnUnknownSymbolIsAWordOnlyWhenTheKeyHasNoLabel() {
        XCTAssertEqual(KeyDefinition(index: 0, label: "", sfSymbol: "tortoise.fill").symbolStandIn, "TORTOISE")
        XCTAssertNil(KeyDefinition(index: 0, label: "SLOW", sfSymbol: "tortoise.fill").symbolStandIn)
        XCTAssertNil(KeyDefinition(index: 0, label: "").symbolStandIn)
    }

    func testAChosenStandInIsKept() throws {
        var key = KeyDefinition(index: 0, label: "GO", sfSymbol: "play.fill", symbolFallback: "FIRE",
                                pressedStyle: .init(sfSymbol: "stop.fill", symbolFallback: "HALT"))
        XCTAssertEqual(try JSONDecoder().decode(KeyDefinition.self, from: JSONEncoder().encode(key)), key)
        XCTAssertEqual(key.appearance(pressed: true).symbolStandIn, "HALT")
        key.pressedStyle = .init(sfSymbol: "stop.fill")
        XCTAssertEqual(key.appearance(pressed: true).symbolStandIn, "⏹️", "not the one chosen for play")
        XCTAssertEqual(SymbolFallback.clean("  A long word indeed "), "A long w")
        XCTAssertNil(SymbolFallback.clean("  "))
    }

    private func newer() throws -> Data {
        var profile = try json(ProfileCoding.read(Data(old.utf8)).profile)
        profile["version"] = 2
        var pages = try XCTUnwrap(profile["pages"] as? [[String: Any]])
        var keys = try XCTUnwrap(pages[0]["keys"] as? [[String: Any]])
        keys[1]["action"] = ["makeTea": ["sugars": 2]]
        pages[0]["keys"] = keys
        profile["pages"] = pages
        return try JSONSerialization.data(withJSONObject: profile)
    }

    func testANewerLayoutLoadsWithoutTheKeysItDoesntKnow() throws {
        let imported = try ProfileCoding.importing(newer())
        XCTAssertEqual(imported.profile.pages[0].keys.count, 2)
        XCTAssertEqual(imported.profile.pages[0].keys[1].label, "1")
        XCTAssertNil(imported.profile.pages[0].keys[1].action)
        XCTAssertEqual(imported.profile.pages[0].keys[0].action, .playbackGo(userNumber: 3))
        XCTAssertTrue(try XCTUnwrap(imported.notice).contains("1 key does something"))
        XCTAssertNil(try ProfileCoding.importing(Data(old.utf8)).notice)
    }

    func testTheSavedFileIsKeptBeforeItsWrittenOver() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Portable-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = ProfileStore(directory: directory)
        try Data(old.utf8).write(to: store.activeProfileURL)
        XCTAssertNotNil(store.load())
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.keptProfileURL.path), "nothing lost, nothing to keep")

        let data = try newer()
        try data.write(to: store.activeProfileURL)
        let profile = try XCTUnwrap(store.load())
        try store.save(profile)
        XCTAssertEqual(try Data(contentsOf: store.keptProfileURL), data)
        XCTAssertNotNil(store.load())
        XCTAssertEqual(try Data(contentsOf: store.keptProfileURL), data, "the saved one reads whole, so the copy stays")
    }
}
