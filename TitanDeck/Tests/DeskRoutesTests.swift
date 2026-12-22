import XCTest
@testable import TitanDeck

final class DeskRoutesTests: XCTestCase {
    private func key(_ key: String, _ address: Int, _ taught: Bool = false) -> HostDeskRoutes.Key {
        HostDeskRoutes.Key(key: key, label: key == "enter" ? "Enter" : key, address: address, taught: taught)
    }

    private func route(_ id: String, canUse: Bool = true, _ outcome: String? = nil, ms: Int? = nil) -> HostDeskRoutes.Route {
        HostDeskRoutes.Route(id: id, name: id, canUse: canUse, notReady: nil, test: outcome.map {
            HostDeskRoutes.Test(outcome: $0, fixture: 5, milliseconds: ms, message: "", at: Date(timeIntervalSince1970: 0))
        })
    }

    private func routes(_ chosen: String, _ routes: [HostDeskRoutes.Route]) -> HostDeskRoutes {
        HostDeskRoutes(chosen: chosen, routes: routes, universe: 63000, keys: [], fixture: nil, cantWatch: nil)
    }

    /// The Host's own answer, as it sends it.
    func testReadsTheHostsAnswer() throws {
        let json = """
        {"chosen":"sacnKeys","routes":[
          {"id":"typing","name":"Typing","canUse":true,"notReady":null,"test":null},
          {"id":"titanKeys","name":"Titan's own keys","canUse":false,"notReady":null,
           "test":{"outcome":"missed","fixture":5,"milliseconds":null,"message":"The keys went out.","at":"2026-12-22T18:51:37.3149889+00:00"}},
          {"id":"sacnKeys","name":"sACN keys","canUse":true,"notReady":null,
           "test":{"outcome":"worked","fixture":10,"milliseconds":361,"message":"Selected.","at":"2026-12-22T18:51:46Z"}}],
         "universe":63000,"keys":[{"key":"@","label":"@","address":11,"taught":true}],"fixture":5,"cantWatch":null}
        """
        let read = try HostAPI.decoder.decode(HostDeskRoutes.self, from: Data(json.utf8))
        XCTAssertEqual(read.chosen, "sacnKeys")
        XCTAssertEqual(read.routes.map(\.canUse), [true, false, true])
        XCTAssertNil(read.routes[0].test)
        XCTAssertEqual(read.routes[2].test?.milliseconds, 361)
        XCTAssertEqual(read.keys, [HostDeskRoutes.Key(key: "@", label: "@", address: 11, taught: true)])
        XCTAssertEqual(read.fixture, 5)
        XCTAssertNil(read.cantWatch)
    }

    func testAsksTheHostInItsOwnWords() throws {
        let test = try JSONSerialization.jsonObject(with: HostAPI.encoder.encode(HostDeskRouteTestRequest(route: "titanKeys", fixture: 7))) as? [String: Any]
        XCTAssertEqual(test?["route"] as? String, "titanKeys")
        XCTAssertEqual(test?["fixture"] as? Int, 7)
        let taught = try JSONSerialization.jsonObject(with: HostAPI.encoder.encode(HostTriggerTaughtRequest(key: "enter", taught: true))) as? [String: Any]
        XCTAssertEqual(taught?["key"] as? String, "enter")
        XCTAssertEqual(taught?["taught"] as? Bool, true)
    }

    func testSaysHowATestWent() {
        XCTAssertEqual(DeskRoutesText.title(route("a", "worked", ms: 180).test!), "Worked in 180 ms")
        XCTAssertEqual(DeskRoutesText.title(route("a", "missed").test!), "Didn't reach the desk")
        XCTAssertEqual(DeskRoutesText.title(route("a", "cantTell").test!), "Can't tell")
        // Something a newer Host says is never taken for "worked".
        XCTAssertEqual(DeskRoutesText.verdict(route("a", "partly").test!), .cantTell)
    }

    func testTheQuickestIsOneThatWorked() {
        XCTAssertNil(DeskRoutesText.quickest(routes("typing", [route("typing"), route("titanKeys", canUse: false, "missed")])))
        XCTAssertEqual(DeskRoutesText.quickest(routes("typing", [
            route("typing", "worked", ms: 420), route("titanKeys", canUse: false, "missed", ms: 1), route("sacnKeys", "worked", ms: 360),
        ])), "sacnKeys")
        XCTAssertEqual(DeskRoutesText.quickest(routes("typing", [route("typing", "worked", ms: 200), route("sacnKeys", "cantTell")])), "typing")
    }

    func testSaysHowTheKeypadGetsToTheDesk() {
        XCTAssertEqual(DeskRoutesText.status(nil), "Typed on the desk by TitanDeck Host")   // an older Host, or not asked yet
        XCTAssertEqual(DeskRoutesText.status(routes("typing", [route("typing")])), "Typed on the desk by TitanDeck Host")
        XCTAssertEqual(DeskRoutesText.status(routes("sacnKeys", [route("typing"), route("sacnKeys")])), "Sent to the desk by TitanDeck Host (sacnKeys)")
    }

    func testTeachingGoesThroughTheKeysTitanHasntGot() {
        let keys = [key("1", 1, true), key("2", 2), key("0", 10, true), key("enter", 14)]
        XCTAssertEqual(DeskRoutesText.nextToTeach(keys)?.key, "2")
        XCTAssertEqual(DeskRoutesText.next(after: "2", in: keys), "enter")   // left for later, past one it has
        XCTAssertEqual(DeskRoutesText.next(after: "enter", in: keys), "2")   // back to the one left
        XCTAssertEqual(DeskRoutesText.progress(keys), "Titan has 2 of 4 keys")
        let all = [key("1", 1, true), key("enter", 14, true)]
        XCTAssertEqual(DeskRoutesText.next(after: "enter", in: all), "enter")
        XCTAssertEqual(DeskRoutesText.progress(all), "Titan has all 2 keys")
    }

    func testStepsNameTheKeyAndItsAddress() {
        let steps = DeskRoutesText.steps(for: key("enter", 14), universe: 63000)
        XCTAssertTrue(steps.contains { $0.contains("Press the Enter key") })
        XCTAssertTrue(steps.contains { $0.contains("Universe 63000 and Address 14") })
        XCTAssertEqual(DeskRoutesText.name(key("@", 11)), "@ (At)")
    }

    func testUniversesSacnHas() {
        XCTAssertTrue(DeskRoutesText.isUniverse(1))
        XCTAssertTrue(DeskRoutesText.isUniverse(63999))
        XCTAssertFalse(DeskRoutesText.isUniverse(0))
        XCTAssertFalse(DeskRoutesText.isUniverse(64000))
    }
}
