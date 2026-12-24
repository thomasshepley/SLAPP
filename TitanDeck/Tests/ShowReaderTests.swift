import XCTest
@testable import TitanDeck

final class ShowReaderTests: XCTestCase {
    private static let titanDeck = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private func sources() throws -> ShowReader.Sources {
        func read(_ name: String) throws -> String {
            try String(contentsOf: Self.titanDeck.appendingPathComponent("Resources/MA3/\(name).lua"), encoding: .utf8)
        }
        return ShowReader.Sources(reader: try read("reader"), live: try read("reader-live"))
    }

    /// A console that takes a few looks to finish, then hands over what it read.
    private final class Console {
        var shown: Data
        var busyFor: Int
        var sent: [String] = []
        var failure: String?
        var loseAfter: Int?
        var refuses: String?
        /// How many times it refuses before it takes the reading on.
        var refusals = Int.max
        var starts = 0
        /// Cancels whoever is asking, at the first look: Stop, or the screen closing.
        var cancelsAtFirstLook = false
        var pieces = 0

        init(shown: Data, busyFor: Int = 2) {
            self.shown = shown
            self.busyFor = busyFor
        }

        func run(_ lua: String) async throws -> Data {
            sent.append(lua)
            if lua.contains("D.start(") {
                starts += 1
                if let refuses, starts <= refusals { throw ShowReader.Failure(refuses) }
                return Data("started".utf8)
            }
            if lua.contains("return 'ready '") {
                if cancelsAtFirstLook { withUnsafeCurrentTask { $0?.cancel() } }
                if let failure { return Data("failed \(failure)".utf8) }
                if busyFor > 0 {
                    busyFor -= 1
                    return Data("busy 3 9 Reading the groups".utf8)
                }
                return Data("ready \(shown.count)".utf8)
            }
            if lua.contains("j.stop = true") { return Data() }
            if let range = lua.range(of: #":sub\((\d+), (\d+)\)"#, options: .regularExpression) {
                let numbers = lua[range].split { !$0.isNumber }.compactMap { Int($0) }
                pieces += 1
                if let loseAfter, pieces > loseAfter { return Data() }
                let from = numbers[0] - 1
                let to = min(numbers[1], shown.count)
                return from < to ? shown.subdata(in: from ..< to) : Data()
            }
            return Data("started".utf8)
        }
    }

    func testTheLuaThatIsSentHasTheReaderInItAndNoComments() throws {
        let lua = ShowReader.start(try sources(), id: "abc123")
        XCTAssertFalse(lua.contains("@READER@"))
        XCTAssertFalse(lua.contains("@ID@"))
        XCTAssertTrue(lua.contains("local id = 'abc123'"))
        XCTAssertTrue(lua.contains("D.start('Show Reader'"))
        XCTAssertTrue(lua.contains("return 'started'"))
        XCTAssertTrue(lua.contains("Reading the groups"))
        XCTAssertFalse(lua.split(separator: "\n").contains { $0.hasPrefix("--") })
        XCTAssertTrue(lua.unicodeScalars.allSatisfy(\.isASCII))
        // Reading only: nothing in it runs a command or sets a thing.
        for word in ["Cmd(", "CmdIndirect(", ":Set(", "Export", "io.open", "os.remove"] {
            XCTAssertFalse(lua.contains(word), word)
        }
    }

    func testEveryReadingHasANameOfItsOwn() {
        let one = ShowReader.newID(), other = ShowReader.newID()
        XCTAssertNotEqual(one, other)
        XCTAssertEqual(one.count, 12)
        XCTAssertTrue(one.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) })
        // What's asked afterwards is only ever about that reading.
        for lua in [ShowReader.state("abc123"), ShowReader.piece("abc123", from: 0, count: 10), ShowReader.done("abc123")] {
            XCTAssertTrue(lua.contains("D.shownFor ~= 'abc123'"), lua)
        }
        XCTAssertEqual(ShowReader.piece("abc123", from: 4400, count: 4400),
                       "local D = ... if D.shownFor ~= 'abc123' then return '' end return (D.shown or ''):sub(4401, 8800)")
        // Ending a reading stops a Show Reader, never another job.
        XCTAssertTrue(ShowReader.done("abc123").contains("j.name == 'Show Reader' and j.co then j.stop = true"))
    }

    func testStatesTheConsoleGives() {
        XCTAssertEqual(ShowReader.State("busy 3 9 Reading the groups"), .busy(done: 3, of: 9, text: "Reading the groups"))
        XCTAssertEqual(ShowReader.State("busy 0 0 "), .busy(done: 0, of: 0, text: ""))
        XCTAssertEqual(ShowReader.State("ready 22790"), .ready(bytes: 22790))
        XCTAssertEqual(ShowReader.State("failed Stopped."), .failed("Stopped."))
        XCTAssertEqual(ShowReader.State("ready 0"), .failed("The console read nothing. Try again."))
        if case .failed = ShowReader.State("started") {} else { XCTFail("an answer it doesn't know is a failure") }
    }

    @MainActor
    func testReadingWaitsThenFetchesItInPieces() async throws {
        // Longer than two pieces, with a letter that takes more than one byte across a join.
        let text = String(repeating: "a", count: ShowReader.pieceSize - 1) + "é" + String(repeating: "b", count: ShowReader.pieceSize + 300)
        let console = Console(shown: Data(text.utf8))
        var seen: [ShowReader.Progress] = []
        let data = try await ShowReader.read(try sources(), id: "abc123", run: console.run, pause: { _ in }, progress: { seen.append($0) })
        XCTAssertEqual(String(decoding: data, as: UTF8.self), text)
        XCTAssertEqual(seen.first, .reading(done: 3, of: 9, text: "Reading the groups"))
        XCTAssertEqual(seen.last, .fetching(have: data.count, of: data.count))
        XCTAssertEqual(console.pieces, 3)
        XCTAssertEqual(console.sent.last, ShowReader.done("abc123"))
        XCTAssertEqual(console.sent.filter { $0 == ShowReader.done("abc123") }.count, 1)
        XCTAssertTrue(console.sent.first?.contains("D.start('Show Reader'") == true)
        XCTAssertTrue(console.sent.dropFirst().allSatisfy { $0.contains("'abc123'") })
    }

    @MainActor
    func testAFailedOrLostReadingSaysWhy() async throws {
        let failing = Console(shown: Data("{}".utf8))
        failing.failure = "Showfile Starter is still running."
        do {
            _ = try await ShowReader.read(try sources(), id: "abc123", run: failing.run, pause: { _ in })
            XCTFail("it should have failed")
        } catch { XCTAssertEqual(error.localizedDescription, "Showfile Starter is still running.") }
        XCTAssertEqual(failing.sent.last, ShowReader.done("abc123"))

        let losing = Console(shown: Data(String(repeating: "x", count: ShowReader.pieceSize * 3).utf8), busyFor: 0)
        losing.loseAfter = 1
        do {
            _ = try await ShowReader.read(try sources(), id: "abc123", run: losing.run, pause: { _ in })
            XCTFail("it should have failed")
        } catch { XCTAssertEqual(error.localizedDescription, "The console lost what it had read. Try again.") }
        XCTAssertEqual(losing.sent.last, ShowReader.done("abc123"))
    }

    /// Something else is running on the console (a build, or another device's
    /// reading): it's left alone, with nothing stopped or forgotten.
    @MainActor
    func testAReadingTheConsoleRefusesTouchesNothingElse() async throws {
        let console = Console(shown: Data("{}".utf8))
        console.refuses = "Showfile Starter is still running."
        do {
            _ = try await ShowReader.read(try sources(), id: "abc123", run: console.run, pause: { _ in })
            XCTFail("it should have failed")
        } catch { XCTAssertEqual(error.localizedDescription, "Showfile Starter is still running.") }
        // All that follows is the ending of this reading by name, which is
        // nothing to a console that never took it on (reader-test.lua).
        XCTAssertEqual(console.sent.count, 2)
        XCTAssertEqual(console.sent.last, ShowReader.done("abc123"))
    }

    /// A reading that was just stopped takes a moment to end on the console:
    /// the next one asks again rather than failing.
    @MainActor
    func testAReadingAsksAgainWhileTheLastOneIsStillEnding() async throws {
        let console = Console(shown: Data("{}".utf8), busyFor: 0)
        console.refuses = "Show Reader is still running."
        console.refusals = 2
        var waited: [TimeInterval] = []
        let data = try await ShowReader.read(try sources(), id: "abc123", run: console.run, pause: { waited.append($0) })
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "{}")
        XCTAssertEqual(console.starts, 3)
        XCTAssertEqual(waited, [0.4, 0.4])

        // Another device really is reading: said so, after a few tries.
        let busy = Console(shown: Data("{}".utf8))
        busy.refuses = "Show Reader is still running."
        do {
            _ = try await ShowReader.read(try sources(), id: "abc123", run: busy.run, pause: { _ in })
            XCTFail("it should have failed")
        } catch { XCTAssertEqual(error.localizedDescription, "Show Reader is still running.") }
        XCTAssertEqual(busy.starts, 4)
        XCTAssertEqual(busy.sent.last, ShowReader.done("abc123"))
    }

    /// Stop, or closing the screen: the console is told to stop this reading
    /// and forget it, after the start has got there.
    @MainActor
    func testACancelledReadingIsEndedOnTheConsole() async throws {
        let console = Console(shown: Data("{}".utf8), busyFor: .max)
        console.cancelsAtFirstLook = true
        do {
            _ = try await ShowReader.read(try sources(), id: "abc123", run: console.run, pause: { _ in })
            XCTFail("it should have stopped")
        } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        XCTAssertTrue(console.sent.first?.contains("D.start('Show Reader'") == true)
        XCTAssertEqual(console.sent.last, ShowReader.done("abc123"))
        XCTAssertEqual(console.sent.count, 3)
    }

    @MainActor
    func testAReadingThatNeverEndsIsGivenUpOn() async throws {
        let console = Console(shown: Data("{}".utf8), busyFor: .max)
        var time: TimeInterval = 0
        do {
            _ = try await ShowReader.read(try sources(), id: "abc123", run: console.run, pause: { time += $0 }, now: { time })
            XCTFail("it should have given up")
        } catch { XCTAssertEqual(error.localizedDescription, "The console is taking too long to read its show. Try again.") }
        XCTAssertGreaterThan(time, ShowReader.patience)
        // The console isn't left reading with nobody waiting for it.
        XCTAssertEqual(console.sent.last, ShowReader.done("abc123"))
    }

    private static let answer = """
    {"made":"TitanDeck Show Reader 1","console":{"host":"onPC","show":"Film set","version":"2.5.1.1"},
    "types":{"count":2,"list":[{"maker":"ARRI","name":"SkyPanel S60-C","used":6,"modes":[{"name":"Mode 1 CCT+RGBW 8Bit","used":6,"channels":12}]},{"maker":"Generic","name":"Dimmer","modes":[]}]},
    "fixtures":[{"id":101,"name":"Soft 1","type":"2 SkyPanel S60-C","mode":"1 Mode 1","patch":"1.001"},{"id":102,"name":"Soft 2","patch":"1.013","inside":1},{"cid":5,"name":"Spare"},[]],
    "universes":[{"n":1,"name":"Wired DMX + sACN","used":24},{"n":2,"name":"Wired DMX + sACN"},{"n":3,"name":"Wired DMX + sACN"},{"n":7,"name":"Wired sACN"},{"n":40,"used":12}],
    "output":{"sacnOn":false,"stations":[{"kind":"OnPC","name":"WIN-PC","type":"onPC","sockets":[{"socket":"A","mode":"Out","universe":1},{"socket":"B","mode":"In","universe":2}]}],
      "lines":[{"kind":"sACN","from":1,"amount":6,"to":"1","mode":"Output Multicast","on":false},{"kind":"sACN","from":7,"amount":1,"to":"7","mode":"Output Multicast","on":true}]},
    "groups":{"count":3,"list":[{"no":1,"name":"All","lights":14,"mode":"Scaling","master":100},{"no":2,"name":"All Odd","lights":7,"mode":"None","master":100},{"no":3,"name":"Softs","lights":6,"mode":"Negative","master":55.5}]},
    "presets":[{"pool":1,"name":"Dimmer","count":3,"list":[{"no":1,"name":"Full"},{"no":2,"name":"Half"}]},{"pool":4,"name":"Color","count":1,"list":[{"no":1,"name":"White"}]}],
    "sequences":{"count":2,"list":[{"no":1,"name":"Default","cues":2,"list":[{"name":"OffCue"},{"name":"CueZero","no":"0"}]},{"no":11,"name":"Main","cues":4,"list":[{"name":"OffCue"},{"name":"CueZero","no":"0"},{"name":"Dark","no":"1"},{"name":"Warm","no":2}]}]},
    "macros":{"count":41,"list":[{"no":1,"name":"Rig at Full","lines":["Group 1","At Preset 1.1"]},{"no":5,"name":"Masters at Full","lines":["FaderMaster Group Thru At 100"]}]},
    "pages":{"count":2,"list":[{"no":1,"name":"Page 1","executors":[]},{"no":2,"name":"Starter","executors":[{"no":201,"holds":"Main","kind":"Sequence","fader":"Master","key":"Go+"},{"no":202,"holds":"All","kind":"Group","fader":"Master","key":"SelectFixtures"}]}]},
    "layouts":{"count":1,"list":[{"no":2,"name":"Rig","count":14,"elements":[]}]},
    "matricks":{"count":2,"list":[{"no":1,"name":"Odd Even"},{"no":2,"name":"Threes"}]},"worlds":{"count":0,"list":[]},"plugins":[],"objects":287}
    """

    func testWhatTheConsoleReadBecomesSections() throws {
        let show = try ConsoleShow(json: Data(Self.answer.utf8))
        XCTAssertEqual(show.name, "Film set")
        XCTAssertEqual(show.console, "grandMA3 onPC 2.5.1.1")
        XCTAssertEqual(show.fileName, "Film set show.json")
        XCTAssertEqual(show.sections.map(\.title), ["Patch", "Universes", "Outputs", "Groups", "Presets", "Sequences", "Macros", "Pages", "Layouts", "The rest"])
        func section(_ title: String) -> ConsoleShow.Section { show.sections.first { $0.title == title }! }

        XCTAssertEqual(section("Patch").summary, "3 fixtures of 1 kind")
        XCTAssertEqual(section("Patch").lines, ["6 x ARRI SkyPanel S60-C: Mode 1 CCT+RGBW 8Bit, 12 channels", "101 Soft 1 at 1.001",
                                                "102 Soft 2 at 1.013 (part of the one above)", "CID 5 Spare, not patched"])
        XCTAssertEqual(section("Universes").summary, "5 universes named or in use, 4 with a name")
        XCTAssertEqual(section("Universes").lines, ["1-3 Wired DMX + sACN: 24 fixtures on them", "7 Wired sACN: nothing on it", "40: 12 fixtures on it"])
        XCTAssertEqual(section("Outputs").summary, "2 DMX sockets, 2 network lines")
        XCTAssertEqual(section("Outputs").lines, ["WIN-PC, onPC: A universe 1, B universe 2 (In)", "sACN output is off, 2 lines",
                                                  "sACN universes 1-6 to 1, Output Multicast, off", "sACN universe 7 to 7, Output Multicast, on"])
        XCTAssertEqual(section("Groups").summary, "3 groups, 2 set up as masters")
        XCTAssertEqual(section("Groups").lines, ["1 All: 14 lights, Scaling master, at 100%", "2 All Odd: 7 lights", "3 Softs: 6 lights, Negative master, at 55.5%"])
        XCTAssertEqual(section("Presets").summary, "4 presets in 2 pools")
        XCTAssertEqual(section("Presets").lines, ["Dimmer (3): Full, Half, and 1 more", "Color (1): White"])
        XCTAssertEqual(section("Sequences").summary, "2 sequences, 2 cues")
        XCTAssertEqual(section("Sequences").lines, ["1 Default: 0 cues", "11 Main: 2 cues (Dark, Warm)"])
        XCTAssertEqual(section("Macros").summary, "41 macros")
        XCTAssertEqual(section("Macros").lines, ["1 Rig at Full: Group 1 ; At Preset 1.1", "5 Masters at Full: FaderMaster Group Thru At 100", "and 39 more"])
        XCTAssertEqual(section("Pages").summary, "2 executors on 1 page")
        XCTAssertEqual(section("Pages").lines, ["Page 2 Starter: 2 executors", "  201 Sequence Main (fader Master, key Go+)", "  202 Group All (fader Master, key SelectFixtures)"])
        XCTAssertEqual(section("Layouts").lines, ["2 Rig: 14 elements"])
        XCTAssertEqual(section("The rest").summary, "1 other pool with something in")
        XCTAssertEqual(section("The rest").lines, ["MAtricks (2): Odd Even, Threes"])

        XCTAssertTrue(show.outline.hasPrefix("Film set, on grandMA3 onPC 2.5.1.1\n\nPatch: 3 fixtures of 1 kind\n- 6 x ARRI"))
        XCTAssertTrue(show.outline.contains("\n\nGroups: 3 groups, 2 set up as masters\n- 1 All: 14 lights, Scaling master, at 100%\n"))
        XCTAssertEqual(show.json, Data(Self.answer.utf8))
    }

    /// The console lists only so much of a long thing, and says how much there
    /// really is: the screen has to say so too.
    func testLongListsSayHowManyThereReallyAre() throws {
        let show = try ConsoleShow(json: Data("""
        {"console":{"show":"Big"},"pool":"Default",
        "groups":{"count":1,"list":[{"no":1,"name":"All","lights":4,"mode":"Scaling","master":100}]},
        "sequences":{"count":2,"list":[{"no":7,"name":"Act One","cues":302,"list":[{"name":"OffCue"},{"name":"CueZero"},{"name":"Scene 1"},{"name":"Scene 2"}]},
          {"no":8,"name":"Short","cues":3,"list":[{"name":"OffCue"},{"name":"CueZero"},{"name":"Only"}]}]},
        "macros":{"count":1,"list":[{"no":1,"name":"Long one","count":70,"lines":["Go+ Sequence 1","Lua \\"aaa ..."]}]},
        "types":{"count":402,"list":[{"maker":"ARRI","name":"SkyPanel","modes":[{"name":"Mode 1","used":2,"channels":12}]}]},"fixtures":[{"id":1,"name":"Soft 1","patch":"1.001"}],
        "pages":{"count":300,"list":[{"no":1,"name":"Busy","count":500,"executors":[{"no":101,"holds":"Main","kind":"Sequence"}]}]},
        "dataPools":{"count":3,"list":[{"no":1,"name":"Default"},{"no":2,"name":"Festival"},{"no":3,"name":"Corporate"}]}}
        """.utf8))
        func section(_ title: String) -> ConsoleShow.Section { show.sections.first { $0.title == title }! }
        XCTAssertEqual(section("Groups").summary, "1 group, 1 set up as a master")
        XCTAssertEqual(section("Sequences").summary, "2 sequences, 301 cues")
        XCTAssertEqual(section("Sequences").lines, ["7 Act One: 300 cues (Scene 1, Scene 2, ...)", "8 Short: 1 cue (Only)"])
        XCTAssertEqual(section("Macros").lines, ["1 Long one: Go+ Sequence 1 ; Lua \"aaa ..., and 68 more lines"])
        XCTAssertEqual(section("Pages").summary, "500 executors on 1 page")
        XCTAssertEqual(section("Pages").lines, ["Page 1 Busy: 500 executors", "  101 Sequence Main", "  and 499 more", "and 299 more pages that weren't read"])
        XCTAssertEqual(section("Patch").lines, ["2 x ARRI SkyPanel: Mode 1, 12 channels", "and 401 more fixture types that weren't read", "1 Soft 1 at 1.001"])
        XCTAssertEqual(section("The rest").lines, ["Data pools (3): Default, Festival, Corporate. Only Default was read: the one selected on the console"])
    }

    /// A name the console holds with half a letter in it doesn't cost the
    /// whole reading.
    func testABrokenLetterFromTheConsoleIsReplaced() throws {
        var json = Data(#"{"console":{"show":"Caf"#.utf8)
        json.append(0xC3)
        json.append(Data(#""},"groups":{"count":1,"list":[{"no":1,"name":"All"}]}}"#.utf8))
        XCTAssertNil(String(data: json, encoding: .utf8))
        let show = try ConsoleShow(json: json)
        XCTAssertEqual(show.name, "Caf\u{FFFD}")
        XCTAssertEqual(show.sections.map(\.title), ["Groups"])
        XCTAssertNotNil(String(data: show.json, encoding: .utf8))
        XCTAssertEqual(show.fileName, "Caf_ show.json")
    }

    func testAnOddOrEmptyAnswerIsStillAShowOrAPlainFailure() throws {
        let bare = try ConsoleShow(json: Data(#"{"console":[],"fixtures":[],"groups":{"count":0,"list":[]},"presets":[],"output":[]}"#.utf8))
        XCTAssertEqual(bare.name, "")
        XCTAssertEqual(bare.console, "grandMA3")
        XCTAssertEqual(bare.fileName, "Console show.json")
        XCTAssertTrue(bare.sections.isEmpty)
        XCTAssertEqual(bare.outline, "A show on grandMA3\n")
        XCTAssertEqual(try ConsoleShow(json: Data(#"{"console":{"show":"TV: Start/2026 *final*"}}"#.utf8)).fileName, "TV_ Start_2026 _final_ show.json")
        XCTAssertThrowsError(try ConsoleShow(json: Data("[1,2]".utf8)))
        XCTAssertThrowsError(try ConsoleShow(json: Data("{\"console\":".utf8))) {
            XCTAssertEqual($0.localizedDescription, "What came back from the console couldn't be read. Try again.")
        }
    }
}
