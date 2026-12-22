// MA/Starter/ShowRecipe.swift
import Foundation

/// What the MA3 Showfile Starter should add to the show that's open on the
/// console: the fixtures, the universes they're on and how those reach them,
/// and which parts to build. One per show, saved in the app. Pure, so it's
/// tested.
struct ShowRecipe: Codable, Equatable, Identifiable {
    var id = UUID()
    /// The new show's name on the console, and the recipe's name in the app.
    var name = "New Show"
    /// Put in front of the names of groups, presets and so on ("LX1 Spots").
    var prefix = ""
    var rows: [RigRow] = []
    var universes: [RigUniverse] = []
    var parts = StarterParts()
    /// Switch the console's sACN and Art-Net output on at the end.
    var sendsDMX = false
    /// Carry on without the types the console hasn't got, rather than stop.
    var leavesOutMissing = false

    init(name: String = "New Show") { self.name = name }

    // Anything a newer or older version of the app leaves out has its usual value.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.usual(.id, UUID())
        name = c.usual(.name, "New Show")
        prefix = c.usual(.prefix, "")
        rows = c.usual(.rows, [])
        universes = c.usual(.universes, [])
        parts = c.usual(.parts, StarterParts())
        sendsDMX = c.usual(.sendsDMX, false)
        leavesOutMissing = c.usual(.leavesOutMissing, false)
    }

    /// grandMA3 shows have names of up to 31 letters.
    static let longestName = 31

    /// The name as the console will take it.
    var consoleName: String { String(MAName.clean(name).prefix(Self.longestName)).trimmingCharacters(in: .whitespaces) }

    var fixtureCount: Int { rows.reduce(0) { $0 + $1.count } }

    // MARK: Changing it

    /// The next tidy fixture ID: 101, 201, 301... clear of every row.
    var nextID: Int {
        let last = rows.map(\.lastID).max() ?? 0
        return max(1, (last + 99) / 100) * 100 + 1
    }

    /// Adds a row, and the universe it starts on if that's new.
    mutating func add(_ row: RigRow) {
        rows.append(row)
        ensureUniverse(row.universe)
    }

    mutating func ensureUniverse(_ number: Int, like: RigUniverse? = nil) {
        guard !universes.contains(where: { $0.number == number }) else { return }
        universes.append(RigUniverse(number: number, link: like?.link ?? .copper, output: like?.output ?? .sacn))
        universes.sort { $0.number < $1.number }
    }

    func universe(_ number: Int) -> RigUniverse? { universes.first { $0.number == number } }

    /// Makes the universes a plan runs on to, and drops nothing.
    mutating func adopt(_ plan: RigPlan) {
        for use in plan.universes where universe(use.number) == nil {
            ensureUniverse(use.number, like: use.settings)
        }
    }

    func copy(named: String) -> ShowRecipe {
        var new = self
        new.id = UUID()
        new.name = named
        return new
    }
}

/// So many of one light, numbered and addressed one after another.
struct RigRow: Codable, Equatable, Identifiable {
    var id = UUID()
    /// The app's own library entry, nil for one typed in.
    var fixtureID: String?
    var maker = ""
    var model = ""
    var mode = ""
    var channels = 1
    /// The file name of a GDTF already imported on the console, if that's the
    /// one to use ("Robe@MegaPointe@v3.gdtf").
    var file = ""
    /// What the lights are called: groups and effects are made per name, so
    /// two rows with one name count as one kind of light.
    var label = ""
    var count = 1
    var firstID = 101
    var universe = 1
    /// Nil: the next free address on the universe.
    var address: Int?
    /// Where they hang, in metres: how wide the line is, how far upstage of
    /// the front of the stage, and how high.
    var width = 10.0
    var upstage = 0.0
    var height = 6.0

    init(maker: String = "", model: String = "", mode: String = "", channels: Int = 1, label: String = "") {
        self.maker = maker
        self.model = model
        self.mode = mode
        self.channels = channels
        self.label = label
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.usual(.id, UUID())
        fixtureID = c.maybe(.fixtureID)
        maker = c.usual(.maker, "")
        model = c.usual(.model, "")
        mode = c.usual(.mode, "")
        channels = c.usual(.channels, 1)
        file = c.usual(.file, "")
        label = c.usual(.label, "")
        count = c.usual(.count, 1)
        firstID = c.usual(.firstID, 101)
        universe = c.usual(.universe, 1)
        address = c.maybe(.address)
        width = c.usual(.width, 10)
        upstage = c.usual(.upstage, 0)
        height = c.usual(.height, 6)
    }

    var lastID: Int { firstID + max(count, 1) - 1 }
    var typeName: String { [maker, model].filter { !$0.isEmpty }.joined(separator: " ") }
    var title: String {
        let label = MAName.clean(label)
        return label.isEmpty ? (model.isEmpty ? "Fixtures" : MAName.clean(model)) : label
    }
    /// "101-112", "301".
    var idRange: String { count > 1 ? "\(firstID)-\(lastID)" : "\(firstID)" }
}

/// One DMX universe and how it gets to the lights.
struct RigUniverse: Codable, Equatable, Identifiable {
    enum Link: String, Codable, CaseIterable, Identifiable {
        case copper, wireless
        var id: Self { self }
        var title: String { self == .copper ? "Copper" : "Wireless" }
        var symbol: String { self == .copper ? "cable.connector" : "antenna.radiowaves.left.and.right" }
    }

    /// How it leaves the console.
    enum Output: String, Codable, CaseIterable, Identifiable {
        case sacn, artnet, port, none
        var id: Self { self }
        var title: String {
            switch self {
            case .sacn: "sACN"
            case .artnet: "Art-Net"
            case .port: "Console's DMX port"
            case .none: "Leave it"
            }
        }
        var isNetwork: Bool { self == .sacn || self == .artnet }
    }

    var number = 1
    var name = ""
    var link = Link.copper
    var output = Output.sacn
    /// The sACN or Art-Net universe it goes out as, nil for the usual one.
    var outputNumber: Int?
    /// What it runs into: the transmitter for wireless, the node for copper.
    var box = ""

    var id: Int { number }

    init(number: Int = 1, name: String = "", link: Link = .copper, output: Output = .sacn) {
        self.number = number
        self.name = name
        self.link = link
        self.output = output
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        number = c.usual(.number, 1)
        name = c.usual(.name, "")
        link = c.usual(.link, .copper)
        output = c.usual(.output, .sacn)
        outputNumber = c.maybe(.outputNumber)
        box = c.usual(.box, "")
    }

    /// sACN counts from 1; Art-Net counts from 0, so universe 1 is 0 on it.
    var usualOutputNumber: Int { output == .artnet ? number - 1 : number }
    var goesOutAs: Int { outputNumber ?? usualOutputNumber }

    /// "sACN 5", "Art-Net 4 (0:0:4)".
    var outputTitle: String {
        switch output {
        case .sacn: "sACN \(goesOutAs)"
        case .artnet: "Art-Net \(goesOutAs) (\(goesOutAs / 256):\(goesOutAs / 16 % 16):\(goesOutAs % 16))"
        case .port, .none: output.title
        }
    }

    static func range(of output: Output) -> ClosedRange<Int> { output == .artnet ? 0 ... 32767 : 1 ... 63999 }
}

/// What to build. Everything's on to start with except sending DMX.
struct StarterParts: Codable, Equatable {
    var patch = true
    var places = true
    var groupsByKind = true
    var groupOfAll = true
    var oddEven = true
    var halves = true
    var thirds = true
    var groupsByUniverse = true
    var dimmerPresets = true
    var colourPresets = true
    var positionPresets = true
    var beamPresets = true
    var effects = true
    var bitmaps = true
    var matricks = true
    var sequences = true
    var macros = true
    var layouts = true
    var page = true
    var output = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        patch = c.usual(.patch, true)
        places = c.usual(.places, true)
        groupsByKind = c.usual(.groupsByKind, true)
        groupOfAll = c.usual(.groupOfAll, true)
        oddEven = c.usual(.oddEven, true)
        halves = c.usual(.halves, true)
        thirds = c.usual(.thirds, true)
        groupsByUniverse = c.usual(.groupsByUniverse, true)
        dimmerPresets = c.usual(.dimmerPresets, true)
        colourPresets = c.usual(.colourPresets, true)
        positionPresets = c.usual(.positionPresets, true)
        beamPresets = c.usual(.beamPresets, true)
        effects = c.usual(.effects, true)
        bitmaps = c.usual(.bitmaps, true)
        matricks = c.usual(.matricks, true)
        sequences = c.usual(.sequences, true)
        macros = c.usual(.macros, true)
        layouts = c.usual(.layouts, true)
        page = c.usual(.page, true)
        output = c.usual(.output, true)
    }

    var anyGroups: Bool { groupsByKind || groupOfAll || groupsByUniverse }
    var anyPresets: Bool { dimmerPresets || colourPresets || positionPresets || beamPresets }
    var isEmpty: Bool {
        !(patch || anyGroups || anyPresets || effects || bitmaps || matricks || sequences || macros || layouts || page || output)
    }

    /// Parts that need another part, in words.
    var needs: [String] {
        var out: [String] = []
        if sequences && !groupsByKind { out.append("Sequences are built from the groups for each kind of light, so turn those on too.") }
        if sequences && groupsByKind && !dimmerPresets && !effects { out.append("Sequences need the dimmer presets or the effects to play.") }
        if macros && !(anyGroups && anyPresets) { out.append("Macros need the groups and presets they use.") }
        if page && !(groupsByKind || sequences) { out.append("The executor page needs groups or sequences to put on it.") }
        return out
    }
}

/// Names as grandMA3 keeps them: it drops these characters itself, so they're
/// dropped here first and what's on screen is what you get.
enum MAName {
    static let refused = CharacterSet(charactersIn: "\\\"$&*?,.;^{}|~").union(.controlCharacters).union(.newlines)

    static func clean(_ text: String) -> String {
        text.components(separatedBy: refused).joined(separator: " ")
            .split(separator: " ").joined(separator: " ")
    }
}

extension KeyedDecodingContainer {
    fileprivate func usual<T: Decodable>(_ key: Key, _ value: T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? value
    }

    fileprivate func maybe<T: Decodable>(_ key: Key) -> T? {
        (try? decodeIfPresent(T.self, forKey: key)) ?? nil
    }
}
