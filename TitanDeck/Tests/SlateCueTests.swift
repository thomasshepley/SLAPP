import XCTest
@testable import TitanDeck

/// Slates as Titan cues on the deck: what's offered, and that one press never changes the stage.
final class SlateCueTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000)

    private func cue(_ id: String, state: String = "ready") -> HostSlateCue {
        HostSlateCue(id: id, day: "2027-01-02", entryId: 7, slate: "112A", take: 3, night: false, fx: false, saved: now,
                     legend: "SL 112A TK3 14:32", place: "Playback window page 1, button 32", state: state)
    }

    func testOnePressOnlyArms() {
        let armed = DeckSlateCues.Armed(id: "a", release: false, at: now)
        XCTAssertEqual(DeckSlateCues.press(cue("a"), armed: nil, now: now), .arm(armed))
        XCTAssertEqual(DeckSlateCues.press(cue("a"), armed: armed, now: now.addingTimeInterval(0.2)), .ignore, "a bounce")
        XCTAssertEqual(DeckSlateCues.press(cue("a"), armed: armed, now: now.addingTimeInterval(1)), .go(.recall("a")))
        XCTAssertEqual(DeckSlateCues.press(cue("a"), armed: armed, now: now.addingTimeInterval(5)),
                       .arm(DeckSlateCues.Armed(id: "a", release: false, at: now.addingTimeInterval(5))), "too late: start again")
        XCTAssertEqual(DeckSlateCues.press(cue("b"), armed: armed, now: now.addingTimeInterval(1)),
                       .arm(DeckSlateCues.Armed(id: "b", release: false, at: now.addingTimeInterval(1))), "another slate moved under the finger")
    }

    func testTheSecondPressDoesWhatTheFirstSaid() {
        let armed = DeckSlateCues.Armed(id: "a", release: false, at: now)
        XCTAssertEqual(DeckSlateCues.press(cue("a", state: "live"), armed: armed, now: now.addingTimeInterval(1)), .go(.recall("a")))
        guard case .arm(let release) = DeckSlateCues.press(cue("a", state: "live"), armed: nil, now: now) else { return XCTFail("armed") }
        XCTAssertTrue(release.release)
    }

    func testOnlyCuesTitanStillHasGetAKey() {
        let cues = HostSlateCues(cues: [cue("a", state: "live"), cue("b", state: "missing"), cue("c", state: "changed"), cue("d"), cue("e", state: "unknown")],
                                 allowed: true, problem: nil)
        let page = DeckSlateCues.page(cues, armed: DeckSlateCues.Armed(id: "d", release: false, at: now), keyCount: 15)
        XCTAssertEqual(page.keys.map(\.action), [.deckChoice(.slateCue("a")), .deckChoice(.slateCue("d")), .deckChoice(.back)])
        XCTAssertEqual(page.keys.map(\.label), ["SL 112A\nTK 3", "RECALL\n112A/3?", "BACK"])
        let lost = DeckSlateCues.page(SlateText.unchecked(cues, problem: "gone"), armed: nil, keyCount: 15)
        XCTAssertEqual(lost.keys.map(\.label), ["Titan isn't\nanswering", "BACK"])
    }

    func testTheSlatePageOffersItInTestModeOnly() {
        let profile = DeckProfile.makeDefault()
        XCTAssertFalse(DeckFlow.slatePage(profile: profile, returnTo: 0).keys.contains { $0.action == .deckChoice(.openSlateCues) })
        let page = DeckFlow.slatePage(profile: profile, returnTo: 0, cues: true)
        XCTAssertTrue(page.keys.contains { $0.action == .deckChoice(.slateSaveCue) })
        XCTAssertTrue(page.keys.contains { $0.action == .deckChoice(.openSlateCues) })
        XCTAssertEqual(Set(page.keys.map(\.index)).count, page.keys.count)
    }

    @MainActor
    func testTheDeckTakesTwoPressesAndForgetsTheFirstWhenThePageChanges() throws {
        let deck = DeckSessionController(profile: DeckProfile.makeDefault())
        var sent: [SlateStore.CueAction] = []
        deck.onSlateCue = { action, _ in sent.append(action) }
        deck.fxEnabled = true
        deck.slateCues = HostSlateCues(cues: [cue("a")], allowed: true, problem: nil)
        func press(_ choice: DeckChoice) throws {
            let key = try XCTUnwrap(deck.currentPage?.keys.first { $0.action == .deckChoice(choice) })
            deck.pressOnScreenKey(key.index, pressed: true)
            deck.pressOnScreenKey(key.index, pressed: false)
        }
        deck.showMenu()
        try press(.openSlates)
        try press(.openSlateCues)
        try press(.slateCue("a"))
        XCTAssertEqual(sent, [])
        XCTAssertNotNil(deck.armedSlate)
        try press(.back)
        XCTAssertNil(deck.armedSlate)
        try press(.openSlateCues)
        try press(.slateCue("a"))
        try press(.slateCue("a"))
        XCTAssertEqual(sent, [], "a double tap isn't a second press")
        Thread.sleep(forTimeInterval: 0.5)
        try press(.slateCue("a"))
        XCTAssertEqual(sent, [.recall("a")])
        XCTAssertNil(deck.armedSlate)
    }

    func testTheHostsAnswersDecodeAndReadPlainly() throws {
        let json = """
        {"cues":[{"id":"2027-01-02-7","day":"2027-01-02","entryId":7,"slate":"112A","take":3,"night":false,"fx":false,
         "saved":"2027-01-02T14:32:10.5488532+00:00","legend":"SL 112A TK3 14:32","place":"Playback window page 1, button 32","state":"live"}],
         "allowed":true,"problem":null}
        """
        let cues = try HostAPI.decoder.decode(HostSlateCues.self, from: Data(json.utf8))
        XCTAssertTrue(cues.cues[0].isLive)
        XCTAssertEqual(SlateText.cueState(cues.cues[0]), "Playing")
        XCTAssertEqual(SlateText.recalled(nil), "No sACN to check the stage against.")
        let entry = HostSlateEntry(id: 7, time: now, kind: "take", slate: "112A", take: 3, night: false, fx: false, changes: [], note: nil)
        XCTAssertEqual(SlateText.recalled(HostSlateMatch(entry: entry, differences: [], listening: true)), "The stage matches the slate.")
        XCTAssertEqual(SlateText.recalled(HostSlateMatch(entry: entry, differences: [HostLookChange(fixture: 101, what: "Dimmer", before: 0, after: 80)], listening: true)),
                       "1 thing is still different (101 Dimmer 0 → 80%). Another playback or the programmer may be holding them.")
    }
}
