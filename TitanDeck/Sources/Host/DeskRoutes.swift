// Host/DeskRoutes.swift
import Foundation

/// `GET /api/v1/desk/routes` (Host 0.21+), and the Host's answer to everything
/// under it: the ways a keypad line can get to the desk's own command line,
/// which is used, how each did in its self test, and the keys Titan's Triggers
/// window has been taught. The Host keeps all of it (it's about that PC), so
/// every device paired with it goes the same way.
/// Pure, with the words for the screen below, so it's tested.
struct HostDeskRoutes: Codable, Equatable {
    /// How a self test went. Outcome is "worked", "missed" or "cantTell".
    struct Test: Codable, Equatable {
        var outcome: String
        var fixture: Int?
        var milliseconds: Int?
        var message: String
        var at: Date
    }

    struct Route: Codable, Equatable, Identifiable {
        /// "typing", "titanKeys" or "sacnKeys".
        var id: String
        var name: String
        /// Its test has worked on this PC (typing always can).
        var canUse: Bool
        /// What's to be done before it can be tested.
        var notReady: String?
        var test: Test?
    }

    /// A desk key, and the address that presses it on the triggers' sACN universe.
    struct Key: Codable, Equatable, Identifiable {
        var key: String
        var label: String
        var address: Int
        var taught: Bool
        var id: String { key }
    }

    var chosen: String
    var routes: [Route]
    var universe: Int
    var keys: [Key]
    /// The first fixture in Titan's patch, which a test selects unless another's picked.
    var fixture: Int?
    /// Why a test couldn't tell: the Host doesn't hear the desk's selection.
    var cantWatch: String?
}

struct HostDeskRouteTestRequest: Codable { var route: String; var fixture: Int? }
struct HostDeskRouteChoiceRequest: Codable { var route: String }
struct HostTriggerUniverseRequest: Codable { var universe: Int }
struct HostTriggerSendRequest: Codable { var key: String }
struct HostTriggerTaughtRequest: Codable { var key: String; var taught: Bool }

/// The words for the ways in, and teaching Titan the keys.
enum DeskRoutesText {
    static let typing = "typing"

    /// What each way is, in a line. A way this app doesn't know yet has none.
    static func about(_ id: String) -> String {
        switch id {
        case "typing": "TitanDeck Host's window types on the PC. Titan has to be the window in front."
        case "titanKeys": "Presses Titan's own keys through its WebAPI. Nothing is typed. Lines with And are still typed."
        case "sacnKeys": "Presses Titan's own keys by sACN, through Titan's Triggers window. Nothing is typed. Titan has to be taught the keys once."
        default: ""
        }
    }

    enum Verdict: Equatable { case worked, missed, cantTell }

    static func verdict(_ test: HostDeskRoutes.Test) -> Verdict {
        switch test.outcome {
        case "worked": .worked
        case "missed": .missed
        default: .cantTell
        }
    }

    static func title(_ test: HostDeskRoutes.Test) -> String {
        switch verdict(test) {
        case .worked: test.milliseconds.map { "Worked in \($0) ms" } ?? "Worked"
        case .missed: "Didn't reach the desk"
        case .cantTell: "Can't tell"
        }
    }

    /// The quickest way whose last test worked, or nil when none did.
    static func quickest(_ routes: HostDeskRoutes) -> String? {
        routes.routes
            .filter { $0.canUse && $0.test.map(verdict) == .worked }
            .min { ($0.test?.milliseconds ?? .max) < ($1.test?.milliseconds ?? .max) }?.id
    }

    /// Settings > Desk's line on how the keypad gets to the desk.
    static func status(_ routes: HostDeskRoutes?) -> String {
        guard let routes, routes.chosen != typing, let route = routes.routes.first(where: { $0.id == routes.chosen }) else {
            return "Typed on the desk by TitanDeck Host"
        }
        return "Sent to the desk by TitanDeck Host (\(route.name))"
    }

    // MARK: - Teaching Titan the keys

    /// Done once, before the first key (Titan's manual, External triggering).
    static let setUpSteps = [
        "On the desk, open the System menu (hold Avo and press Disk) and press Triggers.",
        "Press the + at the bottom of the left-hand column and name the new mapping TitanDeck.",
        "Check the power button at the left of its name is on.",
    ]

    /// For one key, with the names of Titan's own buttons.
    static func steps(for key: HostDeskRoutes.Key, universe: Int) -> [String] {
        [
            "In the Triggers window, press the + at the bottom of the right-hand column (or Add trigger).",
            "Set Trigger Type to Hardware.",
            "Press the \(name(key)) key on the desk's keypad. Titan shows which button it heard.",
            "Press OK.",
            "Set Trigger Type to Streaming ACN, and check Learn is on.",
            "Tap Send below. Titan should fill in Universe \(universe) and Address \(key.address). If it doesn't, set those two yourself.",
            "Press Add, then tap Titan Has It below.",
        ]
    }

    /// "5", "@ (At)", "Enter": how a key is asked for.
    static func name(_ key: HostDeskRoutes.Key) -> String {
        key.key == "@" ? "@ (At)" : key.label
    }

    static func nextToTeach(_ keys: [HostDeskRoutes.Key]) -> HostDeskRoutes.Key? {
        keys.first { !$0.taught }
    }

    /// The key to show after this one: the next that Titan hasn't got, from
    /// there on and then from the start; the same one when it has them all.
    static func next(after key: String, in keys: [HostDeskRoutes.Key]) -> String {
        guard let index = keys.firstIndex(where: { $0.key == key }) else { return nextToTeach(keys)?.key ?? key }
        return nextToTeach(Array(keys[(index + 1)...]))?.key ?? nextToTeach(Array(keys[..<index]))?.key ?? key
    }

    static func progress(_ keys: [HostDeskRoutes.Key]) -> String {
        let taught = keys.filter(\.taught).count
        return taught == keys.count ? "Titan has all \(keys.count) keys" : "Titan has \(taught) of \(keys.count) keys"
    }

    /// The universes sACN has. (The Host also refuses one the show uses.)
    static func isUniverse(_ universe: Int) -> Bool { (1 ... 63999).contains(universe) }
}
