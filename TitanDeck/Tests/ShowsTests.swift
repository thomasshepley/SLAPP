import PDFKit
import XCTest
@testable import TitanDeck

/// The Companion's Shows: GDTF files, show files, the patch sheet and the cheat sheet.
final class ShowsTests: XCTestCase {
    // MARK: GDTF

    /// "ACMÉ Bar 4", zipped as a GDTF is. Mode "Pixels" has 16-bit pan, a tilt
    /// split over slots 3 and 5, and four pixels written once and referred to.
    /// "Two blocks" has its pixels on a second DMX break.
    private static let bar = Data(base64Encoded:
        "UEsDBBQAAAAAADUTIl4PBd0EBwAAAAcAAAAPAAAAd2hlZWxzL2dvYm8ucG5nbm90cmVhbFBLAwQUAAAACAA1EyJeoqBx+8UCAABbDwAADwAAAGRlc2NyaXB0aW9uLnhtbNVX23LaMBB9z1do9JyGS6" +
        "BJZ4AMl0I7ExIS3ND2pSPMAiq25ZFFA5/Q7+qPdWVssAk4BgZmeLJ3td5zdrXalUt3M9sif0B6XDhlmrvKUgKOKQbcGZXpN6P54ZbeVS5KrYbRJA2m2MvKNE8rpSafqakEY+4CeWA2lGmNSVKgpDsW" +
        "UgUaFO+FM1pI1Xr7318SWLWZMx0yU7uQwRIlEZ9fG2WapYjfGc89bjKrAZ4puauQglcpdaRwQSoO+N4DPhor8sKsKaLcXBVpplLKRC0yG51gbCBsUFLbLIX5MhoPMMzqjHuB5oeYrGm+ABugJvzyGY" +
        "YgMYdhQjqzHCXhIop8Bhaa1ySwCWm0vz8Ohx4oTCjVkq/Wgmb/xmUSSj4VSuFAlOtUKDcHohTSZSybCiaj92r56HGJtf3Y/w2mCvHEK0hK6sJ2hQOO0pVXpnWsjqmtFz5baCt15XTY/F6wAYLdZmNw" +
        "byun61pcxQulKu2EOnnap07yu+b2aZ862YoSpjaShhowO8yr75xoTdUZWajJFynxs71Irn8E9T5mdTYvln4WRxHx22IQfY369aJhBMcUzepj5ji4GhViRUKWebyMZSI41/dipDc6/LKqkE1/qjQqc3" +
        "A9WGhOHVOTXzcgYY9pSmHr3rVUGCIs0TgEKlZM32d9fVmMsg56z3bWBrdUMm3f4ui8CzuxbnBbn7xE3oHN0Zl/3In5TyHsZN6+xRrrQpx1MRuMr4OIP2Az24l7S/RFrjcGsLouf6fY12yPswuPeDF5" +
        "lVzBKqibTd1re0h1YQlZHQx+PSeHE7E7WSi3e4bSShlK63ShfNozlFrKUGqHh5KJDYdMMFHezBbjVZC+JcxJbL6Ew3y3ARP1sJj959Hx8rsQ9/fIABuv2Uxf21PsaNT6ZCW68XJ1no1j4w3uPBvHxt" +
        "+JM2kc4avWRv5Z9XUY/5Yr/wFQSwECFAMUAAAAAAA1EyJeDwXdBAcAAAAHAAAADwAAAAAAAAAAAAAAgAEAAAAAd2hlZWxzL2dvYm8ucG5nUEsBAhQDFAAAAAgANRMiXqKgcfvFAgAAWw8AAA8AAAAA" +
        "AAAAAAAAAIABNAAAAGRlc2NyaXB0aW9uLnhtbFBLBQYAAAAAAgACAHoAAAAmAwAAAAA=")!

    func testGDTFPixelsLandWhereTheReferencesPutThem() throws {
        let file = try GDTFFile(data: Self.bar)
        XCTAssertEqual(file.fixture.name, "ACMÉ Bar 4")
        XCTAssertEqual(file.fixture.id, "gdtf-acme-bar-4")
        let mode = file.fixture.modes[0]
        XCTAssertEqual(mode.name, "Pixels")
        XCTAssertEqual(mode.channelCount, 18)
        XCTAssertEqual(mode.channels.map(\.offset), [0, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17])
        XCTAssertEqual(mode.channels[0].resolution, 16)
        XCTAssertEqual(mode.channels.prefix(5).map(\.label), ["Pan", "Tilt", "Dimmer", "Tilt fine", "Zoom"])
        XCTAssertEqual(mode.channels[9].label, "Cell 2 Green")
        XCTAssertEqual(mode.channels.last?.cell, 4)
        XCTAssertEqual(mode.channels.last?.attribute, .blue)
    }

    func testGDTFSeparateBlocksGoOneAfterAnother() throws {
        let file = try GDTFFile(data: Self.bar)
        let mode = file.fixture.modes[1]
        XCTAssertEqual(mode.channelCount, 8)
        XCTAssertEqual(mode.channels.map(\.attribute), [.intensity, .cct, .red, .green, .blue, .red, .green, .blue])
        XCTAssertTrue(file.notes.contains { $0.contains("2 separate start addresses") })
    }

    func testGDTFSpecs() throws {
        let fixture = try GDTFFile(data: Self.bar).fixture
        XCTAssertEqual(fixture.weightKg, 7.5)
        // The wiring's figure, not the beam's 1000 W default.
        XCTAssertEqual(fixture.powerW, 180)
        XCTAssertEqual(fixture.beam?.zoomRangeDeg, ZoomRange(minDeg: 4, maxDeg: 50.5))
        XCTAssertEqual(fixture.category, "Moving Head")
        XCTAssertEqual(fixture.colour?.hasColourMixing, true)
        XCTAssertNil(fixture.photometry(for: nil)?.luxAt1m)
    }

    func testFilesThatArentGDTFs() {
        func problem(_ data: Data) -> String? {
            do { _ = try GDTFFile(data: data); return nil } catch { return error.localizedDescription }
        }
        XCTAssertEqual(problem(Data("hello, this is only some text".utf8)), "It isn't a GDTF file.")
        XCTAssertEqual(problem(Data()), "It isn't a GDTF file.")
        // Cut short, it has no list at the end.
        XCTAssertNotNil(problem(Self.bar.prefix(Self.bar.count / 2)))
        // Any byte spoilt: an error or a light, never a crash.
        for index in stride(from: 0, to: Self.bar.count, by: 3) {
            var spoilt = Self.bar
            spoilt[index] ^= 0xFF
            _ = problem(spoilt)
        }
        XCTAssertThrowsError(try GDTFFile(xml: Data("<GDTF><FixtureType Name=\"X\"/></GDTF>".utf8)))
    }

    func testGDTFAttributeNames() {
        XCTAssertEqual(GDTFAttribute("Gobo1WheelSpin").role, .gobo)
        XCTAssertEqual(GDTFAttribute("Gobo1WheelSpin").label, "Gobo 1 wheel spin")
        XCTAssertEqual(GDTFAttribute("ColorAdd_RY").role, .amber)
        XCTAssertEqual(GDTFAttribute("Color1").role, .colourWheel)
        XCTAssertEqual(GDTFAttribute("ColorAdd_UV").role, .other)
        XCTAssertEqual(GDTFAttribute("Shutter1Strobe").role, .shutter)
        XCTAssertEqual(GDTFAttribute("").label, "Unnamed")
    }

    // MARK: Your own fixtures

    @MainActor
    func testOwnFixturesAreKeptAndReplaced() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("own.json")
        let store = OwnFixtures(file: file)
        var fixture = try GDTFFile(data: Self.bar).fixture
        store.add(fixture)
        fixture.photometry["*"]?.luxAt1m = 9000
        fixture.category = "LED Batten"
        store.update(fixture)
        // A newer file says nothing about lux, so what was typed in stays.
        store.add(try GDTFFile(data: Self.bar).fixture)
        XCTAssertEqual(store.fixtures.count, 1)
        let again = OwnFixtures(file: file)
        XCTAssertEqual(again.fixtures, [fixture])
        again.remove(id: fixture.id)
        XCTAssertTrue(OwnFixtures(file: file).fixtures.isEmpty)
        try Data("not json".utf8).write(to: file)
        XCTAssertNotNil(OwnFixtures(file: file).problem)

        let library = FixtureLibrary(fixtures: []).adding([fixture])
        XCTAssertEqual(library.adding([fixture]).fixtures.count, 1)
    }

    // MARK: Show files

    private func show() throws -> (ShowRecipe, FixtureLibrary) {
        let library = FixtureLibrary(fixtures: [try GDTFFile(data: Self.bar).fixture])
        var show = ShowRecipe(name: "Summer: Tour")
        show.setBands(RigBand.tvAndFilm)
        show.notes = "Dimmers stage left\nGenny on Tuesday"
        var bars = FixtureCatalogue.row(library.fixtures[0], mode: library.fixtures[0].modes[0], count: 30, firstID: 101, universe: 1)
        bars.label = "Bars"
        show.add(bars)
        var tungsten = RigRow(maker: "", model: "=2K, \"Blonde\"", mode: "Dimmer", channels: 1, label: "Blondes")
        tungsten.count = 2
        tungsten.firstID = 201
        tungsten.universe = 7
        show.add(tungsten)
        return (show, library)
    }

    func testShowFileThereAndBack() throws {
        let (show, library) = try show()
        let data = try ShowFile(show, library: library).data()
        XCTAssertEqual(ShowFile.name(show, ending: ".slapp.json"), "summer-tour.slapp.json")
        let opened = try ShowFile.open(data, library: FixtureLibrary(fixtures: []))
        XCTAssertEqual(opened.show.rows, show.rows)
        XCTAssertEqual(opened.show.universes, show.universes)
        XCTAssertEqual(opened.show.notes, show.notes)
        XCTAssertNotEqual(opened.show.id, show.id)
        XCTAssertEqual(opened.fixtures, library.fixtures)
        XCTAssertTrue(try ShowFile.open(data, library: library).fixtures.isEmpty)

        XCTAssertThrowsError(try ShowFile.open(Data("{}".utf8), library: library)) { XCTAssertEqual($0 as? ShowFile.Problem, .notAShow) }
        XCTAssertThrowsError(try ShowFile.open(Data(#"{"bundleVersion":9,"show":{}}"#.utf8), library: library)) {
            XCTAssertEqual($0 as? ShowFile.Problem, .newer)
        }
    }

    func testOldCompanionShowKeepsItsAddresses() throws {
        func light(_ label: String, _ universe: Int, _ address: Int, _ id: String = "fx-known", _ channels: Int = 10) -> String {
            #"{"id":"x","fixtureId":"\#(id)","mode":"std","label":"\#(label)","universe":\#(universe),"startAddress":\#(address),"footprint":\#(channels)}"#
        }
        let patch = [light("Key 1", 1, 1), light("Key 2", 1, 11), light("Key 3", 1, 41), light("Back 1", 11, 1, "fx-own", 4)].joined(separator: ",")
        let json = """
        {"bundleVersion":1,"exportedAt":"2026-07-01","files":[],"show":{"id":"s","name":"Pilot","notes":"Studio 2","console":{"type":"ma3","host":""},
         "universeProfile":{"name":"d","universes":[{"universe":1,"transport":"copper","preferredFixtureIds":[]},{"universe":11,"transport":"wireless","preferredFixtureIds":[]}]},
         "plot":{"pageCount":1},"patch":[\(patch)]},
         "fixtures":[{"id":"fx-own","manufacturer":"Own","model":"Light","modes":[{"name":"std","channelCount":4,"channels":[]}],"photometry":{},"colour":{},"beam":{},"source":{"origin":"manual"}},{"id":"bad"}]}
        """
        let known = Fixture(id: "fx-known", manufacturer: "ARRI", model: "Key", modes: [], photometry: [:])
        let opened = try ShowFile.open(Data(json.utf8), library: FixtureLibrary(fixtures: [known]))
        XCTAssertEqual(opened.show.rows.map(\.count), [2, 1, 1])
        let list = PatchList(opened.show, plan: RigPlan(opened.show))
        XCTAssertEqual(list.lines.map(\.dmx), ["1.001", "1.011", "1.041", "11.001"])
        XCTAssertEqual(RigPlan(opened.show).problems, [])
        XCTAssertEqual(opened.show.universe(11)?.link, .wireless)
        XCTAssertEqual(opened.fixtures.map(\.id), ["fx-own"])
        XCTAssertTrue(opened.notes.contains { $0.contains("plot") })
    }

    func testNumbersOutOfRangeInAFileAreBroughtIn() throws {
        let json = #"{"bundleVersion":2,"fixtures":[],"show":{"name":"Odd","rows":[{"model":"X","count":9223372036854775807,"firstID":9223372036854775807,"channels":-4,"universe":0,"address":900}],"bands":[{"name":"B","first":-5,"last":9223372036854775807}],"universes":[{"number":-1},{"number":3},{"number":3}]}}"#
        let show = try ShowFile.open(Data(json.utf8), library: FixtureLibrary(fixtures: [])).show
        XCTAssertEqual(show.rows[0].count, 999)
        XCTAssertEqual(show.rows[0].channels, 1)
        XCTAssertEqual(show.rows[0].address, 512)
        XCTAssertEqual(show.bands[0].range, 1 ... 1024)
        XCTAssertEqual(show.universes.count, 1024)
        _ = RigPlan(show)
        _ = show.nextID
    }

    func testCopyingLightsFromAnotherShow() throws {
        var (show, _) = try show()
        var other = ShowRecipe(name: "Other")
        var clash = RigRow(model: "A", mode: "m", channels: 10, label: "A")
        clash.count = 2
        clash.firstID = 105
        clash.address = 5
        other.add(clash)
        var clear = RigRow(model: "B", mode: "m", channels: 4, label: "B")
        clear.firstID = 901
        clear.universe = 40
        other.add(clear)
        other.universes[1].name = "Balcony"
        XCTAssertEqual(show.bring(other.rows, from: other), 1)
        XCTAssertEqual(RigPlan(show).problems, [])
        XCTAssertEqual(show.rows.suffix(2).map(\.firstID), [301, 901])
        XCTAssertEqual(show.universe(40)?.name, "Balcony")
    }

    // MARK: Paper

    func testPatchListAndCSV() throws {
        let (show, _) = try show()
        let list = PatchList(show, plan: RigPlan(show))
        // 28 of 18 channels fill universe 1, and the rest go on to 2.
        XCTAssertEqual(list.universes.map { $0.lines.count }, [28, 2, 2])
        XCTAssertEqual(list.lines[28].dmx, "2.001")
        XCTAssertEqual(list.lines[28].absolute, 513)
        XCTAssertEqual(list.universes[2].title, "Universe 7 · Wired sACN")
        let rows = list.csv.components(separatedBy: "\r\n")
        XCTAssertEqual(rows.count, 34)
        XCTAssertEqual(rows[1], "101,Bars 1,ACMÉ,Bar 4,Pixels,18,1,1,1.001,1")
        XCTAssertEqual(rows[31], "201,Blondes 1,,\"'=2K, \"\"Blonde\"\"\",Dimmer,1,7,1,7.001,3073")
    }

    func testCheatSheet() throws {
        let (show, library) = try show()
        let sheet = CheatSheet(show, plan: RigPlan(show), library: library)
        XCTAssertEqual(sheet.summary, "32 lights · 3 universes · at least 5400 W")
        XCTAssertNil(sheet.warning)
        XCTAssertEqual(sheet.charts[0].detail, "Pixels · 18 channels · 30 lights: 101-130")
        XCTAssertEqual(sheet.charts[0].channels.first, CheatSheet.Chart.Channel(slots: "1-2", label: "Pan"))
        XCTAssertEqual(sheet.charts[0].channels.count, 8)
        XCTAssertEqual(sheet.charts[0].note, "Only the first of 4 cells is listed.")
        XCTAssertNotNil(sheet.charts[1].note)

        var wrong = show
        wrong.rows[1].firstID = 101
        XCTAssertNotNil(CheatSheet(wrong, plan: RigPlan(wrong), library: library).warning)
    }

    @MainActor
    func testCheatSheetPDFHasEveryLight() throws {
        let (show, library) = try show()
        let data = CheatSheetPDF.data(CheatSheet(show, plan: RigPlan(show), library: library))
        let pdf = try XCTUnwrap(PDFDocument(data: data))
        let text = try XCTUnwrap(pdf.string)
        XCTAssertGreaterThan(pdf.pageCount, 1)
        XCTAssertTrue(text.contains("Page 1 of \(pdf.pageCount)"))
        for line in PatchList(show, plan: RigPlan(show)).lines {
            XCTAssertTrue(text.contains(line.name), line.name)
            XCTAssertTrue(text.contains(line.dmx), line.dmx)
        }
        XCTAssertTrue(text.contains("Genny on Tuesday"))
        XCTAssertTrue(text.contains("What each channel does"))
        let picture = XCTAttachment(data: data, uniformTypeIdentifier: "com.adobe.pdf")
        picture.name = "Cheat sheet"
        picture.lifetime = .keepAlways
        add(picture)
    }
}
