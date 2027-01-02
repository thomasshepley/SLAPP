import XCTest
@testable import TitanDeck

final class AppTabsTests: XCTestCase {
    func testSavesAndReadsBack() {
        var hidden = HiddenTabs()
        XCTAssertEqual(hidden.rawValue, "")
        hidden.set(.network, hidden: true)
        hidden.set(.console, hidden: true)
        XCTAssertEqual(HiddenTabs(rawValue: hidden.rawValue), hidden)
        hidden.set(.console, hidden: false)
        XCTAssertEqual(hidden.tabs, [.network])
    }

    /// These names are saved on people's iPads.
    func testNamesStayTheSame() {
        XCTAssertEqual(AppState.Mode.allCases.map(\.rawValue),
                       ["remote", "deck", "console", "companion", "network", "slates", "fx", "settings"])
    }

    func testSettingsCanNeverBeHidden() {
        XCTAssertEqual(HiddenTabs(rawValue: "settings,remote,junk,fx").tabs, [.fx])
        var hidden = HiddenTabs()
        hidden.set(.settings, hidden: true)
        XCTAssertFalse(hidden.contains(.settings))
    }

    func testStartsWhereItAlwaysDidWithNothingHidden() {
        let none = HiddenTabs()
        XCTAssertEqual(none.startingTab(remote: true, compact: false), .remote)
        XCTAssertEqual(none.startingTab(remote: true, compact: true), .deck)
        XCTAssertEqual(none.startingTab(remote: false, compact: true), .companion)
        XCTAssertEqual(none.startingTab(remote: false, compact: false), .companion)
    }

    func testNeverStartsOnAHiddenTab() {
        XCTAssertEqual(HiddenTabs(rawValue: "companion").startingTab(remote: false, compact: true), .deck)
        XCTAssertEqual(HiddenTabs(rawValue: "deck").startingTab(remote: true, compact: true), .remote)
        XCTAssertEqual(HiddenTabs(rawValue: "deck,companion").startingTab(remote: false, compact: false), .console)
        XCTAssertEqual(HiddenTabs(rawValue: "deck,console,companion,network,slates,fx").startingTab(remote: false, compact: false),
                       .settings)
    }
}
