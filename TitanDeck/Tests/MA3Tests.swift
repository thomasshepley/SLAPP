import XCTest
@testable import TitanDeck

final class MA3Tests: XCTestCase {
    private static var folder: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/MA3")
    }

    private static func lua(_ name: String) throws -> String {
        try String(contentsOf: folder.appendingPathComponent(name + ".lua"), encoding: .utf8)
    }

    func testOSCIsPaddedToFours() {
        let data = OSCMessage.encode("/gma3/cmd", "Go+")
        XCTAssertEqual(data.count % 4, 0)
        XCTAssertEqual([UInt8](data), Array("/gma3/cmd\0\0\0,s\0\0Go+\0".utf8))
        XCTAssertEqual([UInt8](OSCMessage.encode("/cmd", "Go+x")), Array("/cmd\0\0\0\0,s\0\0Go+x\0\0\0\0".utf8))
    }

    func testLoaderIsSafeInsideACommand() throws {
        let boot = MA3Wire.minified(try Self.lua("boot"))
        XCTAssertFalse(boot.contains("\""))
        XCTAssertFalse(boot.contains("$"))
        XCTAssertFalse(boot.contains("]==]"))
        XCTAssertFalse(boot.contains("--"))
        let commands = MA3Wire.bootCommands(loader: try Self.lua("boot"), token: "abc")
        XCTAssertGreaterThan(commands.count, 2)
        for command in commands {
            XCTAssertLessThan(command.utf8.count, 900)
            XCTAssertEqual(command.filter { $0 == "\"" }.count, 2, "only the quotes round the Lua")
        }
        XCTAssertTrue(commands.last?.contains("8800,'abc'") ?? false)
    }

    #if canImport(UIKit)
    @MainActor
    func testTheAppCarriesTheConsoleCode() {
        XCTAssertTrue(MA3Link.lua("boot").contains("TD1"))
        XCTAssertTrue(MA3Link.lua("core").contains("VERSION"))
    }
    #endif

    func testVersionsMatch() throws {
        let core = try Self.lua("core")
        let stamped = MA3Wire.stamped(core)
        XCTAssertTrue(stamped.lua.contains("local VERSION = '\(stamped.version)'\n"))
        XCTAssertEqual(stamped.version, MA3Wire.stamped(core).version)
        XCTAssertNotEqual(stamped.version, MA3Wire.stamped(core + " ").version)
    }

    func testPrefixes() {
        XCTAssertEqual(MA3Wire.osc("x", prefix: nil), [OSCMessage.encode("/gma3/cmd", "x"), OSCMessage.encode("/cmd", "x")])
        XCTAssertEqual(MA3Wire.osc("x", prefix: "/foh/"), [OSCMessage.encode("/foh/cmd", "x")])
        XCTAssertEqual(MA3Wire.osc("x", prefix: ""), [OSCMessage.encode("/cmd", "x")])
    }

    func testOperations() throws {
        func text(_ request: ConsoleRequest) throws -> String {
            let o = try MA3Wire.operation(request)
            return o.op + " " + o.body
        }
        XCTAssertEqual(try text(.command("Go+\nSequence 1")), "cmd Go+ Sequence 1")
        XCTAssertEqual(try text(.key(.n7)), "key NUM7")
        XCTAssertEqual(try text(.key(.store)), "key STORE")
        XCTAssertEqual(try text(.executor(page: 1, number: 101, down: true)), "press 1.101")
        XCTAssertEqual(try text(.executor(page: 1, number: 101, down: false)), "unpress 1.101")
        XCTAssertEqual(try text(.fader(page: 2, number: 201, function: "Temp", level: 33.333)), "fader 2.201 Temp 33.3")
        XCTAssertEqual(try text(.fader(page: 2, number: 201, function: nil, level: 5)), "fader 2.201  5.0")
        XCTAssertEqual(try text(.turn(attribute: "Pan", clicks: -2, fine: true)), "turn Pan -2.00 fine")
        XCTAssertEqual(try text(.watch([.status, .encoders])), "want en st")
        XCTAssertEqual(try text(.tap(pool: "Preset 4", number: 5)), "tap Preset 4.5|At Preset 4.5")
        XCTAssertThrowsError(try text(.key(.label)))
    }

    func testPartsAndAssembly() {
        let part = MA3Wire.part(Data("TD1 p3 2 2 ex world wide".utf8))
        XCTAssertEqual(part, MA3Wire.Part(id: "p3", index: 2, count: 2, kind: "ex", text: Data("world wide".utf8)))
        XCTAssertNil(MA3Wire.part(Data("TD1 p3 3 2 ex x".utf8)))
        XCTAssertNil(MA3Wire.part(Data("hello".utf8)))
        XCTAssertEqual(MA3Wire.part(Data("TD1 4 1 1 ok ".utf8))?.text, Data())
        var assembler = MA3Wire.Assembler()
        XCTAssertNil(assembler.add(part!))
        XCTAssertEqual(assembler.add(MA3Wire.part(Data("TD1 p3 1 2 ex hello ".utf8))!), Data("hello world wide".utf8))
    }

    /// What core.lua sends (from its own tests) reads as the app's model.
    func testReadsTheConsolesNews() {
        let asking = #"{"answers":["Overwrite","Cancel"],"ask":"Store to Group 1 'Auras'","line":"Store Group 1"}"#
        guard case let .status(question)? = MA3Wire.event(kind: "st", json: Data(asking.utf8)) else { return XCTFail("no status") }
        XCTAssertEqual(question.ask, "Store to Group 1 'Auras'")
        XCTAssertEqual(question.answers, ["Overwrite", "Cancel"])
        let status = #"{"blind":false,"highlight":true,"last":"OK: Fixture 1","line":"Store Group ","page":1,"preview":false,"selected":3,"show":"Tour 26","version":"2.5.1.1"}"#
        guard case let .status(s)? = MA3Wire.event(kind: "st", json: Data(status.utf8)) else { return XCTFail("status") }
        XCTAssertEqual(s.line, "Store Group ")
        XCTAssertEqual(s.highlight, true)
        let encoders = #"{"bank":2,"banks":[{"n":1,"name":"Dimmer","pages":1}],"page":1,"slots":[{"attribute":"Pan","from":-225,"n":1,"there":true,"to":225,"value":52.2},{"n":2}]}"#
        guard case let .encoders(e)? = MA3Wire.event(kind: "en", json: Data(encoders.utf8)) else { return XCTFail("encoders") }
        XCTAssertEqual(e.slots.first?.value, 52.2)
        XCTAssertNil(e.slots.last?.attribute)
        guard case let .encoders(none)? = MA3Wire.event(kind: "en", json: Data(#"{"why":"Busy."}"#.utf8)) else { return XCTFail("why") }
        XCTAssertEqual(none.why, "Busy.")
        guard case let .cues(c)? = MA3Wire.event(kind: "cu", json: Data(#"{"items":[{"index":3,"n":1.5,"name":"Verse","now":true}]}"#.utf8)) else { return XCTFail("cues") }
        XCTAssertEqual(c.items.first?.number, "1.5")
        XCTAssertNil(MA3Wire.event(kind: "zz", json: Data()))
    }

    // MARK: The conversation, against a pretend console

    private func session() -> MA3Session {
        MA3Session(token: "tok", loader: "local a=1\nreturn a", core: String(repeating: "x", count: 2500), prefix: "")
    }

    private struct Sent { var id: Int; var op: String; var body: String }

    private func packets(_ out: [MA3Session.Outgoing]) -> [Sent] {
        out.compactMap { message in
            guard case let .packet(data, _) = message else { return nil }
            let f = String(decoding: data, as: UTF8.self).split(separator: " ", maxSplits: 4, omittingEmptySubsequences: false)
            return Sent(id: Int(f[2]) ?? 0, op: String(f[3]), body: f.count > 4 ? String(f[4]) : "")
        }
    }

    private func reply(_ id: Int, _ text: String, kind: String = "ok") -> Data { Data("TD1 \(id) 1 1 \(kind) \(text)".utf8) }

    /// Brings a session up, returning the time it got there.
    private func bringUp(_ s: inout MA3Session) -> TimeInterval {
        _ = s.start(now: 0)
        XCTAssertFalse(s.tick(now: 0).send.isEmpty)
        let hello = packets(s.tick(now: 0.2).send)
        XCTAssertEqual(hello.count, 8, "every port is tried")
        XCTAssertEqual(s.receive(reply(hello[0].id, "0 8802"), from: 8802, now: 0.3), [.event(.state(.connecting("Getting the console ready...")))])
        XCTAssertEqual(s.port, 8802)
        let parts = packets(s.tick(now: 0.3).send).filter { $0.op == "put" }
        XCTAssertEqual(parts.count, 3)
        for part in parts { XCTAssertEqual(s.receive(reply(part.id, "1"), from: 8802, now: 0.4), []) }
        let run = packets(s.tick(now: 0.4).send).filter { $0.op == "run" }
        XCTAssertEqual(run.first?.body, "3")
        XCTAssertEqual(s.receive(reply(run[0].id, "1"), from: 8802, now: 0.5), [.event(.state(.connected))])
        XCTAssertTrue(s.isReady)
        return 0.5
    }

    func testComesUpAndWatches() {
        var s = session()
        s.watch("ex st", now: 0)
        let now = bringUp(&s)
        XCTAssertTrue(packets(s.tick(now: now).send).contains { $0.op == "want" && $0.body == "ex st" })
    }

    func testAlreadyRunningSkipsTheUpload() {
        var s = session()
        _ = s.start(now: 0)
        _ = s.tick(now: 0)
        let hello = packets(s.tick(now: 0.2).send)
        XCTAssertEqual(s.receive(reply(hello[0].id, "\(s.coreVersion) 8800"), from: 8800, now: 0.3), [.event(.state(.connected))])
    }

    func testAsksAgainThenGivesUp() {
        var s = session()
        var now = bringUp(&s)
        _ = s.tick(now: now)
        let id = s.ask("cmd", Data("Go+".utf8), now: now)
        var tries = 0
        var gaveUp = false
        while now < 5 {
            now += 0.03
            // The console still answers everything but this.
            let due = s.tick(now: now)
            for p in packets(due.send) {
                if p.id == id { tries += 1 } else { _ = s.receive(reply(p.id, "1 8802"), from: 8802, now: now) }
            }
            if due.outcomes.contains(.answered(id: id, .failure(ConsoleError("The console didn't answer.")))) { gaveUp = true }
        }
        XCTAssertGreaterThan(tries, 3)
        XCTAssertLessThan(tries, 12, "without flooding it")
        XCTAssertTrue(gaveUp)
        XCTAssertTrue(s.isReady)
    }

    func testAnswersOnceEvenIfItComesTwice() {
        var s = session()
        let now = bringUp(&s)
        let id = s.ask("cmd", Data(), now: now)
        XCTAssertEqual(s.receive(reply(id, "nope", kind: "no"), from: 8802, now: now), [.answered(id: id, .failure(ConsoleError("nope")))])
        XCTAssertEqual(s.receive(reply(id, "nope", kind: "no"), from: 8802, now: now), [])
    }

    func testAQuietConsoleIsLookedForAgain() {
        var s = session()
        let now = bringUp(&s)
        let id = s.ask("cmd", Data(), now: now, timeout: 60)
        let due = s.tick(now: now + MA3Session.quiet + 1)
        XCTAssertTrue(due.outcomes.contains(.answered(id: id, .failure(ConsoleError("The console stopped answering.")))))
        XCTAssertTrue(due.outcomes.contains(.event(.state(.connecting("Looking for the console...")))))
        XCTAssertTrue(due.send.contains { if case .osc = $0 { true } else { false } })
        var failed = false
        for step in 0 ..< 300 {
            for outcome in s.tick(now: now + 8 + Double(step) * 0.03).outcomes {
                if case .event(.state(.failed)) = outcome { XCTAssertFalse(failed, "said once"); failed = true }
            }
        }
        XCTAssertTrue(failed)
    }

    func testAShowLoadPutsTheCodeBack() {
        var s = session()
        let now = bringUp(&s)
        let hello = packets(s.tick(now: now + 2.5).send).first { $0.op == "hi" }
        let out = s.receive(reply(hello?.id ?? 0, "0 8800"), from: 8802, now: now + 2.6)
        XCTAssertTrue(out.contains(.event(.state(.connecting("Looking for the console...")))))
        XCTAssertFalse(s.isReady)
    }

    func testBadCodeIsSaidAndStops() {
        var s = session()
        _ = s.start(now: 0)
        _ = s.tick(now: 0)
        let hello = packets(s.tick(now: 0.2).send)
        _ = s.receive(reply(hello[0].id, "0 8800"), from: 8800, now: 0.3)
        let put = packets(s.tick(now: 0.3).send)[0]
        XCTAssertEqual(s.receive(reply(put.id, "line 3", kind: "no"), from: 8800, now: 0.4),
                       [.event(.state(.failed("The console didn't take TitanDeck's code: line 3")))])
        XCTAssertTrue(s.tick(now: 1).send.isEmpty)
    }

    func testEveryKeyIsKnownOrHonest() {
        for key in ConsoleKey.allCases { XCTAssertFalse(key.title.isEmpty) }
        XCTAssertEqual(ConsoleKey.number(4), .n4)
        XCTAssertEqual(ConsoleKey.previous.ma3, "PREV")
    }
}
