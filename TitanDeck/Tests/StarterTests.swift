// Tests/StarterTests.swift
import XCTest
@testable import TitanDeck

final class StarterTests: XCTestCase {
    private var titanDeck: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    private func library() throws -> FixtureLibrary {
        let data = try Data(contentsOf: titanDeck.appendingPathComponent("Resources/Companion/fixtures.json"))
        return FixtureLibrary(fixtures: try JSONDecoder().decode([Fixture].self, from: data))
    }

    private func sources() throws -> StarterLua.Sources {
        func read(_ name: String) throws -> String {
            try String(contentsOf: titanDeck.appendingPathComponent("Resources/MA3/\(name).lua"), encoding: .utf8)
        }
        return StarterLua.Sources(starter: try read("starter"), live: try read("starter-live"), plugin: try read("starter-plugin"))
    }

    private func row(_ label: String, _ channels: Int, count: Int, id: Int, universe: Int = 1, address: Int? = nil) -> RigRow {
        var row = RigRow(maker: "Robe", model: "MegaPointe", mode: "Mode 1", channels: channels, label: label)
        row.count = count
        row.firstID = id
        row.universe = universe
        row.address = address
        return row
    }

    private func recipe(_ rows: [RigRow], universes: [RigUniverse] = []) -> ShowRecipe {
        var recipe = ShowRecipe(name: "Test")
        recipe.universes = universes
        rows.forEach { recipe.add($0) }
        return recipe
    }

    // MARK: Addresses

    func testNoLightStraddlesTwoUniverses() {
        let plan = RigPlan(recipe([row("Spots", 39, count: 30, id: 101)]))
        XCTAssertEqual(plan.problems, [])
        let units = plan.rows[0].units
        XCTAssertEqual(units.count, 30)
        // 13 lights of 39 channels fit in 512.
        XCTAssertEqual(units[12].dmx, "1.469")
        XCTAssertEqual(units[13].dmx, "2.001")
        XCTAssertEqual(units[26].dmx, "3.001")
        for unit in units { XCTAssertLessThanOrEqual(unit.address + 38, 512) }
        XCTAssertEqual(plan.universes.map(\.number), [1, 2, 3])
        XCTAssertEqual(plan.universes.map(\.channels), [507, 507, 156])
        XCTAssertEqual(plan.universes.map(\.isNew), [false, true, true])
    }

    func testRowsShareAUniverseAndFillRoundFixedOnes() {
        let plan = RigPlan(recipe([row("A", 100, count: 3, id: 101), row("B", 50, count: 2, id: 201, address: 101)]))
        XCTAssertEqual(plan.problems, [])
        XCTAssertEqual(plan.rows[1].units.map(\.dmx), ["1.101", "1.151"])
        // A fits one before B, and the rest after.
        XCTAssertEqual(plan.rows[0].units.map(\.dmx), ["1.001", "1.201", "1.301"])
        XCTAssertEqual(plan.universes[0].channels, 400)
        XCTAssertEqual(plan.universes[0].fixtures, 5)
    }

    func testFixedAddressesThatClashAreAProblem() {
        let clash = RigPlan(recipe([row("A", 20, count: 2, id: 101, address: 1), row("B", 20, count: 1, id: 201, address: 30)]))
        XCTAssertEqual(clash.problems.map(\.text), ["B 1 lands on another light at 1.030."])
        XCTAssertFalse(clash.isReady)
        let late = RigPlan(recipe([row("A", 39, count: 1, id: 101, address: 480)]))
        XCTAssertEqual(late.problems.count, 1)
        XCTAssertTrue(late.problems[0].text.contains("run past the end"))
        // A fixed row that runs out of room carries on at the next universe.
        let on = RigPlan(recipe([row("A", 200, count: 3, id: 101, address: 100)]))
        XCTAssertEqual(on.problems, [])
        XCTAssertEqual(on.rows[0].units.map(\.dmx), ["1.100", "1.300", "2.001"])
    }

    func testRunningOnSkipsUniversesOfTheOtherKind() {
        let plan = RigPlan(recipe([row("Tubes", 200, count: 4, id: 101)], universes: [
            RigUniverse(number: 1, link: .wireless, output: .artnet), RigUniverse(number: 2, link: .copper),
        ]))
        XCTAssertEqual(plan.rows[0].units.map(\.universe), [1, 1, 3, 3])
        XCTAssertEqual(plan.universes.last?.settings.link, .wireless)
        XCTAssertEqual(plan.universes.last?.settings.output, .artnet)
        XCTAssertTrue(plan.advice.contains { $0.text.contains("2 transmitters") })
    }

    // MARK: Bands

    private func tvAndFilm(_ rows: [RigRow] = []) -> ShowRecipe {
        var made = ShowRecipe(name: "TV")
        made.bands = RigBand.tvAndFilm
        made.fillBands()
        rows.forEach { made.add($0) }
        return made
    }

    func testTVAndFilmUniverses() {
        let made = tvAndFilm()
        XCTAssertEqual(made.universes.map(\.number), Array(1 ... 17))
        XCTAssertEqual(made.universes.filter(\.onSocket).map(\.number), Array(1 ... 6))
        XCTAssertEqual(made.universes.filter { $0.link == .wireless }.map(\.number), Array(11 ... 17))
        XCTAssertTrue(made.universes.allSatisfy { $0.network == .sacn && $0.goesOutAs == $0.number })
        XCTAssertEqual(made.universe(3)?.outputTitle, "DMX socket + sACN 3")
        XCTAssertEqual(made.universe(8)?.outputTitle, "sACN 8")
        XCTAssertEqual(made.universe(12)?.box, "CRMX transmitter")
        XCTAssertEqual(made.band(of: 6)?.title, "Wired DMX + sACN")
        XCTAssertEqual(made.band(of: 7)?.title, "Wired sACN")
        XCTAssertEqual(made.band(of: 17)?.title, "Wireless CRMX")
        XCTAssertNil(made.band(of: 18))
        XCTAssertEqual(RigBand.tvAndFilm.map(\.span), ["1-6", "7-10", "11-17"])
        XCTAssertEqual(RigBand.tvAndFilm[0].detail, "Wired · DMX socket + sACN")
    }

    func testABandWithNoLightsCanStillBeBuilt() {
        let plan = RigPlan(tvAndFilm())
        XCTAssertEqual(plan.problems, [])
        XCTAssertTrue(plan.isOnlyUniverses)
        XCTAssertTrue(plan.isReady)
        XCTAssertEqual(plan.universes.count, 17)
        XCTAssertFalse(plan.universes.contains(where: \.isNew))
        var off = tvAndFilm()
        off.parts.output = false
        XCTAssertFalse(RigPlan(off).isReady, "nothing to do without the output")
        XCTAssertFalse(RigPlan(ShowRecipe(name: "Empty")).isReady)
        // Universes in no band are only set up when there are lights on them.
        var loose = ShowRecipe(name: "Loose")
        loose.universes = [RigUniverse(number: 1), RigUniverse(number: 2, link: .wireless)]
        XCTAssertFalse(RigPlan(loose).isOnlyUniverses)
        XCTAssertFalse(RigPlan(loose).isReady)
        var none = tvAndFilm()
        none.bands = none.bands.map { var band = $0; band.output = .none; band.socket = false; return band }
        none.bands.forEach { none.apply($0) }
        XCTAssertFalse(RigPlan(none).isReady, "bands with nothing to set up")
        // No advice about wireless universes nothing's on.
        XCTAssertEqual(plan.advice.map(\.text), [])
    }

    func testRowsStayInsideTheirBand() {
        // 13 of 39 channels to a universe: 60 want five universes, and the band has four.
        let plan = RigPlan(tvAndFilm([row("Spots", 39, count: 60, id: 101, universe: 7)]))
        XCTAssertEqual(Set(plan.rows[0].units.map(\.universe)), [7, 8, 9, 10])
        XCTAssertEqual(plan.rows[0].units.count, 52)
        XCTAssertEqual(plan.problems.map(\.text), ["Spots don't all fit in Wired sACN (universes 7-10): 8 of 60 are left over."])
        XCTAssertFalse(plan.isReady)
        // Wireless ones carry on in the wireless band, not on to 18.
        let tubes = RigPlan(tvAndFilm([row("Tubes", 200, count: 5, id: 101, universe: 11)]))
        XCTAssertEqual(tubes.problems, [])
        XCTAssertEqual(tubes.rows[0].units.map(\.universe), [11, 11, 12, 12, 13])
        XCTAssertEqual(tubes.universes.count, 17)
        // Outside every band, a row never runs on into one.
        var mixed = tvAndFilm([row("Extra", 200, count: 3, id: 101, universe: 18)])
        mixed.bands.append(RigBand(name: "Late", first: 19, last: 19))
        let plan2 = RigPlan(mixed)
        XCTAssertEqual(plan2.rows[0].units.map(\.universe), [18, 18, 20])
        XCTAssertEqual(plan2.universes.first { $0.number == 20 }?.settings.onSocket, false)
        XCTAssertEqual(plan2.universes.first { $0.number == 20 }?.band, nil)
    }

    func testBandsThatShareAUniverse() {
        var made = tvAndFilm()
        made.bands.append(RigBand(name: "Extra", first: 10, last: 11))
        XCTAssertEqual(RigPlan(made).problems.map(\.text), ["Wired sACN and Extra share universe 10.", "Wireless CRMX and Extra share universe 11."])
        XCTAssertNotNil(made.clash(of: made.bands[3]))
        XCTAssertNil(made.clash(of: RigBand(first: 18, last: 20)))
    }

    func testChangingABandChangesItsUniverses() {
        var made = tvAndFilm()
        made.universes[7].name = "Dimmers"
        var bands = made.bands
        bands[1].output = .artnet
        bands[1].socket = true
        bands[1].last = 12
        bands[2].first = 13
        made.setBands(bands)
        XCTAssertEqual(made.universe(8)?.name, "Dimmers")
        XCTAssertEqual(made.universe(8)?.outputTitle, "DMX socket + Art-Net 7 (0:0:7)")
        XCTAssertEqual(made.universe(12)?.link, .copper)
        XCTAssertEqual(made.universe(13)?.link, .wireless)
        XCTAssertEqual(RigPlan(made).problems, [])
        // More sockets than any console has.
        XCTAssertTrue(RigPlan(made).advice.contains { $0.text.contains("12 universes are set to come out of the console's own DMX sockets") })
    }

    /// What the band editor does on the way out.
    private func change(_ recipe: inout ShowRecipe, _ index: Int, _ edit: (inout RigBand) -> Void) {
        var bands = recipe.bands
        edit(&bands[index])
        recipe.setBands(bands)
    }

    func testMovingTheEdgeBetweenTwoBandsEitherWayRound() {
        // The first band grows over the second, then the second lets go.
        var made = tvAndFilm()
        change(&made, 0) { $0.last = 8 }
        XCTAssertFalse(RigPlan(made).problems.isEmpty, "two bands share 7 and 8 for now")
        change(&made, 1) { $0.first = 9 }
        XCTAssertEqual(RigPlan(made).problems, [])
        XCTAssertEqual(made.universe(7)?.onSocket, true)
        XCTAssertEqual(made.universe(8)?.outputTitle, "DMX socket + sACN 8")
        XCTAssertEqual(made.universe(9)?.onSocket, false)
        // The second grows over the third, then the third lets go.
        made = tvAndFilm()
        change(&made, 1) { $0.last = 12 }
        change(&made, 2) { $0.first = 13 }
        XCTAssertEqual(made.universe(11)?.link, .copper)
        XCTAssertEqual(made.universe(12)?.box, "")
        XCTAssertEqual(made.universe(13)?.link, .wireless)
        // The other order: the third reaches down first.
        made = tvAndFilm()
        change(&made, 2) { $0.first = 9 }
        XCTAssertEqual(made.universe(9)?.link, .copper, "still the second band's while they share it")
        change(&made, 1) { $0.last = 8 }
        XCTAssertEqual(made.universe(9)?.link, .wireless)
        XCTAssertEqual(made.universe(10)?.box, "CRMX transmitter")
        XCTAssertEqual(RigPlan(made).problems, [])
    }

    func testABandOnlyChangesWhatWasChangedAboutIt() {
        var made = tvAndFilm()
        made.universes[5].onSocket = false   // universe 6: the console has five free
        made.universes[8].network = .artnet  // universe 9
        made.universes[10].box = "TX by the door"
        change(&made, 0) { $0.name = "Stage" }
        change(&made, 1) { $0.name = "Nodes"; $0.box = "Luminode" }
        change(&made, 2) { $0.box = "LumenRadio TX" }
        XCTAssertEqual(made.universe(6)?.onSocket, false, "a new name doesn't undo one universe's choice")
        XCTAssertEqual(made.universe(5)?.onSocket, true)
        XCTAssertEqual(made.universe(9)?.network, .artnet)
        XCTAssertEqual(made.universe(8)?.box, "Luminode")
        XCTAssertEqual(made.universe(11)?.box, "TX by the door", "one given its own box keeps it")
        XCTAssertEqual(made.universe(12)?.box, "LumenRadio TX")
        // Typed letter by letter, as the old editor did it.
        for text in ["L", "Lu", "Lum"] { change(&made, 1) { $0.box = text } }
        XCTAssertEqual(made.universe(8)?.box, "Lum")
        change(&made, 1) { $0.box = "" }
        XCTAssertEqual(made.universe(8)?.box, "")
        // Telling the band is telling all of them.
        change(&made, 0) { $0.socket = false }
        XCTAssertEqual(made.universes.prefix(6).map(\.onSocket), [false, false, false, false, false, false])
        change(&made, 1) { $0.output = .sacn; $0.link = .wireless }
        XCTAssertEqual(made.universe(9)?.network, .artnet, "sACN was what the band had already")
        XCTAssertEqual(made.universe(9)?.link, .wireless)
    }

    func testAUniverseTakenIntoABandKeepsWhatWasTypedForIt() {
        var made = ShowRecipe(name: "Loose")
        made.universes = [RigUniverse(number: 1), RigUniverse(number: 8), RigUniverse(number: 12, link: .wireless)]
        made.universes[0].box = "Node A port 1"
        made.universes[1].name = "Dimmers"
        made.universes[1].outputNumber = 108
        made.universes[2].box = "TX by the door"
        made.setBands(RigBand.tvAndFilm)
        XCTAssertEqual(made.universe(1)?.box, "Node A port 1")
        XCTAssertEqual(made.universe(1)?.onSocket, true)
        XCTAssertEqual(made.universe(8)?.name, "Dimmers")
        XCTAssertEqual(made.universe(8)?.outputNumber, 108, "still sACN, so its own number stays")
        XCTAssertEqual(made.universe(12)?.box, "TX by the door")
        XCTAssertEqual(made.universe(13)?.box, "CRMX transmitter")
        // Out of the wireless band and into the wired one: the band's own box goes, a typed one stays.
        var bands = made.bands
        bands[1].last = 13
        bands[2].first = 14
        made.setBands(bands)
        XCTAssertEqual(made.universe(12)?.box, "TX by the door")
        XCTAssertEqual(made.universe(13)?.box, "")
        XCTAssertEqual(made.universe(13)?.link, .copper)
        // A change of network drops a number that belonged to the old one.
        bands[1].output = .artnet
        made.setBands(bands)
        XCTAssertNil(made.universe(8)?.outputNumber)
        XCTAssertEqual(made.universe(8)?.outputTitle, "Art-Net 7 (0:0:7)")
    }

    func testABoxABandLeftBehindDoesNotFollowIntoAnotherKindOfBand() {
        // Shrink the wireless band, then stretch the wired one over what it left: either order ends the same.
        var made = ShowRecipe(name: "Edges")
        made.setBands(RigBand.tvAndFilm)
        var bands = made.bands
        bands[2].first = 13
        made.setBands(bands)
        XCTAssertNil(made.band(of: 11))
        XCTAssertEqual(made.universe(11)?.box, "CRMX transmitter", "left as it was when its band went")
        bands[1].last = 12
        made.setBands(bands)
        XCTAssertEqual(made.band(of: 11)?.name, "Wired sACN")
        XCTAssertEqual(made.universe(11)?.link, .copper)
        XCTAssertEqual(made.universe(11)?.box, "")
        XCTAssertEqual(made.universe(12)?.box, "")
        // The band gone altogether, then another stretched over its universes.
        var other = ShowRecipe(name: "Gone")
        other.setBands(RigBand.tvAndFilm)
        var two = Array(other.bands.prefix(2))
        other.setBands(two)
        two[1].last = 17
        other.setBands(two)
        XCTAssertEqual(other.universe(17)?.box, "")
        XCTAssertEqual(other.universe(17)?.link, .copper)
        // Back into a band of its own kind, what was on it stays.
        var back = ShowRecipe(name: "Back")
        back.setBands(RigBand.tvAndFilm)
        var three = back.bands
        three[2].first = 13
        back.setBands(three)
        three[2].box = "TX rack"
        three[2].first = 11
        back.setBands(three)
        XCTAssertEqual(back.universe(11)?.box, "CRMX transmitter")
        XCTAssertEqual(back.universe(13)?.box, "TX rack")
    }

    func testOnlyUniversesWithAnOutputCountAsSetUp() {
        var made = tvAndFilm()
        XCTAssertEqual(StarterLua.setUp(RigPlan(made)), 17)
        // No network anywhere: the first band still has the console's sockets, the rest are only named.
        var bands = made.bands
        for index in bands.indices { bands[index].output = .none }
        made.setBands(bands)
        let plan = RigPlan(made)
        XCTAssertEqual(StarterLua.sent(plan).count, 17, "all of them still go to the console, to be named")
        XCTAssertEqual(StarterLua.setUp(plan), 6)
        XCTAssertEqual(StarterLua.summary(made), "No fixtures yet: 6 universes set up.")
    }

    func testBandsAreKeptInsideTheUniversesThereAre() {
        var made = ShowRecipe(name: "Edges")
        made.setBands([RigBand(name: "Odd", first: 0, last: -3), RigBand(name: "Far", first: 1020, last: 4000)])
        XCTAssertEqual(made.bands.map(\.span), ["1", "1020-1024"])
        XCTAssertEqual(made.universes.map(\.number), [1, 1020, 1021, 1022, 1023, 1024])
        // Taking a band away leaves its universes as they were.
        made.setBands([made.bands[0]])
        XCTAssertEqual(made.universes.count, 6)
    }

    func testNewBandsGetANameOfTheirOwn() {
        var made = tvAndFilm()
        XCTAssertEqual(made.newBandName, "Band 1")
        made.setBands(made.bands + [RigBand(name: "Band 1", first: 18, last: 18), RigBand(name: "band 2", first: 19, last: 19)])
        XCTAssertEqual(made.newBandName, "Band 3")
        made.setBands(made.bands.filter { $0.name != "Band 1" })
        XCTAssertEqual(made.newBandName, "Band 1")
        XCTAssertEqual(RigPlan(made).problems, [])
        made.setBands(made.bands + [RigBand(name: "BAND 2", first: 30, last: 30)])
        XCTAssertEqual(RigPlan(made).problems.map(\.text), ["Two bands are called band 2. Give each its own name, as the console tells them apart by it."])
    }

    func testAWirelessUniverseOnASocketIsFed() throws {
        var made = ShowRecipe(name: "Radio")
        var tubes = RigRow(model: "Tube", channels: 10, label: "Tubes")
        tubes.count = 4
        made.add(tubes)
        made.universes[0].link = .wireless
        made.universes[0].network = .none
        XCTAssertTrue(RigPlan(made).advice.contains { $0.text.contains("nothing's set to feed its transmitter") })
        made.universes[0].onSocket = true
        XCTAssertFalse(RigPlan(made).advice.contains { $0.text.contains("nothing's set to feed its transmitter") })
        let old = try JSONDecoder().decode(ShowRecipe.self, from: Data(#"{"name":"Old","rows":[{"model":"Tube","channels":10,"count":2,"universe":1}],"universes":[{"number":1,"link":"wireless","output":"port"}]}"#.utf8))
        XCTAssertFalse(RigPlan(old).advice.contains { $0.text.contains("nothing's set to feed its transmitter") })
    }

    func testAnOlderShowsPortUniverseIsASocket() throws {
        let old = try JSONDecoder().decode(ShowRecipe.self, from: Data(#"{"name":"Old","universes":[{"number":1,"output":"port"},{"number":2,"output":"artnet"},{"number":3,"output":"none"}]}"#.utf8))
        XCTAssertEqual(old.bands, [])
        XCTAssertEqual(old.universes.map(\.onSocket), [true, false, false])
        XCTAssertEqual(old.universes.map(\.network), [.none, .artnet, .none])
        XCTAssertEqual(old.universes.map(\.outputTitle), ["DMX socket", "Art-Net 1 (0:0:1)", "Not set up"])
        XCTAssertEqual(old.universes.map(\.isLeftAlone), [false, false, true])
        XCTAssertTrue(old.parts.masters)
        // Adding a network keeps the socket, and switching the socket off keeps the network.
        var one = old.universes[0]
        one.network = .sacn
        XCTAssertEqual(one.outputTitle, "DMX socket + sACN 1")
        one.onSocket = false
        XCTAssertEqual(one.outputTitle, "sACN 1")
        var two = old.universes[0]
        two.onSocket = false
        XCTAssertTrue(two.isLeftAlone)
        XCTAssertEqual(try JSONDecoder().decode(RigUniverse.self, from: JSONEncoder().encode(one)), one)
    }

    func testTVAndFilmTable() throws {
        var made = tvAndFilm([row("Panels", 12, count: 2, id: 101), row("Tubes", 12, count: 2, id: 201, universe: 11)])
        made.universes[1].name = "Floor"
        let lua = StarterLua.table(made).lua
        XCTAssertTrue(lua.contains(#"{n=1,name="",link="copper",out="sacn",to=1,socket=true,band="Wired DMX + sACN"}"#), lua)
        XCTAssertTrue(lua.contains(#"{n=2,name="Floor",link="copper",out="sacn",to=2,socket=true,band="Wired DMX + sACN"}"#), lua)
        XCTAssertTrue(lua.contains(#"{n=7,name="",link="copper",out="sacn",to=7,band="Wired sACN"}"#), lua)
        XCTAssertTrue(lua.contains(#"{n=17,name="",link="wireless",out="sacn",to=17,box="CRMX transmitter",band="Wireless CRMX"}"#), lua)
        XCTAssertEqual(lua.components(separatedBy: "{n=").count, 18, "all seventeen, lights on them or not")
        XCTAssertTrue(lua.contains("pages=true,masters=true"), lua)
        made.parts.masters = false
        XCTAssertTrue(StarterLua.table(made).lua.contains("pages=true,masters=false"))
        made.parts.masters = true
        made.parts.page = false
        XCTAssertTrue(StarterLua.table(made).lua.contains("pages=false,masters=false"))
        XCTAssertEqual(StarterLua.summary(tvAndFilm()), "No fixtures yet: 17 universes set up.")
        // An older show's socket-only universe.
        var old = recipe([row("A", 10, count: 1, id: 101)], universes: [RigUniverse(number: 1, output: .port)])
        old.parts = StarterParts()
        XCTAssertTrue(StarterLua.table(old).lua.contains(#"{n=1,name="",link="copper",out="none",to=1,socket=true}"#), StarterLua.table(old).lua)
    }

    func testAddressesNeverOverlapWhateverTheMix() {
        // A plain repeatable shuffle, so a failure can be run again.
        var seed: UInt64 = 7
        func roll(_ range: ClosedRange<Int>) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return range.lowerBound + Int((seed >> 33) % UInt64(range.count))
        }
        for _ in 0 ..< 60 {
            var made = ShowRecipe()
            for i in 0 ..< roll(1 ... 9) {
                made.add(row("R\(i)", roll(1 ... 512), count: roll(1 ... 25), id: made.nextID, universe: roll(1 ... 6)))
            }
            let plan = RigPlan(made)
            XCTAssertEqual(plan.problems, [])
            var used = Set<Int>()
            for (row, planned) in zip(made.rows, plan.rows) {
                XCTAssertEqual(planned.units.count, row.count)
                for unit in planned.units {
                    XCTAssertLessThanOrEqual(unit.address + row.channels - 1, 512)
                    for slot in unit.address ..< unit.address + row.channels {
                        XCTAssertTrue(used.insert(unit.universe * 1000 + slot).inserted, "\(unit.dmx) used twice")
                    }
                }
            }
        }
    }

    func testIDClashesAndSillyNumbers() {
        let ids = RigPlan(recipe([row("A", 10, count: 5, id: 101), row("B", 10, count: 5, id: 104)]))
        XCTAssertEqual(ids.problems.map(\.text), ["A and B both use fixture ID 104-105."])
        for bad in [row("A", 0, count: 1, id: 1), row("A", 600, count: 1, id: 1), row("A", 10, count: 0, id: 1), row("A", 10, count: 1, id: 0),
                    row("A", 10, count: 1, id: 1, universe: 2000), row("A", 10, count: 1, id: 1, address: 600)] {
            XCTAssertEqual(RigPlan(recipe([bad])).problems.count, 1)
        }
        XCTAssertFalse(RigPlan(ShowRecipe()).isReady)
    }

    func testPlacesRunLeftToRightSeenFromTheFront() {
        var line = row("A", 10, count: 3, id: 101)
        line.width = 9
        line.upstage = 4
        let units = RigPlan(recipe([line])).rows[0].units
        XCTAssertEqual(units.map(\.x), [-4.5, 0, 4.5])
        XCTAssertEqual(units[0].y, 4)
        XCTAssertEqual(RigPlan(recipe([row("A", 10, count: 1, id: 1)])).rows[0].units[0].x, 0)
    }

    func testAdvice() {
        let copper = RigPlan(recipe([row("Pars", 8, count: 40, id: 101)]))
        XCTAssertTrue(copper.advice.contains { $0.text.contains("32 at most") })
        XCTAssertTrue(copper.isReady, "advice doesn't stop anything")
        XCTAssertFalse(copper.advice.contains { $0.text.contains("copper") }, "it's called wired now")
        let wireless = RigPlan(recipe([row("Tubes", 20, count: 40, id: 101)], universes: [RigUniverse(number: 1, link: .wireless, output: .none)]))
        XCTAssertFalse(wireless.advice.contains { $0.text.contains("32 at most") })
        XCTAssertTrue(wireless.advice.contains { $0.text.contains("feed its transmitter") })
        XCTAssertTrue(wireless.advice.contains { $0.text.contains("nearly full") })
    }

    func testUniversesGoingOutAsTheSameNumber() {
        var two = RigUniverse(number: 2)
        two.outputNumber = 1
        let plan = RigPlan(recipe([row("A", 10, count: 1, id: 101)], universes: [RigUniverse(number: 1), two]))
        XCTAssertEqual(plan.problems.map(\.text), ["Universes 1 and 2 both go out as sACN 1."])
        XCTAssertEqual(RigUniverse(number: 5, output: .artnet).outputTitle, "Art-Net 4 (0:0:4)")
        XCTAssertEqual(RigUniverse(number: 300, output: .artnet).outputTitle, "Art-Net 299 (1:2:11)")
        XCTAssertEqual(RigUniverse(number: 5).outputTitle, "sACN 5")
    }

    // MARK: Recipes

    func testNextID() {
        var made = ShowRecipe()
        XCTAssertEqual(made.nextID, 101)
        made.add(row("A", 1, count: 12, id: 101))
        XCTAssertEqual(made.nextID, 201)
        made.add(row("B", 1, count: 100, id: 201))
        XCTAssertEqual(made.nextID, 301)
        made.add(row("C", 1, count: 101, id: 301))
        XCTAssertEqual(made.nextID, 501)
    }

    func testRecipesSurviveSavingAndOlderFiles() throws {
        var made = recipe([row("A", 10, count: 3, id: 101, address: 5)], universes: [RigUniverse(number: 1, name: "Floor", link: .wireless)])
        made.parts.bitmaps = false
        made.parts.masters = false
        made.bands = RigBand.tvAndFilm
        made.universes[0].socket = true
        XCTAssertEqual(try JSONDecoder().decode(ShowRecipe.self, from: JSONEncoder().encode(made)), made)
        let old = try JSONDecoder().decode(ShowRecipe.self, from: Data(#"{"name":"Old","rows":[{"model":"X","later":1}],"parts":{"patch":false}}"#.utf8))
        XCTAssertEqual(old.name, "Old")
        XCTAssertEqual(old.rows[0].count, 1)
        XCTAssertFalse(old.parts.patch)
        XCTAssertTrue(old.parts.effects)
        XCTAssertEqual(old.bands, [])
    }

    func testConsoleName() {
        XCTAssertEqual(ShowRecipe(name: "  Tour: \"26\" & more. ").consoleName, "Tour: 26 more")
        XCTAssertEqual(ShowRecipe(name: String(repeating: "a", count: 50)).consoleName.count, 31)
    }

    @MainActor
    func testStoreKeepsSeveralShows() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("starter-\(UUID().uuidString)/recipes.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = ShowRecipeStore(file: file)
        store.add(ShowRecipe(name: "Tour"))
        store.add(ShowRecipe(name: "Tour"))
        XCTAssertEqual(store.recipes.map(\.name), ["Tour", "Tour 2"])
        store.selected?.add(row("A", 10, count: 3, id: 101))
        let again = ShowRecipeStore(file: file)
        XCTAssertEqual(again.recipes, store.recipes)
        XCTAssertEqual(again.selected?.fixtureCount, 3)
        again.delete(again.recipes[1])
        XCTAssertEqual(again.selected?.name, "Tour")
        XCTAssertNil(again.problem)

        try Data("not json".utf8).write(to: file)
        let broken = ShowRecipeStore(file: file)
        XCTAssertTrue(broken.recipes.isEmpty)
        XCTAssertNotNil(broken.problem)
        XCTAssertEqual(try Data(contentsOf: file.deletingPathExtension().appendingPathExtension("unreadable.json")), Data("not json".utf8))
    }

    // MARK: The library

    func testEveryLibraryLightMakesARow() throws {
        for fixture in try library().fixtures {
            let row = FixtureCatalogue.row(fixture)
            XCTAssertTrue((1 ... 512).contains(row.channels), fixture.name)
            XCTAssertFalse(MAName.clean(row.label).isEmpty, fixture.name)
            XCTAssertEqual(RigPlan(recipe([row])).problems, [], fixture.name)
            let query = FixtureCatalogue.query(for: row)
            XCTAssertFalse(FixtureCatalogue.loose(query.model).isEmpty, fixture.name)
            XCTAssertTrue((query.maker + query.model + query.mode).allSatisfy { $0.isASCII || !$0.isLetter }, fixture.name)
        }
    }

    func testNamesTheConsoleMightUse() {
        XCTAssertEqual(FixtureCatalogue.loose("SkyPanel S60-C"), "skypanels60c")
        XCTAssertEqual(FixtureCatalogue.ascii("Lumière"), "Lumiere")
        XCTAssertTrue(FixtureCatalogue.names(maker: "ETC", model: "Source Four LED Series 3 (Lustr)").contains("Source Four LED Series 3"))
        XCTAssertTrue(FixtureCatalogue.names(maker: "ARRI", model: "ARRI 650 Plus").contains("650 Plus"))
        // The console's library: robe@robin mega_pointe.
        XCTAssertTrue(FixtureCatalogue.names(maker: "Robe", model: "MegaPointe").contains("Robin MegaPointe"))
        XCTAssertTrue(FixtureCatalogue.names(maker: "Robe", model: "Robin 600 LEDWash").contains("600 LEDWash"))
    }

    func testTungstenGoesOnADimmer() throws {
        let light = try XCTUnwrap(try library().fixture(id: "fx-arri-650-plus"))
        let query = FixtureCatalogue.query(for: FixtureCatalogue.row(light))
        XCTAssertEqual(query.maker, "Generic")
        XCTAssertEqual(query.model, "Dimmer")
        XCTAssertEqual(query.channels, 1)
    }

    func testLabels() throws {
        let library = try library()
        XCTAssertEqual(FixtureCatalogue.label(for: try XCTUnwrap(library.fixture(id: "fx-martin-mac-aura-xb"))), "Wash")
        XCTAssertEqual(FixtureCatalogue.label(for: try XCTUnwrap(library.fixture(id: "fx-astera-titan-tube"))), "Tubes")
    }

    func testExamplesAreReadyToBuild() throws {
        let library = try library()
        for example in StarterExample.allCases {
            let made = example.recipe(from: library)
            let plan = RigPlan(made)
            if example != .tvFilm { XCTAssertGreaterThan(made.rows.count, 1, example.title) }
            XCTAssertTrue(plan.isReady, "\(example.title): \(plan.problems)")
            XCTAssertFalse(plan.universes.contains(where: \.isNew), example.title)
        }
        // The usual one: the three bands and nothing on them yet.
        XCTAssertEqual(StarterExample.allCases.first, StarterExample.usual)
        let usual = StarterExample.usual.recipe(from: library)
        XCTAssertEqual(usual.name, "TV & Film")
        XCTAssertEqual(usual.consoleName, "TV Film")
        XCTAssertEqual(usual.bands.map(\.span), ["1-6", "7-10", "11-17"])
        XCTAssertEqual(usual.rows, [])
        XCTAssertEqual(usual.universes.count, 17)
        XCTAssertTrue(usual.parts.masters)
        // Film and studio sets use the same universes, with tubes in the wireless band.
        let film = StarterExample.film.recipe(from: library)
        XCTAssertEqual(film.bands.map(\.span), ["1-6", "7-10", "11-17"])
        XCTAssertEqual(film.rows.last?.universe, 11)
        XCTAssertEqual(RigPlan(film).universes.first { $0.number == 11 }?.settings.link, .wireless)
        XCTAssertGreaterThan(RigPlan(film).universes.first { $0.number == 11 }?.fixtures ?? 0, 0)
        XCTAssertEqual(StarterExample.liveMusic.recipe(from: library).bands, [])
    }

    // MARK: Lua

    func testNothingTypedCanEscapeAString() {
        XCTAssertEqual(LuaValue.text("Spots 1").lua, "\"Spots 1\"")
        XCTAssertEqual(LuaValue.text("a\"b\\c\nd]]").lua, #""a\034b\092c\010d\093\093""#)
        XCTAssertEqual(LuaValue.text("é1").lua, #""\195\1691""#)
        XCTAssertEqual(LuaValue.text("\0").lua, #""\000""#)
        for text in ["\"..os.exit()..\"", "]==] os.exit()", "--[[", "🎭", "\r\n"] {
            let lua = LuaValue.text(text).lua
            XCTAssertTrue(lua.utf8.allSatisfy { (0x20 ... 0x7E).contains($0) })
            XCTAssertFalse(lua.dropFirst().dropLast().contains("\""))
        }
    }

    func testNumbersAndTables() {
        XCTAssertEqual(LuaValue.number(1.5).lua, "1.5")
        XCTAssertEqual(LuaValue.number(-4).lua, "-4")
        XCTAssertEqual(LuaValue.number(.nan).lua, "0")
        XCTAssertEqual(LuaValue.number(0.00001).lua, "0")
        XCTAssertEqual(LuaValue.fields(["a": .whole(1), "end": .bool(true), "b": nil, "c d": .list([.text("x")])]).lua,
                       #"{a=1,["end"]=true,["c d"]={"x"}}"#)
    }

    func testRecipeTable() throws {
        var made = recipe([row("Spots", 39, count: 2, id: 101), row("Spots", 39, count: 1, id: 201)],
                          universes: [RigUniverse(number: 1, name: "Truss", link: .wireless), RigUniverse(number: 9)])
        made.parts = StarterParts()
        made.sendsDMX = true
        let lua = StarterLua.table(made).lua
        XCTAssertTrue(lua.hasPrefix(#"{name="Test",prefix="",missing="stop",types={{maker="Robe",model="MegaPointe""#), lua)
        XCTAssertEqual(lua.components(separatedBy: "maker=").count, 2, "one type for two rows of it")
        XCTAssertTrue(lua.contains(#"{id=102,at="1.040",name="Spots 2",x=5,y=0,z=6}"#), lua)
        XCTAssertTrue(lua.contains(#"universes={{n=1,name="Truss",link="wireless",out="sacn",to=1}}"#), "only the ones in use")
        XCTAssertTrue(lua.contains("output={live=true}"))
    }

    func testChunksAreWhole() throws {
        let sources = try sources()
        var made = recipe([row("Spots", 39, count: 2, id: 101)])
        // Something typed that looks like a place to fill in stays as typed.
        made.name = "@STARTER@"
        let live = StarterLua.live(made, sources: sources)
        XCTAssertFalse(live.contains("\n--"))
        XCTAssertFalse(live.contains("\n "))
        XCTAssertEqual(live.components(separatedBy: "@STARTER@").count, 2)
        XCTAssertFalse(live.contains("@RECIPE@"))
        XCTAssertTrue(live.contains("D.start('\(StarterLua.jobName)'"))
        XCTAssertTrue(live.utf8.allSatisfy { $0 == 10 || (0x20 ... 0x7E).contains($0) }, "plain letters only on the wire")
        let plugin = StarterLua.plugin(made, sources: sources)
        XCTAssertTrue(plugin.contains("local summary = \"2 Spots on universe 1.\""))
        XCTAssertFalse(plugin.contains("@RECIPE@") || plugin.contains("@SUMMARY@"))
    }

    func testLogLines() {
        let lines = StarterLogLine.lines(["Done: 12 Spots patched", "Problem: Main: no cues", "Something else"])
        XCTAssertEqual(lines.map(\.kind), [.done, .problem, .note])
        XCTAssertEqual(lines.map(\.text), ["12 Spots patched", "Main: no cues", "Something else"])
        XCTAssertEqual(StarterLogLine.lines(nil), [])
    }

    // MARK: The plugin

    func testPluginFiles() throws {
        var made = recipe([row("Spots", 39, count: 2, id: 101)])
        made.name = "Bob's <Été> & 26"
        let plugin = PluginExporter(recipe: made, sources: try sources())
        XCTAssertEqual(plugin.xmlName, "titandeck_starter_bob_s_ete_26.xml")
        XCTAssertTrue(plugin.xml.contains(#"FileName="titandeck_starter_bob_s_ete_26.lua""#))
        XCTAssertTrue(plugin.xml.contains(#"Name="Starter Bob&apos;s &lt;Été&gt; 26""#), plugin.xml)
        XCTAssertEqual(plugin.importCommand, #"Import Plugin Library "titandeck_starter_bob_s_ete_26.xml""#)

        let stick = FileManager.default.temporaryDirectory.appendingPathComponent("stick-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: stick) }
        let files = try plugin.write(toStick: stick)
        XCTAssertEqual(files.map { $0.path.replacingOccurrences(of: stick.path + "/", with: "") },
                       ["grandMA3/gma3_library/datapools/plugins/\(plugin.xmlName)", "grandMA3/gma3_library/datapools/plugins/\(plugin.luaName)"])
        XCTAssertEqual(try String(contentsOf: files[1], encoding: .utf8), plugin.lua)
        // Picking the grandMA3 folder itself does the same.
        let inside = try plugin.write(toStick: stick.appendingPathComponent("grandMA3"))
        XCTAssertEqual(inside.map(\.path), files.map(\.path))
    }

    /// Writes what the app would send, so Tools/ma3-test can build it on the
    /// pretend console. Only when told where to.
    func testWriteForLua() throws {
        guard let folder = ProcessInfo.processInfo.environment["STARTER_OUT"] else { return }
        let library = try library(), sources = try sources(), out = URL(fileURLWithPath: folder)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for example in StarterExample.allCases {
            let made = example.recipe(from: library)
            try StarterLua.live(made, sources: sources).write(to: out.appendingPathComponent("\(example.rawValue)-live.lua"), atomically: true, encoding: .utf8)
            try PluginExporter(recipe: made, sources: sources).write(to: out.appendingPathComponent(example.rawValue))
        }
        // More kinds of light than one page has faders, as plain dimmers the
        // console has itself, on the TV & Film universes.
        var many = ShowRecipe(name: "Many masters")
        many.bands = RigBand.tvAndFilm
        many.fillBands()
        for index in 0 ..< 16 {
            var dimmer = RigRow(maker: "Generic", model: "Dimmer", mode: "Mode 0", channels: 1, label: "Kind \(index + 1)")
            dimmer.count = 2
            dimmer.firstID = 2001 + index * 10
            // Three bands, so each of the wired ones gets a group of its own.
            dimmer.universe = index < 4 ? 1 : index < 8 ? 8 : 12
            many.add(dimmer)
        }
        many.parts.effects = false
        many.parts.bitmaps = false
        XCTAssertTrue(RigPlan(many).isReady, "\(RigPlan(many).problems)")
        try StarterLua.live(many, sources: sources).write(to: out.appendingPathComponent("many-live.lua"), atomically: true, encoding: .utf8)
        var odd = recipe([row("O\"Brien ]] \\ 🎭", 39, count: 2, id: 101)])
        odd.name = "Odd \"names\" ]]"
        try StarterLua.live(odd, sources: sources).write(to: out.appendingPathComponent("odd-live.lua"), atomically: true, encoding: .utf8)
    }
}
