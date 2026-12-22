import XCTest
@testable import TitanDeck

/// What's said to a grandMA2's web remote and how its answers are read. The
/// answers here are made up, in the shape of recorded ones.
final class MA2MessagesTests: XCTestCase {
    private func fields(_ text: String) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? NSDictionary)
    }

    // MARK: Asking

    func testMD5() {
        XCTAssertEqual(MA2MD5.hex(""), "d41d8cd98f00b204e9800998ecf8427e")
        XCTAssertEqual(MA2MD5.hex("abc"), "900150983cd24fb0d6963f7d28e17f72")
        XCTAssertEqual(MA2MD5.hex("remote"), "2c18e486683a3db1e645ad8523223b72")
        XCTAssertEqual(MA2MD5.hex("12345678901234567890123456789012345678901234567890123456789012345678901234567890"),
                       "57edf4a22be3c955ac49da2e2107b67a", "longer than one block")
    }

    func testLoginSendsTheHashNotThePassword() throws {
        let text = MA2Request.login(user: "pad", password: "remote", session: 7)
        XCTAssertFalse(text.contains("\"remote\""))
        XCTAssertEqual(try fields(text), ["requestType": "login", "username": "pad", "session": 7, "maxRequests": 10,
                                          "password": "2c18e486683a3db1e645ad8523223b72"])
    }

    func testCommandKeepsItsQuotes() throws {
        let text = MA2Request.command("Label Group 1 \"Front/Back\"", session: 3)
        XCTAssertEqual(try fields(text)["command"] as? String, "Label Group 1 \"Front/Back\"")
    }

    func testExecutorsCountFromNought() throws {
        let buttons = try fields(MA2Request.executors(first: 101, count: 30, page: nil, session: 3))
        XCTAssertEqual(buttons["startIndex"] as? [Int], [100])
        XCTAssertEqual(buttons["itemsType"] as? [Int], [3])
        XCTAssertEqual(buttons["pageIndex"] as? Int, -1, "the page the console's on")
        let faders = try fields(MA2Request.executors(first: 1, count: 30, page: 4, session: 3))
        XCTAssertEqual(faders["startIndex"] as? [Int], [0])
        XCTAssertEqual(faders["view"] as? Int, 2)
        XCTAssertEqual(faders["pageIndex"] as? Int, 3)
    }

    func testPressAndFader() throws {
        XCTAssertEqual(try fields(MA2Request.press(MA2Press(page: 2, number: 101), down: true, line: "Store", session: 3)),
                       ["requestType": "playbacks_userInput", "cmdline": "Store", "execIndex": 100, "pageIndex": 1,
                        "buttonId": 0, "pressed": true, "released": false, "type": 0, "session": 3, "maxRequests": 0])
        XCTAssertEqual(try fields(MA2Request.fader(number: 5, page: nil, level: 0.5, session: 3)),
                       ["requestType": "playbacks_userInput", "execIndex": 4, "pageIndex": -1, "faderValue": 0.5,
                        "type": 1, "session": 3, "maxRequests": 0])
    }

    func testHardKey() {
        XCTAssertEqual(MA2Request.hardKey(60, down: true), "LUA 'gma.canbus.hardkey(60, true, false)'")
    }

    // MARK: Reading

    func testHandshake() {
        XCTAssertEqual(MA2Reply(#"{"status":"server ready","appType":"gma2"}"#)?.kind, .ready(app: "gma2"))
        XCTAssertEqual(MA2Reply(#"{"realtime":false,"session":7,"forceLogin":true,"worldIndex":0}"#)?.kind, .session(7))
        XCTAssertEqual(MA2Reply(#"{"realtime":false,"connections_limit_reached":"","session":-2}"#)?.kind, .session(-2))
        XCTAssertEqual(MA2Reply(#"{"responseType":"login","result":true,"prompt":"[Channel]>"}"#)?.kind, .login(true))
        XCTAssertNil(MA2Reply("not json"))
    }

    func testLineAndNoRights() {
        XCTAssertEqual(MA2Reply(#"{"text":"Store ","worldIndex":0}"#)?.line, "Store ")
        XCTAssertEqual(MA2Reply(#"{"responseType":"playbacks","accessDenied":true}"#)?.denied, true)
    }

    func testLights() {
        let reply = MA2Reply(#"{"responseType":"getdata","data":[{"set":"0"},{"solo":"1"},{"high":"b"}],"prompt":"[Channel]>"}"#)
        XCTAssertEqual(reply?.kind, .lights(["set": "0", "solo": "1", "high": "b"]))
    }

    func testFaderExecutors() throws {
        let slots = try executors(MA2Sample.faders)
        XCTAssertEqual(slots.map(\.number), [1, 2, 3, 4, 5])
        XCTAssertEqual(slots[0].name, "Main")
        XCTAssertEqual(slots[0].button, "Go")
        XCTAssertEqual(slots[0].fader, "LTP")
        XCTAssertEqual(slots[0].level, 0.5)
        XCTAssertTrue(slots[0].on)
        XCTAssertTrue(slots[0].selected)
        XCTAssertEqual(slots[1].levelText, "120.0 BPM")
        XCTAssertEqual(slots[2].button, "Flash", "a wide executor's first fader")
        XCTAssertEqual(slots[3].button, "Go", "and its second")
        XCTAssertEqual(slots[3].name, "Wide")
        XCTAssertTrue(slots[4].isEmpty)
    }

    func testButtonExecutors() throws {
        let slots = try executors(MA2Sample.buttons)
        XCTAssertEqual(slots.map(\.number), [101, 102, 104])
        XCTAssertEqual(slots[0].button, "Temp")
        XCTAssertNil(slots[0].level)
        XCTAssertEqual(slots[1].width, 2)
    }

    private func executors(_ text: String) throws -> [MA2Slot] {
        guard case .executors(_, _, let slots) = try XCTUnwrap(MA2Reply(text)).kind else { XCTFail("not executors"); return [] }
        return slots
    }

    // MARK: On the screen

    func testExecutorItems() throws {
        var slots: [Int: MA2Slot] = [:]
        for slot in try executors(MA2Sample.faders) + executors(MA2Sample.buttons) { slots[slot.number] = slot }
        let shown = MA2Readings.executors(slots)
        XCTAssertEqual(shown.items.map(\.n), [1, 2, 3, 4, 101, 102], "empty ones left out")
        XCTAssertEqual(shown.items[0], ConsoleExecutors.Item(n: 1, name: "Main", class: "Sequence", object: 14, key: "Go", more: ["GoBack", "Select"], fader: "LTP",
                                                             colour: "FF0000", width: 1, on: true, level: 50))
        XCTAssertEqual(shown.items[1].class, "Master")
        XCTAssertEqual(MA2Readings.masters(slots).speed1, ConsoleMasters.Master(level: 40, text: "120.0 BPM"))
        XCTAssertNil(MA2Readings.masters(slots).grand)
    }

    func testClassNames() {
        XCTAssertEqual(["LT", "HT", "L ", " N", "Sp", "Ra", "  ", ""].map(MA2Readings.className),
                       ["Sequence", "Sequence", "Sequence", "Group", "Master", "Master", nil, nil])
    }

    func testCues() throws {
        let cues = MA2Readings.cues(try executors(MA2Sample.faders)[0])
        XCTAssertEqual(cues.sequence, 14)
        XCTAssertEqual(cues.items.map(\.number), ["1", "2.5", "3"])
        XCTAssertEqual(cues.items.map(\.name), ["Preset", "Big Look", ""])
        XCTAssertEqual(cues.items.map(\.now), [false, true, false])
    }

    func testStoppedSequenceHasNoCurrentCue() {
        let slot = MA2Slot(number: 7, name: "FX", kind: "L ", object: "121", selected: true, on: false, width: 1,
                           cues: ["    5 Tilt", "", "    1 Circle"])
        XCTAssertEqual(MA2Readings.cues(slot).items.map(\.name), ["Tilt", "Circle"])
        XCTAssertTrue(MA2Readings.cues(slot).items.allSatisfy { $0.now == false })
        XCTAssertEqual(MA2Readings.cues(nil), ConsoleCues())
    }

    // MARK: Encoders

    private func types(_ text: String) throws -> [MA2PresetType] {
        guard case .presetTypes(let types) = try XCTUnwrap(MA2Reply(text)).kind else { XCTFail("not encoders"); return [] }
        return types
    }

    func testEncoders() throws {
        let shown = MA2Readings.encoders(try types(MA2Sample.fullPresets))
        XCTAssertEqual(shown.banks.map(\.name), ["Dimmer", "Position"])
        XCTAssertEqual(shown.banks.map(\.pages), [1, 3], "five in the first feature, then the second feature")
        XCTAssertEqual(shown.bank, 2)
        XCTAssertEqual(shown.page, 1)
        XCTAssertEqual(shown.slots.map(\.attribute), ["PAN", "TILT", "PTSPEED", "BLINK"])
        XCTAssertEqual(shown.slots[0].label, "Pan")
        XCTAssertEqual(shown.slots[0].readout, "12.0")
        XCTAssertNil(shown.why)
    }

    func testShortAnswerGetsItsNamesBack() throws {
        let full = try types(MA2Sample.fullPresets), update = try types(MA2Sample.updatedPresets)
        let merged = try XCTUnwrap(MA2PresetType.merge(update, names: full))
        XCTAssertEqual(merged[1].features[0].attributes[0].library, "PAN")
        XCTAssertEqual(merged[1].features[0].attributes[0].readout, "13.0")
        XCTAssertEqual(merged[1].name, "Position")
        XCTAssertNil(MA2PresetType.merge(update, names: []), "a different set of fixtures")
    }

    func testBankIsItsFirstAttribute() throws {
        let types = try types(MA2Sample.fullPresets)
        XCTAssertEqual(MA2Readings.bankCommand(types, bank: 1, page: 1), "Attribute \"DIM\"")
        XCTAssertEqual(MA2Readings.bankCommand(types, bank: 2, page: 2), "Attribute \"MOVE\"")
        XCTAssertNil(MA2Readings.bankCommand(types, bank: 2, page: 9))
        XCTAssertNil(MA2Readings.bankCommand(types, bank: 0, page: 1))
    }

    func testNothingSelected() {
        XCTAssertNotNil(MA2Readings.encoders([]).why)
    }

    // MARK: Keys

    func testEveryKeyIsPressedTypedOrRefused() {
        let missing = ConsoleKey.allCases.filter { $0.ma2Name == nil && $0.ma2Word == nil && $0.ma2Code == nil }
        XCTAssertEqual(missing, [.phaser, .menu])
        XCTAssertEqual(ConsoleKey.phaser.ma2Missing.message, "grandMA2 has no Phaser key.")
    }

    func testKeyNames() {
        XCTAssertEqual(ConsoleKey.n7.ma2Name, "7")
        XCTAssertEqual(ConsoleKey.please.ma2Name, "ENTER")
        XCTAssertEqual(ConsoleKey.dot.ma2Name, "PUNKT")
        XCTAssertNil(ConsoleKey.effect.ma2Name)
        XCTAssertEqual(ConsoleKey.effect.ma2Word, "Effect")
        XCTAssertEqual(ConsoleKey.blind.ma2Code, 60)
    }

    func testCommandLineSpacing() {
        var line = MA2CommandLine(" [Channel]> Store ")
        XCTAssertEqual(line.text, "Store")
        for word in ["Effect", "1", "2", ".", "5", "+", "3", "/", "Merge"] { line.type(word) }
        XCTAssertEqual(line.text, "Store Effect 12.5 + 3 /Merge")
        line.removeLast()
        XCTAssertEqual(line.text, "Store Effect 12.5 + 3")
        line.removeLast()
        line.removeLast()
        line.removeLast()
        XCTAssertEqual(line.text, "Store Effect 12.")
    }

    // MARK: Address

    func testAddress() {
        XCTAssertEqual(MA2Address.web(" 192.168.0.4 ")?.absoluteString, "ws://192.168.0.4/?ma=1")
        XCTAssertEqual(MA2Address.web("http://desk.local:8080/x")?.absoluteString, "ws://desk.local:8080/?ma=1")
        XCTAssertNil(MA2Address.web(""))
        XCTAssertNil(MA2Address.web("10.0.0.1:port"))
        XCTAssertNil(MA2Address.web("my desk"))
    }

    func testRetryWaits() {
        var retry = MA2Retry()
        XCTAssertEqual((0..<7).map { _ in retry.wait(after: .unreachable) }, [1, 2, 4, 8, 15, 30, 30])
        retry.worked()
        XCTAssertEqual(retry.wait(after: .lost), 1)
        XCTAssertEqual(retry.wait(after: .badLogin), 30)
        XCTAssertEqual(MA2Failure.login("Administrator"), .administrator)
        XCTAssertEqual(MA2Failure.login("pad"), .badLogin)
    }
}

/// Answers shaped like a real console's, with invented contents.
enum MA2Sample {
    static func block(_ button: String, fader: String = #"{"v":0,"min":0,"max":0}"#) -> String {
        #"{"button1":{"id":0,"t":"\#(button)"},"button2":{"id":1,"t":"GoBack"},"button3":{"id":2,"t":"Select"},"fader":\#(fader)}"#
    }

    static func item(_ index: Int, _ kind: String, _ object: String, _ name: String, cues: String = "{}", width: Int = 1,
                     run: Int = 0, header: String = "#000000", rest: String) -> String {
        ##"{"i":{"t":"\##(index + 1)","c":"#C0C0C0"},"oType":{"t":"\##(kind)"},"oI":{"t":"\##(object)"},"tt":{"t":"\##(name)"},"##
            + ##""bC":"\##(header)","bdC":"#FF0000","cues":\##(cues),"combinedItems":\##(width),"iExec":\##(index),"isRun":\##(run),\##(rest)}"##
    }

    static func answer(_ kind: Int, _ items: [String]) -> String {
        #"{"realtime":false,"responseType":"playbacks","responseSubType":\#(kind),"iPage":0,"itemGroups":[{"itemsType":\#(kind),"#
            + #""cntPages":10000,"items":[[\#(items.joined(separator: ","))]]}],"worldIndex":0}"#
    }

    static let level = #"{"tt":"LTP","v":0.5,"vT":"50%","min":0,"max":1}"#
    static let faders = answer(2, [
        item(0, "LT", "14", "Main", cues: #"{"items":[{"t":"    1 Preset"},{"t":"  2.5 Big Look","pgs":{"v":1}},{"t":"    3"}]}"#,
             run: 1, header: "#00FF00", rest: #""executorBlocks":[\#(block("Go", fader: level))]"#),
        item(1, "Sp", "3.1", "Speed", run: 1,
             rest: #""executorBlocks":[\#(block("Learn", fader: #"{"tt":"Speed","v":0.4,"vT":"120.0 BPM","min":0,"max":1}"#))]"#),
        item(2, "LT", "20", "Wide", width: 2, rest: #""executorBlocks":[\#(block("Flash")),\#(block("Go", fader: level))]"#),
        item(4, "", "", "", rest: #""executorBlocks":[\#(block("Empty"))]"#),
    ])

    static func buttons(from first: Int, name: String = "Odd") -> String {
        answer(3, [
            item(first - 1, "LT", "69", name, rest: #""bottomButtons":{"items":[{"n":{"t":"Temp"},"fader":{"v":1}}]}"#),
            item(first, "LT", "70", "Wide", width: 2, rest: #""bottomButtons":{"items":[{"n":{"t":"Go"},"fader":{"v":1}}]}"#),
            item(first + 2, "", "", "", rest: #""bottomButtons":{"items":[{"n":{"t":"Empty"},"fader":{}}]}"#),
        ])
    }

    static let buttons = buttons(from: 101)

    static func empty(_ kind: Int) -> String { answer(kind, []) }

    static let fullPresets = #"""
    {"responseType":"presetTypes","type":"full","pre":[
     {"i":1,"np":"Dimmer","s":false,"fea":[{"np":"Dimmer","s":false,"att":[{"n":"DIM","np":"Dim","s":false}]}]},
     {"i":2,"np":"Position","s":true,"fea":[
      {"np":"Position","s":true,"att":[{"n":"PAN","np":"Pan","s":true,"t":"12.0","c":"#C0C0C0"},{"n":"TILT","np":"Tilt","s":false,"t":"0.0"},
       {"n":"PTSPEED","np":"Speed","s":false,"t":"open"},{"n":"BLINK","np":"Blink","s":false},{"n":"MOVE","np":"Move","s":false}]},
      {"np":"XYZ","s":false,"att":[{"n":"X","np":"X","s":false}]}]},
     {"i":3,"np":"Gobo","s":false,"fea":[]}]}
    """#

    static let updatedPresets = #"""
    {"responseType":"presetTypes","type":"update","pre":[
     {"s":false,"fea":[{"np":"Dimmer","s":false,"att":[{"np":"Dim","s":false}]}]},
     {"s":true,"fea":[
      {"np":"Position","s":true,"att":[{"np":"Pan","s":true,"t":"13.0"},{"np":"Tilt","s":false},{"np":"Speed","s":false},{"np":"Blink","s":false},{"np":"Move","s":false}]},
      {"np":"XYZ","s":false,"att":[{"np":"X","s":false}]}]},
     {"s":false,"fea":[]}]}
    """#
}
