// Tests/DeckCuesTests.swift
import XCTest
@testable import TitanDeck

final class DeckCuesTests: XCTestCase {
    private func cue(_ id: Int, page: Int, index: Int, _ legend: String = "", active: Bool = false) -> CueChoice {
        CueChoice(titanId: id, userNumber: nil, page: page, index: index, legend: legend, isActive: active)
    }

    func testGoAndFadeKeysReadTheirCue() {
        var profile = DeckProfile.makeDefault()
        let go = KeyDefinition(index: 0, label: "", action: .cueGo(slot: 0))
        let fadeIn = KeyDefinition(index: 3, label: "", action: .cueFade(slot: 0, fadeOut: false))
        XCTAssertEqual(DeckCues.displayed(go, slots: profile.cueSlots).label, "GO 1\n-")
        XCTAssertEqual(DeckCues.displayed(fadeIn, slots: profile.cueSlots).label, "FADE IN\n-")

        profile.assign(cue(501, page: 2, index: 4, "Sunset").ref, toSlot: 0)
        XCTAssertEqual(DeckCues.displayed(go, slots: profile.cueSlots).label, "GO\nSunset")
        XCTAssertEqual(DeckCues.displayed(fadeIn, slots: profile.cueSlots).label, "FADE IN\n?", "not set from the deck yet")
        profile.recordFade(2.5, fadeOut: false, onSlot: 0)
        XCTAssertEqual(DeckCues.displayed(fadeIn, slots: profile.cueSlots).label, "FADE IN\n2.5s")

        profile.assign(cue(502, page: 0, index: 0).ref, toSlot: 0)
        XCTAssertEqual(profile.cueSlots.count, 1, "a slot holds one cue")
        XCTAssertEqual(profile.cue(onSlot: 0)?.title, "P1 / 1", "no legend: page and position")
        profile.unassignSlot(0)
        XCTAssertNil(profile.cue(onSlot: 0))
    }

    func testConnectPageTurnsGOsRedAndOffersUnassign() throws {
        var profile = DeckProfile.makeDefault()
        profile.assign(cue(501, page: 0, index: 0, "Fire").ref, toSlot: 1)
        let playbacks = try XCTUnwrap(profile.pages.first { $0.name == "Playbacks" })
        let connect = DeckCues.connectPage(from: playbacks, slots: profile.cueSlots)
        XCTAssertEqual(connect.key(at: 0)?.action, .deckChoice(.assignSlot(0)))
        XCTAssertEqual(connect.key(at: 0)?.colorHex, DeckCues.assignColour)
        XCTAssertEqual(connect.key(at: 1)?.label, "PICK\nFire")
        XCTAssertNil(connect.key(at: 3), "slot 1 is empty, nothing to unassign")
        XCTAssertEqual(connect.key(at: 4)?.action, .deckChoice(.unassignSlot(1)))
        XCTAssertEqual(connect.key(at: 12)?.action, .deckChoice(.done), "Connect Cue becomes Done")
    }

    func testReleaseAndFadeKeysRead() {
        var profile = DeckProfile.makeDefault()
        let release = KeyDefinition(index: 9, label: "", action: .cueRelease(slot: 3))
        XCTAssertEqual(DeckCues.displayed(release, slots: profile.cueSlots).label, "REL 4\n-")
        profile.assign(cue(501, page: 2, index: 4, "Sunset").ref, toSlot: 3)
        XCTAssertEqual(DeckCues.displayed(release, slots: profile.cueSlots).label, "REL\nSunset")

        let fade = KeyDefinition(index: 14, label: "", colorHex: "#1E3A5A", action: .cueFadeTime)
        XCTAssertEqual(DeckCues.displayed(fade, slots: []).label, "FADE\nNORMAL")
        XCTAssertEqual(DeckCues.displayed(fade, slots: []).colorHex, "#1E3A5A")
        XCTAssertEqual(DeckCues.displayed(fade, slots: [], fade: 0).label, "FADE\n0s", "a snap is a fade of its own")
        XCTAssertEqual(DeckCues.displayed(fade, slots: [], fade: 3).colorHex, DeckCues.fadeOnColour, "a fade left on stands out")
    }

    func testGoFadePicker() {
        let page = DeckCues.goFadePage(current: nil, keyCount: 15)
        XCTAssertEqual(page.keys.map(\.label), ["NORMAL", "0s", "0.1s", "0.2s", "0.25s", "0.3s", "0.5s", "1s", "3s", "5s", "BACK"])
        XCTAssertEqual(page.keys.map(\.index), Array(0...9) + [14])
        XCTAssertEqual(page.key(at: 0)?.action, .deckChoice(.normalFade))
        XCTAssertEqual(page.key(at: 0)?.colorHex, DeckProfile.goColor)
        let three = DeckCues.goFadePage(current: 3, keyCount: 15)
        XCTAssertEqual(three.keys.filter { $0.colorHex == DeckProfile.goColor }.map(\.label), ["3s"])
    }

    @MainActor func testGoAndReleaseKeysFireTheConnectedCue() async throws {
        UserDefaults.standard.removeObject(forKey: DeckCues.goFadeKey)
        defer { UserDefaults.standard.removeObject(forKey: DeckCues.goFadeKey) }
        var profile = DeckProfile.makeDefault()
        profile.assign(cue(77, page: 1, index: 2, "Rain").ref, toSlot: 5)
        let deck = DeckSessionController(profile: profile)
        var sent: [TitanAction] = []
        deck.onAction = { action, _ in sent.append(action) }
        deck.showPage(try XCTUnwrap(profile.pages.firstIndex { $0.name == "Playbacks" }))
        func tap(_ key: Int) {
            deck.pressOnScreenKey(key, pressed: true)
            deck.pressOnScreenKey(key, pressed: false)
        }
        tap(8)
        tap(8)
        tap(11)
        tap(7)   // GO 5: nothing on it
        tap(10)
        XCTAssertEqual(sent, [.fireHandle(titanId: 77), .releaseHandle(titanId: 77), .releaseHandle(titanId: 77)],
                       "GO latches, REL always releases, empty keys send nothing")

        sent = []
        tap(14)
        tap(8)   // 3s
        XCTAssertEqual(deck.displayedKey(at: 14)?.label, "FADE\n3s", "back on the page")
        tap(8)
        tap(11)
        XCTAssertEqual(sent, [.fireHandleFading(titanId: 77, seconds: 3), .releaseHandleFading(titanId: 77, seconds: 3)])
        XCTAssertEqual(DeckSessionController(profile: profile).goFade, 3, "kept for next time")

        sent = []
        tap(14)
        tap(0)   // NORMAL
        tap(8)
        XCTAssertEqual(sent, [.fireHandle(titanId: 77)])
        XCTAssertNil(DeckSessionController(profile: profile).goFade)
    }

    func testAnEditedProfileGetsSixCuesOnlyIfItsPlaybacksPageIsUntouched() throws {
        var old = DeckProfile.makeDefault(fadeKeys: true)
        let index = try XCTUnwrap(old.pages.firstIndex { $0.name == "Playbacks" })
        XCTAssertEqual(old.pages[index].key(at: 3)?.action, .cueFade(slot: 0, fadeOut: false))
        old.assign(cue(9, page: 1, index: 2, "Rain").ref, toSlot: 2)
        old.setKey(KeyDefinition(index: 11, label: "MINE", action: .playbackGo(userNumber: 4)), onPage: 1)
        let updated = DeckProfile.starting(from: old)
        XCTAssertEqual(updated.pages[index].keys.filter { if case .cueGo = $0.action { true } else { false } }.count, 6)
        XCTAssertEqual(updated.pages[1], old.pages[1], "the edited page is kept")
        XCTAssertEqual(updated.cue(onSlot: 2)?.legend, "Rain")
        XCTAssertFalse(updated.isBuiltInDefault)
        XCTAssertEqual(DeckProfile.starting(from: updated), updated)

        var mine = old
        mine.pages[index].keys[0].label = "HOUSE"
        XCTAssertEqual(DeckProfile.starting(from: mine), mine, "a Playbacks page that's been edited is left alone")
    }

    func testPagesThenCues() {
        let cues = [cue(1, page: 0, index: 1), cue(2, page: 0, index: 0, "Wash"), cue(3, page: 5, index: 9, active: true)]
        let pages = DeckCues.pagesPage(cues: cues, keyCount: 15, first: 0)
        XCTAssertEqual(pages.keys.map(\.label), ["PAGE 1\n2 cues", "PAGE 6\n1 cue", "BACK"])
        XCTAssertEqual(pages.key(at: 1)?.action, .deckChoice(.titanPage(5)))
        XCTAssertEqual(pages.key(at: 14)?.action, .deckChoice(.back))

        let onPage = DeckCues.cuesPage(cues: cues, page: 0, keyCount: 15)
        XCTAssertEqual(onPage.key(at: 0)?.label, "Wash", "in position order")
        XCTAssertEqual(onPage.key(at: 1)?.action, .deckChoice(.pickCue(titanId: 1)))
        XCTAssertEqual(DeckCues.cuesPage(cues: cues, page: 5, keyCount: 15).key(at: 0)?.colorHex, DeckProfile.goColor,
                       "live cues are green")
    }

    func testSixtyPagesScrollWithMore() {
        let cues = (0 ..< 60).map { cue($0 + 1, page: $0, index: 0) }
        let first = DeckCues.pagesPage(cues: cues, keyCount: 15, first: 0)
        XCTAssertEqual(first.keys.filter { if case .deckChoice(.titanPage) = $0.action { true } else { false } }.count, 13)
        XCTAssertEqual(first.key(at: 13)?.action, .deckChoice(.morePages(from: 13)))
        let last = DeckCues.pagesPage(cues: cues, keyCount: 15, first: 52)
        XCTAssertEqual(last.key(at: 0)?.label, "PAGE 53\n1 cue")
        XCTAssertEqual(last.key(at: 13)?.action, .deckChoice(.morePages(from: 0)), "wraps back to the start")
        XCTAssertEqual(DeckCues.pagesPage(cues: [], keyCount: 15, first: 0).name, "No cues from Titan")
    }

    func testFadePicker() {
        XCTAssertEqual(DeckCues.fadeTimes, [0, 0.1, 0.2, 0.25, 0.3, 0.5, 1, 3, 5])
        let page = DeckCues.fadePage(current: 0.25, fadeOut: false, keyCount: 15)
        XCTAssertEqual(page.keys.count, 10, "9 times and Back")
        XCTAssertEqual(page.keys.map(\.label).prefix(9), ["0s", "0.1s", "0.2s", "0.25s", "0.3s", "0.5s", "1s", "3s", "5s"])
        XCTAssertEqual(page.key(at: 3)?.colorHex, DeckProfile.goColor, "the current time stands out")
        XCTAssertEqual(page.key(at: 1)?.action, .deckChoice(.fadeTime(0.1)))
        XCTAssertEqual(page.key(at: 14)?.action, .deckChoice(.back))
    }

    func testFlashFadeRules() {
        let rules = [FlashFadeRule(from: 1, to: 99, seconds: 5), FlashFadeRule(from: 300, to: 200, seconds: 2)]
        XCTAssertEqual(DeckCues.flashFade(forFixture: 45, rules: rules), 5)
        XCTAssertEqual(DeckCues.flashFade(forFixture: 250, rules: rules), 2, "a backwards range still works")
        XCTAssertNil(DeckCues.flashFade(forFixture: 102, rules: rules), "no rule: snap")
        XCTAssertNil(DeckCues.flashFade(forFixture: nil, rules: rules), "nothing selected on the deck")
        let data = try? JSONEncoder().encode(rules)
        XCTAssertEqual(DeckCues.decodeRules(data), rules)
        XCTAssertEqual(DeckCues.decodeRules(nil), [])

        var keypad = DeckFlow.KeypadBuffer()
        for action: TitanAction in [.keypadDigit(4), .keypadDigit(5)] { _ = keypad.apply(action) }
        XCTAssertEqual(keypad.apply(.keypadEnter), .selected)
        XCTAssertEqual(keypad.selection, 45)
    }

    func testSelectionOffersFlash() {
        let page = DeckFlow.selectionPage(profile: DeckProfile.makeDefault(), returnTo: 0)
        XCTAssertEqual(page.keys.first { $0.action == .flashSelection }?.index, 7, "after CCT")
    }

    func testProfilesKeepTheirCuesAndOldOnesLoad() throws {
        var profile = DeckProfile.makeDefault()
        profile.assign(cue(9, page: 1, index: 2, "Rain").ref, toSlot: 2)
        let again = try JSONDecoder().decode(DeckProfile.self, from: JSONEncoder().encode(profile))
        XCTAssertEqual(again.cue(onSlot: 2)?.legend, "Rain")
        XCTAssertEqual(DeckProfile.starting(from: profile).cue(onSlot: 2)?.titanId, 9,
                       "refreshing the default keeps connected cues")

        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(DeckProfile.makeDefault())) as! [String: Any]
        json.removeValue(forKey: "cueSlots")
        let old = try JSONDecoder().decode(DeckProfile.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(old.cueSlots, [])
    }

    func testNewTitanCalls() {
        let host = "10.0.0.5"
        XCTAssertEqual(TitanEndpoints.url(for: .fireHandle(titanId: 77), host: host)?.absoluteString,
                       "http://10.0.0.5:4430/titan/script/2/Playbacks/FirePlaybackAtLevel?handle_titanId=77&level_level=1&alwaysRefire=false")
        XCTAssertEqual(TitanEndpoints.url(for: .fireHandleFading(titanId: 77, seconds: 2.5), host: host)?.absoluteString,
                       "http://10.0.0.5:4430/titan/script/2/CueLists/PlayWithTime?handle_titanId=77&time=2.5")
        XCTAssertEqual(TitanEndpoints.url(for: .releaseHandleFading(titanId: 77, seconds: 2.5), host: host)?.absoluteString,
                       "http://10.0.0.5:4430/titan/script/2/Playbacks/ReleasePlayback?handle_titanId=77&fadeTime=2.5&useMasterReleaseTime=true")
        XCTAssertEqual(TitanAction.fireHandleFading(titanId: 77, seconds: 2.5).withoutFade, .fireHandle(titanId: 77))
        XCTAssertEqual(TitanAction.releaseHandleFading(titanId: 77, seconds: 2.5).withoutFade, .releaseHandle(titanId: 77))
        XCTAssertNil(TitanAction.fireHandle(titanId: 77).withoutFade)
        XCTAssertEqual(TitanEndpoints.selectFirstCueURL(titanId: 77, host: host)?.absoluteString,
                       "http://10.0.0.5:4430/titan/script/2/Playbacks/Editor/CueSelection/SelectCueByNumber?handle_titanId=77&cueNumber=1")
        XCTAssertEqual(TitanEndpoints.cueFadePropertyURL(fadeOut: true, write: true, host: host)?.absoluteString,
                       "http://10.0.0.5:4430/titan/set/2/Playbacks/Editor/Times/CueFadeOutTime")
        XCTAssertEqual(TitanEndpoints.setDimmerLevelURL(percent: 0, host: host)?.absoluteString,
                       "http://10.0.0.5:4430/titan/script/2/Programmer/Editor/Fixtures/SetDimmerLevel?level=0")
        XCTAssertEqual(TitanEndpoints.releaseSelectionURL(seconds: 5, host: host)?.absoluteString,
                       "http://10.0.0.5:4430/titan/script/2/Programmer/Editor/Fixtures/ClearSelectedControls?release=true&releaseTime=5")
        for action: TitanAction in [.cueGo(slot: 0), .cueRelease(slot: 0), .cueFadeTime, .cueFade(slot: 1, fadeOut: true), .connectCue, .flashSelection,
                                    .deckChoice(.done)] {
            XCTAssertFalse(action.isRemote, action.summary)
            XCTAssertNil(TitanEndpoints.url(for: action, host: host))
        }
        for action: TitanAction in [.cueGo(slot: 2), .cueRelease(slot: 5), .cueFadeTime, .cueFade(slot: 0, fadeOut: true), .connectCue, .flashSelection] {
            XCTAssertEqual(ActionDraft(action: action).action, action)
        }
    }
    func testTheWatchListsTheDecksGoKeysThenTitansNamedPlaybacks() {
        let slots = [CueSlot(slot: 2, cue: CueRef(titanId: 30, page: 0, index: 4, legend: "Old name")),
                     CueSlot(slot: 0, cue: CueRef(titanId: 10, page: 0, index: 0, legend: "House"))]
        let choices = [CueChoice(titanId: 40, page: 1, index: 0, legend: "Blackout", isActive: false),
                       CueChoice(titanId: 30, page: 0, index: 4, legend: "Storm", isActive: true),
                       CueChoice(titanId: 20, page: 0, index: 1, legend: "  ", isActive: false),
                       CueChoice(titanId: 50, page: 0, index: 9, legend: "Sunrise", isActive: false)]
        let cues = DeckCues.watchCues(slots: slots, choices: choices)
        XCTAssertEqual(cues.map(\.titanId), [10, 30, 50, 40], "GO keys in key order, then named playbacks in Titan's order, each once")
        XCTAssertEqual(cues.map(\.onDeck), [true, true, false, false])
        XCTAssertEqual(cues[1].title, "Storm", "the name Titan has for it now")
        XCTAssertEqual(cues[0].title, "House", "Titan hasn't listed it: the name it was picked with")
    }

    func testAWatchCueGoesByTitansIdAndAnOldPhoneRefusesIt() {
        let go = WatchCommand(kind: .go, playback: 0, titanId: 77)
        XCTAssertEqual(go.action, .fireHandle(titanId: 77))
        XCTAssertEqual(WatchCommand(kind: .release, playback: 0, titanId: 77).action, .releaseHandle(titanId: 77))
        XCTAssertNil(go.message["playback"], "no playback number for an older iPhone app to fire by mistake")
        XCTAssertEqual(WatchCommand(message: go.message), go)
        XCTAssertEqual(WatchCommand(message: ["command": "go", "playback": 12])?.action, .playbackGo(userNumber: 12))
        XCTAssertNil(WatchCommand(message: ["command": "go", "titanId": 0]))

        let cue = WatchCue(titanId: 77, title: "Storm", onDeck: true)
        XCTAssertEqual(WatchCue.list(from: [cue.dictionary, ["title": "no id"]]), [cue])
        XCTAssertEqual(WatchCue.list(from: nil), [])
    }
}
