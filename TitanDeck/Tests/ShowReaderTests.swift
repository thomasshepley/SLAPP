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
        var pieces = 0

        init(shown: Data, busyFor: Int = 2) {
            self.shown = shown
            self.busyFor = busyFor
        }

        func run(_ lua: String) async throws -> Data {
            sent.append(lua)
            if lua == ShowReader.state {
                if let failure { return Data("failed \(failure)".utf8) }
                if busyFor > 0 {
                    busyFor -= 1
                    return Data("busy 3 9 Reading the groups".utf8)
                }
                return Data("ready \(shown.count)".utf8)
            }
            if lua == ShowReader.forget { return Data() }
            if lua.contains("D.start(") { return Data("started".utf8) }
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
        let lua = ShowReader.start(try sources())
        XCTAssertFalse(lua.contains("@READER@"))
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
        let data = try await ShowReader.read(try sources(), run: console.run, pause: { _ in }, progress: { seen.append($0) })
        XCTAssertEqual(String(decoding: data, as: UTF8.self), text)
        XCTAssertEqual(seen.first, .reading(done: 3, of: 9, text: "Reading the groups"))
        XCTAssertEqual(seen.last, .fetching(have: data.count, of: data.count))
        XCTAssertEqual(console.pieces, 3)
        XCTAssertEqual(console.sent.last, ShowReader.forget)
        XCTAssertTrue(console.sent.first?.contains("D.start('Show Reader'") == true)
    }

    @MainActor
    func testAFailedOrLostReadingSaysWhy() async throws {
        let failing = Console(shown: Data("{}".utf8))
        failing.failure = "Showfile Starter is still running."
        do {
            _ = try await ShowReader.read(try sources(), run: failing.run, pause: { _ in })
            XCTFail("it should have failed")
        } catch { XCTAssertEqual(error.localizedDescription, "Showfile Starter is still running.") }

        let losing = Console(shown: Data(String(repeating: "x", count: ShowReader.pieceSize * 3).utf8), busyFor: 0)
        losing.loseAfter = 1
        do {
            _ = try await ShowReader.read(try sources(), run: losing.run, pause: { _ in })
            XCTFail("it should have failed")
        } catch { XCTAssertEqual(error.localizedDescription, "The console lost what it had read. Try again.") }
    }

    @MainActor
    func testAReadingThatNeverEndsIsGivenUpOn() async throws {
        let console = Console(shown: Data("{}".utf8), busyFor: .max)
        var time: TimeInterval = 0
        do {
            _ = try await ShowReader.read(try sources(), run: console.run, pause: { time += $0 }, now: { time })
            XCTFail("it should have given up")
        } catch { XCTAssertEqual(error.localizedDescription, "The console is taking too long to read its show. Try again.") }
        XCTAssertGreaterThan(time, ShowReader.patience)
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
        XCTAssertEqual(section("Universes").lines, ["1-3 Wired DMX + sACN: 24 channels in use", "7 Wired sACN: nothing on it", "40: 12 channels in use"])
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
