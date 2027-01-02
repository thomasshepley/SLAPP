// Companion/Shows/PatchList.swift
import Foundation

/// A show's plan as one line for every light, in address order: what the
/// patch sheet shows, and what goes in the CSV. Pure, so it's tested.
struct PatchList: Equatable {
    struct Line: Equatable, Identifiable {
        var id: Int
        var name: String
        var maker: String
        var model: String
        var mode: String
        var channels: Int
        var universe: Int
        var address: Int

        var type: String { [maker, model].filter { !$0.isEmpty }.joined(separator: " ") }
        var dmx: String { RigPlan.dmx(universe, address) }
        /// Counted on from universe 1, channel 1.
        var absolute: Int { (universe - 1) * 512 + address }
    }

    struct Universe: Equatable, Identifiable {
        var use: RigPlan.UniverseUse
        var lines: [Line]
        var id: Int { use.number }

        /// "Universe 11 · FOH truss"
        var title: String {
            let name = use.settings.name.isEmpty ? use.band?.title ?? "" : use.settings.name
            return "Universe \(use.number)" + (name.isEmpty ? "" : " · \(name)")
        }

        /// "Wireless · sACN 11 · CRMX transmitter"
        var detail: String {
            ([use.settings.link.title, use.settings.outputTitle] + (use.settings.box.isEmpty ? [] : [use.settings.box])).joined(separator: " · ")
        }
    }

    /// Only the universes with lights on.
    var universes: [Universe]
    var lines: [Line] { universes.flatMap(\.lines) }

    init(_ recipe: ShowRecipe, plan: RigPlan) {
        var lines: [Line] = []
        for (row, placed) in zip(recipe.rows, plan.rows) {
            lines += placed.units.map {
                Line(id: $0.id, name: $0.name, maker: row.maker, model: row.model, mode: row.mode,
                     channels: row.channels, universe: $0.universe, address: $0.address)
            }
        }
        let byUniverse = Dictionary(grouping: lines, by: \.universe)
        universes = plan.universes.compactMap { use in
            byUniverse[use.number].map { Universe(use: use, lines: $0.sorted { ($0.address, $0.id) < ($1.address, $1.id) }) }
        }
    }

    /// The old lighting companion's columns, for a spreadsheet.
    var csv: String {
        let header = ["FID", "Label", "Manufacturer", "Model", "Mode", "Footprint", "Universe", "Address", "Universe.Address", "Absolute"]
        let rows = lines.map {
            ["\($0.id)", $0.name, $0.maker, $0.model, $0.mode, "\($0.channels)", "\($0.universe)", "\($0.address)", $0.dmx, "\($0.absolute)"]
        }
        return ([header] + rows).map { $0.map(Self.cell).joined(separator: ",") + "\r\n" }.joined()
    }

    /// Quoted where it has to be, and never read as a formula.
    static func cell(_ text: String) -> String {
        let safe = text.first.map { "=+-@\t".contains($0) } == true ? "'" + text : text
        guard safe.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) else { return safe }
        return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
