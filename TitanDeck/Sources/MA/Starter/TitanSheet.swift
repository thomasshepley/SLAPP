// MA/Starter/TitanSheet.swift
import Foundation

/// A recipe as a sheet to build by hand on an Avolites Titan desk. The app
/// can't write a Titan show file and never patches a Titan, so this says, in
/// Titan's own words and in the order you'd do it at the desk, what to press:
/// the DMX lines, the patch, groups, group masters, palettes. Nothing here
/// talks to a desk. What Titan can do is from Avolites' 19.0 manual, and none
/// of it has been tried step by step on a desk. Pure, so it's tested.
enum TitanSheet {
    // MARK: Hardware

    /// What Titan runs on, with the figures from Avolites' 19.0 manual (the
    /// table on its DMX Settings page, and each console's own page for the XLR
    /// outputs). Saved by its raw value, so never rename a case.
    enum Hardware: String, CaseIterable, Identifiable {
        case t1, t2, t3, titanMobile, editorKey
        case quartz, tigerTouch2, arena, sapphireTouch
        case d3Small = "d3-010", d3Core = "d3-core", d3Large = "d3-110"
        case d7Small = "d7-215", d7Large = "d7-330", d9

        var id: Self { self }

        var title: String {
            switch self {
            case .t1: "T1"
            case .t2: "T2"
            case .t3: "T3"
            case .titanMobile: "Titan Mobile"
            case .editorKey: "Titan Go with an Editor AvoKey"
            case .quartz: "Quartz"
            case .tigerTouch2: "Tiger Touch 2"
            case .arena: "Arena"
            case .sapphireTouch: "Sapphire Touch"
            case .d3Small: "D3-010"
            case .d3Core: "D3 Core"
            case .d3Large: "D3-110"
            case .d7Small: "D7-215"
            case .d7Large: "D7-330"
            case .d9: "D9"
            }
        }

        /// The most DMX lines it outputs (the manual's "System limit").
        var systemLimit: Int {
            switch self {
            case .t1, .editorKey: 1
            case .t2: 2
            case .d3Small: 8
            case .t3, .d3Core: 16
            case .d3Large: 24
            default: 64
            }
        }

        /// The lines it works out itself, past which the manual says to add a
        /// TNP ("Onboard processing limit"). Nil where the manual gives none.
        var onboard: Int? {
            switch self {
            case .editorKey: nil
            case .d7Small, .d7Large, .d9: 32
            case .titanMobile, .quartz, .tigerTouch2, .arena, .sapphireTouch: 16
            default: systemLimit
            }
        }

        /// Its own 5-pin XLR DMX outputs.
        var xlr: Int {
            switch self {
            case .arena, .sapphireTouch, .d7Large, .d9: 8
            case .t3, .titanMobile, .quartz, .tigerTouch2, .d3Small, .d3Core, .d3Large, .d7Small: 4
            case .t2: 2
            case .t1: 1
            case .editorKey: 0
            }
        }
    }

    /// A new Titan show starts with this many lines, 1 to 16.
    static let newShowLines = 16
    /// Titan controls this many lines at most.
    static let mostLines = 64
    /// Where the sheet puts the masters: the playback page and faders the
    /// app's deck reads its MASTERS page from (`DeckFlow.mastersTitanPage` + 1
    /// and `masterFaders`; a test keeps them in step).
    static let mastersPage = 60
    static let masterFaders = 10
    /// The whites the deck's CCT keys look for by legend (`DeckFlow.cctPresets`;
    /// a test keeps them in step).
    static let whites = [2700, 3200, 4000, 4500, 5600, 6000, 6500, 7500, 10000]

    /// The lines a new show with this plan in it has that this hardware
    /// outputs, if every line of the show counts: the lowest-numbered ones.
    private static func output(_ hardware: Hardware, _ planned: [Int]) -> Set<Int> {
        Set(Set(1 ... newShowLines).union(planned).sorted().prefix(hardware.systemLimit))
    }

    /// The plan needs more lines than this outputs, or might. The manual says
    /// the lowest-numbered lines are output, and not whether a new show's
    /// empty lines count, so this only says for sure what's true either way.
    static func limitNote(_ hardware: Hardware, lines: [Line]) -> String? {
        let planned = lines.map(\.number).sorted()
        let lit = lines.filter { $0.fixtures > 0 }.map(\.number).sorted()
        let limit = hardware.systemLimit
        let out = output(hardware, planned)
        guard planned.contains(where: { !out.contains($0) }) else { return nil }
        let outputs = "\(hardware.title) outputs \(limit) DMX line\(limit == 1 ? "" : "s")"
        var text = planned.count > limit
            ? "\(outputs) and this plan sets up \(planned.count)."
            : "\(outputs), and this plan's lines go up to \(planned.last ?? 0)."
        text += " Titan's manual says only the lowest-numbered lines are output: the others keep their patch and send nothing."
        if lit.count > limit {
            text += " The lights are on \(lit.count) lines, so some of them won't light."
        } else if lit.contains(where: { !out.contains($0) }) {
            text += " The lights are on \(named(lit)): few enough, but the manual doesn't say whether the empty lines below them count. To be sure, patch on \(limit == 1 ? "line 1" : "lines 1-\(limit)")."
        } else if !lit.isEmpty {
            text += " The lights are on \(named(lit)), low enough to be output."
        }
        if hardware == .t3 {
            text += " Avolites sells a licence that takes a T3 to 32 or 64 lines, and its manual says more than 16 also need a TNP (TitanNet Processing node)."
        }
        return text
    }

    /// More lines than it works out itself.
    static func processingNote(_ hardware: Hardware, lines: [Line]) -> String? {
        guard let onboard = hardware.onboard, onboard < hardware.systemLimit else { return nil }
        let total = Set(1 ... newShowLines).union(lines.map(\.number)).count
        guard total > onboard else { return nil }
        return "\(hardware.title) processes \(onboard) DMX lines itself. A new show's \(newShowLines) lines and this plan's make \(total). Avolites' manual says to add a TNP (TitanNet Processing node) for more, and that the DMX Overview tab shows a warning. It doesn't say whether the extra lines still output without one."
    }

    /// The lines the plan puts on XLR, in the order they get an XLR output:
    /// the ones with lights first, then the ones this hardware outputs.
    private static func onXLR(_ hardware: Hardware?, _ lines: [Line], moves: Bool = true) -> [Line] {
        let out = Set(leftOut(hardware, lines))
        func rank(_ line: Line) -> (Int, Int, Int) {
            moves ? (line.fixtures > 0 ? 0 : 1, out.contains(line.number) ? 1 : 0, line.number) : (0, 0, line.number)
        }
        return lines.filter { $0.settings.onSocket }.sorted { rank($0) < rank($1) }
    }

    /// The empty lines above a new show's that Titan won't add: lines with lights get their place first.
    private static func leftOut(_ hardware: Hardware?, _ lines: [Line]) -> [Int] {
        let limit = hardware?.systemLimit ?? mostLines
        let lit = lines.filter { $0.fixtures > 0 }.map(\.number)
        let room = max(0, limit - Set(1 ... newShowLines).union(lit).count)
        return Array(lines.filter { $0.number > newShowLines && $0.fixtures == 0 }.map(\.number).sorted().dropFirst(room))
    }

    /// More lines on XLR than it has XLR outputs.
    static func xlrNote(_ hardware: Hardware, lines: [Line], moves: Bool = true) -> String? {
        let wanted = onXLR(hardware, lines, moves: moves)
        guard wanted.count > hardware.xlr else { return nil }
        let out = moves ? Set(leftOut(hardware, lines)) : []
        // DMX output off: no step moves them, so they stay on the first lines, where a new show has them.
        let over = moves
            ? (wanted.dropFirst(hardware.xlr) + wanted.prefix(hardware.xlr).filter { out.contains($0.number) }).sorted { $0.number < $1.number }
            : wanted.filter { $0.number > hardware.xlr }
        let numbers = over.map(\.number)
        let bare = over.filter { !$0.settings.output.isNetwork }.map(\.number)
        let one = numbers.count == 1
        let has = hardware.xlr == 0
            ? "\(hardware.title) has no XLR outputs"
            : "\(hardware.title) has \(hardware.xlr) XLR output\(hardware.xlr == 1 ? "" : "s") and the plan puts \(wanted.count) lines on XLR"
        let rest = bare.isEmpty
            ? "The plan also sends \(one ? "it" : "them") over the network."
            : "\(sentence(bare)) \(bare.count == 1 ? "has" : "have") no network output in the plan either."
        // DMX output off: say where they are, as the count alone doesn't single these lines out.
        let stay = moves || hardware.xlr == 0 ? ","
            : ". A new show puts \(hardware.xlr == 1 ? "it on line 1" : "them on lines 1-\(hardware.xlr)") and this sheet doesn't move \(hardware.xlr == 1 ? "it" : "them"),"
        // A line the sheet leaves out gets none whatever the count, so the count isn't given as the reason for it.
        let gone = numbers.filter { out.contains($0) }
        guard !gone.isEmpty, hardware.xlr > 0 else { return "\(has)\(stay) so \(named(numbers)) \(one ? "gets" : "get") none. \(rest)" }
        let left = "the DMX lines step leaves \(gone.count == 1 ? "it" : "them") out of the show."
        let short = numbers.filter { !gone.contains($0) }
        return short.isEmpty
            ? "\(has). \(sentence(numbers)) \(one ? "gets" : "get") none: \(left) \(rest)"
            : "\(has), so \(named(short)) \(short.count == 1 ? "gets" : "get") none. \(sentence(gone)) \(gone.count == 1 ? "gets" : "get") none either: \(left) \(rest)"
    }

    /// What one piece of hardware can't do with the plan. None: by the
    /// manual's figures it outputs the lot.
    static func notes(_ hardware: Hardware, lines: [Line], moves: Bool = true) -> [String] {
        [limitNote(hardware, lines: lines), processingNote(hardware, lines: lines), xlrNote(hardware, lines: lines, moves: moves)].compactMap { $0 }
    }

    /// The hardware part of the sheet: the one chosen, or which kinds of
    /// hardware would come up short.
    static func hardwareNotes(_ lines: [Line], hardware: Hardware?, moves: Bool = true) -> [String] {
        guard !lines.isEmpty else { return [] }
        let numbers = lines.map(\.number).sorted()
        let lit = lines.filter { $0.fixtures > 0 }.map(\.number).sorted()
        let xlr = lines.filter { $0.settings.onSocket }.count
        var out = ["The plan sets up \(numbers.count) DMX line\(numbers.count == 1 ? "" : "s") (\(spans(numbers)))"
            + (xlr == 0 ? "" : numbers.count == 1 ? ", on XLR" : ", \(xlr) of them on XLR") + "."
            + (lit.isEmpty ? " No lights are on \(numbers.count == 1 ? "it" : "them") yet." : " Lights are on \(named(lit)).")]
        if numbers.count > mostLines {
            out.append("Titan controls \(mostLines) DMX lines at most, and this plan sets up \(numbers.count).")
        }
        if let hardware {
            let notes = notes(hardware, lines: lines, moves: moves)
            let limit = hardware.systemLimit
            let has = "\(limit) DMX line\(limit == 1 ? "" : "s") and \(hardware.xlr == 0 ? "no" : "\(hardware.xlr)") XLR output\(hardware.xlr == 1 ? "" : "s")"
            return out + (notes.isEmpty ? ["\(hardware.title): \(has) by Avolites' manual, enough for all of it."] : notes)
        }
        func list(_ note: (Hardware, [Line]) -> String?, _ figure: (Hardware) -> Int) -> String? {
            let short = Hardware.allCases.filter { note($0, lines) != nil }
            return short.isEmpty ? nil : short.map { "\($0.title) (\(figure($0)))" }.joined(separator: ", ") + "."
        }
        let short = [
            list(limitNote) { $0.systemLimit }.map { "Output fewer DMX lines than it may need: \($0)" },
            list(processingNote) { $0.onboard ?? 0 }.map { "Process fewer lines themselves than a new show with this plan has, so Avolites' manual says to add a TNP: \($0)" },
            list({ xlrNote($0, lines: $1) }) { $0.xlr }.map { "Have fewer XLR outputs than the \(xlr) the plan uses: \($0)" },
        ].compactMap { $0 }
        return out + (short.isEmpty
            ? ["By the figures in Avolites' manual, every Titan in TitanDeck's list outputs all of it."]
            : short + ["Choose what Titan runs on in TitanDeck's Titan sheet for what that means for this plan."])
    }

    // MARK: Lines

    /// One of the plan's universes, as a Titan DMX line.
    struct Line: Equatable, Identifiable {
        var number: Int
        var settings: RigUniverse
        /// Its band's name, or nothing.
        var band: String
        var fixtures: Int
        var id: Int { number }
    }

    /// The lines the plan needs: the ones with lights on, and every universe
    /// of a band.
    static func lines(_ plan: RigPlan) -> [Line] {
        StarterLua.sent(plan).map { Line(number: $0.number, settings: $0.settings, band: $0.band?.title ?? "", fixtures: $0.fixtures) }
    }

    /// Lines next to each other that leave the desk the same way.
    struct Run: Equatable {
        var first: Line
        var count: Int
        var last: Int { first.number + count - 1 }

        /// "Lines 1-6", "Line 17".
        var title: String { count > 1 ? "Lines \(first.number)-\(last)" : "Line \(first.number)" }

        /// "XLR and sACN 1-6", "Art-Net 6-9 as the plan counts them, from 0", "no output in the plan".
        var ways: String {
            let settings = first.settings
            let from = settings.goesOutAs
            var network: String?
            if settings.output.isNetwork {
                network = "\(settings.output.title) \(count > 1 ? "\(from)-\(from + count - 1)" : "\(from)")"
                    + (settings.output == .artnet ? " as the plan counts \(count > 1 ? "them" : "it"), from 0" : "")
            }
            let ways = (settings.onSocket ? ["XLR"] : []) + (network.map { [$0] } ?? [])
            return ways.isEmpty ? "no output in the plan" : ways.joined(separator: " and ")
        }

        /// "Wireless CRMX, CRMX transmitter", "Wired".
        var feeds: String {
            let link = first.settings.link.title
            var parts = first.band.isEmpty ? [link] : [first.band]
            if !first.band.isEmpty, !first.band.lowercased().contains(link.lowercased()) { parts.append(link.lowercased()) }
            let box = first.settings.box.trimmingCharacters(in: .whitespaces)
            if !box.isEmpty { parts.append(box) }
            return parts.joined(separator: ", ")
        }
    }

    static func runs(_ lines: [Line]) -> [Run] {
        var out: [Run] = []
        for line in lines.sorted(by: { $0.number < $1.number }) {
            if let last = out.last, last.last + 1 == line.number, last.first.band == line.band,
               last.first.settings.link == line.settings.link, last.first.settings.output == line.settings.output,
               last.first.settings.onSocket == line.settings.onSocket, last.first.settings.box == line.settings.box,
               last.first.settings.goesOutAs - last.first.number == line.settings.goesOutAs - line.number {
                out[out.count - 1].count += 1
            } else {
                out.append(Run(first: line, count: 1))
            }
        }
        return out
    }

    // MARK: Patch

    /// So many of one fixture patched in one go: one after another on one
    /// line, with user numbers that count up.
    struct Block: Equatable, Identifiable {
        var row: UUID
        var quantity: Int
        var fixture: String
        var mode: String
        var channels: Int
        /// Patched from Titan's Dimmers menu, not Fixtures.
        var isDimmer: Bool
        var line: Int
        var address: Int
        var firstUser: Int
        var legend: String

        var id: Int { firstUser }
        var lastUser: Int { firstUser + quantity - 1 }
        /// "11.1", as Titan takes an address.
        var at: String { TitanSheet.address(line, address) }
        /// "201-208", "301".
        var users: String { quantity > 1 ? "\(firstUser)-\(lastUser)" : "\(firstUser)" }
    }

    /// Titan writes an address as line.address with nothing in front: 2.45.
    static func address(_ line: Int, _ address: Int) -> String { "\(line).\(address)" }

    /// The plan as blocks to patch, in the order of the rows. A row that runs
    /// on to another line, or round a light that's in its way, is more than
    /// one block.
    static func blocks(_ recipe: ShowRecipe, _ plan: RigPlan) -> [Block] {
        var out: [Block] = []
        for (row, planned) in zip(recipe.rows, plan.rows) {
            var block: Block?
            for unit in planned.units {
                if var open = block, unit.universe == open.line, unit.address == open.address + open.quantity * open.channels,
                   unit.id == open.lastUser + 1 {
                    open.quantity += 1
                    block = open
                } else {
                    if let block { out.append(block) }
                    block = Block(row: row.id, quantity: 1, fixture: row.typeName, mode: row.mode.trimmingCharacters(in: .whitespaces),
                                  channels: row.channels, isDimmer: FixtureCatalogue.isDimmer(row), line: unit.universe,
                                  address: unit.address, firstUser: unit.id, legend: row.title)
                }
            }
            if let block { out.append(block) }
        }
        return out
    }

    /// "6 x ARRI SkyPanel S60-C, mode CCT & RGBW 8 bit, 12 channels. Address
    /// 1.1. User Numbers 101-106. Legend Softs."
    static func blockLine(_ block: Block) -> String {
        // "Mode 94 ..." already says it's a mode.
        let mode = block.mode.isEmpty ? nil : block.mode.lowercased().hasPrefix("mode") ? block.mode : "mode \(block.mode)"
        let type = block.isDimmer ? "Dimmer" : [block.fixture, mode].compactMap { $0 }.joined(separator: ", ")
        let size = block.isDimmer ? "" : ", \(block.channels) channel\(block.channels == 1 ? "" : "s")"
        return "\(block.quantity) x \(type)\(size). Address \(block.at). User Number\(block.quantity > 1 ? "s" : "") \(block.users). Legend \(block.legend)."
    }

    // MARK: Groups

    struct Group: Equatable, Identifiable {
        var name: String
        /// User numbers, in the order to select them: left to right.
        var users: [Int]
        /// It also goes on a fader, as a group master.
        var isMaster = false
        var id: String { name }
        /// "101 Through 106 And 201 Through 208", to type on Titan's keypad.
        var keys: String { TitanSheet.keys(users) }
    }

    /// The groups to record, the way the grandMA3 build makes its main ones:
    /// all of them, each kind of light, the wired and the wireless, then each
    /// band and each line that isn't simply one of those again. Odd and even,
    /// and thirds, are patterns on Titan's All button, so they're no groups.
    static func groups(_ recipe: ShowRecipe, _ plan: RigPlan) -> [Group] {
        let parts = recipe.parts
        let prefix = MAName.clean(recipe.prefix)
        func named(_ name: String) -> String { prefix.isEmpty ? name : "\(prefix) \(name)" }
        let kinds = kinds(recipe, plan)
        let all = kinds.flatMap(\.units)
        let masters = parts.page && parts.masters
        var out: [Group] = []
        func add(_ name: String, _ units: [RigPlan.Unit], master: Bool = false, again: Bool = true) {
            let users = units.map(\.id)
            guard !users.isEmpty, again || !out.contains(where: { Set($0.users) == Set(users) }) else { return }
            out.append(Group(name: named(name), users: users, isMaster: master && masters))
        }
        if parts.groupOfAll, kinds.count > 1 { add("All", all, master: true) }
        if parts.groupsByKind { for kind in kinds { add(kind.label, kind.units, master: true) } }
        if parts.groupsByUniverse {
            var settings: [Int: RigPlan.UniverseUse] = [:]
            for use in plan.universes { settings[use.number] = use }
            let wireless = all.filter { settings[$0.universe]?.settings.link == .wireless }
            let wired = all.filter { settings[$0.universe]?.settings.link != .wireless }
            if !wireless.isEmpty, !wired.isEmpty {
                add("Wired", wired, master: true)
                add("Wireless", wireless, master: true)
            }
            var bands: [String] = []
            for use in plan.universes where use.fixtures > 0 {
                if let band = use.band?.title, !bands.contains(band) { bands.append(band) }
            }
            for band in bands { add(band, all.filter { settings[$0.universe]?.band?.title == band }, again: false) }
            let used = plan.universes.filter { $0.fixtures > 0 }
            if used.count > 1 {
                for use in used { add("Line \(use.number)", all.filter { $0.universe == use.number }, again: false) }
            }
        }
        return out
    }

    /// Kinds of light, in the order of the rows: rows with one name count
    /// as one kind, as on grandMA3.
    static func kinds(_ recipe: ShowRecipe, _ plan: RigPlan) -> [(label: String, units: [RigPlan.Unit])] {
        var kinds: [(label: String, units: [RigPlan.Unit])] = []
        for (row, planned) in zip(recipe.rows, plan.rows) where !planned.units.isEmpty {
            if let index = kinds.firstIndex(where: { $0.label == row.title }) {
                kinds[index].units += planned.units
            } else {
                kinds.append((row.title, planned.units))
            }
        }
        return kinds
    }

    /// Each kind's left and right half, which Titan has no pattern for.
    static func halves(_ recipe: ShowRecipe, _ plan: RigPlan) -> [Group] {
        guard recipe.parts.halves, recipe.parts.groupsByKind else { return [] }
        let prefix = MAName.clean(recipe.prefix)
        return kinds(recipe, plan).filter { $0.units.count > 1 }.flatMap { kind -> [Group] in
            let name = prefix.isEmpty ? kind.label : "\(prefix) \(kind.label)"
            let users = kind.units.map(\.id)
            let half = (users.count + 1) / 2
            return [Group(name: "\(name) Left", users: Array(users.prefix(half))),
                    Group(name: "\(name) Right", users: Array(users.dropFirst(half)))]
        }
    }

    // MARK: Numbers in words

    /// "1-6", "5 and 6", "1-3, 5 and 7": runs of numbers, and a pair stays two.
    static func spans(_ numbers: [Int]) -> String {
        var runs: [(Int, Int)] = []
        for number in numbers {
            if let last = runs.last, last.1 + 1 == number { runs[runs.count - 1].1 = number } else { runs.append((number, number)) }
        }
        let list = runs.flatMap { $0.0 == $0.1 ? ["\($0.0)"] : $0.0 + 1 == $0.1 ? ["\($0.0)", "\($0.1)"] : ["\($0.0)-\($0.1)"] }
        guard list.count > 1 else { return list.first ?? "" }
        return list.dropLast().joined(separator: ", ") + " and " + (list.last ?? "")
    }

    /// "line 17", "lines 5 and 6".
    static func named(_ lines: [Int]) -> String { (lines.count == 1 ? "line " : "lines ") + spans(lines) }

    private static func sentence(_ lines: [Int]) -> String {
        let text = named(lines)
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// As typed on Titan's keypad: "101 Through 106 And 201".
    static func keys(_ users: [Int]) -> String {
        var out: [(Int, Int)] = []
        for user in users {
            if let last = out.last, last.1 + 1 == user { out[out.count - 1].1 = user } else { out.append((user, user)) }
        }
        return out.map { $0.0 == $0.1 ? "\($0.0)" : "\($0.0) Through \($0.1)" }.joined(separator: " And ")
    }

    // MARK: The sheet

    /// One part of the sheet: its title, then what to do, each with any list under it.
    struct Section: Equatable, Identifiable {
        var title: String
        var steps: [Step]
        var id: String { title }
    }

    struct Step: Equatable {
        var text: String
        var list: [String] = []
    }

    struct Sheet: Equatable {
        var title: String
        var intro: [String]
        var sections: [Section]

        /// "TV & Film - Titan build sheet.txt": nothing a file name can't have.
        var fileName: String {
            let show = title.replacingOccurrences(of: "Titan build sheet: ", with: "")
                .components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|").union(.newlines).union(.controlCharacters)).joined(separator: " ")
                .split(separator: " ").joined(separator: " ")
            return "\(show.isEmpty ? "Untitled" : show) - Titan build sheet.txt"
        }

        /// The whole thing as text, to share.
        var text: String {
            var out = [title] + intro
            for section in sections {
                out.append("")
                out.append(section.title.uppercased())
                for step in section.steps {
                    out.append("- " + step.text)
                    out += step.list.map { "    " + $0 }
                }
            }
            return out.joined(separator: "\n") + "\n"
        }
    }

    /// Why there's no sheet to make yet.
    static func blocker(_ recipe: ShowRecipe, _ plan: RigPlan) -> String? {
        if !plan.problems.isEmpty { return "Put right what's in red on the Build page first." }
        if lines(plan).isEmpty { return "Add some fixtures first." }
        if !recipe.parts.output, plan.rows.allSatisfy(\.units.isEmpty) { return "Add some fixtures first." }
        return nil
    }

    static func sheet(_ recipe: ShowRecipe, plan given: RigPlan? = nil, hardware: Hardware? = nil) -> Sheet {
        let plan = given ?? RigPlan(recipe)
        let parts = recipe.parts
        let lines = lines(plan)
        let blocks = blocks(recipe, plan)
        let groups = parts.anyGroups ? groups(recipe, plan) : []
        let masters = groups.filter(\.isMaster)
        let trimmed = recipe.name.trimmingCharacters(in: .whitespaces)
        let name = trimmed.isEmpty ? "Untitled" : trimmed
        let hasLights = !blocks.isEmpty

        // Which steps there are, so one can point at another by its number.
        enum Part { case start, lines, patch, groups, masters, palettes, save }
        let order: [Part] = [
            .start, .lines,
            hasLights ? .patch : nil,
            groups.isEmpty ? nil : .groups,
            masters.isEmpty ? nil : .masters,
            hasLights && parts.anyPresets ? .palettes : nil,
            .save,
        ].compactMap { $0 }
        func step(_ part: Part) -> String { "step \((order.firstIndex(of: part) ?? 0) + 1)" }

        var sections: [Section] = []
        func add(_ part: Part?, _ title: String, _ steps: [Step]) {
            guard !steps.isEmpty else { return }
            guard let part else { return sections.append(Section(title: title, steps: steps)) }
            guard let index = order.firstIndex(of: part) else { return }
            sections.append(Section(title: "\(index + 1). \(title)", steps: steps))
        }

        add(nil, "Will Titan output it?", hardwareNotes(lines, hardware: hardware, moves: parts.output).map { Step(text: $0) })

        add(.start, "Start the show", [
            Step(text: "Disk, New Show, OK. Titan gives you the option to keep the DMX settings it has now" + (parts.output ? ": this sheet starts from a new show's own." : ".") + " Exit leaves the Disk menu."),
            Step(text: "Disk, Save (choose the drive if it asks), type \(name), Enter, then Exit."),
        ])

        let links = Set(plan.universes.filter { $0.fixtures > 0 }.map { $0.settings.link == .wireless })
        let apart = !groups.isEmpty && parts.groupsByUniverse && links.count == 2 ? step(.groups) : nil
        add(.lines, "DMX lines", lineSteps(lines, sets: parts.output, groups: apart, hardware: hardware))

        if hasLights {
            var steps: [Step] = []
            if parts.patch {
                if parts.colourPresets || parts.positionPresets || parts.beamPresets {
                    steps.append(Step(text: "Before you patch, if you want them: Preset Palettes in User Settings (Create On Workspaces) has Titan make colour, gobo and position palettes of its own for each fixture you patch. It's off until you switch it on."))
                }
                steps.append(Step(text: "Press Patch, then Fixtures, and choose the manufacturer, the fixture and the mode from the softkeys."
                    + (blocks.contains(where: \.isDimmer) ? " For dimmers it's Patch, then Dimmers." : "")
                    + " For each block set Address (typed as line.address), User Number and Quantity, then touch an empty Fixture button. Press Exit when the last block is patched.",
                                  list: blocks.map(blockLine)))
                steps.append(Step(text: "Titan's library may name a fixture or its mode differently. Choose the mode with the same number of channels, and set the lights to it."))
                steps.append(Step(text: "Check the user numbers counted up from the first. If they didn't: press Set Legend on the main menu, select the block's fixtures, then User Number, and type the first number. The rest count up from it."))
                steps.append(Step(text: "Legends: press Set Legend on the main menu, select the block's fixtures, type the legend, Enter."))
            } else {
                steps.append(Step(text: "Patch is switched off in What to build, but a new Titan show has no fixtures\(order.contains(.groups) || order.contains(.palettes) ? " and the steps after this one need these" : ""), so patch them all the same. Press Patch, then Fixtures (Dimmers for dimmers), choose the fixture and mode, set Address, User Number and Quantity, then touch an empty Fixture button:", list: blocks.map(blockLine)))
            }
            steps.append(Step(text: "To check: Open/View, then Patch, shows every fixture with its address. With TitanDeck Host paired, Patch Check in TitanDeck compares Titan's patch with this plan."))
            add(.patch, "Patch", steps)
        }

        if !groups.isEmpty {
            var steps = [
                Step(text: "For each: type the numbers and Enter, press Group, then Record Group, then Provide a legend and type the name, then touch an empty button in the Groups window. Press Clear before the next.",
                     list: groups.map { "\($0.name): \($0.keys)" }),
                Step(text: "Numbers typed on the keypad select by user number when softkey A of the Channel menu says User Number. Through is Thro on some desks."),
            ]
            let halves = halves(recipe, plan)
            if !halves.isEmpty {
                steps.append(Step(text: "Left and right halves, if you use them:", list: halves.map { "\($0.name): \($0.keys)" }))
            }
            if parts.oddEven || parts.thirds {
                steps.append(Step(text: "Odd, even and thirds need no groups on Titan. Select a group, press All (Odd/Even on some desks) and choose a pattern from the softkeys. Fix +1 (Next on some desks) steps it on."))
            }
            if parts.patch, blocks.contains(where: { $0.quantity > 1 }) {
                steps.append(Step(text: "Titan can also make groups of its own as you patch (Auto Groups in User Settings): one for all fixtures of a type, and one each time a quantity is patched."))
            }
            add(.groups, "Groups", steps)
        }

        if !masters.isEmpty {
            var steps = [
                Step(text: "A group stored on a fader is that group's intensity master. Any fader will do. TitanDeck's MASTERS page reads playback page \(mastersPage), faders 1 to \(masterFaders), so use those to have them on the deck: touch the middle of the roller on the screen and type \(mastersPage)."),
                Step(text: "Select each of these again as in \(step(.groups)), press Group, then Record Group, then Provide a legend and type the name, then press the fader's Select button.",
                     list: masters.prefix(masterFaders).enumerated().map { "Fader \($0.offset + 1): \($0.element.name)" }),
                Step(text: "Options, then the fader's Select button, shows the master's mode. It should say Scale master, the proportional one: set it if it doesn't."),
                Step(text: "Keep the faders up. A master moved off its fader stays locked at the level it had. If lights stay dim and you can't see why: Release, then Release All Masters."),
            ]
            // Two masters that really do share a light, if there are any.
            var pair: (Group, Group)?
            for (index, a) in masters.enumerated() where pair == nil {
                if let b = masters.dropFirst(index + 1).first(where: { !Set(a.users).isDisjoint(with: $0.users) }) { pair = (a, b) }
            }
            if let pair {
                steps.insert(Step(text: "Avolites doesn't say how two masters over the same light work together (\(pair.0.name) and \(pair.1.name), say). Try it once: bring one down, then the other."), at: 3)
            }
            if masters.count > masterFaders {
                let rest = masters.dropFirst(masterFaders).map(\.name)
                steps.insert(Step(text: "That's \(masters.count) masters, and the deck shows faders 1 to \(masterFaders). \(rest.count == 1 ? "Put the other one on any other fader, the same way. It works on the desk, but the deck won't show it:" : "Put the other \(rest.count) on any other faders, the same way. They work on the desk, but the deck won't show them:")", list: rest), at: 2)
            }
            add(.masters, "Group masters", steps)
        }

        if order.contains(.palettes) {
            var steps: [Step] = []
            if parts.dimmerPresets {
                steps.append(Step(text: "Dimmer: none to make. Titan sets a level from the keypad with @."))
            }
            if parts.colourPresets {
                steps.append(Step(text: "Colour: select the lights, set the colour, then touch an empty button in the Colours window twice (Quick Record). Make the colours you use."))
                steps.append(Step(text: "Whites: the same way, one palette for each white you use, with the temperature as its legend: press Set Legend, touch the palette, type 3200K, Enter. TitanDeck's CCT keys look for \(whites.dropLast().map { "\($0)K" }.joined(separator: ", ")) and \(whites.last ?? 0)K by that legend."))
            }
            if parts.positionPresets || parts.beamPresets {
                steps.append(Step(text: "Position and beam: the grandMA3 build's fans, tilts and zooms aren't on this sheet. Record your own in the Positions window and the Gobos and Beams window\(parts.colourPresets ? " the same way" : ": select the lights, set them, then touch an empty button in the window twice (Quick Record)")."))
            }
            add(.palettes, "Palettes", steps)
        }

        add(.save, "Save", [Step(text: "Disk, Save, then Exit. Pressing Disk twice makes a Quicksave.")])

        var left: [String] = []
        if hasLights {
            let theirs = [parts.effects ? "effects" : nil, parts.bitmaps ? "bitmaps" : nil, parts.matricks ? "MAtricks" : nil].compactMap { $0 }
            if !theirs.isEmpty {
                let what = listed(theirs)
                left.append("\(what.prefix(1).uppercased() + what.dropFirst()): made for grandMA3, and nothing of them carries across. Titan's own tools for that work are the Shape Generator and the Pixel Mapper.")
            }
            if parts.sequences { left.append("Sequences: the nearest thing on Titan is a Cue List (Record, then Create Cue List). The looks are yours to make.") }
            if parts.macros { left.append("Macros: the grandMA3 ones don't carry across. Titan records macros of its own from the buttons you press (Macro, then Record).") }
            if parts.layouts { left.append("The layout: Titan has a Layouts window of its own. The plan's positions in metres don't carry across.") }
        }
        add(nil, "Not on this sheet", left.map { Step(text: $0) })

        let lights = recipe.rows.filter { row in blocks.contains { $0.row == row.id } }.map { "\($0.count) \($0.title)" }
        let on = Array(Set(blocks.map(\.line))).sorted()
        let summary = lights.isEmpty
            ? "No fixtures yet: DMX \(named(lines.map(\.number))) to set up."
            : "\(lights.joined(separator: ", ")) on DMX \(named(on))."
        return Sheet(title: "Titan build sheet: \(name)", intro: [
            summary,
            "For Avolites Titan 19, to build once by hand at the desk. TitanDeck sends nothing to Titan for this. The steps follow Avolites' Titan 19 manual and haven't been tried one by one on a desk yet, so check as you go.",
        ], sections: sections)
    }

    private static func listed(_ words: [String]) -> String {
        words.count > 1 ? words.dropLast().joined(separator: ", ") + " and " + (words.last ?? "") : words.first ?? ""
    }

    /// How each line leaves the desk, and what to change from a new show.
    /// `groups` is the step that makes the Wired and Wireless groups ("step 4"), if there is one.
    static func lineSteps(_ lines: [Line], sets: Bool, groups: String? = nil, hardware: Hardware? = nil) -> [Step] {
        guard !lines.isEmpty else { return [] }
        let runs = runs(lines)
        guard sets else {
            return [Step(text: "DMX output is switched off in What to build, so this sheet doesn't set the lines up. The plan uses DMX \(named(lines.map(\.number))).")]
        }
        var steps = [Step(text: "Titan calls a universe a DMX line. Hold Avo and press Disk for the System menu (in Titan Go, the System button), then DMX Settings. This is how each line should leave the desk:",
                          list: runs.map { "\($0.title): \($0.ways). \($0.feeds)." })]
        steps.append(Step(text: "A new show already has lines 1-\(newShowLines), sent to sACN universes 1-\(newShowLines), with the desk's XLR outputs linked to the first lines, as many as it has. A line can feed more than one output, and they all get the same data."))
        let new = lines.filter { $0.number > newShowLines }
        if !new.isEmpty {
            let numbers = new.map(\.number)
            // Titan only adds a line up to what it outputs, so one past that can't be added by hand.
            // Lines with lights get their place first: they're made by patching, after this step.
            let limit = hardware?.systemLimit ?? mostLines
            let bare = new.filter { $0.fixtures == 0 }.map(\.number).sorted()
            let past = leftOut(hardware, lines)
            let empty = bare.filter { !past.contains($0) }
            let one = numbers.count == 1
            var text = "\(sentence(numbers)) \(one ? "isn't" : "aren't") in a new show."
            if bare.count < new.count {
                text += " Titan makes a line the first time a fixture is patched on it, and its manual says it gives the line the correct sACN and Art-Net universes. Look in DMX Settings that it did."
            }
            if !empty.isEmpty {
                text += " Nothing is patched on \(named(empty)) in this plan, so add \(empty.count == 1 ? "it" : "them") with the plus button below the list of lines on the DMX Overview tab (the manual doesn't say which number a new line gets, so check \(empty.count == 1 ? "it is" : "they are") \(spans(empty))), and give \(empty.count == 1 ? "it its output" : "them their outputs") as below."
                if hardware == nil { text += " Titan only adds lines up to the number it outputs." }
            }
            if !past.isEmpty {
                let why = hardware.map { "\($0.title) outputs \(limit) DMX line\(limit == 1 ? "" : "s") and Titan only adds lines up to that" } ?? "Titan controls \(mostLines) DMX lines at most"
                text += " \(why), so leave \(named(past)) out here: nothing is patched on \(past.count == 1 ? "it" : "them") in this plan."
            }
            steps.append(Step(text: text))
        }
        steps.append(Step(text: "To put an output on a line: click it on the left (for sACN, New Multicast Universe under Streaming ACN, then set Universe with the softkey to the number in the list), then click the line on the right. To take one off: the X beside it."))
        // A new show has the XLR outputs on the first lines: one the plan wants further up has to be moved.
        let wanted = onXLR(hardware, lines).map(\.number)
        let has = hardware?.xlr ?? wanted.count
        let out = leftOut(hardware, lines)
        let moved = wanted.prefix(has).filter { $0 > has && !out.contains($0) }.sorted()
        if !moved.isEmpty {
            let later = moved.filter { number in number > newShowLines && lines.contains { $0.number == number && $0.fixtures > 0 } }
            let after = later.isEmpty ? "" : " \(sentence(later)) \(later.count == 1 ? "isn't" : "aren't") there until \(later.count == 1 ? "its" : "their") fixtures are patched, so give \(later.count == 1 ? "it its XLR output" : "them their XLR outputs") after that."
            steps.append(Step(text: (hardware == nil
                    ? "A new show puts the XLR outputs on the first lines, one each. If \(named(moved)) \(moved.count == 1 ? "has" : "have") none: take an XLR output off a line that doesn't need it with the X"
                    : has == 1 ? "A new show puts the XLR output on line 1. For \(named(moved)): take it off line 1 with the X"
                    : "A new show puts the XLR outputs on lines 1-\(has). For \(named(moved)): take an XLR output off a line that doesn't need it with the X")
                + ", so it's on the left again, then click it and click the line." + after))
        }
        // Network numbers that aren't Titan's own, which is the line's number.
        for run in runs where run.first.settings.output == .sacn && run.first.settings.goesOutAs != run.first.number {
            let many = run.count > 1
            steps.append(Step(text: "\(run.title) \(many ? "don't" : "doesn't") go out under \(many ? "their" : "its") own number\(many ? "s" : ""). For each: take the sACN output off the line with its X, click New Multicast Universe, set Universe with the softkey, then click the line."))
        }
        if lines.contains(where: { $0.settings.output == .artnet }) {
            steps.append(Step(text: "Art-Net is switched off in a new show: switch it on with the power switch on the Art-Net node on the left. Titan's screens number Art-Net universes from 1 and the plan counts them from 0. Avolites doesn't say which number the node sees, so check one line at the node."))
        }
        if lines.contains(where: { $0.settings.output.isNetwork }) {
            let sacn = lines.contains { $0.settings.output == .sacn }, artnet = lines.contains { $0.settings.output == .artnet }
            let which = sacn && artnet ? "Streaming ACN and on Art-Net" : artnet ? "Art-Net" : "Streaming ACN"
            steps.append(Step(text: "Click the Cog on \(which) and choose the network adapter the lighting network is on."))
        }
        if Set(lines.map(\.settings.link)).count > 1 {
            steps.append(Step(text: "Avolites' manual shows no setting that marks a line wired or wireless." + (groups.map { " The Wired and Wireless groups in \($0) keep the two apart." } ?? "")))
        }
        return steps
    }
}
