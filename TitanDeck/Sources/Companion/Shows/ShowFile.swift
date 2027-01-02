// Companion/Shows/ShowFile.swift
import Foundation

/// A show as a file to hand over (.slapp.json): the show, and any lights in it
/// that were added on this device. Reads the old lighting companion's files
/// too, where the patch was one entry for every light. Pure, so it's tested.
struct ShowFile: Codable {
    enum Problem: LocalizedError, Equatable {
        case notAShow, newer

        var errorDescription: String? {
            switch self {
            case .notAShow: "It isn't a show file."
            case .newer: "It's from a newer version of TitanDeck. Update this one."
            }
        }
    }

    /// 1 was the old lighting companion's.
    static let version = 2

    var bundleVersion = Self.version
    var show: ShowRecipe
    /// The lights added by hand that the show uses.
    var fixtures: [Fixture]

    init(_ show: ShowRecipe, library: FixtureLibrary) {
        self.show = show
        let used = Set(show.rows.compactMap(\.fixtureID))
        fixtures = library.fixtures.filter { $0.origin != nil && used.contains($0.id) }
    }

    /// "summer-tour.slapp.json"
    static func name(_ show: ShowRecipe, ending: String) -> String {
        let words = FixtureCatalogue.ascii(show.name).lowercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        return (words.isEmpty ? "show" : words.joined(separator: "-")) + ending
    }

    func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    /// Something to look at before it's added.
    struct Opened {
        var show: ShowRecipe
        /// Lights the library hasn't got.
        var fixtures: [Fixture]
        var notes: [String]
    }

    static func open(_ data: Data, library: FixtureLibrary) throws -> Opened {
        struct Header: Decodable {
            struct Anything: Decodable {}
            var bundleVersion: Int
            var show: Anything
        }
        guard let header = try? JSONDecoder().decode(Header.self, from: data) else { throw Problem.notAShow }
        if header.bundleVersion > version { throw Problem.newer }
        do {
            if header.bundleVersion < version { return try OldShowFile.open(data, library: library) }
            let file = try JSONDecoder().decode(ShowFile.self, from: data)
            return Opened(show: file.show.copy(named: file.show.name).inRange(),
                          fixtures: file.fixtures.filter { library.fixture(id: $0.id) == nil }, notes: [])
        } catch {
            throw Problem.notAShow
        }
    }
}

/// The old lighting companion's bundle, as much of it as a show has here.
private struct OldShowFile: Decodable {
    struct Show: Decodable {
        struct Profile: Decodable { var universes: [Universe]? }
        struct Universe: Decodable {
            var universe: Int
            var transport: String?
            var note: String?
        }
        struct Plot: Decodable {}
        var name: String
        var notes: String?
        var universeProfile: Profile?
        var patch: [Light]
        var plot: Plot?
    }

    struct Light: Decodable {
        var fixtureId: String
        var mode: String
        var label: String
        var universe: Int
        var startAddress: Int
        var footprint: Int
        var positionNote: String?

        /// "Key 3" without its number.
        var prefix: String {
            let words = label.split(separator: " ")
            guard words.count > 1, Int(words[words.count - 1]) != nil else { return label }
            return words.dropLast().joined(separator: " ")
        }
    }

    /// Any that can't be read are skipped.
    struct Loose: Decodable {
        var fixture: Fixture?
        init(from decoder: Decoder) { fixture = try? Fixture(from: decoder) }
    }

    var show: Show
    var fixtures: [Loose]?

    static func open(_ data: Data, library: FixtureLibrary) throws -> ShowFile.Opened {
        let file = try JSONDecoder().decode(Self.self, from: data)
        let sent = (file.fixtures ?? []).compactMap(\.fixture)
        var recipe = ShowRecipe(name: file.show.name)
        recipe.notes = file.show.notes ?? ""
        recipe.universes = (file.show.universeProfile?.universes ?? []).map {
            RigUniverse(number: $0.universe, name: $0.note ?? "", link: $0.transport == "wireless" ? .wireless : .copper)
        }

        // A run of the same light, one after another, is one row.
        let patch = file.show.patch.sorted { ($0.universe, $0.startAddress) < ($1.universe, $1.startAddress) }
        var runs: [[Light]] = []
        for light in patch {
            if let last = runs.last?.last, last.fixtureId == light.fixtureId, last.mode == light.mode, last.prefix == light.prefix,
               last.footprint == light.footprint, last.universe == light.universe, last.startAddress + last.footprint == light.startAddress {
                runs[runs.count - 1].append(light)
            } else {
                runs.append([light])
            }
        }
        var missing: [Fixture] = []
        for run in runs {
            let light = run[0]
            let fixture = library.fixture(id: light.fixtureId) ?? sent.first { $0.id == light.fixtureId }
            if let fixture, library.fixture(id: fixture.id) == nil, !missing.contains(where: { $0.id == fixture.id }) {
                var own = fixture
                own.origin = "companion"
                missing.append(own)
            }
            var row = RigRow(maker: fixture?.manufacturer ?? "", model: fixture?.model ?? light.fixtureId,
                             mode: light.mode, channels: light.footprint, label: light.prefix)
            row.fixtureID = fixture?.id
            row.count = run.count
            row.firstID = recipe.nextID
            row.universe = light.universe
            row.address = light.startAddress
            recipe.add(row)
        }

        var notes = ["It's from the old lighting companion. Every light keeps its address, and they have new fixture IDs."]
        if file.show.patch.contains(where: { !($0.positionNote ?? "").isEmpty }) { notes.append("Notes on single lights aren't kept.") }
        if file.show.plot != nil { notes.append("Its plot isn't brought in: TitanDeck has nowhere to show one yet.") }
        return ShowFile.Opened(show: recipe.inRange(), fixtures: missing, notes: notes)
    }
}

extension ShowRecipe {
    /// Numbers from a file brought inside what the app can work with.
    func inRange() -> ShowRecipe {
        func clamp(_ value: Int, _ range: ClosedRange<Int>) -> Int { min(max(value, range.lowerBound), range.upperBound) }
        var new = self
        new.rows = rows.map { row in
            var row = row
            row.count = clamp(row.count, 1 ... 999)
            row.firstID = clamp(row.firstID, 1 ... 99999)
            row.channels = clamp(row.channels, 1 ... 512)
            row.universe = clamp(row.universe, 1 ... RigPlan.universeCount)
            row.address = row.address.map { clamp($0, 1 ... 512) }
            return row
        }
        var seen = Set<Int>()
        new.universes = universes.filter { (1 ... RigPlan.universeCount).contains($0.number) && seen.insert($0.number).inserted }
        // Clamps them, and gives each its universes.
        new.setBands(bands)
        return new
    }

    /// Adds rows from another show. IDs that are taken here are changed, and so
    /// are addresses that would land on another light. Says how many rows
    /// were changed.
    @discardableResult
    mutating func bring(_ rows: [RigRow], from other: ShowRecipe) -> Int {
        var changed = 0
        for row in rows {
            var row = row
            row.id = UUID()
            var isChanged = false
            if self.rows.contains(where: { $0.firstID <= row.lastID && row.firstID <= $0.lastID }) {
                row.firstID = nextID
                isChanged = true
            }
            if universe(row.universe) == nil, band(of: row.universe) == nil, let theirs = other.universe(row.universe) {
                universes.append(theirs)
                universes.sort { $0.number < $1.number }
            }
            let before = RigPlan(self).problems.count
            add(row)
            if row.address != nil, RigPlan(self).problems.count > before {
                self.rows[self.rows.count - 1].address = nil
                isChanged = true
            }
            if isChanged { changed += 1 }
        }
        return changed
    }

    /// The show's lights as loads, each row a line. Ones with no figure are 0 W.
    func loads(_ library: FixtureLibrary) -> [PowerBudget.Item] {
        rows.map { row in
            let fixture = row.fixtureID.flatMap(library.fixture(id:))
            let watts = fixture?.modes.first { $0.name == row.mode }?.powerW ?? fixture?.powerW ?? 0
            return PowerBudget.Item(id: row.id, name: row.title, watts: watts, quantity: row.count)
        }
    }
}
