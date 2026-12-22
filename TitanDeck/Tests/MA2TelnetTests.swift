import XCTest
@testable import TitanDeck

/// grandMA2's command line over telnet, for when the web remote's off.
final class MA2TelnetTests: XCTestCase {
    private var telnet: MA2Telnet!
    private var sent: [String] = []
    private var events: [ConsoleEvent] = []
    private var ended: MA2Failure?
    private let banner = "\u{1B}[37m\u{1B}[2J\u{1B}[34mMMMM   AAA\r\n\u{1B}[37m\r\nLogged in as User 'guest'\n\r\r [Fixture]>\u{1B}[KPlease login !\r\n\r [Fixture]>\u{1B}[K"

    override func setUp() {
        sent = []
        events = []
        ended = nil
        telnet = MA2Telnet(user: "pad", password: "hush hush", insteadOf: .remotesOff, at: 0)
    }

    private func take(_ outputs: [MA2Telnet.Output]) {
        for output in outputs {
            switch output {
            case .send(let data): sent.append(String(decoding: data, as: UTF8.self))
            case .event(let event): events.append(event)
            case .ended(let failure): ended = failure
            }
        }
    }

    private func hear(_ text: String) { take(telnet.received(Data(text.utf8), at: 1)) }

    private func logIn() {
        hear(banner)
        hear("Executing : \u{1B}[32mLogin\u{1B}[37m \"pad\" \"hush hush\"\n\rLogged in as User 'pad'\n\r\r [Fixture]>\u{1B}[K")
        XCTAssertTrue(telnet.isLive)
        sent = []
    }

    func testLogin() {
        hear(banner)
        XCTAssertEqual(sent, ["Login \"pad\" \"hush hush\"\r\n"])
        XCTAssertFalse(telnet.isLive, "the guest in the banner isn't us")
        hear("Executing : Login \"pad\" \"hush hush\"\n\rLogged in as User 'pad'\n\r\r [Fixture]>\u{1B}[K")
        hear("Executing : Login \"pad\" \"hush hush\"\n\r\r [Fixture]>\u{1B}[K")
        XCTAssertEqual(events.first, .state(.connected))
        XCTAssertTrue(events.contains { if case .executors(let value) = $0 { value.why?.contains("over telnet") == true } else { false } })
        XCTAssertFalse("\(events)".contains("hush hush"), "the password's never shown")
    }

    func testLateBannerIsntOurLogin() {
        take(telnet.tick(at: 2.5))
        hear(banner)
        XCTAssertFalse(telnet.isLive)
    }

    func testBannerInPieces() {
        for character in banner { hear(String(character)) }
        XCTAssertEqual(sent.count, 1)
    }

    func testBadLogin() {
        hear(banner)
        hear("\u{1B}[31mError : Login \"pad\" \"x\"\u{1B}[37m\n\rError #72: COMMAND NOT EXECUTED\n\r\r [Fixture]>\u{1B}[K")
        XCTAssertEqual(ended, .badLogin)
    }

    func testNoAnswer() {
        take(telnet.tick(at: 2.5))
        XCTAssertEqual(sent.count, 1, "tries anyway")
        take(telnet.tick(at: 9))
        XCTAssertEqual(ended, .noAnswer)
    }

    func testRefusesTelnetOptions() {
        take(telnet.received(Data([255, 253, 1, 255]), at: 0))
        take(telnet.received(Data([251, 3]), at: 0))
        let answers = telnet.received(Data([255, 253, 24]), at: 0)
        XCTAssertEqual(answers, [.send(Data([255, 252, 24]))])
    }

    func testCommandAndItsAnswer() throws {
        logIn()
        take(try telnet.request(.command("Go Executor 1\r\nDelete Cue 1")))
        XCTAssertEqual(sent, ["Go Executor 1  Delete Cue 1\r\n"], "never two lines")
        hear("Executing : \u{1B}[32mGo\u{1B}[37m Executor 1\r\n")
        hear("\r\r [Fixture]>\u{1B}[K")
        XCTAssertEqual(last?.last, "OK: Go Executor 1")
        hear("Executing : Store Cue x\n\rError : Store Cue x\n\rError #72: COMMAND NOT EXECUTED\n\r\r [Fixture]>\u{1B}[K")
        XCTAssertEqual(last?.last, "COMMAND NOT EXECUTED: Store Cue x")
    }

    func testConsoleKeysArentShownAsCommands() throws {
        logIn()
        take(try telnet.request(.key(.blind)))
        XCTAssertEqual(sent.count, 2)
        hear("Executing : LUA 'gma.canbus.hardkey(60, true, false)'\n\r\r [Fixture]>\u{1B}[K")
        XCTAssertFalse(last?.last.contains("LUA") ?? false)
    }

    func testKeysBuildALine() throws {
        logIn()
        for key in [ConsoleKey.group, .n1, .n2, .at, .full] { take(try telnet.request(.key(key))) }
        XCTAssertEqual(last?.line, "Group 12 At Full")
        XCTAssertEqual(sent, [])
        take(try telnet.request(.key(.please)))
        XCTAssertEqual(sent, ["Group 12 At Full\r\n"])
        XCTAssertEqual(last?.line, "")
        take(try telnet.request(.key(.clear)))
        XCTAssertEqual(sent.last, "Clear\r\n")
    }

    func testExecutorsNeedTheWebRemote() {
        logIn()
        XCTAssertThrowsError(try telnet.request(.executor(page: 1, number: 1, down: true)))
        XCTAssertThrowsError(try telnet.request(.fader(page: 1, number: 1, function: nil, level: 1)))
        XCTAssertNoThrow(try telnet.request(.watch([.executors])))
    }

    func testLetsGoOfMA() throws {
        logIn()
        take(try telnet.request(.ma(true)))
        XCTAssertEqual(telnet.close(), [Data("LUA 'gma.canbus.hardkey(68, false, false)'\r\n".utf8)])
        XCTAssertTrue(telnet.close().isEmpty)
    }

    private var last: ConsoleStatus? {
        events.compactMap { if case .status(let status) = $0 { status } else { nil } }.last
    }
}
