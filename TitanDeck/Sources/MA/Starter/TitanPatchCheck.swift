// MA/Starter/TitanPatchCheck.swift
import Foundation

/// The Starter's plan held against what Avolites Titan says is patched, so
/// the operator can see when the desk matches the build sheet. It compares
/// two lists and nothing more: nothing here talks to Titan or to the Host.
/// Titan's user number is the plan's fixture ID, and Titan's DMX line is the
/// plan's universe. User number first, then place. Names are never compared,
/// as Titan's library spells lights its own way. Pure, so it's tested.
struct TitanPatchCheck: Equatable {
    /// One light as the plan puts it on Titan.
    struct Planned: Equatable {
        /// The plan's fixture ID: Titan's user number.
        var user: Int
        /// What its row is called: "Spots".
        var title: String
        var maker: String
        var model: String
        var mode: String
        /// Titan's DMX line: the plan's universe.
        var line: Int
        var address: Int
        var channels: Int
        var row: UUID
    }

    /// One fixture as the desk has it, from whoever read the desk. The
    /// Starter doesn't know who that was.
    struct Patched: Equatable {
        var user: Int
        /// Titan's DMX line, from 1.
        var line: Int
        /// 1 to 512.
        var address: Int
        /// Nil when the desk's list doesn't say.
        var channels: Int? = nil
        var model: String? = nil
        var mode: String? = nil
    }

    /// In the order they're shown: what needs doing first.
    enum Kind: String, CaseIterable {
        /// In the plan, not in Titan's list.
        case missing
        /// The plan's user number, on another DMX line.
        case line
        /// The plan's user number and line, at another address.
        case address
        /// The plan's user number and place, another channel count.
        case channels
        /// At the planned line and address, under another user number.
        case number
        /// In Titan's list, not in the plan.
        case extra
        /// The plan's user number, line and address (and channel count, where Titan's is known).
        case matched

        var title: String {
            switch self {
            case .missing: "Not in Titan's list"
            case .line: "On another DMX line"
            case .address: "At another address"
            case .channels: "Another channel count"
            case .number: "Another user number"
            case .extra: "On Titan, not in the plan"
            case .matched: "Where the plan puts them"
            }
        }

        /// What to do about it on Titan, or what it means. Titan's words are from its manual.
        var hint: String? {
            switch self {
            case .missing: "Not patched yet, patched somewhere else under another user number (it would be listed under On Titan, not in the plan), or perhaps parked: Titan takes a parked fixture off the DMX output, and it may not be in the list. Patch View on Titan can show parked fixtures."
            case .line, .address: "To move one on Titan: Patch, Repatch Fixtures, the fixture's Select button, then Address or DMX Line, type it, and Enter."
            case .channels: "Another channel count usually means another mode was patched."
            case .number: "To renumber on Titan: press Set Legend, select the fixtures, then User Number, and type the first number. The rest count up from it."
            case .extra: "These aren't counted against the match."
            case .matched: nil
            }
        }
    }

    struct Item: Equatable {
        var kind: Kind
        var planned: Planned?
        var patched: Patched?
        /// A missing light: the user number of a Titan fixture on channels the plan gives it.
        var inTheWay: Int? = nil
    }

    /// One line of the list: a run of lights that are out the same way.
    struct Line: Equatable, Identifiable {
        var kind: Kind
        /// How many lights it speaks for.
        var count: Int
        var text: String
        var id: String { "\(kind.rawValue) \(text)" }
    }

    /// Titan's place minus the plan's.
    struct Shift: Equatable {
        var lines: Int
        var addresses: Int
    }

    /// Every planned light in fixture ID order, then Titan's extras in user number order.
    private(set) var items: [Item] = []
    /// Two of Titan's own fixtures that look to be on the same channels.
    private(set) var clashes: [String] = []

    // MARK: Working it out

    init(planned: [Planned], patched: [Patched]) {
        items = Self.pair(planned, patched)
        clashes = Self.sharedChannels(patched)
    }

    init(_ recipe: ShowRecipe, plan: RigPlan, patched: [Patched]) {
        self.init(planned: Self.planned(recipe, plan: plan), patched: patched)
    }

    /// An address as the build sheet writes it, and Titan does: 2.45.
    static func place(_ line: Int, _ address: Int) -> String { TitanSheet.address(line, address) }

    /// Every light the plan placed, as Titan should have it.
    static func planned(_ recipe: ShowRecipe, plan: RigPlan) -> [Planned] {
        plan.rows.flatMap { placed -> [Planned] in
            guard let row = recipe.rows.first(where: { $0.id == placed.id }) else { return [] }
            return placed.units.map {
                Planned(user: $0.id, title: row.title, maker: row.maker, model: row.model, mode: row.mode,
                        line: $0.universe, address: $0.address, channels: row.channels, row: row.id)
            }
        }
    }

    private struct Place: Hashable {
        var line: Int
        var address: Int
    }

    /// User number first: the same number in the same place, then the plan's
    /// number somewhere else, then the plan's place under another number.
    private static func pair(_ planned: [Planned], _ patched: [Patched]) -> [Item] {
        // A number used twice counts once: the first, as the Host reads a report.
        var desk: [Int: Patched] = [:]
        for fixture in patched where desk[fixture.user] == nil { desk[fixture.user] = fixture }
        // Of two planned lights with one number, the one Titan's fixture of that number is at.
        func there(_ light: Planned) -> Bool { desk[light.user].map { $0.line == light.line && $0.address == light.address } ?? false }
        var seen = Set<Int>()
        let wanted = planned.enumerated().sorted { ($0.element.user, there($0.element) ? 0 : 1, $0.offset) < ($1.element.user, there($1.element) ? 0 : 1, $1.offset) }
            .map(\.element).filter { seen.insert($0.user).inserted }
        var found: [Int: Item] = [:]

        // The same number in the same place is never in doubt.
        for light in wanted {
            guard let fixture = desk[light.user], fixture.line == light.line, fixture.address == light.address else { continue }
            let sameSize = fixture.channels == nil || fixture.channels == light.channels
            found[light.user] = Item(kind: sameSize ? .matched : .channels, planned: light, patched: fixture)
            desk[light.user] = nil
        }

        // The plan's number, somewhere else.
        for light in wanted where found[light.user] == nil {
            guard let fixture = desk[light.user] else { continue }
            found[light.user] = Item(kind: fixture.line == light.line ? .address : .line, planned: light, patched: fixture)
            desk[light.user] = nil
        }

        // The plan's place, under another number: only a fixture that could be the same light.
        var places: [Place: Patched] = [:]
        for fixture in desk.values.sorted(by: { $0.user < $1.user }) {
            let place = Place(line: fixture.line, address: fixture.address)
            if places[place] == nil { places[place] = fixture }
        }
        for light in wanted where found[light.user] == nil {
            let place = Place(line: light.line, address: light.address)
            guard let fixture = places[place], fixture.channels == nil || fixture.channels == light.channels else { continue }
            found[light.user] = Item(kind: .number, planned: light, patched: fixture)
            places[place] = nil
            desk[fixture.user] = nil
        }

        var items = wanted.map { found[$0.user] ?? Item(kind: .missing, planned: $0, patched: nil) }
        items += desk.values.sorted { $0.user < $1.user }.map { Item(kind: .extra, planned: nil, patched: $0) }
        for index in items.indices where items[index].patched == nil {
            guard let light = items[index].planned else { continue }
            items[index].inTheWay = patched.first { other in
                other.line == light.line && other.address <= light.address + light.channels - 1
                    && light.address <= other.address + (other.channels ?? 1) - 1
            }?.user
        }
        return items
    }

    /// Titan's own fixtures that sit on each other, where the list says how many channels they take.
    private static func sharedChannels(_ patched: [Patched]) -> [String] {
        let sorted = patched.sorted { ($0.line, $0.address, $0.user) < ($1.line, $1.address, $1.user) }
        var out: [String] = []
        // The fixture before this one that reaches furthest along the line. A size the list doesn't give counts as 1.
        var reach: (fixture: Patched, end: Int)?
        for second in sorted {
            let end = second.address + max(second.channels ?? 1, 1) - 1
            defer { if reach == nil || reach?.fixture.line != second.line || end > (reach?.end ?? 0) { reach = (second, end) } }
            guard let (first, last) = reach, first.line == second.line, first.user != second.user, second.address <= last else { continue }
            // Two at one address share it whatever their sizes: only one further along can be down to a channel count.
            let sized = second.address > first.address
            out.append("Titan's \(first.user) and \(second.user) look to share channels at \(place(second.line, second.address)). Titan parks a fixture when another is patched over it, so one of them may be parked\(sized ? ", the list may be out of date, or a channel count TitanDeck Host has for them may be wrong" : ", or the list may be out of date"). Look in Patch View.")
        }
        return out
    }

    // MARK: What it found

    func count(_ kind: Kind) -> Int { items.filter { $0.kind == kind }.count }

    var plannedCount: Int { items.filter { $0.planned != nil }.count }

    /// Every planned light is on Titan under its number, where the plan puts
    /// it. Titan's extras don't count against it: Titan won't patch one
    /// fixture over another, so they can't be in a matched light's way.
    var isMatch: Bool { plannedCount > 0 && count(.matched) == plannedCount }

    /// Every light that's somewhere else is out by the same amount.
    var shift: Shift? {
        let moved = items.filter { $0.kind == .address || $0.kind == .line }
        func by(_ item: Item) -> Shift? {
            guard let planned = item.planned, let patched = item.patched else { return nil }
            return Shift(lines: patched.line - planned.line, addresses: patched.address - planned.address)
        }
        guard moved.count >= 2, let first = by(moved[0]), moved.allSatisfy({ by($0) == first }) else { return nil }
        return first
    }

    /// Nothing is where the plan puts it and everything reads one line or
    /// one address low: what a list that counts from 0 looks like, rather
    /// than a wrong patch.
    var looksCountedFromZero: Bool {
        guard let shift, count(.matched) + count(.channels) + count(.number) == 0 else { return false }
        return (-1 ... 0).contains(shift.lines) && (-1 ... 0).contains(shift.addresses)
    }

    /// The whole check in a line.
    var verdict: String {
        let planned = plannedCount
        guard planned > 0 else { return "There are no fixtures in the plan to check." }
        guard items.contains(where: { $0.patched != nil }) else {
            return planned == 1 ? "The plan's 1 light is not in Titan's list yet." : "None of the plan's \(planned) lights are in Titan's list yet."
        }
        let extra = count(.extra)
        let extras = extra == 0 ? "" : " Titan also has \(extra) that \(extra == 1 ? "is" : "are") not in the plan."
        let matched = count(.matched), renumbered = count(.number)
        if matched == planned {
            let all = planned == 1 ? "the 1 light is at its planned address under its user number" : "all \(planned) lights are at their planned addresses under their user numbers"
            return "Titan's patch matches the plan: \(all)." + extras
        }
        if matched + renumbered == planned {
            let who = planned == 1 ? "it is" : renumbered == planned ? "all \(planned) are" : "\(renumbered) \(renumbered == 1 ? "is" : "are")"
            return "Every light is at its planned address, but \(who) under another user number than the plan's." + extras
        }
        let kinds: [(Kind, String)] = [(.missing, "missing"), (.line, "on another DMX line"), (.address, "at another address"),
                                       (.channels, "with another channel count"), (.number, "under another user number")]
        let said = kinds.compactMap { count($0.0) > 0 ? "\(count($0.0)) \($0.1)" : nil }
        return (planned == 1 ? "The plan's 1 light doesn't match" : "\(matched) of \(planned) lights match the plan") + ": \(said.joined(separator: ", "))." + extras
    }

    /// "Every light that is out is out by the same amount: 1 DMX line higher on Titan than in the plan."
    var shiftNote: String? {
        guard let shift else { return nil }
        func amount(_ by: Int, _ one: String, _ many: String) -> String? {
            by == 0 ? nil : "\(abs(by)) \(abs(by) == 1 ? one : many) \(by > 0 ? "higher" : "lower")"
        }
        let parts = [amount(shift.lines, "DMX line", "DMX lines"), amount(shift.addresses, "address", "addresses")].compactMap { $0 }
        return "Every light that is at another address or on another DMX line is out by the same amount: \(parts.joined(separator: " and ")) on Titan than in the plan."
            + (looksCountedFromZero ? " If this list came over CITP, don't repatch yet: TitanDeck Host has to guess whether Titan counts lines and addresses from 0 or from 1 there, and may have guessed wrong. Save a report on Titan and check again." : "")
    }

    /// One kind's lights, a run to a line: next number, same row, out the same way.
    func lines(_ kind: Kind) -> [Line] { Self.lines(kind, in: items) }

    private static func lines(_ kind: Kind, in items: [Item]) -> [Line] {
        var runs: [[Item]] = []
        for item in items where item.kind == kind {
            if let last = runs.last?.last, follows(last, item) {
                runs[runs.count - 1].append(item)
            } else {
                runs.append([item])
            }
        }
        return runs.map { Line(kind: kind, count: $0.count, text: words($0)) }
    }

    private static func follows(_ a: Item, _ b: Item) -> Bool {
        if let p = a.planned, let q = b.planned {
            guard q.user == p.user + 1, q.row == p.row else { return false }
            guard let s = a.patched, let t = b.patched else { return a.patched == nil && b.patched == nil }
            return t.line - q.line == s.line - p.line && t.address - q.address == s.address - p.address
                && t.user - q.user == s.user - p.user && t.channels == s.channels && (a.kind != .channels || t.mode == s.mode)
        }
        guard a.planned == nil, b.planned == nil, let s = a.patched, let t = b.patched else { return false }
        return t.user == s.user + 1 && t.model == s.model && t.mode == s.mode
    }

    private static func words(_ run: [Item]) -> String {
        guard let first = run.first, let last = run.last else { return "" }
        let many = run.count > 1
        guard let a = first.planned, let z = last.planned else {
            // Titan's own, not in the plan.
            guard let s = first.patched, let t = last.patched else { return "" }
            let what = s.model ?? ""
            let spot = many ? "First at \(place(s.line, s.address)), last at \(place(t.line, t.address))" : "At \(place(s.line, s.address))"
            return "Titan's \(many ? "\(s.user)-\(t.user)" : "\(s.user)")\(what.isEmpty ? "" : " (\(what))"): not in the plan. \(spot)."
        }

        let label = "\(a.title) \(many ? "\(a.user)-\(z.user)" : "\(a.user)")"
        let planned = place(a.line, a.address)
        let plannedSpan = planned + (many ? " to \(place(z.line, z.address))" : "")
        let s = first.patched
        let onTitan = s.map { place($0.line, $0.address) } ?? ""
        switch first.kind {
        case .matched:
            return "\(label): \(plannedSpan)."
        case .channels:
            let size = s?.channels ?? 0
            let mode = (s?.mode).map { " Titan calls its mode \($0)." } ?? ""
            return "\(label): Titan has \(size) channel\(size == 1 ? "" : "s")\(many ? " each" : ""), the plan has \(a.channels). Check the mode.\(mode)"
        case .number:
            let numbers = many ? "numbers are \(s?.user ?? 0)-\(last.patched?.user ?? 0)" : "number is \(s?.user ?? 0)"
            return "\(label): at the planned address\(many ? "es" : ""), but Titan's user \(numbers)."
        case .address:
            guard many else { return "\(label): at \(onTitan) on Titan, planned \(planned)." }
            let by = (s?.address ?? a.address) - a.address
            return "\(label): all \(abs(by)) address\(abs(by) == 1 ? "" : "es") \(by > 0 ? "higher" : "lower") on Titan than planned (\(a.user) is at \(onTitan), planned \(planned))."
        case .line:
            return many ? "\(label): on another DMX line (\(a.user) is at \(onTitan) on Titan, planned \(planned))."
                        : "\(label): at \(onTitan) on Titan, planned \(planned)."
        case .missing:
            let blocker = run.compactMap(\.inTheWay).first.map { " Titan's \($0) is on \(many ? "those channels" : "its channels")." } ?? ""
            return "\(label): not in Titan's list. Planned at \(plannedSpan).\(blocker)"
        case .extra:
            return ""
        }
    }

}

// MARK: - Titan's patch, as handed to the Starter

/// Titan's patch as whoever read the desk has it. AppState fills it in from
/// TitanDeck Host; the Starter never asks the Host itself.
struct TitanPatchReading: Equatable {
    var fixtures: [TitanPatchCheck.Patched]
    /// Where it came from, in the reader's words: a report's file name, or
    /// "Titan over CITP (address)".
    var source: String?
    /// When Titan wrote the report, or when its patch last changed over CITP.
    /// A report picked by hand in the Host's window is dated when it was
    /// picked. The PC's clock.
    var written: Date?
    /// Anything the reader says is wrong, in its own words.
    var problem: String?

    /// What the operator does on Titan for a newer list when there's no CITP.
    static let reportSteps = "For a new report: on Titan press Disk, then Reports, choose Fixtures and CSV, and save it on the PC's own drive."
}

/// What came back when the Starter asked for Titan's patch.
enum TitanPatchAnswer: Equatable {
    /// No TitanDeck Host is paired with this device.
    case noHost
    /// The Host didn't answer or said no: why, in words for the screen.
    case failed(String)
    case patch(TitanPatchReading)
}

/// Asks for Titan's patch. AppState hands one down; it only reads.
typealias TitanPatchReader = () async -> TitanPatchAnswer
