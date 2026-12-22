import XCTest
@testable import TitanDeck

final class ConsoleLayoutTests: XCTestCase {
    func testArrangements() {
        // iPad across, iPhone Duo open (either way), folded, an iPhone.
        XCTAssertEqual(ConsoleLayout.arrangement(width: 1194, height: 760), .desk)
        XCTAssertEqual(ConsoleLayout.arrangement(width: 890, height: 620), .halves)
        XCTAssertEqual(ConsoleLayout.arrangement(width: 390, height: 700), .single)
        XCTAssertEqual(ConsoleLayout.arrangement(width: 620, height: 830), .single)
        // A phone on its side is too short for two halves of keys.
        XCTAssertEqual(ConsoleLayout.arrangement(width: 844, height: 320), .single)
        for a in [ConsoleLayout.Arrangement.single, .halves, .desk] {
            XCTAssertFalse(ConsoleLayout.leading(a).isEmpty)
            XCTAssertTrue(Set(ConsoleLayout.leading(a)).isDisjoint(with: ConsoleLayout.trailing(a)))
        }
    }

    func testKeypadIsSixAcrossWithNoRepeats() {
        for kind in ConsoleKind.allCases {
            let rows = ConsoleKeypad.rows(kind)
            var seen: Set<ConsoleKey> = []
            for row in rows {
                XCTAssertEqual(row.map(\.span).reduce(0, +), ConsoleKeypad.columns)
                for case let .key(key, _) in row {
                    XCTAssertTrue(seen.insert(key).inserted, "\(key) twice")
                    if kind == .ma3 { XCTAssertNotNil(key.ma3, "\(key) isn't on a grandMA3") }
                }
            }
            XCTAssertTrue(rows.joined().contains(.ma))
            XCTAssertTrue(seen.isSuperset(of: [.store, .please, .clear, .thru, .at, .n5]))
        }
        XCTAssertEqual(ConsoleKeypad.blocks(.ma3, width: 360, height: 700, spacing: 7).count, 1)
        XCTAssertEqual(ConsoleKeypad.blocks(.ma3, width: 800, height: 260, spacing: 7).map(\.count), [5, 5])
        XCTAssertEqual(ConsoleKeypad.keyHeight(space: 1000, rows: 10, spacing: 8), 64)
        XCTAssertEqual(ConsoleKeypad.keyHeight(space: 300, rows: 10, spacing: 8), 40)
    }

    func testWingBanks() {
        XCTAssertEqual(ConsoleWing.columns(width: 340), 4)
        XCTAssertEqual(ConsoleWing.columns(width: 390), 5)
        XCTAssertEqual(ConsoleWing.columns(width: 800), 10)
        XCTAssertEqual(ConsoleWing.columns(width: 1194), 15)
        XCTAssertEqual(ConsoleWing.bankStart(1, columns: 5), 1)
        XCTAssertEqual(ConsoleWing.bankStart(7, columns: 5), 6)
        XCTAssertEqual(ConsoleWing.next(1, columns: 5, by: 1), 6)
        XCTAssertEqual(ConsoleWing.next(1, columns: 5, by: -1), 1)
        XCTAssertEqual(ConsoleWing.next(86, columns: 5, by: 1), 86)
        let wide = ConsoleExecutors.Item(n: 201, name: "Act", width: 3)
        let items = [201: wide, 205: ConsoleExecutors.Item(n: 205, name: "B")]
        XCTAssertEqual(ConsoleWing.item(203, in: items)?.n, 201)
        XCTAssertNil(ConsoleWing.item(204, in: items))
        XCTAssertNil(ConsoleWing.item(206, in: items))
    }

    func testDialCountsWholeClicks() {
        var dial = ConsoleDial()
        XCTAssertEqual(dial.clicks(travel: 5), 0)
        XCTAssertEqual(dial.clicks(travel: 20), 2)
        XCTAssertEqual(dial.clicks(travel: 20), 0)
        XCTAssertEqual(dial.clicks(travel: 0), -2)
    }

    func testFaderMovesFromWhereItIs() {
        XCTAssertEqual(ConsoleFader.level(from: 50, travel: 0, height: 200), 50)
        XCTAssertEqual(ConsoleFader.level(from: 50, travel: 50, height: 200), 75)
        XCTAssertEqual(ConsoleFader.level(from: 98, travel: 3, height: 200), 100)
        XCTAssertEqual(ConsoleFader.level(from: 2, travel: -90, height: 200), 0)
        XCTAssertEqual(ConsoleFader.level(from: 40, travel: 9, height: 0), 40)
    }

    func testFeedback() {
        XCTAssertTrue(ConsoleFeedback.isError("Illegal command: Foo"))
        XCTAssertTrue(ConsoleFeedback.isError("Error : no such object"))
        XCTAssertFalse(ConsoleFeedback.isError("OK: Fixture 1 At 50"))
        XCTAssertFalse(ConsoleFeedback.isError("OK: Label Group 1 \"Error\""))
        XCTAssertEqual(ConsoleFeedback.words("OK: Fixture 1"), "Fixture 1")
    }

    func testEncoderReadouts() {
        var slot = ConsoleEncoders.Slot(n: 1, attribute: "Pan", readout: "Physical", value: 52.222, from: -225, to: 225)
        XCTAssertEqual(slot.text, "10.0\u{B0}")
        slot = ConsoleEncoders.Slot(n: 1, attribute: "Dimmer", readout: "Percent", value: 49.6)
        XCTAssertEqual(slot.text, "50%")
        slot.value = nil
        XCTAssertEqual(slot.text, "-")
        XCTAssertEqual(ConsoleEncoders.Slot(n: 2).text, "")
    }

    func testCommands() {
        XCTAssertEqual(ConsoleCommands.playback(.go, sequence: 4, on: .ma3), "Go+ Sequence 4")
        XCTAssertEqual(ConsoleCommands.playback(.back, sequence: 4, on: .ma2), "GoBack Sequence 4")
        XCTAssertEqual(ConsoleCommands.goTo(cue: "1.5", sequence: 2, on: .ma3), "Goto Sequence 2 Cue 1.5")
        XCTAssertEqual(ConsoleCommands.tap("Group", 3, waiting: "", on: .ma3), "Group 3")
        XCTAssertEqual(ConsoleCommands.tap("Group", 3, waiting: "Store ", on: .ma3), "Store Group 3")
        XCTAssertEqual(ConsoleCommands.tap("Preset 4", 5, waiting: "", on: .ma3), "At Preset 4.5")
        XCTAssertEqual(ConsoleCommands.tap("Preset 4", 5, waiting: "Update", on: .ma3), "Update Preset 4.5")
        XCTAssertEqual(ConsoleCommands.tap("Macro", 2, waiting: "", on: .ma3), "Go+ Macro 2")
        XCTAssertEqual(ConsoleCommands.tap("Macro", 2, waiting: "", on: .ma2), "Macro 2")
    }

    func testLatePressesAreDroppedButLettingGoIsNot() {
        XCTAssertEqual(ConsoleCommands.page(1, from: 3), "Page 4")
        XCTAssertEqual(ConsoleCommands.page(-1, from: 1), "Page 1")
        XCTAssertEqual(ConsoleCommands.page(1, from: 0), "Page +")
        let down = ConsoleRequest.executor(page: 1, number: 101, down: true)
        XCTAssertTrue(ConsolePress.mayGo(down, waited: 0.5))
        XCTAssertFalse(ConsolePress.mayGo(down, waited: 1.5))
        XCTAssertFalse(ConsolePress.mayGo(.key(.please), waited: 1.5))
        XCTAssertTrue(ConsolePress.mayGo(.executor(page: 1, number: 101, down: false), waited: 9))
        XCTAssertTrue(ConsolePress.mayGo(.ma(false), waited: 9))
        XCTAssertEqual(ConsolePress.queue(down), ConsolePress.queue(.executor(page: 1, number: 101, down: false)))
        XCTAssertEqual(ConsolePress.queue(.key(.store)), ConsolePress.queue(.command("Go+")))
        XCTAssertNotEqual(ConsolePress.queue(.key(.store)), ConsolePress.queue(down))
    }
}
