// MA/Starter/FixtureCatalogue.swift
import Foundation

/// Between the app's fixture library and the console's: what a light is
/// called on each, and how the console should go about finding it. The console
/// looks for a type already in the show, then among the GDTFs imported on it,
/// then in the grandMA3 and grandMA2 libraries it comes with (starter.lua).
/// It compares names without spaces, dashes or capitals. Pure, so it's tested.
enum FixtureCatalogue {
    /// A light as the console should look for it.
    struct TypeQuery: Hashable {
        var maker: String
        var model: String
        /// Other names it may go by.
        var names: [String]
        var mode: String
        var channels: Int
        var file: String
    }

    /// A new row for a light from the app's library. Lights that only take a
    /// dimmer channel are patched as the console's own Dimmer.
    static func row(_ fixture: Fixture, mode: FixtureMode? = nil, count: Int = 1, firstID: Int = 101, universe: Int = 1) -> RigRow {
        let mode = mode ?? suggestedMode(fixture)
        var row = RigRow(maker: fixture.manufacturer, model: fixture.model, mode: mode?.name ?? "",
                         channels: mode?.channelCount ?? 1, label: label(for: fixture))
        row.fixtureID = fixture.id
        row.count = count
        row.firstID = firstID
        row.universe = universe
        return row
    }

    /// The smallest mode that does everything the light can: the most kinds of
    /// control, then the fewest channels, leaving out ones driven by the pixel.
    static func suggestedMode(_ fixture: Fixture) -> FixtureMode? {
        func kinds(_ mode: FixtureMode) -> Int {
            Set(mode.channels.map(\.attribute).filter { $0 != .control && $0 != .other }).count
        }
        let plain = fixture.modes.filter { ($0.repeatCells ?? 1) <= 1 && $0.channels.allSatisfy { $0.cell == nil } }
        return (plain.isEmpty ? fixture.modes : plain).min {
            (-kinds($0), $0.channelCount) < (-kinds($1), $1.channelCount)
        }
    }

    /// "Spots", "Tubes": something short for groups to be named by.
    static func label(for fixture: Fixture) -> String {
        let category = (fixture.category ?? "").lowercased()
        let words: [(String, String)] = [
            ("strobe", "Strobes"), ("moving head wash", "Wash"), ("beam", "Beams"), ("moving head", "Spots"),
            ("tube", "Tubes"), ("batten", "Battens"), ("par", "Pars"), ("panel", "Panels"), ("mat", "Mats"),
            ("softlight", "Softs"), ("fresnel", "Fresnels"), ("profile", "Profiles"), ("bulb", "Bulbs"), ("spot", "Spots"),
        ]
        // "par" as a word: not "sparkle".
        let parts = category.split { !$0.isLetter }.joined(separator: " ")
        let hit = words.first { word in " \(parts) ".contains(" \(word.0) ") }
        return hit?.1 ?? MAName.clean(fixture.model)
    }

    /// One channel, and that's intensity: it's on a dimmer.
    static func isDimmer(_ row: RigRow) -> Bool {
        row.channels == 1 && loose(row.mode).contains("dimmer")
    }

    static func query(for row: RigRow) -> TypeQuery {
        if isDimmer(row) && row.file.isEmpty {
            return TypeQuery(maker: "Generic", model: "Dimmer", names: ["Generic Dimmer", "Dimmer 8 bit", "Dimmer 8bit"], mode: "Mode 0", channels: 1, file: "")
        }
        return TypeQuery(maker: ascii(row.maker), model: ascii(row.model), names: names(maker: row.maker, model: row.model),
                         mode: ascii(row.mode), channels: row.channels, file: row.file.trimmingCharacters(in: .whitespaces))
    }

    /// Other ways a library might write the model: without what's in
    /// brackets, without the maker's name repeated, or with it in front.
    static func names(maker: String, model: String) -> [String] {
        let maker = ascii(maker), model = ascii(model)
        var out: [String] = []
        func add(_ name: String) {
            let name = name.split(separator: " ").joined(separator: " ")
            if !name.isEmpty, loose(name) != loose(model), !out.contains(where: { loose($0) == loose(name) }) { out.append(name) }
        }
        let bare = model.replacingOccurrences(of: #"\s*\([^)]*\)"#, with: "", options: .regularExpression)
        let inside = model.replacingOccurrences(of: #"[()]"#, with: " ", options: .regularExpression)
        for name in [bare, inside] {
            add(name)
            if !maker.isEmpty, name.lowercased().hasPrefix(maker.lowercased() + " ") { add(String(name.dropFirst(maker.count))) }
        }
        add("\(maker) \(bare)")
        // The libraries have Robe's by their full names: Robin MegaPointe.
        if loose(maker) == "robe" {
            if bare.lowercased().hasPrefix("robin ") { add(String(bare.dropFirst(6))) } else { add("Robin \(bare)") }
        }
        return out
    }

    /// As the console compares names: letters and numbers only.
    static func loose(_ text: String) -> String {
        String(ascii(text).lowercased().unicodeScalars.filter { $0.isASCII && CharacterSet.alphanumerics.contains($0) })
    }

    /// Without accents, as fixture libraries' file names are.
    static func ascii(_ text: String) -> String {
        text.folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US_POSIX"))
    }
}
