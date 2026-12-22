import XCTest
@testable import TitanDeck

/// What the grandMA2 link does and when, with the console and the clock made up.
final class MA2SessionTests: XCTestCase {
    private var session: MA2Session!
    private var now: TimeInterval = 100
    private var sent: [String] = []
    private var events: [ConsoleEvent] = []
    private var ended: MA2Failure?

    override func setUp() {
        now = 100
        sent = []
        events = []
        ended = nil
        session = MA2Session(user: "pad", password: "remote", at: now)
    }

    private func take(_ outputs: [MA2Session.Output]) {
        for output in outputs {
            switch output {
            case .send(let text): sent.append(text)
            case .event(let event): events.append(event)
            case .ended(let failure): ended = failure
            }
        }
    }

    private func hear(_ text: String) { take(session.received(text, at: now)) }
    private func ask(_ request: ConsoleRequest) throws { take(try session.request(request, at: now)) }

    private func logIn() {
        hear(#"{"status":"server ready","appType":"gma2"}"#)
        hear(#"{"realtime":false,"session":7,"forceLogin":true}"#)
        hear(#"{"responseType":"login","result":true}"#)
        XCTAssertTrue(session.isLive)
    }

    /// Time goes by, with nothing said back unless `answering`.
    private func pass(_ seconds: TimeInterval, answering: Bool = false) {
        let end = now + seconds
        while now < end {
            now += 0.02
            take(session.tick(at: now))
            if answering, let last = sent.last, let answer = answer(to: last) { hear(answer) }
        }
    }

    private func answer(to text: String) -> String? {
        let fields = fields(text)
        switch fields["requestType"] as? String {
        case "getdata": return #"{"responseType":"getdata","data":[{"solo":"0"},{"high":"1"}]}"#
        case "presetTypes": return fields["type"] as? String == "full" ? MA2Sample.fullPresets : MA2Sample.updatedPresets
        case "playbacks":
            let first = (fields["startIndex"] as? [Int])?.first ?? 0
            if first == 0 { return MA2Sample.faders }
            if first == 100 { return MA2Sample.buttons }
            return MA2Sample.empty(first < 100 ? 2 : 3)
        default: return nil
        }
    }

    private func fields(_ text: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
    }

    /// What was sent, without the questions.
    private var done: [String] {
        sent.compactMap { text in
            let fields = fields(text)
            switch fields["requestType"] as? String {
            case "command": return fields["command"] as? String
            case "keyname": return "\(fields["keyname"] ?? "") \(fields["value"] ?? "")"
            case "encoder": return "\(fields["name"] ?? "") by \(fields["value"] ?? "")"
            case "playbacks_userInput":
                let number = (fields["execIndex"] as? Int ?? 0) + 1
                if let level = fields["faderValue"] { return "fader \(number) at \(level)" }
                return "\(fields["pressed"] as? Bool == true ? "press" : "release") \(number) [\(fields["cmdline"] ?? "")]"
            case "close": return "close"
            default: return nil
            }
        }
    }

    // MARK: Getting in

    func testLogin() {
        XCTAssertTrue(sent.isEmpty, "the console speaks first")
        hear(#"{"status":"server ready","appType":"gma2"}"#)
        XCTAssertEqual(sent, [MA2Request.hello()])
        hear(#"{"realtime":false,"session":7,"forceLogin":true}"#)
        XCTAssertEqual(sent.last, MA2Request.login(user: "pad", password: "remote", session: 7))
        hear(#"{"responseType":"login","result":true}"#)
        XCTAssertEqual(events.first, .state(.connected))
        XCTAssertEqual(sent.last, MA2Request.lights(session: 7))
    }

    func testReasonsNotToGetIn() {
        func failure(user: String = "pad", _ answers: [String]) -> MA2Failure? {
            session = MA2Session(user: user, password: "x", at: now)
            ended = nil
            answers.forEach(hear)
            return ended
        }
        let ready = #"{"status":"server ready","appType":"gma2"}"#
        XCTAssertEqual(failure([ready, #"{"session":-1}"#]), .remotesOff)
        XCTAssertEqual(failure([ready, #"{"connections_limit_reached":"","session":-2}"#]), .full)
        XCTAssertEqual(failure([ready, #"{"session":5}"#, #"{"responseType":"login","result":false}"#]), .badLogin)
        XCTAssertEqual(done.last, "close", "a refused login gives its session back")
        XCTAssertEqual(failure(user: "administrator", [ready, #"{"session":5}"#, #"{"responseType":"login","result":false}"#]), .administrator)
        XCTAssertEqual(failure([#"{"status":"server ready","appType":"dot2"}"#]), .notMA2("dot2"))
    }

    func testNoAnswer() {
        pass(5.9)
        XCTAssertNil(ended)
        pass(0.3)
        XCTAssertEqual(ended, .unreachable)

        ended = nil
        session = MA2Session(user: "pad", password: "x", at: now)
        hear(#"{"status":"server ready","appType":"gma2"}"#)
        pass(6.2)
        XCTAssertEqual(ended, .noAnswer)
    }

    func testNothingRunsBeforeLogin() {
        XCTAssertThrowsError(try ask(.command("Go")))
        XCTAssertNoThrow(try ask(.watch([.status])))
    }

    // MARK: Staying in

    func testKeepAlive() {
        logIn()
        pass(21, answering: true)
        XCTAssertEqual(sent.filter { $0 == MA2Request.keepAlive(session: 7) }.count, 2)
        XCTAssertNil(ended)
    }

    func testSilenceIsALostConsole() {
        logIn()
        pass(6.2)
        XCTAssertEqual(ended, .lost)
        XCTAssertFalse(session.isLive)
    }

    func testSessionEnded() {
        logIn()
        hear(#"{"session":-1}"#)
        XCTAssertEqual(ended, .expired)
    }

    // MARK: Reading only what's shown

    func testOnlyAsksForWhatsShown() throws {
        logIn()
        pass(3, answering: true)
        XCTAssertFalse(sent.contains { $0.contains("\"playbacks\"") || $0.contains("presetTypes") })
        try ask(.watch([.encoders]))
        pass(1, answering: true)
        XCTAssertTrue(sent.contains { $0.contains("\"full\"") })
        XCTAssertTrue(sent.contains { $0.contains("\"update\"") }, "names once, then the short one")
        XCTAssertFalse(sent.contains { $0.contains("\"playbacks\"") })
    }

    func testOneQuestionAtATime() throws {
        try ask(.watch(Set(ConsolePart.allCases)))
        logIn()
        let before = sent.count
        pass(1)
        XCTAssertEqual(sent.count, before, "nothing more until it's answered")
        pass(1)
        XCTAssertEqual(sent.count, before + 1, "or given up on")
    }

    func testNotTooManyQuestions() throws {
        try ask(.watch(Set(ConsolePart.allCases)))
        logIn()
        pass(1, answering: true)
        sent = []
        pass(10, answering: true)
        XCTAssertLessThan(sent.count, 130)
        XCTAssertGreaterThan(sent.count, 60)
    }

    func testEverythingShown() throws {
        try ask(.watch(Set(ConsolePart.allCases)))
        logIn()
        pass(3, answering: true)
        let executors = events.compactMap { if case .executors(let value) = $0 { value } else { nil } }
        XCTAssertEqual(executors.last?.items.map(\.n), [1, 2, 3, 4, 101, 102])
        XCTAssertEqual(events.compactMap { if case .cues(let value) = $0 { value.name } else { nil } }, ["Main"], "said once")
        XCTAssertEqual(events.compactMap { if case .masters(let value) = $0 { value.speed1?.text } else { nil } }, ["120.0 BPM"])
        let status = events.compactMap { if case .status(let value) = $0 { value } else { nil } }.last
        XCTAssertEqual(status?.highlight, true)
        XCTAssertEqual(status?.solo, false)
        let encoders = events.compactMap { if case .encoders(let value) = $0 { value } else { nil } }
        XCTAssertEqual(encoders.last?.slots.first?.attribute, "PAN", "a short answer keeps the library names")
        XCTAssertEqual(encoders.last?.slots.first?.readout, "13.0")
    }

    func testShownAgainWhenTheTabComesBack() throws {
        try ask(.watch([.executors]))
        logIn()
        pass(3, answering: true)
        try ask(.watch([]))
        events = []
        try ask(.watch([.executors]))
        XCTAssertTrue(events.contains { if case .executors = $0 { true } else { false } })
    }

    func testNoRights() {
        logIn()
        hear(#"{"responseType":"other","accessDenied":true}"#)
        guard case .status(let status)? = events.last else { return XCTFail("no status") }
        XCTAssertTrue(status.last.contains("isn't allowed"))
    }

    // MARK: Keys

    func testKeyGoesDownAndUp() throws {
        logIn()
        try ask(.key(.store))
        XCTAssertEqual(done, ["STORE 1", "STORE 0"])
        hear(#"{"text":"Store "}"#)
        guard case .status(let status)? = events.last else { return XCTFail("no status") }
        XCTAssertEqual(status.line, "Store")
    }

    func testStoreThenAnExecutorWaitsForTheLine() throws {
        logIn()
        try ask(.key(.store))
        try ask(.executor(page: 0, number: 101, down: true))
        try ask(.executor(page: 0, number: 101, down: false))
        XCTAssertEqual(done, ["STORE 1", "STORE 0"])
        now += 0.05
        hear(#"{"text":"Store "}"#)
        XCTAssertEqual(done.suffix(2), ["press 101 [Store]", "release 101 []"])
    }

    func testStoreThenAnExecutorWhenTheLineNeverComes() throws {
        logIn()
        try ask(.key(.store))
        try ask(.executor(page: 0, number: 101, down: true))
        pass(0.5)
        XCTAssertEqual(done.last, "press 101 [Store]", "never fires it instead")
    }

    func testPleaseWithNoAnswerEmptiesTheLine() throws {
        logIn()
        try ask(.key(.store))
        hear(#"{"text":"Store "}"#)
        try ask(.key(.please))
        pass(0.5)
        try ask(.executor(page: 0, number: 101, down: true))
        XCTAssertEqual(done.last, "press 101 []")
    }

    func testWordWithNoKeyIsTypedHere() throws {
        logIn()
        try ask(.key(.store))
        hear(#"{"text":"Store "}"#)
        sent = []
        for key in [ConsoleKey.effect, .n1, .n2] { try ask(.key(key)) }
        XCTAssertEqual(done, [])
        guard case .status(let status)? = events.last else { return XCTFail("no status") }
        XCTAssertEqual(status.line, "Store Effect 12")
        try ask(.key(.please))
        XCTAssertEqual(done, ["ESC 1", "ESC 0", "Store Effect 12"], "the web remote's own line is emptied first")
        try ask(.key(.n1))
        XCTAssertEqual(done.last, "1 0", "back to real keys")
    }

    func testTypedLineGoesWithAnExecutor() throws {
        logIn()
        for key in [ConsoleKey.move] { try ask(.key(key)) }
        try ask(.executor(page: 0, number: 5, down: true))
        XCTAssertEqual(done, ["press 5 [Move]"])
    }

    func testOopsAndEscOnATypedLine() throws {
        logIn()
        for key in [ConsoleKey.channel, .n1, .oops, .oops] { try ask(.key(key)) }
        XCTAssertEqual(done, [])
        try ask(.key(.oops))
        XCTAssertEqual(done, ["OOPS 1", "OOPS 0"], "nothing typed, so it's the console's Oops")
        try ask(.key(.channel))
        pass(0.5)
        try ask(.key(.esc))
        try ask(.key(.please))
        XCTAssertEqual(done.last, "ENTER 0")
    }

    func testBlindIsAConsoleKey() throws {
        logIn()
        try ask(.key(.blind))
        XCTAssertEqual(done, ["LUA 'gma.canbus.hardkey(60, true, false)'", "LUA 'gma.canbus.hardkey(60, false, false)'"])
        XCTAssertThrowsError(try ask(.key(.phaser)))
    }

    // MARK: Executors, faders and encoders

    func testPressOnlyOnceAndNoStrayRelease() throws {
        logIn()
        try ask(.executor(page: 0, number: 101, down: false))
        XCTAssertEqual(done, [])
        try ask(.executor(page: 0, number: 101, down: true))
        try ask(.executor(page: 0, number: 101, down: true))
        try ask(.executor(page: 0, number: 101, down: false))
        try ask(.executor(page: 0, number: 101, down: false))
        XCTAssertEqual(done, ["press 101 []", "release 101 []"])
        XCTAssertTrue(session.held.isEmpty)
    }

    func testWideButtonIsPressedAtItsStart() throws {
        try ask(.watch([.executors]))
        logIn()
        pass(3, answering: true)
        sent = []
        try ask(.executor(page: 0, number: 103, down: true))
        try ask(.executor(page: 0, number: 103, down: false))
        XCTAssertEqual(done, ["press 102 []", "release 102 []"])
    }

    func testNumbersThereArent() {
        logIn()
        XCTAssertThrowsError(try ask(.executor(page: 0, number: 95, down: true)))
        XCTAssertThrowsError(try ask(.executor(page: 0, number: 201, down: true)))
        XCTAssertThrowsError(try ask(.fader(page: 0, number: 101, function: nil, level: 50)))
    }

    func testFaderMovesAreMerged() throws {
        logIn()
        for level in stride(from: 0.0, through: 100, by: 10) { try ask(.fader(page: 1, number: 3, function: "Master", level: level)) }
        XCTAssertEqual(done, ["fader 3 at 0"])
        pass(0.1)
        XCTAssertEqual(done, ["fader 3 at 0", "fader 3 at 1"], "the last one always gets there")
    }

    func testFaderLandsBeforeAChangeOfPage() throws {
        logIn()
        try ask(.fader(page: 0, number: 3, function: nil, level: 10))
        try ask(.fader(page: 0, number: 3, function: nil, level: 100))
        try ask(.command("Page 2"))
        XCTAssertEqual(done, ["fader 3 at 0.1", "fader 3 at 1", "Page 2"])
    }

    func testTurnsAddUp() throws {
        logIn()
        try ask(.turn(attribute: "PAN", clicks: 1, fine: false))
        try ask(.turn(attribute: "PAN", clicks: 2, fine: false))
        try ask(.turn(attribute: "PAN", clicks: -5, fine: true))
        pass(0.1)
        XCTAssertEqual(done, ["PAN by 1", "PAN by 1.5"])
    }

    func testEightFadersDontFloodIt() throws {
        logIn()
        sent = []
        for step in 0..<50 {
            for fader in 1...8 { try ask(.fader(page: 1, number: fader, function: nil, level: Double(step))) }
            pass(0.02)
        }
        XCTAssertLessThan(sent.count, 45, "a second of eight faders")
        pass(1)
        for fader in 1...8 { XCTAssertTrue(done.contains("fader \(fader) at 0.49"), "fader \(fader) ended up in the wrong place") }
    }

    func testEncoderBank() throws {
        try ask(.watch([.encoders]))
        logIn()
        pass(1, answering: true)
        try ask(.encoderBank(bank: 1, page: 1))
        XCTAssertEqual(done.last, "Attribute \"DIM\"")
        XCTAssertThrowsError(try ask(.encoderBank(bank: 6, page: 1)))
    }

    // MARK: Letting go

    func testDisconnectLetsGo() throws {
        logIn()
        try ask(.executor(page: 0, number: 101, down: true))
        try ask(.ma(true))
        sent = session.close()
        XCTAssertEqual(done, ["release 101 []", "LUA 'gma.canbus.hardkey(68, false, false)'", "close"])
        XCTAssertFalse(session.isLive)
        XCTAssertTrue(session.close().isEmpty)
    }

    func testReleaseStillWaitingIsntForgotten() throws {
        logIn()
        try ask(.executor(page: 0, number: 101, down: true))
        // Use up what can be sent, so the release has to wait.
        for _ in 0..<20 { try ask(.command("Clear")) }
        try ask(.executor(page: 0, number: 101, down: false))
        XCTAssertNotEqual(done.last, "release 101 []")
        sent = session.close()
        XCTAssertEqual(done, ["release 101 []", "close"])
    }

    func testLostConsoleIsLetGoOfNextTime() throws {
        logIn()
        try ask(.executor(page: 0, number: 101, down: true))
        pass(6.2)
        XCTAssertEqual(ended, .lost)
        session = MA2Session(user: "pad", password: "remote", held: session.held, maDown: true, at: now)
        sent = []
        logIn()
        XCTAssertEqual(done, ["release 101 []", "LUA 'gma.canbus.hardkey(68, false, false)'"])
        XCTAssertTrue(session.held.isEmpty)
    }

    // MARK: Taps and page changes

    func testATapUsesThePoolThingOrFinishesTheLine() throws {
        logIn()
        try ask(.tap(pool: "Group", number: 5))
        XCTAssertTrue(sent.contains { fields($0)["command"] as? String == "Group 5" })
        try ask(.tap(pool: "Preset 4", number: 2))
        XCTAssertTrue(sent.contains { fields($0)["command"] as? String == "At Preset 4.2" })

        // Clone has no web remote key, so it's typed here.
        try ask(.key(.clone))
        try ask(.tap(pool: "Group", number: 1))
        pass(1)
        XCTAssertTrue(sent.contains { fields($0)["command"] as? String == "Clone Group 1" })
    }

    func testStoreThenAQuickTapWaitsForTheLine() throws {
        logIn()
        try ask(.key(.store))
        try ask(.tap(pool: "Group", number: 7))
        XCTAssertFalse(sent.contains { ($0).contains("Group 7") })
        pass(0.6)
        XCTAssertTrue(sent.contains { fields($0)["command"] as? String == "Store Group 7" })
    }

    func testAHeldFlashIsLetGoOfBeforeThePageChanges() throws {
        logIn()
        try ask(.executor(page: 0, number: 101, down: true))
        sent = []
        try ask(.command("Page +"))
        let up = sent.firstIndex { fields($0)["released"] as? Bool == true }
        let page = sent.firstIndex { fields($0)["command"] as? String == "Page +" }
        XCTAssertNotNil(up)
        XCTAssertNotNil(page)
        XCTAssertLessThan(up ?? 9, page ?? 0)
        XCTAssertTrue(session.held.isEmpty)
        // The finger coming off later sends nothing more.
        sent = []
        try ask(.executor(page: 0, number: 101, down: false))
        XCTAssertFalse(sent.contains { fields($0)["released"] as? Bool == true })
    }

    func testTheButtonsOverAFader() throws {
        logIn()
        try ask(.executor(page: 0, number: 5, button: 2, down: true))
        let press = sent.map(fields).last { $0["requestType"] as? String == "playbacks_userInput" }
        XCTAssertEqual(press?["buttonId"] as? Int, 2)
        XCTAssertEqual(press?["execIndex"] as? Int, 4)
    }
}
