// MA/Starter/StarterLua.swift
import Foundation

/// Turns a recipe into the Lua that builds it: for the live link, or as a
/// plugin. The building itself is Resources/MA3/starter.lua; this only writes
/// what to build. Pure, so it's tested.
enum StarterLua {
    /// The three console files, from the app's bundle.
    struct Sources: Equatable {
        var starter: String
        var live: String
        var plugin: String

        static func bundled(in bundle: Bundle = .main) -> Sources? {
            func read(_ name: String) -> String? {
                bundle.url(forResource: name, withExtension: "lua").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            }
            guard let starter = read("starter"), let live = read("starter-live"), let plugin = read("starter-plugin") else { return nil }
            return Sources(starter: starter, live: live, plugin: plugin)
        }
    }

    /// The job's name in `ConsoleJob`, the same as in starter-live.lua.
    static let jobName = "Showfile Starter"

    /// To send over the live link.
    static func live(_ recipe: ShowRecipe, sources: Sources) -> String {
        filled(sources.live, recipe: recipe, starter: sources.starter).split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("--") }
            .joined(separator: "\n")
    }

    /// To put on a USB stick, comments and all.
    static func plugin(_ recipe: ShowRecipe, sources: Sources) -> String {
        filled(sources.plugin, recipe: recipe, starter: sources.starter)
    }

    private static func filled(_ template: String, recipe: ShowRecipe, starter: String) -> String {
        // Line by line, so nothing typed in the app is itself looked at for a
        // place to fill in.
        template.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            switch line {
            case "@STARTER@": starter
            case "local recipe = @RECIPE@": "local recipe = " + table(recipe).lua
            case "local summary = @SUMMARY@": "local summary = " + LuaValue.text(summary(recipe)).lua
            default: String(line)
            }
        }
        .joined(separator: "\n")
    }

    /// "12 Spots, 8 Wash on universes 1, 2 and 5."
    static func summary(_ recipe: ShowRecipe) -> String {
        let lights = recipe.rows.map { "\($0.count) \($0.title)" }.joined(separator: ", ")
        let plan = RigPlan(recipe)
        let numbers = plan.universes.filter { $0.fixtures > 0 }.map { String($0.number) }
        let place = numbers.isEmpty ? "" : " on universe\(numbers.count > 1 ? "s" : "") \(numbers.joined(separator: ", "))"
        if lights.isEmpty, plan.isOnlyUniverses {
            let count = setUp(plan)
            return "No fixtures yet: \(count) universe\(count == 1 ? "" : "s") set up."
        }
        return (lights.isEmpty ? "No fixtures" : lights) + place + "."
    }

    /// The universes the console is told about: the ones with lights on, and
    /// every universe of a band, lights or not.
    static func sent(_ plan: RigPlan) -> [RigPlan.UniverseUse] {
        plan.universes.filter { $0.fixtures > 0 || $0.band != nil }
    }

    /// How many of those get an output: a DMX socket or a network line. The
    /// rest of a band's are only named.
    static func setUp(_ plan: RigPlan) -> Int {
        sent(plan).filter { !$0.settings.isLeftAlone }.count
    }

    // MARK: The recipe as starter.lua reads it

    static func table(_ recipe: ShowRecipe) -> LuaValue {
        let plan = RigPlan(recipe)
        var types: [FixtureCatalogue.TypeQuery] = []
        var rows: [LuaValue] = []
        for (row, planned) in zip(recipe.rows, plan.rows) {
            let query = FixtureCatalogue.query(for: row)
            let index = types.firstIndex(of: query) ?? types.count
            if index == types.count { types.append(query) }
            rows.append(.fields([
                "type": .whole(index + 1),
                "label": .text(row.title),
                "units": .list(planned.units.map(unit)),
            ]))
        }
        let parts = recipe.parts
        return .fields([
            "name": .text(recipe.consoleName),
            "prefix": .text(MAName.clean(recipe.prefix)),
            "missing": .text(recipe.leavesOutMissing ? "skip" : "stop"),
            "types": .list(types.map { type in
                .fields(["maker": .text(type.maker), "model": .text(type.model), "names": .list(type.names.map(LuaValue.text)),
                         "mode": .text(type.mode), "channels": .whole(type.channels),
                         "file": type.file.isEmpty ? nil : .text(type.file)])
            }),
            "rows": .list(rows),
            "universes": .list(sent(plan).map { universe($0.settings, band: $0.band) }),
            "build": build(parts),
            "output": .fields(["live": .bool(recipe.sendsDMX)]),
        ])
    }

    private static func unit(_ unit: RigPlan.Unit) -> LuaValue {
        .fields(["id": .whole(unit.id), "at": .text(unit.dmx), "name": .text(unit.name),
                 "x": .number(unit.x), "y": .number(unit.y), "z": .number(unit.z)])
    }

    private static func universe(_ universe: RigUniverse, band: RigBand?) -> LuaValue {
        .fields(["n": .whole(universe.number), "name": .text(MAName.clean(universe.name)), "link": .text(universe.link.rawValue),
                 "out": .text(universe.network.rawValue), "to": .whole(universe.goesOutAs),
                 "box": universe.box.isEmpty ? nil : .text(MAName.clean(universe.box)),
                 "socket": universe.onSocket ? .bool(true) : nil,
                 "band": band.map { .text($0.title) }])
    }

    private static func build(_ parts: StarterParts) -> LuaValue {
        .fields([
            "patch": .bool(parts.patch),
            "places": .bool(parts.patch && parts.places),
            "groups": parts.anyGroups ? .fields([
                "types": .bool(parts.groupsByKind), "all": .bool(parts.groupOfAll), "oddEven": .bool(parts.oddEven),
                "halves": .bool(parts.halves), "thirds": .bool(parts.thirds), "universes": .bool(parts.groupsByUniverse),
            ]) : nil,
            "presets": parts.anyPresets ? .fields([
                "dimmer": .bool(parts.dimmerPresets), "colour": .bool(parts.colourPresets),
                "position": .bool(parts.positionPresets), "beam": .bool(parts.beamPresets),
            ]) : nil,
            "phasers": .bool(parts.effects),
            "bitmaps": .bool(parts.bitmaps),
            "matricks": .bool(parts.matricks),
            "sequences": .bool(parts.sequences),
            "macros": .bool(parts.macros),
            "layout": .bool(parts.layouts),
            "pages": .bool(parts.page),
            "masters": .bool(parts.page && parts.masters),
            "output": .bool(parts.output),
        ])
    }
}

/// One line of what the console said it did (`log` in starter.lua).
struct StarterLogLine: Equatable, Identifiable {
    enum Kind: String, CaseIterable { case done = "Done", skipped = "Skipped", problem = "Problem", note = "Note" }

    var id: Int
    var kind: Kind
    var text: String

    init(id: Int, line: String) {
        self.id = id
        let hit = Kind.allCases.first { line.hasPrefix($0.rawValue + ": ") }
        kind = hit ?? .note
        text = hit.map { String(line.dropFirst($0.rawValue.count + 2)) } ?? line
    }

    static func lines(_ log: [String]?) -> [StarterLogLine] {
        (log ?? []).enumerated().map { StarterLogLine(id: $0.offset, line: $0.element) }
    }
}
