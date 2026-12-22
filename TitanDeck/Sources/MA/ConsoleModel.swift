import Foundation

/// What a grandMA console tells the app and what the app can ask of it, the
/// same for grandMA3 and grandMA2, so one Console tab works with both. Each
/// console has a `ConsoleLink` that speaks its own language. Pure, so it's
/// tested.
enum ConsoleKind: String, Codable, CaseIterable, Identifiable {
    case ma3, ma2

    var id: Self { self }
    var title: String { self == .ma3 ? "grandMA3" : "grandMA2" }
}

/// How the link is doing, in words for the screen.
enum ConsoleLinkState: Equatable {
    case off
    case connecting(String)
    case connected
    case failed(String)

    var isConnected: Bool { self == .connected }
}

/// The parts of the console being shown, so only those are asked for.
/// Raw values are grandMA3's part names (Resources/MA3/core.lua).
enum ConsolePart: String, CaseIterable {
    case status = "st", encoders = "en", executors = "ex", cues = "cu", masters = "ms", job = "jb"
}

struct ConsoleStatus: Codable, Equatable {
    var show: String?
    var user: String?
    var profile: String?
    var station: String?
    var version: String?
    /// What's typed on the console's own command line right now.
    var line: String = ""
    /// The last thing it ran, with its answer ("OK: ...", "Illegal command ...").
    var last: String = ""
    var selected: Int = 0
    var page: Int = 1
    var pageName: String?
    var blind: Bool?
    var highlight: Bool?
    var solo: Bool?
    var preview: Bool?
    /// The MA key is down.
    var ma: Bool?
    var unsaved: Bool?
    /// A question open on the console's own screen, waiting for an answer.
    var ask: String?
    /// The buttons it has.
    var answers: [String] = []
}

struct ConsoleEncoders: Codable, Equatable {
    struct Bank: Codable, Equatable, Identifiable {
        var n: Int
        var name: String
        var pages: Int = 1
        var id: Int { n }
    }

    struct Slot: Codable, Equatable, Identifiable {
        var n: Int
        /// The console's name for it, "ColorRGB_R". Nil for an empty encoder.
        var attribute: String?
        /// What the console's own encoder says, "R".
        var label: String?
        /// "RRGGBB".
        var colour: String?
        var readout: String?
        /// Percent of its range, in the programmer. Nil when nothing's set.
        var value: Double?
        /// The attribute's range in its own units (degrees for pan).
        var from: Double?
        var to: Double?
        /// More than one step: a phaser's running on it.
        var steps: Int?
        /// The selected fixtures have this attribute.
        var there: Bool?
        var id: Int { n }
    }

    var banks: [Bank] = []
    var bank: Int = 1
    var page: Int = 1
    var slots: [Slot] = []
    /// Why there are no encoders to show, if there aren't.
    var why: String?
}

struct ConsoleExecutors: Codable, Equatable {
    struct Item: Codable, Equatable, Identifiable {
        /// Its number on the page: 101-190 keys, 201-290 faders (grandMA3).
        var n: Int
        var name: String
        /// What's on it: "Sequence", "Group", "Macro"...
        var `class`: String?
        var object: Int?
        /// What its button and fader do: "Go+", "Flash", "Master", "Temp"...
        var key: String?
        /// Its other buttons, bottom to top (a grandMA2 fader has two over it).
        var more: [String]?
        var fader: String?
        var colour: String?
        var width: Int?
        var on: Bool?
        /// 0-100.
        var level: Double?
        var id: Int { n }
    }

    /// 0 is "the page the console's on", where it doesn't say which that is
    /// (grandMA2). Sent back as it is, it presses what's shown.
    var page: Int = 1
    var items: [Item] = []
    var why: String?
}

struct ConsoleCues: Codable, Equatable {
    struct Cue: Codable, Equatable, Identifiable {
        var n: Double?
        var name: String
        var index: Int
        var now: Bool?
        var id: Int { index }

        /// "1.5", "2".
        var number: String {
            guard let n else { return "-" }
            return n == n.rounded() ? String(Int(n)) : String(n)
        }
    }

    var sequence: Int?
    var name: String?
    var on: Bool?
    var items: [Cue] = []
    var count: Int?
}

struct ConsoleMasters: Codable, Equatable {
    struct Master: Codable, Equatable {
        var level: Double?
        var text: String?
    }

    var grand: Master?
    var speed1: Master?
    var rate: Master?
}

/// A long job on the console (the Showfile Starter) and how far it is.
struct ConsoleJob: Codable, Equatable {
    var name: String?
    var done: Int?
    var of: Int?
    var text: String?
    var running: Bool?
    var finished: Bool?
    var failed: String?
    var result: String?
    var log: [String]?
}

/// Everything in one of the console's pools, for the pool picker.
struct ConsolePool: Codable, Equatable {
    struct Item: Codable, Equatable, Identifiable {
        var n: Int
        var name: String
        var colour: String?
        var id: Int { n }
    }

    var kind: String
    var name: String
    var items: [Item] = []
    var more: Bool?
    /// The console can't say what's in it, so these are only numbers.
    var numbersOnly: Bool?
}

/// Something the app asks the console to do.
enum ConsoleRequest: Equatable {
    /// A whole command line, run at once.
    case command(String)
    /// A hard key, as if pressed and let go on the console.
    case key(ConsoleKey)
    /// A tap on something in a pool ("Preset 4", 5): finishes the command
    /// waiting on the console, or uses the thing if there isn't one.
    case tap(pool: String, number: Int)
    /// The MA key, held down (true) or let go.
    case ma(Bool)
    /// An executor's button, down then up, so Flash and Temp work. `button` is
    /// 0, or 1 and 2 for the others in `Item.more`.
    case executor(page: Int, number: Int, button: Int = 0, down: Bool)
    /// An executor's fader, 0-100. `function` is what it's set to
    /// ("Master", "Temp"...), nil for master.
    case fader(page: Int, number: Int, function: String?, level: Double)
    case encoderBank(bank: Int, page: Int)
    /// An encoder turned by so many clicks, fine being a tenth.
    case turn(attribute: String, clicks: Double, fine: Bool)
    /// Which parts are on screen, so the console only reads those.
    case watch(Set<ConsolePart>)
}

/// News from the console.
enum ConsoleEvent: Equatable {
    case state(ConsoleLinkState)
    case status(ConsoleStatus)
    case encoders(ConsoleEncoders)
    case executors(ConsoleExecutors)
    case cues(ConsoleCues)
    case masters(ConsoleMasters)
    case job(ConsoleJob)
}

/// The way to one console. It reconnects by itself until `disconnect`, and
/// lets go of anything held when it's told to disconnect.
@MainActor
protocol ConsoleLink: AnyObject {
    var onEvent: ((ConsoleEvent) -> Void)? { get set }
    func connect()
    func disconnect()
    /// Returns once the console has it; throws with words for the screen if it didn't.
    func send(_ request: ConsoleRequest) async throws
    /// A pool's contents: "Group", "Sequence", "Macro", "Preset 4", "View"...
    func pool(_ kind: String) async throws -> ConsolePool
}

struct ConsoleError: LocalizedError, Equatable {
    var message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

// MARK: - Reading what a console sends

// Anything it leaves out has its usual value, so a console that can't say one
// thing (or only says why it can't) still gets the rest shown.

private extension KeyedDecodingContainer {
    func value<T: Decodable>(_ key: Key, _ usual: T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? usual
    }

    func maybe<T: Decodable>(_ key: Key) -> T? {
        (try? decodeIfPresent(T.self, forKey: key)) ?? nil
    }
}

extension ConsoleStatus {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(show: c.maybe(.show), user: c.maybe(.user), profile: c.maybe(.profile), station: c.maybe(.station),
                  version: c.maybe(.version), line: c.value(.line, ""), last: c.value(.last, ""),
                  selected: c.value(.selected, 0), page: c.value(.page, 1), pageName: c.maybe(.pageName),
                  blind: c.maybe(.blind), highlight: c.maybe(.highlight), solo: c.maybe(.solo),
                  preview: c.maybe(.preview), ma: c.maybe(.ma), unsaved: c.maybe(.unsaved), ask: c.maybe(.ask), answers: c.value(.answers, []))
    }
}

extension ConsoleEncoders {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(banks: c.value(.banks, []), bank: c.value(.bank, 1), page: c.value(.page, 1),
                  slots: c.value(.slots, []), why: c.maybe(.why))
    }
}

extension ConsoleExecutors {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(page: c.value(.page, 1), items: c.value(.items, []), why: c.maybe(.why))
    }
}

extension ConsoleCues {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(sequence: c.maybe(.sequence), name: c.maybe(.name), on: c.maybe(.on),
                  items: c.value(.items, []), count: c.maybe(.count))
    }
}
