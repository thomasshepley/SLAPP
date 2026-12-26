// Tests/TitanPatchCheckTests.swift
import XCTest
@testable import TitanDeck

final class TitanPatchCheckTests: XCTestCase {
    typealias Planned = TitanPatchCheck.Planned
    typealias Patched = TitanPatchCheck.Patched

    /// Spots of 39 channels from fixture ID 101: 13 to a universe, so 30 end at 3.118.
    private func recipe(_ count: Int, universe: Int = 1) -> ShowRecipe {
        var row = RigRow(maker: "Robe", model: "MegaPointe", mode: "Mode 1", channels: 39, label: "Spots")
        row.count = count
        row.firstID = 101
        row.universe = universe
        var recipe = ShowRecipe(name: "Test")
        recipe.add(row)
        return recipe
    }

    private func planned(_ count: Int = 30, universe: Int = 1) -> [Planned] {
        let recipe = recipe(count, universe: universe)
        return TitanPatchCheck.planned(recipe, plan: RigPlan(recipe))
    }

    /// The desk patched as planned, then changed light by light.
    private func desk(_ planned: [Planned], _ change: (inout Patched, Int) -> Void = { _, _ in }) -> [Patched] {
        planned.enumerated().map { index, light in
            var fixture = Patched(user: light.user, line: light.line, address: light.address, channels: 39,
                                  model: "Robin MegaPointe", mode: "Mode 1, 39 DMX")
            change(&fixture, index)
            return fixture
        }
    }

    func testThePlanInTitansTerms() {
        let recipe = recipe(30)
        let planned = TitanPatchCheck.planned(recipe, plan: RigPlan(recipe))
        XCTAssertEqual(planned.count, 30)
        XCTAssertEqual(planned[0], Planned(user: 101, title: "Spots", maker: "Robe", model: "MegaPointe", mode: "Mode 1",
                                           line: 1, address: 1, channels: 39, row: recipe.rows[0].id))
        XCTAssertEqual([planned[12].line, planned[12].address, planned[13].line, planned[13].address], [1, 469, 2, 1])
    }

    func testADeskPatchedAsPlannedMatches() {
        let check = TitanPatchCheck(planned: planned(), patched: desk(planned()))
        XCTAssertTrue(check.isMatch)
        XCTAssertEqual(check.verdict, "Titan's patch matches the plan: all 30 lights are at their planned addresses under their user numbers.")
        XCTAssertEqual(check.lines(.matched).map(\.text), ["Spots 101-130: 1.1 to 3.118."])
        for kind in TitanPatchCheck.Kind.allCases where kind != .matched { XCTAssertEqual(check.count(kind), 0, kind.rawValue) }
        XCTAssertNil(check.shift)
        XCTAssertEqual(check.clashes, [])
    }

    func testChannelsTitanDoesNotGiveAreNotHeldAgainstIt() {
        let check = TitanPatchCheck(planned: planned(), patched: desk(planned()) { fixture, _ in fixture.channels = nil })
        XCTAssertTrue(check.isMatch)
    }

    func testExtrasDoNotSpoilAMatch() {
        let hazer = Patched(user: 501, line: 6, address: 501, channels: 1, model: "Dimmer")
        let one = TitanPatchCheck(planned: planned(12), patched: desk(planned(12)) + [hazer])
        XCTAssertTrue(one.isMatch)
        XCTAssertEqual(one.verdict, "Titan's patch matches the plan: all 12 lights are at their planned addresses under their user numbers. Titan also has 1 that is not in the plan.")
        XCTAssertEqual(one.lines(.extra).map(\.text), ["Titan's 501 (Dimmer): not in the plan. At 6.501."])

        let two = TitanPatchCheck(planned: planned(12), patched: desk(planned(12)) + [hazer, Patched(user: 502, line: 6, address: 502, channels: 1, model: "Dimmer")])
        XCTAssertEqual(two.lines(.extra).map(\.text), ["Titan's 501-502 (Dimmer): not in the plan. First at 6.501, last at 6.502."])
        XCTAssertEqual(two.lines(.extra).map(\.count), [2])
    }

    func testNothingOnTheDesk() {
        let check = TitanPatchCheck(planned: planned(), patched: [])
        XCTAssertFalse(check.isMatch)
        XCTAssertEqual(check.verdict, "None of the plan's 30 lights are in Titan's list yet.")
        XCTAssertEqual(check.lines(.missing).map(\.text), ["Spots 101-130: not in Titan's list. Planned at 1.1 to 3.118."])
        XCTAssertEqual(TitanPatchCheck(planned: [], patched: desk(planned())).verdict, "There are no fixtures in the plan to check.")
    }

    func testUserNumbersThatWereNotSet() {
        // Titan numbered them itself, 1 to 30, at the planned addresses.
        let check = TitanPatchCheck(planned: planned(), patched: desk(planned()) { fixture, index in fixture.user = index + 1 })
        XCTAssertFalse(check.isMatch)
        XCTAssertEqual(check.count(.number), 30)
        XCTAssertEqual(check.count(.missing) + check.count(.extra), 0)
        XCTAssertEqual(check.verdict, "Every light is at its planned address, but all 30 are under another user number than the plan's.")
        XCTAssertEqual(check.lines(.number).map(\.text), ["Spots 101-130: at the planned addresses, but Titan's user numbers are 1-30."])
    }

    func testAWholeRowOnTheWrongLineIsSaidOnce() {
        // Line 2's lights then sit where line 1's are planned: user numbers decide.
        let check = TitanPatchCheck(planned: planned(), patched: desk(planned()) { fixture, _ in fixture.line += 1 })
        XCTAssertEqual(check.count(.line), 30)
        XCTAssertEqual(check.count(.missing) + check.count(.extra) + check.count(.number), 0)
        XCTAssertEqual(check.shift, TitanPatchCheck.Shift(lines: 1, addresses: 0))
        XCTAssertEqual(check.shiftNote, "Every light that is at another address or on another DMX line is out by the same amount: 1 DMX line higher on Titan than in the plan.")
        XCTAssertEqual(check.verdict, "0 of 30 lights match the plan: 30 on another DMX line.")
        XCTAssertEqual(check.lines(.line).map(\.text), ["Spots 101-130: on another DMX line (101 is at 2.1 on Titan, planned 1.1)."])
        XCTAssertFalse(check.looksCountedFromZero)
    }

    func testEachKindOfDifference() {
        let planned = planned(12)
        let patched = [
            Patched(user: 101, line: 1, address: 1, channels: 39), Patched(user: 102, line: 1, address: 40, channels: 39),
            Patched(user: 103, line: 1, address: 79, channels: 24, model: "Robin MegaPointe", mode: "Mode 2, 24 DMX"),
            Patched(user: 104, line: 1, address: 470), Patched(user: 105, line: 2, address: 157),
            Patched(user: 7, line: 1, address: 196, channels: 39), Patched(user: 900, line: 1, address: 235, channels: 1, model: "Dimmer"),
            Patched(user: 108, line: 1, address: 274),
        ]
        let check = TitanPatchCheck(planned: planned, patched: patched)
        XCTAssertEqual(check.items.prefix(12).map(\.kind),
                       [.matched, .matched, .channels, .address, .line, .number, .missing, .matched, .missing, .missing, .missing, .missing])
        XCTAssertEqual(check.items.last?.kind, .extra)
        XCTAssertEqual(check.items[6].inTheWay, 900)
        XCTAssertEqual(check.verdict, "3 of 12 lights match the plan: 5 missing, 1 on another DMX line, 1 at another address, 1 with another channel count, 1 under another user number. Titan also has 1 that is not in the plan.")
        XCTAssertEqual(check.lines(.missing).map(\.text), ["Spots 107: not in Titan's list. Planned at 1.235. Titan's 900 is on its channels.",
                                                           "Spots 109-112: not in Titan's list. Planned at 1.313 to 1.430."])
        XCTAssertEqual(check.lines(.line).map(\.text), ["Spots 105: at 2.157 on Titan, planned 1.157."])
        XCTAssertEqual(check.lines(.address).map(\.text), ["Spots 104: at 1.470 on Titan, planned 1.118."])
        XCTAssertEqual(check.lines(.channels).map(\.text), ["Spots 103: Titan has 24 channels, the plan has 39. Check the mode. Titan calls its mode Mode 2, 24 DMX."])
        XCTAssertEqual(check.lines(.number).map(\.text), ["Spots 106: at the planned address, but Titan's user number is 7."])
        XCTAssertEqual(check.lines(.extra).map(\.text), ["Titan's 900 (Dimmer): not in the plan. At 1.235."])
        XCTAssertEqual(check.lines(.matched).map(\.text), ["Spots 101-102: 1.1 to 1.40.", "Spots 108: 1.274."])
        XCTAssertNil(check.shift, "two that moved, by different amounts")
        XCTAssertEqual(check.clashes, [])
    }

    func testASwappedPairGoesByUserNumber() {
        let check = TitanPatchCheck(planned: planned(2), patched: [Patched(user: 101, line: 1, address: 40, channels: 39),
                                                                   Patched(user: 102, line: 1, address: 1, channels: 39)])
        XCTAssertEqual(check.items.map(\.kind), [.address, .address])
    }

    func testAListThatCountsFromZero() {
        let low = TitanPatchCheck(planned: planned(), patched: desk(planned()) { fixture, _ in fixture.address -= 1 })
        XCTAssertEqual(low.shift, TitanPatchCheck.Shift(lines: 0, addresses: -1))
        XCTAssertTrue(low.looksCountedFromZero)
        XCTAssertEqual(low.shiftNote, "Every light that is at another address or on another DMX line is out by the same amount: 1 address lower on Titan than in the plan. If this list came over CITP, don't repatch yet: TitanDeck Host has to guess whether Titan counts lines and addresses from 0 or from 1 there, and may have guessed wrong. Save a report on Titan and check again.")
        // The user's own rig has nothing on line 1: a list that counts lines from 0 reads every line one low.
        let lines = TitanPatchCheck(planned: planned(12, universe: 12), patched: desk(planned(12, universe: 12)) { fixture, _ in fixture.line -= 1 })
        XCTAssertTrue(lines.looksCountedFromZero)
        XCTAssertEqual(low.lines(.address).map(\.text), ["Spots 101-130: all 1 address lower on Titan than planned (101 is at 1.0, planned 1.1)."])
        // One that's right says the list counts as the plan does.
        let one = TitanPatchCheck(planned: planned(), patched: desk(planned()) { fixture, index in if index > 0 { fixture.address -= 1 } })
        XCTAssertFalse(one.looksCountedFromZero)
        let far = TitanPatchCheck(planned: planned(), patched: desk(planned()) { fixture, _ in fixture.address += 2 })
        XCTAssertFalse(far.looksCountedFromZero)
    }

    func testTitansOwnFixturesOnEachOther() {
        let check = TitanPatchCheck(planned: [], patched: [Patched(user: 1, line: 2, address: 1, channels: 20),
                                                           Patched(user: 2, line: 2, address: 20, channels: 20),
                                                           Patched(user: 3, line: 3, address: 20, channels: 20)])
        XCTAssertEqual(check.clashes.count, 1)
        XCTAssertTrue(check.clashes[0].hasPrefix("Titan's 1 and 2 look to share channels at 2.20."))
    }

    func testFixturesOnEachOtherFurtherAlongAndInAnyOrder() {
        // 1 covers 1-100: 2 sits inside it and 3 does too, though 2 lies between them.
        let fixtures = [Patched(user: 1, line: 1, address: 1, channels: 100),
                        Patched(user: 2, line: 1, address: 10, channels: 5),
                        Patched(user: 3, line: 1, address: 50, channels: 5)]
        let check = TitanPatchCheck(planned: [], patched: fixtures)
        XCTAssertEqual(check.clashes.map { String($0.prefix(48)) },
                       ["Titan's 1 and 2 look to share channels at 1.10. ", "Titan's 1 and 3 look to share channels at 1.50. "])
        XCTAssertEqual(TitanPatchCheck(planned: [], patched: fixtures.reversed()).clashes, check.clashes)
        // Two at one address, sizes unknown: said the same whichever comes first.
        let same = [Patched(user: 8, line: 2, address: 5), Patched(user: 7, line: 2, address: 5)]
        XCTAssertEqual(TitanPatchCheck(planned: [], patched: same).clashes, TitanPatchCheck(planned: [], patched: same.reversed()).clashes)
        XCTAssertEqual(TitanPatchCheck(planned: [], patched: same).clashes,
                       ["Titan's 7 and 8 look to share channels at 2.5. Titan parks a fixture when another is patched over it, so one of them may be parked, or the list may be out of date. Look in Patch View."])
        XCTAssertTrue(check.clashes.allSatisfy { $0.hasSuffix("so one of them may be parked, the list may be out of date, or a channel count TitanDeck Host has for them may be wrong. Look in Patch View.") })
    }

    func testTwoRowsWithOneNumberGoByWhereTitanHasIt() {
        // Spots 101-110 on line 1 and Washes 105-114 on line 2: the plan uses 105-110 twice.
        var spots = RigRow(maker: "Robe", model: "MegaPointe", mode: "Mode 1", channels: 39, label: "Spots")
        spots.count = 10; spots.firstID = 101; spots.universe = 1
        var washes = RigRow(maker: "Robe", model: "Spiider", mode: "Mode 1", channels: 20, label: "Washes")
        washes.count = 10; washes.firstID = 105; washes.universe = 2
        var recipe = ShowRecipe(name: "Twice")
        recipe.add(spots); recipe.add(washes)
        let planned = TitanPatchCheck.planned(recipe, plan: RigPlan(recipe))
        XCTAssertEqual(planned.count, 20)
        // Titan has the washes exactly as planned and no spots.
        let titan = planned.filter { $0.title == "Washes" }.map { Patched(user: $0.user, line: $0.line, address: $0.address, channels: 20) }
        let check = TitanPatchCheck(planned: planned, patched: titan)
        XCTAssertEqual(check.verdict, "10 of 14 lights match the plan: 4 missing.")
        XCTAssertEqual(check.count(.line), 0, "nothing is on another line: don't tell them to move the washes")
        XCTAssertEqual(check.lines(.missing).map(\.text), ["Spots 101-104: not in Titan's list. Planned at 1.1 to 1.118."])
    }

    func testAnotherModeWithTheSameChannelCountIsNamedForItsOwnLights() {
        let patched = desk(planned(3)) { fixture, index in
            fixture.channels = 24
            fixture.mode = index == 0 ? "Mode 2, 24 DMX" : "Mode 3, 24 DMX"
        }
        let lines = TitanPatchCheck(planned: planned(3), patched: patched).lines(.channels).map(\.text)
        guard lines.count == 2 else { return XCTFail("one line for each mode, not \(lines)") }
        XCTAssertTrue(lines[0].hasPrefix("Spots 101: ") && lines[0].contains("Mode 2, 24 DMX"))
        XCTAssertTrue(lines[1].hasPrefix("Spots 102-103: ") && lines[1].contains("Mode 3, 24 DMX"))
    }

    func testOneLightThatDoesNotMatchAndWhatTheShiftNoteCovers() {
        let one = TitanPatchCheck(planned: planned(1), patched: desk(planned(1)) { fixture, _ in fixture.address += 5 })
        XCTAssertEqual(one.verdict, "The plan's 1 light doesn't match: 1 at another address.")
        // Three moved the same way and one missing: the note speaks only for the moved ones.
        var patched = desk(planned(4)) { fixture, _ in fixture.address += 1 }
        patched.removeLast()
        let check = TitanPatchCheck(planned: planned(4), patched: patched)
        XCTAssertEqual(check.count(.missing), 1)
        XCTAssertEqual(check.shiftNote?.hasPrefix("Every light that is at another address or on another DMX line is out by the same amount:"), true)
        // An extra on a planned light's channels: its hint says only what's true of it.
        XCTAssertEqual(TitanPatchCheck.Kind.extra.hint, "These aren't counted against the match.")
        XCTAssertEqual(TitanPatchCheck.Kind.missing.hint?.contains("another user number (it would be listed under On Titan, not in the plan)"), true)
    }

    func testANumberUsedTwiceCountsOnce() {
        var twice = planned(2)
        twice.append(twice[0])
        let check = TitanPatchCheck(planned: twice, patched: desk(planned(2)) + [Patched(user: 101, line: 9, address: 9)])
        XCTAssertEqual(check.items.map(\.kind), [.matched, .matched])
    }

    func testNamesNeverCountAgainstAMatch() {
        let check = TitanPatchCheck(planned: planned(12), patched: desk(planned(12)) { fixture, _ in fixture.model = "Generic Dimmer" })
        XCTAssertTrue(check.isMatch, "numbers, addresses and channel counts all agree")
    }

    func testEveryKindHasItsWordsAndNoLongDash() {
        XCTAssertEqual(TitanPatchCheck.Kind.allCases.map(\.title),
                       ["Not in Titan's list", "On another DMX line", "At another address", "Another channel count", "Another user number",
                        "On Titan, not in the plan", "Where the plan puts them"])
        let words = TitanPatchCheck.Kind.allCases.compactMap(\.hint) + [TitanPatchReading.reportSteps]
        XCTAssertEqual(words.count, 7, "every kind but matched has a hint")
        for text in words { XCTAssertFalse(text.contains("\u{2014}") || text.contains("\u{2013}"), text) }
    }

    // MARK: From the Host (App/StarterTitanPatch.swift)

    func testTheHostsPatchAsTheStarterTakesIt() throws {
        let json = """
        {"source":"Titan over CITP (127.0.0.1)","written":"2026-12-26T14:03:11.1234567+00:00","read":"2026-12-26T14:03:12+00:00",
         "fixtures":[{"user":101,"model":"Robin MegaPointe","mode":"Mode 1, 39 DMX","universe":3,"address":40,"channels":39,"intensity":[0],"legend":"Spot 1"},
                     {"user":102,"model":null,"mode":null,"universe":3,"address":79,"channels":null,"intensity":null,"legend":null}],
         "personalities":21062,"problem":null,"folders":[]}
        """
        let patch = try HostAPI.decoder.decode(HostPatch.self, from: Data(json.utf8))
        let reading = TitanPatchReading(patch)
        XCTAssertEqual(reading.fixtures, [Patched(user: 101, line: 3, address: 40, channels: 39, model: "Robin MegaPointe", mode: "Mode 1, 39 DMX"),
                                          Patched(user: 102, line: 3, address: 79)])
        XCTAssertEqual(reading.source, "Titan over CITP (127.0.0.1)")
        XCTAssertEqual(reading.written, HostAPI.parseDate("2026-12-26T14:03:11.123Z"))

        // An older Host says no time, and a time that can't be read mustn't lose the patch.
        let older = try HostAPI.decoder.decode(HostPatch.self, from: Data(#"{"source":"Patch.csv","problem":"Odd","fixtures":[]}"#.utf8))
        XCTAssertNil(older.written)
        let odd = try HostAPI.decoder.decode(HostPatch.self, from: Data(#"{"source":"Patch.csv","written":"yesterday","problem":"Odd","fixtures":[]}"#.utf8))
        let report = TitanPatchReading(odd)
        XCTAssertNil(report.written)
        XCTAssertEqual(report.problem, "Odd")
        XCTAssertEqual(report.source, "Patch.csv")
    }
}
