// Tests/TitanSheetTests.swift
import XCTest
@testable import TitanDeck

final class TitanSheetTests: XCTestCase {
    typealias Hardware = TitanSheet.Hardware

    private func row(_ maker: String, _ model: String, _ mode: String, _ channels: Int, _ label: String,
                     count: Int, firstID: Int, universe: Int, address: Int? = nil) -> RigRow {
        var row = RigRow(maker: maker, model: model, mode: mode, channels: channels, label: label)
        row.count = count
        row.firstID = firstID
        row.universe = universe
        row.address = address
        return row
    }

    /// The TV & Film universes with six soft lights on a cable and eight tubes on wireless.
    private func studioB() -> ShowRecipe {
        var recipe = ShowRecipe(name: "Studio B")
        recipe.bands = RigBand.tvAndFilm
        recipe.fillBands()
        recipe.add(row("ARRI", "SkyPanel S60-C", "CCT & RGBW 8 bit", 12, "Softs", count: 6, firstID: 101, universe: 1))
        recipe.add(row("Astera", "Titan Tube", "Mode 94 D CCT GM CRO RGB S", 8, "Tubes", count: 8, firstID: 201, universe: 11))
        return recipe
    }

    /// Two lines and no bands: lights on lines 1 and 11 only.
    private func twoLines() -> ShowRecipe {
        var recipe = ShowRecipe(name: "Two")
        recipe.add(row("Generic", "Dimmer", "Dimmer", 1, "Dims", count: 24, firstID: 1, universe: 1))
        recipe.add(row("Astera", "Titan Tube", "Mode 94", 8, "Tubes", count: 4, firstID: 201, universe: 11))
        return recipe
    }

    private func lines(_ recipe: ShowRecipe) -> [TitanSheet.Line] { TitanSheet.lines(RigPlan(recipe)) }

    // MARK: The whole sheet

    func testTheSheetForStudioBOnAT3() {
        XCTAssertEqual(TitanSheet.sheet(studioB(), hardware: .t3).text, Self.studioBOnAT3 + "\n")
    }

    func testTheSheetIsPlainText() {
        for recipe in [studioB(), twoLines()] {
            for hardware in [nil] + Hardware.allCases.map(Optional.some) {
                let sheet = TitanSheet.sheet(recipe, hardware: hardware)
                for bad in ["\u{2014}", "\u{2013}", "\u{2018}", "\u{2019}", "\u{201C}", "\u{201D}", "\u{2026}", "\t"] {
                    XCTAssertFalse(sheet.text.contains(bad), "\(hardware?.title ?? "none"): \(bad)")
                }
                for step in sheet.sections.flatMap(\.steps) {
                    XCTAssertTrue(step.text.hasSuffix(".") || step.text.hasSuffix(":"), step.text)
                }
            }
        }
    }

    // MARK: Hardware

    func testTheHardwareTable() {
        // System limit, onboard processing limit, XLR outputs: Avolites' 19.0 manual.
        let table: [(Hardware, Int, Int?, Int)] = [
            (.t1, 1, 1, 1), (.t2, 2, 2, 2), (.t3, 16, 16, 4), (.titanMobile, 64, 16, 4), (.editorKey, 1, nil, 0),
            (.quartz, 64, 16, 4), (.tigerTouch2, 64, 16, 4), (.arena, 64, 16, 8), (.sapphireTouch, 64, 16, 8),
            (.d3Small, 8, 8, 4), (.d3Core, 16, 16, 4), (.d3Large, 24, 24, 4),
            (.d7Small, 64, 32, 4), (.d7Large, 64, 32, 8), (.d9, 64, 32, 8),
        ]
        XCTAssertEqual(table.map(\.0), Hardware.allCases)
        for (hardware, limit, onboard, xlr) in table {
            XCTAssertEqual(hardware.systemLimit, limit, hardware.title)
            XCTAssertEqual(hardware.onboard, onboard, hardware.title)
            XCTAssertEqual(hardware.xlr, xlr, hardware.title)
        }
        // Saved in UserDefaults, so these never change.
        XCTAssertEqual(Hardware.allCases.map(\.rawValue),
                       ["t1", "t2", "t3", "titanMobile", "editorKey", "quartz", "tigerTouch2", "arena", "sapphireTouch",
                        "d3-010", "d3-core", "d3-110", "d7-215", "d7-330", "d9"])
    }

    func testMoreLinesThanTheHardwareOutputs() {
        let lines = lines(studioB())
        XCTAssertEqual(TitanSheet.limitNote(.t1, lines: lines),
                       "T1 outputs 1 DMX line and this plan sets up 17. Titan's manual says only the lowest-numbered lines are output: the others keep their patch and send nothing. The lights are on 2 lines, so some of them won't light.")
        XCTAssertEqual(TitanSheet.limitNote(.t2, lines: lines),
                       "T2 outputs 2 DMX lines and this plan sets up 17. Titan's manual says only the lowest-numbered lines are output: the others keep their patch and send nothing. The lights are on lines 1 and 11: few enough, but the manual doesn't say whether the empty lines below them count. To be sure, patch on lines 1-2.")
        XCTAssertEqual(TitanSheet.limitNote(.d3Small, lines: lines)?.hasPrefix("D3-010 outputs 8 DMX lines and this plan sets up 17."), true)
        for hardware in [Hardware.d3Large, .titanMobile, .arena, .d9] { XCTAssertNil(TitanSheet.limitNote(hardware, lines: lines), hardware.title) }
    }

    func testALineCountsByItsNumberNotByHowManyThereAre() {
        // Two lines, but one of them is line 11: the manual doesn't say, so neither does the sheet.
        let lines = lines(twoLines())
        XCTAssertEqual(TitanSheet.limitNote(.t2, lines: lines),
                       "T2 outputs 2 DMX lines, and this plan's lines go up to 11. Titan's manual says only the lowest-numbered lines are output: the others keep their patch and send nothing. The lights are on lines 1 and 11: few enough, but the manual doesn't say whether the empty lines below them count. To be sure, patch on lines 1-2.")
        XCTAssertNil(TitanSheet.limitNote(.t3, lines: lines), "line 11 is one of a new show's 16")
        XCTAssertEqual(TitanSheet.notes(.d3Core, lines: lines), [])
    }

    func testMoreLinesThanItProcessesItself() {
        let lines = lines(studioB())
        XCTAssertEqual(TitanSheet.processingNote(.titanMobile, lines: lines),
                       "Titan Mobile processes 16 DMX lines itself. A new show's 16 lines and this plan's make 17. Avolites' manual says to add a TNP (TitanNet Processing node) for more, and that the DMX Overview tab shows a warning. It doesn't say whether the extra lines still output without one.")
        for hardware in [Hardware.t3, .t1, .editorKey, .d3Large, .d7Small, .d9] { XCTAssertNil(TitanSheet.processingNote(hardware, lines: lines), hardware.title) }
        XCTAssertNil(TitanSheet.processingNote(.titanMobile, lines: self.lines(twoLines())), "16 lines is what it processes")
    }

    func testMoreLinesOnXLRThanItHasOutputs() {
        let lines = lines(studioB())
        XCTAssertEqual(TitanSheet.xlrNote(.titanMobile, lines: lines),
                       "Titan Mobile has 4 XLR outputs and the plan puts 6 lines on XLR, so lines 5 and 6 get none. The plan also sends them over the network.")
        XCTAssertEqual(TitanSheet.xlrNote(.editorKey, lines: lines),
                       "Titan Go with an Editor AvoKey has no XLR outputs, so lines 1-6 get none. The plan also sends them over the network.")
        XCTAssertNil(TitanSheet.xlrNote(.arena, lines: lines))
        // A line with nothing but XLR in the plan.
        var recipe = studioB()
        recipe.universes = recipe.universes.map { universe in
            var universe = universe
            if universe.number == 6 { universe.network = .none }
            return universe
        }
        XCTAssertEqual(TitanSheet.xlrNote(.t3, lines: self.lines(recipe)),
                       "T3 has 4 XLR outputs and the plan puts 6 lines on XLR, so lines 5 and 6 get none. Line 6 has no network output in the plan either.")
    }

    func testHardwareChosenOrNot() {
        let lines = lines(studioB())
        XCTAssertEqual(TitanSheet.hardwareNotes(lines, hardware: .d9), [
            "The plan sets up 17 DMX lines (1-17), 6 of them on XLR. Lights are on lines 1 and 11.",
            "D9: 64 DMX lines and 8 XLR outputs by Avolites' manual, enough for all of it.",
        ])
        XCTAssertEqual(TitanSheet.hardwareNotes(lines, hardware: nil), [
            "The plan sets up 17 DMX lines (1-17), 6 of them on XLR. Lights are on lines 1 and 11.",
            "Output fewer DMX lines than it may need: T1 (1), T2 (2), T3 (16), Titan Go with an Editor AvoKey (1), D3-010 (8), D3 Core (16).",
            "Process fewer lines themselves than a new show with this plan has, so Avolites' manual says to add a TNP: Titan Mobile (16), Quartz (16), Tiger Touch 2 (16), Arena (16), Sapphire Touch (16).",
            "Have fewer XLR outputs than the 6 the plan uses: T1 (1), T2 (2), T3 (4), Titan Mobile (4), Titan Go with an Editor AvoKey (0), Quartz (4), Tiger Touch 2 (4), D3-010 (4), D3 Core (4), D3-110 (4), D7-215 (4).",
            "Choose what Titan runs on in TitanDeck's Titan sheet for what that means for this plan.",
        ])
        // One line, nothing on XLR: every Titan does it.
        var small = ShowRecipe(name: "One")
        small.add(row("Astera", "Titan Tube", "Mode 94", 8, "Tubes", count: 4, firstID: 101, universe: 1))
        XCTAssertEqual(TitanSheet.hardwareNotes(self.lines(small), hardware: nil), [
            "The plan sets up 1 DMX line (1). Lights are on line 1.",
            "By the figures in Avolites' manual, every Titan in TitanDeck's list outputs all of it.",
        ])
        XCTAssertEqual(TitanSheet.hardwareNotes(self.lines(small), hardware: .editorKey).last,
                       "Titan Go with an Editor AvoKey: 1 DMX line and no XLR outputs by Avolites' manual, enough for all of it.")
        XCTAssertEqual(TitanSheet.hardwareNotes([], hardware: .t1), [])
    }

    // MARK: Lines

    func testLinesAndHowTheyLeaveTheDesk() {
        let runs = TitanSheet.runs(lines(studioB()))
        XCTAssertEqual(runs.map { "\($0.title): \($0.ways). \($0.feeds)." }, [
            "Lines 1-6: XLR and sACN 1-6. Wired DMX + sACN.",
            "Lines 7-10: sACN 7-10. Wired sACN.",
            "Lines 11-17: sACN 11-17. Wireless CRMX, CRMX transmitter.",
        ])
        var recipe = twoLines()
        recipe.universes = recipe.universes.map { universe in
            var universe = universe
            if universe.number == 11 {
                universe.output = .artnet
                universe.link = .wireless
            } else {
                universe.outputNumber = 21
            }
            return universe
        }
        let steps = TitanSheet.lineSteps(lines(recipe), sets: true, groups: "step 4").map(\.text)
        XCTAssertEqual(TitanSheet.lineSteps(lines(recipe), sets: true)[0].list,
                       ["Line 1: sACN 21. Wired.", "Line 11: Art-Net 10 as the plan counts it, from 0. Wireless."])
        XCTAssertTrue(steps.contains("Line 1 doesn't go out under its own number. For each: take the sACN output off the line with its X, click New Multicast Universe, set Universe with the softkey, then click the line."))
        XCTAssertTrue(steps.contains { $0.hasPrefix("Art-Net is switched off in a new show") })
        XCTAssertTrue(steps.contains("Click the Cog on Streaming ACN and on Art-Net and choose the network adapter the lighting network is on."))
        XCTAssertEqual(steps.last, "Avolites' manual shows no setting that marks a line wired or wireless. The Wired and Wireless groups in step 4 keep the two apart.")
        XCTAssertFalse(steps.contains { $0.contains("isn't in a new show") }, "both are among a new show's 16")
        // DMX output switched off: the lines are left alone.
        XCTAssertEqual(TitanSheet.lineSteps(lines(recipe), sets: false).map(\.text),
                       ["DMX output is switched off in What to build, so this sheet doesn't set the lines up. The plan uses DMX lines 1 and 11."])
    }

    func testALineAbove16WithLightsOnMakesItself() {
        var recipe = ShowRecipe(name: "High")
        recipe.add(row("Astera", "Titan Tube", "Mode 94", 8, "Tubes", count: 4, firstID: 101, universe: 17))
        XCTAssertTrue(TitanSheet.lineSteps(lines(recipe), sets: true).map(\.text)
            .contains("Line 17 isn't in a new show. Titan makes a line the first time a fixture is patched on it, and its manual says it gives the line the correct sACN and Art-Net universes. Look in DMX Settings that it did."))
    }

    func testAnEmptyLineAbove16IsOnlyAddedWhereTitanCanHaveIt() {
        let lines = lines(studioB())
        func step(_ hardware: Hardware?) -> String {
            TitanSheet.lineSteps(lines, sets: true, hardware: hardware).map(\.text).first { $0.hasPrefix("Line 17") } ?? ""
        }
        // Not known what it runs on: add it, and say what may stop it.
        XCTAssertEqual(step(nil), "Line 17 isn't in a new show. Nothing is patched on line 17 in this plan, so add it with the plus button below the list of lines on the DMX Overview tab (the manual doesn't say which number a new line gets, so check it is 17), and give it its output as below. Titan only adds lines up to the number it outputs.")
        // Outputs enough: add it.
        XCTAssertEqual(step(.d9), "Line 17 isn't in a new show. Nothing is patched on line 17 in this plan, so add it with the plus button below the list of lines on the DMX Overview tab (the manual doesn't say which number a new line gets, so check it is 17), and give it its output as below.")
        XCTAssertEqual(step(.d3Large), step(.d9))
        // Outputs 16: it can't be added, so it isn't asked for.
        XCTAssertEqual(step(.t3), "Line 17 isn't in a new show. T3 outputs 16 DMX lines and Titan only adds lines up to that, so leave line 17 out here: nothing is patched on it in this plan.")
        XCTAssertEqual(step(.t1), "Line 17 isn't in a new show. T1 outputs 1 DMX line and Titan only adds lines up to that, so leave line 17 out here: nothing is patched on it in this plan.")
        for hardware in Hardware.allCases where hardware.systemLimit < 17 {
            XCTAssertFalse(step(hardware).contains("plus button"), hardware.title)
        }
    }

    // MARK: What the review found

    private func band(_ first: Int, _ last: Int, socket: Bool = false, link: RigUniverse.Link = .copper) -> RigBand {
        RigBand(name: "Nodes", first: first, last: last, link: link, output: .sacn, socket: socket)
    }

    private func steps(_ sheet: TitanSheet.Sheet, _ title: String) -> [String] {
        sheet.sections.first { $0.title.hasSuffix(title) }?.steps.map(\.text) ?? []
    }

    func testTheTwoMastersNamedReallyShareALight() {
        // No All group: Softs and Tubes share nothing, Softs and Wired do.
        var recipe = studioB()
        recipe.parts.groupOfAll = false
        XCTAssertTrue(steps(TitanSheet.sheet(recipe), "Group masters")
            .contains("Avolites doesn't say how two masters over the same light work together (Softs and Wired, say). Try it once: bring one down, then the other."))
        // One master only: nothing to try.
        var one = ShowRecipe(name: "One")
        one.add(row("Astera", "Titan Tube", "Mode 94", 8, "Tubes", count: 5, firstID: 1, universe: 1))
        let masters = steps(TitanSheet.sheet(one), "Group masters")
        XCTAssertFalse(masters.isEmpty)
        XCTAssertFalse(masters.contains { $0.contains("two masters") })
    }

    func testPatchSwitchedOffStillPatchesANewShow() {
        var recipe = studioB()
        recipe.parts.patch = false
        let sheet = TitanSheet.sheet(recipe)
        XCTAssertTrue(steps(sheet, "Start the show")[0].hasPrefix("Disk, New Show, OK."))
        let patch = steps(sheet, "Patch")
        XCTAssertTrue(patch[0].hasPrefix("Patch is switched off in What to build, but a new Titan show has no fixtures"))
        XCTAssertFalse(sheet.text.contains("should be in the show already"))
        // DMX output off: the first step doesn't promise a new show's settings.
        recipe.parts.output = false
        let off = TitanSheet.sheet(recipe)
        XCTAssertEqual(steps(off, "Start the show")[0], "Disk, New Show, OK. Titan gives you the option to keep the DMX settings it has now. Exit leaves the Disk menu.")
        XCTAssertFalse(off.text.contains("as your show has them"))
    }

    func testXLROutputsGoToTheLinesWithLightsAndTheOnesTitanCanHave() {
        // Six lines on XLR, lights on 22 only.
        var recipe = ShowRecipe(name: "Nodes")
        recipe.bands = [band(20, 25, socket: true)]
        recipe.fillBands()
        recipe.add(row("Astera", "Titan Tube", "Mode 94", 8, "Tubes", count: 4, firstID: 1, universe: 22))
        XCTAssertEqual(TitanSheet.xlrNote(.t2, lines: lines(recipe))?.hasPrefix("T2 has 2 XLR outputs and the plan puts 6 lines on XLR. Lines 20, 21 and 23-25 get none: the DMX lines step leaves them out of the show."), true)
        XCTAssertEqual(TitanSheet.xlrNote(.t1, lines: lines(recipe))?.hasPrefix("T1 has 1 XLR output and the plan puts 6 lines on XLR. Lines 20, 21 and 23-25 get none: the DMX lines step leaves them out of the show."), true)
        // The TV & Film bands with lights on 5 and 6 only: those two keep their XLR.
        var film = ShowRecipe(name: "Film")
        film.bands = RigBand.tvAndFilm
        film.fillBands()
        film.add(row("Generic", "Dimmer", "Dimmer", 1, "Dims", count: 4, firstID: 1, universe: 5))
        film.add(row("Astera", "Titan Tube", "Mode 94", 8, "Tubes", count: 4, firstID: 11, universe: 6))
        XCTAssertEqual(TitanSheet.xlrNote(.quartz, lines: lines(film))?.hasPrefix("Quartz has 4 XLR outputs and the plan puts 6 lines on XLR, so lines 3 and 4 get none."), true)
        // And the sheet says how to get an XLR output up to them.
        let moved = TitanSheet.lineSteps(lines(film), sets: true, hardware: .quartz).map(\.text)
        XCTAssertTrue(moved.contains("A new show puts the XLR outputs on lines 1-4. For lines 5 and 6: take an XLR output off a line that doesn't need it with the X, so it's on the left again, then click it and click the line."))
        // Studio B has them where a new show puts them.
        XCTAssertFalse(TitanSheet.lineSteps(lines(studioB()), sets: true, hardware: .t3).contains { $0.text.contains("A new show puts the XLR outputs") })
        XCTAssertFalse(TitanSheet.lineSteps(lines(studioB()), sets: true).contains { $0.text.contains("A new show puts the XLR outputs") })
    }

    func testXLROutputsAreNotMovedToLinesTheSheetLeavesOut() {
        func sheet(_ bands: [RigBand], lightsOn universe: Int, _ hardware: Hardware?, output: Bool = true) -> TitanSheet.Sheet {
            var recipe = ShowRecipe(name: "XLR")
            recipe.bands = bands
            recipe.fillBands()
            recipe.add(row("Astera", "Titan Tube", "Mode 94", 8, "Tubes", count: 4, firstID: 1, universe: universe))
            recipe.parts.output = output
            return TitanSheet.sheet(recipe, hardware: hardware)
        }
        // T3 can't have lines 17 and 18, so no XLR output is moved to them and none is counted for them.
        let t3 = sheet([band(1, 1), band(17, 18, socket: true)], lightsOn: 1, .t3)
        XCTAssertTrue(t3.text.contains("so leave lines 17 and 18 out here"))
        XCTAssertFalse(t3.text.contains("A new show puts the XLR output"))
        let t1 = sheet([band(1, 1), band(17, 18, socket: true)], lightsOn: 1, .t1)
        XCTAssertTrue(steps(t1, "Will Titan output it?").contains { $0.contains("Lines 17 and 18 get none: the DMX lines step leaves them out of the show.") })
        XCTAssertFalse(t1.text.contains("A new show puts the XLR output"))
        // One XLR output, and it's wanted on line 2.
        let one = sheet([band(2, 2, socket: true)], lightsOn: 2, .t1)
        XCTAssertTrue(steps(one, "DMX lines").contains("A new show puts the XLR output on line 1. For line 2: take it off line 1 with the X, so it's on the left again, then click it and click the line."))
        // A lit line above 16 isn't there until it's patched.
        let high = sheet([band(20, 20, socket: true)], lightsOn: 20, .d3Large)
        XCTAssertTrue(steps(high, "DMX lines").contains("A new show puts the XLR outputs on lines 1-4. For line 20: take an XLR output off a line that doesn't need it with the X, so it's on the left again, then click it and click the line. Line 20 isn't there until its fixtures are patched, so give it its XLR output after that."))
        // DMX output off: no move step, so the note goes by where a new show has them.
        var film = ShowRecipe(name: "Film")
        film.bands = RigBand.tvAndFilm
        film.fillBands()
        film.add(row("Generic", "Dimmer", "Dimmer", 1, "Dims", count: 4, firstID: 1, universe: 5))
        film.add(row("Astera", "Titan Tube", "Mode 94", 8, "Tubes", count: 4, firstID: 11, universe: 6))
        film.parts.output = false
        let off = TitanSheet.sheet(film, hardware: .quartz)
        XCTAssertTrue(steps(off, "Will Titan output it?").contains("Quartz has 4 XLR outputs and the plan puts 6 lines on XLR. A new show puts them on lines 1-4 and this sheet doesn't move them, so lines 5 and 6 get none. The plan also sends them over the network."))
        XCTAssertFalse(steps(off, "DMX lines").contains { $0.contains("A new show puts the XLR output") })
        // And it's where a new show has them that counts, not which of the plan's lines come first.
        let offHigh = sheet([band(20, 25, socket: true)], lightsOn: 22, .t2, output: false)
        XCTAssertTrue(steps(offHigh, "Will Titan output it?").contains { $0.contains("A new show puts them on lines 1-2 and this sheet doesn't move them, so lines 20-25 get none.") })
        // Some get none for the count, one because the sheet leaves it out: each has its own reason.
        var mixed = ShowRecipe(name: "Mixed")
        mixed.bands = [band(1, 6, socket: true), band(17, 17, socket: true)]
        mixed.fillBands()
        mixed.add(row("Generic", "Dimmer", "Dimmer", 1, "Dims", count: 4, firstID: 1, universe: 5))
        mixed.add(row("Astera", "Titan Tube", "Mode 94", 8, "Tubes", count: 4, firstID: 11, universe: 6))
        XCTAssertEqual(TitanSheet.xlrNote(.t3, lines: lines(mixed)),
                       "T3 has 4 XLR outputs and the plan puts 7 lines on XLR, so lines 3 and 4 get none. Line 17 gets none either: the DMX lines step leaves it out of the show. The plan also sends them over the network.")
    }

    func testSmallThingsFromTheSecondReview() {
        // Rows in red with DMX output off: the reason is the red, not a lack of fixtures.
        var red = ShowRecipe(name: "Red")
        red.bands = [band(1, 2)]
        red.fillBands()
        red.add(row("Robe", "MegaPointe", "Mode 1", 39, "Spots", count: 1, firstID: 1, universe: 1, address: 500))
        red.parts.output = false
        XCTAssertEqual(TitanSheet.blocker(red, RigPlan(red)), "Put right what's in red on the Build page first.")
        // The same with no universes set up, where a row in red puts no line in the plan.
        red.bands = []
        XCTAssertEqual(TitanSheet.blocker(red, RigPlan(red)), "Put right what's in red on the Build page first.")
        red.parts.output = true
        XCTAssertEqual(TitanSheet.blocker(red, RigPlan(red)), "Put right what's in red on the Build page first.")
        XCTAssertEqual(TitanSheet.blocker(ShowRecipe(name: "None"), RigPlan(ShowRecipe(name: "None"))), "Add some fixtures first.")
        // One line and no lights.
        var bare = ShowRecipe(name: "Bare")
        bare.bands = [band(3, 3, socket: true)]
        bare.fillBands()
        XCTAssertEqual(TitanSheet.hardwareNotes(lines(bare), hardware: .t1).first, "The plan sets up 1 DMX line (3), on XLR. No lights are on it yet.")
        // Patch off and nothing after it that uses the fixtures.
        var alone = ShowRecipe(name: "Alone")
        alone.add(row("Astera", "Titan Tube", "Mode 94", 8, "Tubes", count: 5, firstID: 1, universe: 1))
        alone.parts.patch = false
        alone.parts.groupsByKind = false
        alone.parts.groupOfAll = false
        alone.parts.groupsByUniverse = false
        alone.parts.dimmerPresets = false
        alone.parts.colourPresets = false
        alone.parts.positionPresets = false
        alone.parts.beamPresets = false
        let patch = steps(TitanSheet.sheet(alone), "Patch")
        XCTAssertEqual(patch.first?.hasPrefix("Patch is switched off in What to build, but a new Titan show has no fixtures, so patch them all the same."), true)
    }

    func testTheWiredAndWirelessPointerNeedsThoseGroups() {
        // Both kinds on wireless lines, one of them named "... Wireless": no Wired and Wireless groups to point at.
        var recipe = ShowRecipe(name: "Air")
        recipe.bands = RigBand.tvAndFilm
        recipe.fillBands()
        recipe.add(row("ARRI", "SkyPanel S60-C", "CCT & RGBW 8 bit", 12, "Softs", count: 4, firstID: 101, universe: 11))
        recipe.add(row("Astera", "Titan Tube", "Mode 94", 8, "Tubes Wireless", count: 4, firstID: 201, universe: 12))
        let sheet = TitanSheet.sheet(recipe)
        XCTAssertFalse(steps(sheet, "Groups").joined().contains("Wired:"))
        XCTAssertEqual(steps(sheet, "DMX lines").last, "Avolites' manual shows no setting that marks a line wired or wireless.")
    }

    func testPositionPalettesSayHowWhenColourIsOff() {
        var recipe = studioB()
        recipe.parts.colourPresets = false
        let palettes = steps(TitanSheet.sheet(recipe), "Palettes")
        XCTAssertFalse(palettes.contains { $0.hasSuffix("the same way.") })
        XCTAssertTrue(palettes.contains { $0.hasSuffix("touch an empty button in the window twice (Quick Record).") })
    }

    func testEmptyLinesAreOnlyAddedWhileTheLitOnesStillFit() {
        // D3-110 outputs 24. Lines 1-30 set up, lights on 30: 30 needs a place, so only 17-23 are added.
        var recipe = ShowRecipe(name: "Thirty")
        recipe.bands = [band(1, 30)]
        recipe.fillBands()
        recipe.add(row("Astera", "Titan Tube", "Mode 94", 8, "Tubes", count: 4, firstID: 1, universe: 30))
        let step = TitanSheet.lineSteps(lines(recipe), sets: true, hardware: .d3Large).map(\.text).first { $0.contains("in a new show") } ?? ""
        XCTAssertTrue(step.contains("Nothing is patched on lines 17-23 in this plan, so add them with the plus button"), step)
        XCTAssertTrue(step.contains("D3-110 outputs 24 DMX lines and Titan only adds lines up to that, so leave lines 24-29 out here"), step)
        // More than Titan controls at all, and it isn't known what it runs on.
        var many = ShowRecipe(name: "Seventy")
        many.bands = [band(1, 70)]
        many.fillBands()
        many.add(row("Astera", "Titan Tube", "Mode 94", 8, "Tubes", count: 4, firstID: 1, universe: 1))
        let unsure = TitanSheet.lineSteps(lines(many), sets: true).map(\.text).first { $0.contains("in a new show") } ?? ""
        XCTAssertTrue(unsure.contains("Nothing is patched on lines 17-64 in this plan"), unsure)
        XCTAssertTrue(unsure.contains("Titan controls 64 DMX lines at most, so leave lines 65-70 out here"), unsure)
        XCTAssertEqual(TitanSheet.processingNote(.d9, lines: lines(many))?.contains("A new show's 16 lines and this plan's make 70."), true)
    }

    func testOneOfAThingReadsRight() {
        // One line, and it's on XLR.
        var recipe = ShowRecipe(name: "One")
        recipe.bands = [band(1, 1, socket: true)]
        recipe.fillBands()
        recipe.add(row("Astera", "Titan Tube", "Mode 94", 8, "Tubes", count: 2, firstID: 1, universe: 1))
        XCTAssertEqual(TitanSheet.hardwareNotes(lines(recipe), hardware: .d9).first, "The plan sets up 1 DMX line (1), on XLR. Lights are on line 1.")
        // Eleven masters: one more than the deck shows.
        var eleven = ShowRecipe(name: "Eleven")
        for index in 0 ..< 10 {
            eleven.add(row("Generic", "Dimmer", "Dimmer", 1, "Kind \(index + 1)", count: 2, firstID: 100 * (index + 1), universe: 1))
        }
        XCTAssertTrue(steps(TitanSheet.sheet(eleven), "Group masters")
            .contains("That's 11 masters, and the deck shows faders 1 to 10. Put the other one on any other fader, the same way. It works on the desk, but the deck won't show it:"))
    }

    func testUniversesOnlyWithOutputOffIsNoSheet() {
        var recipe = ShowRecipe(name: "Empty")
        recipe.bands = RigBand.tvAndFilm
        recipe.fillBands()
        XCTAssertNil(TitanSheet.blocker(recipe, RigPlan(recipe)))
        recipe.parts.output = false
        XCTAssertEqual(TitanSheet.blocker(recipe, RigPlan(recipe)), "Add some fixtures first.")
    }

    func testAnEmptyLineAddedByHandSaysToSetItsNumber() {
        let text = TitanSheet.lineSteps(lines(studioB()), sets: true, hardware: .d9).map(\.text)
        XCTAssertTrue(text.contains { $0.contains("(the manual doesn't say which number a new line gets, so check it is 17)") })
        XCTAssertTrue(text.contains("To put an output on a line: click it on the left (for sACN, New Multicast Universe under Streaming ACN, then set Universe with the softkey to the number in the list), then click the line on the right. To take one off: the X beside it."))
        XCTAssertFalse(TitanSheet.sheet(studioB()).text.contains("Create On Presets"), "that choice is only for a Pearl Expert")
    }

    func testMoreMastersThanTheDeckShows() {
        var recipe = ShowRecipe(name: "Many")
        for index in 0 ..< 12 {
            recipe.add(row("Generic", "Dimmer", "Dimmer", 1, "Kind \(index + 1)", count: 2, firstID: 100 * (index + 1), universe: 1))
        }
        let masters = TitanSheet.sheet(recipe).sections.first { $0.title.hasSuffix("Group masters") }
        let faders = masters?.steps.first { $0.list.first?.hasPrefix("Fader 1:") == true }?.list ?? []
        XCTAssertEqual(faders.count, 10)
        XCTAssertEqual(faders.last?.hasPrefix("Fader 10: "), true)
        let rest = masters?.steps.first { $0.text.hasPrefix("That's ") }
        XCTAssertEqual(rest?.text, "That's 13 masters, and the deck shows faders 1 to 10. Put the other 3 on any other faders, the same way. They work on the desk, but the deck won't show them:")
        XCTAssertEqual(rest?.list.count, 3)
    }

    // MARK: Patch

    func testAddressesAsTitanWritesThem() {
        XCTAssertEqual(TitanSheet.address(2, 45), "2.45")
        XCTAssertEqual(TitanSheet.address(11, 1), "11.1")
    }

    func testARowIsSplitWhereItChangesLineOrGoesRoundALight() {
        var recipe = ShowRecipe(name: "Split")
        // 39 channels: 13 to a line, so 15 run on to line 2. The dimmer sits in the first block's way.
        recipe.add(row("Generic", "Dimmer", "Dimmer", 1, "House", count: 1, firstID: 900, universe: 1, address: 40))
        recipe.add(row("Robe", "MegaPointe", "Mode 1", 39, "Spots", count: 15, firstID: 101, universe: 1))
        let blocks = TitanSheet.blocks(recipe, RigPlan(recipe))
        XCTAssertEqual(blocks.map(TitanSheet.blockLine), [
            "1 x Dimmer. Address 1.40. User Number 900. Legend House.",
            "1 x Robe MegaPointe, Mode 1, 39 channels. Address 1.1. User Number 101. Legend Spots.",
            "12 x Robe MegaPointe, Mode 1, 39 channels. Address 1.41. User Numbers 102-113. Legend Spots.",
            "2 x Robe MegaPointe, Mode 1, 39 channels. Address 2.1. User Numbers 114-115. Legend Spots.",
        ])
        let patch = TitanSheet.sheet(recipe).sections.first { $0.title == "3. Patch" }
        XCTAssertEqual(patch?.steps.contains { $0.text.contains("For dimmers it's Patch, then Dimmers.") }, true)
    }

    // MARK: Groups and masters

    func testGroups() {
        let recipe = studioB()
        let plan = RigPlan(recipe)
        XCTAssertEqual(TitanSheet.groups(recipe, plan).map { "\($0.name): \($0.keys)\($0.isMaster ? " *" : "")" }, [
            "All: 101 Through 106 And 201 Through 208 *", "Softs: 101 Through 106 *", "Tubes: 201 Through 208 *",
            "Wired: 101 Through 106 *", "Wireless: 201 Through 208 *",
        ])
        XCTAssertEqual(TitanSheet.halves(recipe, plan).map { "\($0.name): \($0.keys)" },
                       ["Softs Left: 101 Through 103", "Softs Right: 104 Through 106", "Tubes Left: 201 Through 204", "Tubes Right: 205 Through 208"])
        XCTAssertEqual(TitanSheet.keys([101, 102, 103, 201, 301, 302]), "101 Through 103 And 201 And 301 Through 302")
        XCTAssertEqual(TitanSheet.spans([1, 2, 3, 5, 6, 9]), "1-3, 5, 6 and 9")
        XCTAssertEqual(TitanSheet.named([17]), "line 17")

        // One kind, all wired: no All, no Wired or Wireless.
        var one = ShowRecipe(name: "One")
        one.prefix = "LX1"
        one.add(row("Astera", "Titan Tube", "Mode 94", 8, "Tubes", count: 4, firstID: 101, universe: 1))
        XCTAssertEqual(TitanSheet.groups(one, RigPlan(one)).map(\.name), ["LX1 Tubes"])

        // Masters switched off: the groups stay, the step goes, and the numbers close up.
        var plain = studioB()
        plain.parts.masters = false
        XCTAssertFalse(TitanSheet.groups(plain, RigPlan(plain)).contains(where: \.isMaster))
        XCTAssertEqual(TitanSheet.sheet(plain).sections.map(\.title),
                       ["Will Titan output it?", "1. Start the show", "2. DMX lines", "3. Patch", "4. Groups", "5. Palettes", "6. Save", "Not on this sheet"])
    }

    func testStepsPointAtEachOtherByTheirRealNumbers() {
        // No patch step for a show with no lights: only the lines.
        var empty = ShowRecipe(name: "Empty")
        empty.bands = RigBand.tvAndFilm
        empty.fillBands()
        let sheet = TitanSheet.sheet(empty)
        XCTAssertEqual(sheet.sections.map(\.title), ["Will Titan output it?", "1. Start the show", "2. DMX lines", "3. Save"])
        XCTAssertEqual(sheet.intro[0], "No fixtures yet: DMX lines 1-17 to set up.")
        XCTAssertEqual(sheet.sections[0].steps[0].text, "The plan sets up 17 DMX lines (1-17), 6 of them on XLR. No lights are on them yet.")

        // Groups switched off: the masters go with them and the wired / wireless line points nowhere.
        var recipe = studioB()
        recipe.parts.groupsByKind = false
        recipe.parts.groupOfAll = false
        recipe.parts.groupsByUniverse = false
        let bare = TitanSheet.sheet(recipe)
        XCTAssertEqual(bare.sections.map(\.title),
                       ["Will Titan output it?", "1. Start the show", "2. DMX lines", "3. Patch", "4. Palettes", "5. Save", "Not on this sheet"])
        XCTAssertEqual(bare.sections[2].steps.last?.text, "Avolites' manual shows no setting that marks a line wired or wireless.")
    }

    func testWhatStopsASheetAndItsFileName() {
        XCTAssertEqual(TitanSheet.blocker(ShowRecipe(), RigPlan(ShowRecipe())), "Add some fixtures first.")
        var clash = studioB()
        clash.rows[1].firstID = 101
        XCTAssertEqual(TitanSheet.blocker(clash, RigPlan(clash)), "Put right what's in red on the Build page first.")
        XCTAssertNil(TitanSheet.blocker(studioB(), RigPlan(studioB())))
        XCTAssertEqual(TitanSheet.sheet(studioB()).fileName, "Studio B - Titan build sheet.txt")
        XCTAssertEqual(TitanSheet.sheet(ShowRecipe(name: "A/B: \"C\"")).fileName, "A B C - Titan build sheet.txt")
    }

    // MARK: The expected sheet

    static let studioBOnAT3 = """
    Titan build sheet: Studio B
    6 Softs, 8 Tubes on DMX lines 1 and 11.
    For Avolites Titan 19, to build once by hand at the desk. TitanDeck sends nothing to Titan for this. The steps follow Avolites' Titan 19 manual and haven't been tried one by one on a desk yet, so check as you go.

    WILL TITAN OUTPUT IT?
    - The plan sets up 17 DMX lines (1-17), 6 of them on XLR. Lights are on lines 1 and 11.
    - T3 outputs 16 DMX lines and this plan sets up 17. Titan's manual says only the lowest-numbered lines are output: the others keep their patch and send nothing. The lights are on lines 1 and 11, low enough to be output. Avolites sells a licence that takes a T3 to 32 or 64 lines, and its manual says more than 16 also need a TNP (TitanNet Processing node).
    - T3 has 4 XLR outputs and the plan puts 6 lines on XLR, so lines 5 and 6 get none. The plan also sends them over the network.

    1. START THE SHOW
    - Disk, New Show, OK. Titan gives you the option to keep the DMX settings it has now: this sheet starts from a new show's own. Exit leaves the Disk menu.
    - Disk, Save (choose the drive if it asks), type Studio B, Enter, then Exit.

    2. DMX LINES
    - Titan calls a universe a DMX line. Hold Avo and press Disk for the System menu (in Titan Go, the System button), then DMX Settings. This is how each line should leave the desk:
        Lines 1-6: XLR and sACN 1-6. Wired DMX + sACN.
        Lines 7-10: sACN 7-10. Wired sACN.
        Lines 11-17: sACN 11-17. Wireless CRMX, CRMX transmitter.
    - A new show already has lines 1-16, sent to sACN universes 1-16, with the desk's XLR outputs linked to the first lines, as many as it has. A line can feed more than one output, and they all get the same data.
    - Line 17 isn't in a new show. T3 outputs 16 DMX lines and Titan only adds lines up to that, so leave line 17 out here: nothing is patched on it in this plan.
    - To put an output on a line: click it on the left (for sACN, New Multicast Universe under Streaming ACN, then set Universe with the softkey to the number in the list), then click the line on the right. To take one off: the X beside it.
    - Click the Cog on Streaming ACN and choose the network adapter the lighting network is on.
    - Avolites' manual shows no setting that marks a line wired or wireless. The Wired and Wireless groups in step 4 keep the two apart.

    3. PATCH
    - Before you patch, if you want them: Preset Palettes in User Settings (Create On Workspaces) has Titan make colour, gobo and position palettes of its own for each fixture you patch. It's off until you switch it on.
    - Press Patch, then Fixtures, and choose the manufacturer, the fixture and the mode from the softkeys. For each block set Address (typed as line.address), User Number and Quantity, then touch an empty Fixture button. Press Exit when the last block is patched.
        6 x ARRI SkyPanel S60-C, mode CCT & RGBW 8 bit, 12 channels. Address 1.1. User Numbers 101-106. Legend Softs.
        8 x Astera Titan Tube, Mode 94 D CCT GM CRO RGB S, 8 channels. Address 11.1. User Numbers 201-208. Legend Tubes.
    - Titan's library may name a fixture or its mode differently. Choose the mode with the same number of channels, and set the lights to it.
    - Check the user numbers counted up from the first. If they didn't: press Set Legend on the main menu, select the block's fixtures, then User Number, and type the first number. The rest count up from it.
    - Legends: press Set Legend on the main menu, select the block's fixtures, type the legend, Enter.
    - To check: Open/View, then Patch, shows every fixture with its address. With TitanDeck Host paired, Patch Check in TitanDeck compares Titan's patch with this plan.

    4. GROUPS
    - For each: type the numbers and Enter, press Group, then Record Group, then Provide a legend and type the name, then touch an empty button in the Groups window. Press Clear before the next.
        All: 101 Through 106 And 201 Through 208
        Softs: 101 Through 106
        Tubes: 201 Through 208
        Wired: 101 Through 106
        Wireless: 201 Through 208
    - Numbers typed on the keypad select by user number when softkey A of the Channel menu says User Number. Through is Thro on some desks.
    - Left and right halves, if you use them:
        Softs Left: 101 Through 103
        Softs Right: 104 Through 106
        Tubes Left: 201 Through 204
        Tubes Right: 205 Through 208
    - Odd, even and thirds need no groups on Titan. Select a group, press All (Odd/Even on some desks) and choose a pattern from the softkeys. Fix +1 (Next on some desks) steps it on.
    - Titan can also make groups of its own as you patch (Auto Groups in User Settings): one for all fixtures of a type, and one each time a quantity is patched.

    5. GROUP MASTERS
    - A group stored on a fader is that group's intensity master. Any fader will do. TitanDeck's MASTERS page reads playback page 60, faders 1 to 10, so use those to have them on the deck: touch the middle of the roller on the screen and type 60.
    - Select each of these again as in step 4, press Group, then Record Group, then Provide a legend and type the name, then press the fader's Select button.
        Fader 1: All
        Fader 2: Softs
        Fader 3: Tubes
        Fader 4: Wired
        Fader 5: Wireless
    - Options, then the fader's Select button, shows the master's mode. It should say Scale master, the proportional one: set it if it doesn't.
    - Avolites doesn't say how two masters over the same light work together (All and Softs, say). Try it once: bring one down, then the other.
    - Keep the faders up. A master moved off its fader stays locked at the level it had. If lights stay dim and you can't see why: Release, then Release All Masters.

    6. PALETTES
    - Dimmer: none to make. Titan sets a level from the keypad with @.
    - Colour: select the lights, set the colour, then touch an empty button in the Colours window twice (Quick Record). Make the colours you use.
    - Whites: the same way, one palette for each white you use, with the temperature as its legend: press Set Legend, touch the palette, type 3200K, Enter. TitanDeck's CCT keys look for 2700K, 3200K, 4000K, 4500K, 5600K, 6000K, 6500K, 7500K and 10000K by that legend.
    - Position and beam: the grandMA3 build's fans, tilts and zooms aren't on this sheet. Record your own in the Positions window and the Gobos and Beams window the same way.

    7. SAVE
    - Disk, Save, then Exit. Pressing Disk twice makes a Quicksave.

    NOT ON THIS SHEET
    - Effects, bitmaps and MAtricks: made for grandMA3, and nothing of them carries across. Titan's own tools for that work are the Shape Generator and the Pixel Mapper.
    - Sequences: the nearest thing on Titan is a Cue List (Record, then Create Cue List). The looks are yours to make.
    - Macros: the grandMA3 ones don't carry across. Titan records macros of its own from the buttons you press (Macro, then Record).
    - The layout: Titan has a Layouts window of its own. The plan's positions in metres don't carry across.
    """
}
