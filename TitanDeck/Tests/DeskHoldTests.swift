import XCTest
@testable import TitanDeck

final class DeskHoldTests: XCTestCase {
    private func levels(_ fixtures: [Int], _ known: [Int: Double]) -> Result<[Int: Double], DeskHold.Problem> {
        DeskHold.levels(for: fixtures) { known[$0] }
    }

    func testOneLevelGoesBackOnTheSelectionAsItIs() {
        let hold = DeskHold(fixtures: [101, 102], levels: [101: 0.5, 102: 0.5])
        XCTAssertEqual(hold.returnLines(selected: [102, 101]), [.init(selects: nil, keys: ["@", "5", "0", "enter"])])
    }

    func testSomethingElseSelectedNamesTheLights() {
        let hold = DeskHold(fixtures: [101], levels: [101: 0.05])
        XCTAssertEqual(hold.returnLines(selected: [102]),
                       [.init(selects: [101], keys: ["1", "0", "1", "@", "0", "5", "enter"])])
        XCTAssertEqual(hold.returnLines(selected: []).first?.selects, [101])
    }

    func testEachLightGoesBackToItsOwnLevel() {
        let hold = DeskHold(fixtures: [1, 2, 3], levels: [1: 0.3, 2: 0.8, 3: 0.3])
        XCTAssertNil(hold.uniform)
        XCTAssertEqual(hold.returnLines(selected: [1, 2, 3]), [
            .init(selects: [1, 3], keys: ["1", "and", "3", "@", "3", "0", "enter"]),
            .init(selects: [2], keys: ["2", "@", "8", "0", "enter"]),
        ])
    }

    func testLevelsToGoBackTo() {
        XCTAssertEqual(levels([1, 2], [1: 0.3, 2: 0.8]), .success([1: 0.3, 2: 0.8]))
        XCTAssertEqual(levels([1, 2], [1: 0.5, 2: 0.51]), .success([1: 0.5, 2: 0.5]), "readings that close are one level")
        XCTAssertEqual(levels([1, 2, 3], [1: 0.5, 2: 0.5]), .success([1: 0.5, 2: 0.5, 3: 0.5]))
        XCTAssertEqual(levels([1, 2, 3], [1: 0.3, 2: 0.8]), .failure(.unknownLevel), "no telling what 3 was at")
        XCTAssertEqual(levels([1], [:]), .failure(.unknownLevel))
        let many = Array(1 ... 40)
        XCTAssertEqual(levels(many, Dictionary(uniqueKeysWithValues: many.map { ($0, Double($0) / 50) })), .failure(.tooManyLevels))
    }

    func testKeptUntilTheLightsAreBack() {
        let now = Date()
        var hold = DeskHold(fixtures: [101], levels: [101: 0.5])
        XCTAssertFalse(hold.isOwed)
        hold.letGo(now: now)
        XCTAssertFalse(hold.isOwed, "on its way")
        hold.returnFailed()
        XCTAssertTrue(hold.isOwed)
        XCTAssertTrue(hold.isWorthReturning(now: now.addingTimeInterval(60)))
        XCTAssertFalse(hold.isWorthReturning(now: now.addingTimeInterval(600)))
        hold.pressAgain()
        XCTAssertFalse(hold.isOwed)
        XCTAssertEqual(hold.generation, 1)
        XCTAssertEqual(hold.uniform, 0.5, "pressed again at 0%, it still goes back to 50%")
        hold.set(0.8, for: [101, 102])
        XCTAssertEqual(hold.levels, [101: 0.8])
    }

    func testARefusedLevelNeverWas() {
        var pending = PendingLevels()
        let first = pending.add(0.8, for: [101, 102])
        let second = pending.add(0.9, for: [101])
        XCTAssertEqual(pending.level(of: 101), 0.9, "the newest")
        XCTAssertEqual(pending.level(of: 102), 0.8)
        pending.answered(second)
        XCTAssertEqual(pending.level(of: 101), 0.8)
        XCTAssertEqual(pending.answered(first)?.level, 0.8)
        XCTAssertNil(pending.answered(first))
        XCTAssertNil(pending.level(of: 101))
    }

    func testAnEarlierSelectionComingBackLateIsStale() {
        let now = Date()
        var echoes = SelectionEchoes()
        let first = echoes.expect([101], now: now)
        echoes.landed(first, now: now)
        let second = echoes.expect([102], now: now)
        XCTAssertTrue(echoes.isWaiting)
        XCTAssertFalse(echoes.isLatest(first))
        XCTAssertTrue(echoes.isStale([101], now: now.addingTimeInterval(1)))
        XCTAssertFalse(echoes.isStale([102], now: now.addingTimeInterval(1)))
        XCTAssertFalse(echoes.isStale([300], now: now.addingTimeInterval(1)), "the operator's own")
        echoes.landed(second, now: now.addingTimeInterval(1))
        XCTAssertFalse(echoes.isWaiting)
        XCTAssertFalse(echoes.isStale([101], now: now.addingTimeInterval(10)), "long after, it's the desk's")
    }

    func testLightsPutBackByNumberNeverCountAsTheSelection() {
        let now = Date()
        var echoes = SelectionEchoes()
        let wanted = echoes.expect([102], now: now)
        let passing = echoes.expect([101], passing: true, now: now)
        echoes.landed(passing, now: now)
        XCTAssertTrue(echoes.isLatest(wanted))
        XCTAssertTrue(echoes.isStale([101], now: now))
        echoes.failed(passing)
        XCTAssertFalse(echoes.isStale([101], now: now))
    }
}

/// Hold for 0% on the deck itself: its release always goes out, once.
@MainActor
final class HeldFlashTests: XCTestCase {
    private static let hold = 7, menu = 13

    private func deckOnQuickKeys() throws -> (deck: DeckSessionController, sent: () -> [TitanAction]) {
        let profile = DeckProfile.makeDefault()
        let deck = DeckSessionController(profile: profile)
        let box = Sent()
        deck.onAction = { action, _ in box.actions.append(action) }
        deck.selectTyped([101])
        deck.showPage(try XCTUnwrap(DeckFlow.quickKeysPageIndex(in: profile)))
        XCTAssertEqual(deck.displayedKey(at: Self.hold)?.action, .flashSelection)
        return (deck, { box.actions })
    }

    private final class Sent { var actions: [TitanAction] = [] }
    private let down = TitanAction.dimmerFlash(down: true, seconds: nil)
    private let up = TitanAction.dimmerFlash(down: false, seconds: nil)

    func testReleaseAfterThePageChanged() throws {
        let (deck, sent) = try deckOnQuickKeys()
        deck.pressOnScreenKey(Self.hold, pressed: true)
        deck.pressOnScreenKey(Self.menu, pressed: true)
        deck.pressOnScreenKey(Self.menu, pressed: false)
        XCTAssertNotEqual(deck.displayedKey(at: Self.hold)?.action, .flashSelection, "another page")
        deck.pressOnScreenKey(Self.hold, pressed: false)
        XCTAssertEqual(sent(), [down, up])
    }

    func testReleasedByTheDeckItselfOnlyOnce() throws {
        let (deck, sent) = try deckOnQuickKeys()
        deck.pressOnScreenKey(Self.hold, pressed: true)
        deck.releaseHeldFlash()
        deck.pressOnScreenKey(Self.hold, pressed: false)
        deck.releaseHeldFlash()
        XCTAssertEqual(sent(), [down, up])
    }

    func testARefusedLineKeepsTheOneBeingTyped() throws {
        let (deck, _) = try deckOnQuickKeys()
        deck.showPage(try XCTUnwrap(DeckFlow.keypadPageIndex(in: deck.profile)))
        deck.pressOnScreenKey(0, pressed: true)
        deck.restoreSelection([])
        XCTAssertEqual(deck.selectedFixtures, [])
        deck.pressOnScreenKey(11, pressed: true)
        XCTAssertEqual(deck.selectedFixtures, [1], "the 1 was still on the line")
    }
}
