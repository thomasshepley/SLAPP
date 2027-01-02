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
    /// Runs of universes that reach the lights the same way ("Wired sACN",
    /// universes 7-10). A row that fills a universe carries on inside its
    /// band and never leaves it. None: any universe of the same kind will do.
    var bands: [RigBand] = []
    var parts = StarterParts()
    /// Switch the console's sACN and Art-Net output on at the end.
    var sendsDMX = false
    /// Carry on without the types the console hasn't got, rather than stop.
    var leavesOutMissing = false
    /// Anything worth remembering about the job. Goes on the cheat sheet, never to the console.
    var notes = ""

    init(name: String = "New Show") { self.name = name }

    // Anything a newer or older version of the app leaves out has its usual value.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.usual(.id, UUID())
        name = c.usual(.name, "New Show")
        prefix = c.usual(.prefix, "")
        rows = c.usual(.rows, [])
        universes = c.usual(.universes, [])
        bands = c.usual(.bands, [])
        parts = c.usual(.parts, StarterParts())
        sendsDMX = c.usual(.sendsDMX, false)
        leavesOutMissing = c.usual(.leavesOutMissing, false)
        notes = c.usual(.notes, "")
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

    /// A universe that isn't there yet is set up like its band, or else like
    /// the one given.
    mutating func ensureUniverse(_ number: Int, like: RigUniverse? = nil) {
        guard !universes.contains(where: { $0.number == number }) else { return }
        universes.append(band(of: number)?.universe(number) ?? RigUniverse(number: number, like: like))
        universes.sort { $0.number < $1.number }
    }

    func universe(_ number: Int) -> RigUniverse? { universes.first { $0.number == number } }

    // MARK: Bands

    func band(of number: Int) -> RigBand? { bands.first { $0.range.contains(number) } }

    /// Every universe of every band, set up the band's way.
    mutating func fillBands() {
        for band in bands { for number in band.range { ensureUniverse(number) } }
    }

    /// Sets a band's universes the way the band now says, keeping their names.
    mutating func apply(_ band: RigBand) {
        for number in band.range {
            ensureUniverse(number)
            guard let index = universes.firstIndex(where: { $0.number == number }) else { continue }
            let old = universes[index]
            var new = band.universe(number)
            new.name = old.name
            if !old.box.isEmpty { new.box = old.box }
            new.outputNumber = old.network == new.network ? old.outputNumber : nil
            universes[index] = new
        }
    }

    /// Changes the bands, and their universes with them. A universe that's now
    /// in another band (the first listed, where two share it) is set up that
    /// band's way. Where a band itself was changed, only what changed about it
    /// is changed on its universes, so a choice made for one universe stays
    /// until the band is told otherwise.
    mutating func setBands(_ new: [RigBand]) {
        let old = bands
        bands = new.map { band in
            var band = band
            band.first = min(max(band.first, 1), RigPlan.universeCount)
            band.last = min(max(band.last, band.first), RigPlan.universeCount)
            return band
        }
        for band in bands {
            for number in band.range where self.band(of: number)?.id == band.id {
                guard let index = universes.firstIndex(where: { $0.number == number }) else {
                    universes.append(band.universe(number))
                    continue
                }
                let before = old.first { $0.range.contains(number) }
                var universe = universes[index]
                if before?.id != band.id {
                    universe = band.universe(number)
                    universe.name = universes[index].name
                    // A box typed for this universe stays; the old band's own goes.
                    // One on a universe that was in no band may be what a band
                    // left behind, so it only stays if it reaches the lights
                    // the way this band does.
                    let own = universes[index].box
                    if !own.isEmpty, own != before?.box, before != nil || universes[index].link == band.link { universe.box = own }
                    if universes[index].network == universe.network { universe.outputNumber = universes[index].outputNumber }
                } else if let before {
                    if before.link != band.link { universe.link = band.link }
                    if before.output != band.output {
                        universe.network = band.output
                        universe.outputNumber = nil
                    }
                    if before.socket != band.socket { universe.onSocket = band.socket }
                    if before.box != band.box, universe.box == before.box || universe.box.isEmpty { universe.box = band.box }
                }
                universes[index] = universe
            }
        }
        universes.sort { $0.number < $1.number }
    }

    /// "Band 4": the first such name no band has yet.
    var newBandName: String {
        let taken = Set(bands.map { $0.title.lowercased() })
        return (1...).lazy.map { "Band \($0)" }.first { !taken.contains($0.lowercased()) } ?? "Band"
    }

    /// The universes a band can't have: before 1, past the last, or in another band.
    func clash(of band: RigBand) -> RigBand? {
        bands.first { $0.id != band.id && $0.first <= band.last && band.first <= $0.last }
    }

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
        /// Saved as "copper": a cable all the way.
        var title: String { self == .copper ? "Wired" : "Wireless" }
        var symbol: String { self == .copper ? "cable.connector" : "antenna.radiowaves.left.and.right" }
    }

    /// How it leaves the console over the network. `port` is from before a
    /// universe could go out of a DMX socket as well: it reads as no network
    /// and the socket on.
    enum Output: String, Codable, CaseIterable, Identifiable {
        case sacn, artnet, port, none
        var id: Self { self }
        var title: String {
            switch self {
            case .sacn: "sACN"
            case .artnet: "Art-Net"
            case .port: "Console's DMX socket"
            case .none: "None"
            }
        }
        var isNetwork: Bool { self == .sacn || self == .artnet }

        /// The ones to choose from.
        static let networks: [Output] = [.sacn, .artnet, .none]
    }

    var number = 1
    var name = ""
    var link = Link.copper
    var output = Output.sacn
    /// The sACN or Art-Net universe it goes out as, nil for the usual one.
    var outputNumber: Int?
    /// What it runs into: the transmitter for wireless, the node for copper.
    var box = ""
    /// It also comes out of one of the console's own DMX sockets.
    var socket = false

    var id: Int { number }

    init(number: Int = 1, name: String = "", link: Link = .copper, output: Output = .sacn, socket: Bool = false) {
        self.number = number
        self.name = name
        self.link = link
        self.output = output
        self.socket = socket
    }

    /// A new one that reaches the lights the way another does.
    init(number: Int, like: RigUniverse?) {
        self.init(number: number, link: like?.link ?? .copper, output: like?.network ?? .sacn, socket: like?.onSocket ?? false)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        number = c.usual(.number, 1)
        name = c.usual(.name, "")
        link = c.usual(.link, .copper)
        output = c.usual(.output, .sacn)
        outputNumber = c.maybe(.outputNumber)
        box = c.usual(.box, "")
        socket = c.usual(.socket, false)
    }

    /// sACN, Art-Net or none.
    var network: Output {
        get { output.isNetwork ? output : .none }
        set {
            if output == .port { socket = true }
            output = newValue.isNetwork ? newValue : .none
        }
    }

    /// Out of one of the console's own DMX sockets, whatever else.
    var onSocket: Bool {
        get { socket || output == .port }
        set {
            if output == .port { output = .none }
            socket = newValue
        }
    }

    /// Nothing on the console is set for it.
    var isLeftAlone: Bool { !output.isNetwork && !onSocket }

    /// sACN counts from 1; Art-Net counts from 0, so universe 1 is 0 on it.
    var usualOutputNumber: Int { output == .artnet ? number - 1 : number }
    var goesOutAs: Int { outputNumber ?? usualOutputNumber }

    /// "sACN 5", "Art-Net 4 (0:0:4)".
    var outputTitle: String {
        let network: String? = switch output {
        case .sacn: "sACN \(goesOutAs)"
        case .artnet: "Art-Net \(goesOutAs) (\(goesOutAs / 256):\(goesOutAs / 16 % 16):\(goesOutAs % 16))"
        case .port, .none: nil
        }
        let ways = (onSocket ? ["DMX socket"] : []) + (network.map { [$0] } ?? [])
        return ways.isEmpty ? "Not set up" : ways.joined(separator: " + ")
    }

    static func range(of output: Output) -> ClosedRange<Int> { output == .artnet ? 0 ... 32767 : 1 ... 63999 }
}

/// A run of universes that reach the lights the same way.
struct RigBand: Codable, Equatable, Identifiable {
    var id = UUID()
    /// "Wired sACN": its universes and its group are called this.
    var name = ""
    var first = 1
    var last = 1
    var link = RigUniverse.Link.copper
    /// sACN, Art-Net or none.
    var output = RigUniverse.Output.sacn
    /// Also out of the console's own DMX sockets.
    var socket = false
    /// What its universes run into: "CRMX transmitter".
    var box = ""

    init(name: String = "", first: Int = 1, last: Int = 1, link: RigUniverse.Link = .copper,
         output: RigUniverse.Output = .sacn, socket: Bool = false, box: String = "") {
        self.name = name
        self.first = first
        self.last = last
        self.link = link
        self.output = output
        self.socket = socket
        self.box = box
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.usual(.id, UUID())
        name = c.usual(.name, "")
        first = c.usual(.first, 1)
        last = c.usual(.last, 1)
        link = c.usual(.link, .copper)
        output = c.usual(.output, .sacn)
        socket = c.usual(.socket, false)
        box = c.usual(.box, "")
    }

    var range: ClosedRange<Int> { first ... max(first, last) }
    var count: Int { range.count }
    /// "1-6", "7".
    var span: String { range.count > 1 ? "\(range.lowerBound)-\(range.upperBound)" : "\(range.lowerBound)" }
    var title: String { MAName.clean(name).isEmpty ? "Universes \(span)" : MAName.clean(name) }

    /// "Wired · DMX socket + sACN".
    var detail: String {
        let ways = (socket ? ["DMX socket"] : []) + (output.isNetwork ? [output.title] : [])
        return ([link.title, ways.isEmpty ? "Not set up" : ways.joined(separator: " + ")] + (box.isEmpty ? [] : [box])).joined(separator: " · ")
    }

    /// One of its universes, set up its way.
    func universe(_ number: Int) -> RigUniverse {
        var universe = RigUniverse(number: number, link: link, output: output.isNetwork ? output : .none, socket: socket)
        universe.box = box
        return universe
    }

    /// TV and film: six universes on the console's own DMX sockets and on
    /// sACN, four more on sACN to nodes, and seven on sACN to CRMX transmitters.
    static var tvAndFilm: [RigBand] {
        [RigBand(name: "Wired DMX + sACN", first: 1, last: 6, socket: true),
         RigBand(name: "Wired sACN", first: 7, last: 10),
         RigBand(name: "Wireless CRMX", first: 11, last: 17, link: .wireless, box: "CRMX transmitter")]
    }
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
    /// A fader for each main group on the executor page.
    var masters = true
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
        masters = c.usual(.masters, true)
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
        if page && masters && !anyGroups { out.append("Masters need the groups they're for.") }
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
