// MA/Starter/RigPlan.swift
import Foundation

/// A recipe worked out: every light with its fixture ID, address and place on
/// stage, how full each universe is, and anything that needs a look. No light
/// is ever split across two universes. Pure, so it's tested.
struct RigPlan: Equatable {
    struct Unit: Equatable, Identifiable {
        var id: Int
        var name: String
        var universe: Int
        var address: Int
        var x: Double
        var y: Double
        var z: Double

        /// "1.001", as grandMA3 writes it.
        var dmx: String { RigPlan.dmx(universe, address) }
    }

    struct Row: Equatable, Identifiable {
        var id: UUID
        var units: [Unit]

        /// "1.001 - 1.468", and "2 universes" when it runs on.
        var span: String {
            guard let first = units.first, let last = units.last else { return "Not addressed" }
            return first == last ? first.dmx : "\(first.dmx) - \(last.dmx)"
        }
    }

    struct UniverseUse: Equatable, Identifiable {
        var number: Int
        /// The recipe's settings, or what it'll be given if it isn't in there yet.
        var settings: RigUniverse
        var isNew: Bool
        /// The band it's in, if the show has bands.
        var band: RigBand?
        /// Channels used, and lights on it.
        var channels: Int
        var fixtures: Int
        var id: Int { number }
        var fraction: Double { Double(channels) / 512 }
    }

    struct Issue: Equatable, Identifiable {
        enum Kind: Equatable { case problem, advice }
        var kind: Kind
        var text: String
        var row: UUID?
        var universe: Int?
        var id: String { text }
    }

    var rows: [Row] = []
    var universes: [UniverseUse] = []
    var issues: [Issue] = []

    var problems: [Issue] { issues.filter { $0.kind == .problem } }
    var advice: [Issue] { issues.filter { $0.kind == .advice } }
    /// No lights yet, only universes to set up on the console.
    var isOnlyUniverses = false
    var isReady: Bool { problems.isEmpty && (rows.contains { !$0.units.isEmpty } || isOnlyUniverses) }

    static let universeCount = 1024

    static func dmx(_ universe: Int, _ address: Int) -> String {
        "\(universe).\(String(repeating: "0", count: max(0, 3 - String(address).count)))\(address)"
    }

    // MARK: Working it out

    init(_ recipe: ShowRecipe) {
        var taken: [Int: [Bool]] = [:]
        var made: [Int: RigUniverse] = [:]

        func settings(_ number: Int) -> RigUniverse? { recipe.universe(number) ?? made[number] }

        func isFree(_ universe: Int, _ address: Int, _ channels: Int) -> Bool {
            guard address >= 1, address + channels - 1 <= 512 else { return false }
            guard let slots = taken[universe] else { return true }
            return !slots[(address - 1) ..< (address - 1 + channels)].contains(true)
        }

        func take(_ universe: Int, _ address: Int, _ channels: Int) {
            var slots = taken[universe] ?? Array(repeating: false, count: 512)
            for slot in (address - 1) ..< min(512, address - 1 + channels) { slots[slot] = true }
            taken[universe] = slots
        }

        /// The universe a row runs on to when one's full. In a band: the next
        /// one in it, and never past its end. Otherwise the next one along
        /// that reaches the lights the same way and is in no band, or a new one.
        func next(after number: Int) -> Int? {
            if let band = recipe.band(of: number) {
                guard number < band.range.upperBound else { return nil }
                if settings(number + 1) == nil { made[number + 1] = band.universe(number + 1) }
                return number + 1
            }
            let link = settings(number)?.link ?? .copper
            var candidate = number + 1
            while candidate <= Self.universeCount {
                if recipe.band(of: candidate) != nil {
                    candidate += 1
                    continue
                }
                guard let there = settings(candidate) else {
                    made[candidate] = RigUniverse(number: candidate, like: settings(number))
                    return candidate
                }
                if there.link == link { return candidate }
                candidate += 1
            }
            return nil
        }

        var placed: [UUID: [Unit]] = [:]
        var found: [Issue] = []
        func problem(_ text: String, row: UUID? = nil, universe: Int? = nil) {
            found.append(Issue(kind: .problem, text: text, row: row, universe: universe))
        }

        // Rows with an address of their own go first, so the ones that fill in
        // round them never get in their way.
        for row in recipe.rows.filter({ $0.address != nil }) + recipe.rows.filter({ $0.address == nil }) {
            guard Self.isSound(row) else {
                problem(Self.whyUnsound(row), row: row.id)
                continue
            }
            if settings(row.universe) == nil {
                made[row.universe] = recipe.band(of: row.universe)?.universe(row.universe) ?? RigUniverse(number: row.universe)
            }
            var universe = row.universe
            var cursor = row.address ?? 1
            var units: [Unit] = []
            for index in 0 ..< row.count {
                var spot: (universe: Int, address: Int)?
                while spot == nil {
                    if row.address != nil {
                        // Told where to go: one after another, clashes and all.
                        if cursor + row.channels - 1 <= 512 { spot = (universe, cursor) }
                    } else {
                        var address = cursor
                        while address + row.channels - 1 <= 512, !isFree(universe, address, row.channels) { address += 1 }
                        if address + row.channels - 1 <= 512 { spot = (universe, address) }
                    }
                    if spot == nil {
                        if index == 0, row.address != nil {
                            problem("\(row.title) can't start at \(Self.dmx(universe, cursor)): \(row.channels) channels run past the end of the universe.", row: row.id)
                            break
                        }
                        guard let after = next(after: universe) else {
                            if let band = recipe.band(of: universe) {
                                problem("\(row.title) don't all fit in \(band.title) (universe\(band.count > 1 ? "s" : "") \(band.span)): \(row.count - index) of \(row.count) are left over.", row: row.id, universe: universe)
                            } else {
                                problem("\(row.title) runs out of universes.", row: row.id)
                            }
                            break
                        }
                        universe = after
                        cursor = 1
                    }
                }
                guard let spot else { break }
                if !isFree(spot.universe, spot.address, row.channels) {
                    problem("\(row.title) \(index + 1) lands on another light at \(Self.dmx(spot.universe, spot.address)).", row: row.id, universe: spot.universe)
                }
                take(spot.universe, spot.address, row.channels)
                cursor = spot.address + row.channels
                units.append(Self.unit(row, index, universe: spot.universe, address: spot.address))
            }
            placed[row.id] = units
        }

        rows = recipe.rows.map { Row(id: $0.id, units: placed[$0.id] ?? []) }
        found += Self.idClashes(recipe)

        // How each universe is used.
        var lights: [Int: Int] = [:]
        for unit in rows.flatMap(\.units) { lights[unit.universe, default: 0] += 1 }
        // A band's universes are all there, used or not.
        let inBands = recipe.bands.flatMap { Array($0.range) }.filter { $0 <= Self.universeCount }
        let numbers = Set(recipe.universes.map(\.number)).union(taken.keys).union(inBands)
        universes = numbers.sorted().map { number in
            let band = recipe.band(of: number)
            return UniverseUse(number: number, settings: settings(number) ?? band?.universe(number) ?? RigUniverse(number: number),
                               isNew: recipe.universe(number) == nil, band: band,
                               channels: taken[number]?.filter { $0 }.count ?? 0, fixtures: lights[number] ?? 0)
        }
        // Only a band's universes are set up with nothing on them.
        isOnlyUniverses = recipe.rows.isEmpty && recipe.parts.output && universes.contains { $0.band != nil && !$0.settings.isLeftAlone }
        found += Self.bandClashes(recipe)
        var said = Set<String>()
        issues = (found + Self.outputClashes(universes) + Self.advise(recipe, rows: rows, universes: universes))
            .filter { said.insert($0.text).inserted }
    }

    private static func unit(_ row: RigRow, _ index: Int, universe: Int, address: Int) -> Unit {
        // Number 1 on the left as you look at the stage. On grandMA3 that's
        // minus X, and plus Y is upstage.
        let step = row.count > 1 ? row.width / Double(row.count - 1) : 0
        let x = row.count > 1 ? -row.width / 2 + step * Double(index) : 0
        return Unit(id: row.firstID + index, name: "\(row.title) \(index + 1)", universe: universe, address: address,
                    x: (x * 1000).rounded() / 1000, y: row.upstage, z: row.height)
    }

    // MARK: Checks

    private static func isSound(_ row: RigRow) -> Bool {
        row.count >= 1 && row.count <= 999 && (1 ... 512).contains(row.channels)
            && (1 ... universeCount).contains(row.universe) && row.firstID >= 1 && row.firstID <= 99999
            && (1 ... 512).contains(row.address ?? 1) && !row.model.isEmpty
    }

    private static func whyUnsound(_ row: RigRow) -> String {
        if row.model.isEmpty { return "A row has no fixture chosen." }
        if !(1 ... 999).contains(row.count) { return "\(row.title): how many has to be 1 to 999." }
        if !(1 ... 512).contains(row.channels) { return "\(row.title): the mode has to have 1 to 512 channels." }
        if !(1 ... universeCount).contains(row.universe) { return "\(row.title): universes go from 1 to \(universeCount)." }
        if !(1 ... 99999).contains(row.firstID) { return "\(row.title): fixture IDs go from 1 to 99999." }
        return "\(row.title): addresses go from 1 to 512."
    }

    private static func idClashes(_ recipe: ShowRecipe) -> [Issue] {
        var out: [Issue] = []
        let rows = recipe.rows
        for (i, row) in rows.enumerated() {
            for other in rows[(i + 1)...] where row.firstID <= other.lastID && other.firstID <= row.lastID {
                let first = max(row.firstID, other.firstID), last = min(row.lastID, other.lastID)
                out.append(Issue(kind: .problem, text: "\(row.title) and \(other.title) both use fixture ID \(first == last ? "\(first)" : "\(first)-\(last)").", row: other.id))
            }
        }
        return out
    }

    private static func bandClashes(_ recipe: ShowRecipe) -> [Issue] {
        var out: [Issue] = []
        for (i, band) in recipe.bands.enumerated() {
            if band.first < 1 || band.last > universeCount || band.last < band.first {
                out.append(Issue(kind: .problem, text: "\(band.title): universes go from 1 to \(universeCount), first to last."))
            }
            for other in recipe.bands[(i + 1)...] where band.first <= other.last && other.first <= band.last {
                let first = max(band.first, other.first), last = min(band.last, other.last)
                out.append(Issue(kind: .problem, text: "\(band.title) and \(other.title) share universe\(first == last ? " \(first)" : "s \(first)-\(last)")."))
            }
            // The console tells them apart by name.
            if recipe.bands[(i + 1)...].contains(where: { $0.title.lowercased() == band.title.lowercased() }) {
                out.append(Issue(kind: .problem, text: "Two bands are called \(band.title). Give each its own name, as the console tells them apart by it."))
            }
        }
        return out
    }

    private static func outputClashes(_ universes: [UniverseUse]) -> [Issue] {
        var out: [Issue] = []
        var seen: [String: Int] = [:]
        for use in universes where use.settings.output.isNetwork {
            let settings = use.settings
            if !RigUniverse.range(of: settings.output).contains(settings.goesOutAs) {
                out.append(Issue(kind: .problem, text: "Universe \(use.number): there is no \(settings.output.title) \(settings.goesOutAs).", universe: use.number))
            }
            let key = "\(settings.output.rawValue) \(settings.goesOutAs)"
            if let other = seen[key] {
                out.append(Issue(kind: .problem, text: "Universes \(other) and \(use.number) both go out as \(settings.output.title) \(settings.goesOutAs).", universe: use.number))
            } else {
                seen[key] = use.number
            }
        }
        return out
    }

    /// Things that would work but are worth knowing before the truck's loaded.
    private static func advise(_ recipe: ShowRecipe, rows: [Row], universes: [UniverseUse]) -> [Issue] {
        var out: [Issue] = []
        func say(_ text: String, row: UUID? = nil, universe: Int? = nil) {
            out.append(Issue(kind: .advice, text: text, row: row, universe: universe))
        }

        for use in universes where use.settings.link == .copper && use.fixtures > 32 {
            say("Universe \(use.number) has \(use.fixtures) wired lights. One DMX line takes 32 at most, so split it or use a splitter.", universe: use.number)
        }

        let wireless = universes.filter { $0.settings.link == .wireless && $0.fixtures > 0 }
        for use in wireless {
            if use.settings.isLeftAlone {
                say("Universe \(use.number) is wireless, but nothing's set to feed its transmitter.", universe: use.number)
            }
            if use.fraction > 0.9 {
                say("Universe \(use.number) is wireless and nearly full. Leave room, as one transmitter carries one universe and there's no quick way to add more on the day.", universe: use.number)
            }
        }
        if wireless.count > 4 {
            say("\(wireless.count) wireless universes in use fill a lot of the 2.4 GHz band. Keep the show's Wi-Fi on 5 GHz.")
        }
        for (row, plan) in zip(recipe.rows, rows) where row.channels > 100 && row.count > 1 {
            if let unit = plan.units.first, universes.first(where: { $0.number == unit.universe })?.settings.link == .wireless {
                say("\(row.title) take \(row.channels) channels each over wireless. A smaller mode saves whole transmitters.", row: row.id)
            }
        }
        // Lights that spill on to more than one wireless universe need more
        // than one transmitter, and each receiver linked to the right one.
        for (row, plan) in zip(recipe.rows, rows) {
            let used = Set(plan.units.map(\.universe))
            if used.count > 1, used.contains(where: { n in wireless.contains { $0.number == n } }) {
                say("\(row.title) run over \(used.count) wireless universes (\(used.sorted().map(String.init).joined(separator: ", "))), so they need \(used.count) transmitters.", row: row.id)
            }
        }
        if recipe.rows.contains(where: { $0.firstID <= 8 }) && recipe.parts.patch {
            say("Shows made from grandMA3's own start show already use fixture IDs 1 to 8. The console checks before it starts, but 101 and up is safer.")
        }
        // The console's own sockets come in a fixed number, and it uses the
        // free ones in order.
        let sockets = universes.filter { $0.settings.onSocket }
        if sockets.count > 8 {
            say("\(sockets.count) universes are set to come out of the console's own DMX sockets. No console has that many, so the last ones will be left for you to plug into a node.")
        }
        if recipe.sendsDMX && recipe.parts.output && universes.contains(where: { $0.settings.output.isNetwork }) {
            say("Sending DMX is on, so the console starts sending to the network it's on as soon as the show's built.")
        }
        for text in recipe.parts.needs { say(text) }
        return out
    }
}
