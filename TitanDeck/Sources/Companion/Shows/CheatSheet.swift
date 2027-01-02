// Companion/Shows/CheatSheet.swift
import Foundation

/// What goes on the printed cheat sheet: the show, its universes, every
/// light's address, and what each channel does. `CheatSheetPDF` draws it.
/// Pure, so it's tested.
struct CheatSheet: Equatable {
    /// One kind of light in one mode, and its channels.
    struct Chart: Equatable {
        struct Channel: Equatable {
            /// "3", or "1-2" for a 16-bit one.
            var slots: String
            var label: String
        }

        var title: String
        /// "Mode 89 · 12 channels · 8 lights: 101-108"
        var detail: String
        var channels: [Channel]
        /// Why there aren't any, or what's left out.
        var note: String?
    }

    var title: String
    /// "24 lights · 3 universes · 4,200 W"
    var summary: String
    var notes: String
    /// Said at the top, so nobody addresses a rig from a plan that's wrong.
    var warning: String?
    var universes: [PatchList.Universe]
    var charts: [Chart]

    init(_ recipe: ShowRecipe, plan: RigPlan, library: FixtureLibrary, withCharts: Bool = true) {
        let list = PatchList(recipe, plan: plan)
        title = recipe.name.trimmingCharacters(in: .whitespaces).isEmpty ? "Untitled show" : recipe.name
        notes = recipe.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        universes = list.universes

        let lights = list.lines.count
        let loads = recipe.loads(library)
        let watts = Int(loads.reduce(0) { $0 + $1.watts * Double($1.quantity) })
        let unknown = loads.contains { $0.watts == 0 }
        var parts = [Self.count(lights, "light"), Self.count(universes.count, "universe")]
        if watts > 0 { parts.append("\(unknown ? "at least " : "")\(watts) W") }
        summary = parts.joined(separator: " · ")
        let problems = plan.problems.count
        if problems > 0 {
            warning = "This plan has \(Self.count(problems, "problem")) to sort out, so check it in TitanDeck before using these addresses. \(plan.problems[0].text)"
        }

        charts = []
        guard withCharts else { return }
        struct Kind: Hashable { var maker, model, mode: String; var channels: Int }
        var order: [Kind] = []
        var rows: [Kind: [RigRow]] = [:]
        for row in recipe.rows {
            let kind = Kind(maker: row.maker, model: row.model, mode: row.mode, channels: row.channels)
            if rows[kind] == nil { order.append(kind) }
            rows[kind, default: []].append(row)
        }
        charts = order.map { kind in
            let rows = rows[kind]!
            let mode = rows.lazy.compactMap(\.fixtureID).compactMap(library.fixture(id:)).first?.modes.first { $0.name == kind.mode }
            let lights = rows.reduce(0) { $0 + $1.count }
            let ids = rows.sorted { $0.firstID < $1.firstID }.map(\.idRange).joined(separator: ", ")
            let detail = [mode?.title ?? kind.mode, Self.count(kind.channels, "channel"), "\(Self.count(lights, "light")): \(ids)"]
            let (channels, note) = Self.channels(mode, kind.channels)
            return Chart(title: [kind.maker, kind.model].filter { !$0.isEmpty }.joined(separator: " "),
                         detail: detail.filter { !$0.isEmpty }.joined(separator: " · "), channels: channels, note: note)
        }
    }

    /// A pixel light's first cell stands for all of them.
    private static func channels(_ mode: FixtureMode?, _ footprint: Int) -> ([Chart.Channel], String?) {
        guard let mode, !mode.channels.isEmpty else { return ([], "No channel list: this light or mode isn't in TitanDeck's library.") }
        guard mode.channelCount == footprint else { return ([], "No channel list: the library has this mode with \(mode.channelCount) channels.") }
        let cells = max(mode.repeatCells ?? 1, mode.channels.compactMap(\.cell).max() ?? 1)
        let shown = mode.channels.filter { ($0.cell ?? 1) == 1 }.sorted { $0.offset < $1.offset }
        let list = shown.map { channel in
            let first = channel.offset + 1, last = channel.offset + channel.slotCount
            return Chart.Channel(slots: first == last ? "\(first)" : "\(first)-\(last)", label: channel.label)
        }
        return (list, cells > 1 ? "Only the first of \(cells) cells is listed." : nil)
    }

    static func count(_ number: Int, _ word: String) -> String { "\(number) \(word)\(number == 1 ? "" : "s")" }
}
