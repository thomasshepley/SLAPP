// MA/Starter/StarterExamples.swift
import Foundation

/// Rigs to start from, made of lights in the app's library. TV & Film is the
/// usual one: its universes are laid out and waiting, and the lights are
/// whatever the job needs.
enum StarterExample: String, CaseIterable, Identifiable {
    case tvFilm, liveMusic, studio, film

    /// The one a new show starts from.
    static let usual = StarterExample.tvFilm

    var id: Self { self }

    var title: String {
        switch self {
        case .tvFilm: "TV & Film"
        case .liveMusic: "Live music"
        case .studio: "TV studio"
        case .film: "Film set"
        }
    }

    var detail: String {
        switch self {
        case .tvFilm: "Universes 1-6 on DMX and sACN, 7-10 on sACN, 11-17 wireless. Add the lights the job needs"
        case .liveMusic: "Spots, wash and strobes, all wired"
        case .studio: "Soft panels, profiles and a few moving lights on the TV & Film universes"
        case .film: "Sky panels on a cable, tubes on wireless, on the TV & Film universes"
        }
    }

    var symbol: String {
        switch self {
        case .tvFilm: "video"
        case .liveMusic: "music.mic"
        case .studio: "tv"
        case .film: "film"
        }
    }

    private struct Line {
        var fixture: String
        var label: String
        var count: Int
        var universe: Int
        var width = 10.0
        var upstage = 0.0
        var height = 6.0
    }

    private var lines: [Line] {
        switch self {
        case .tvFilm:
            []
        case .liveMusic:
            [Line(fixture: "fx-robe-megapointe", label: "Spots", count: 12, universe: 1, width: 12, upstage: 6, height: 7),
             Line(fixture: "fx-martin-mac-aura-xb", label: "Wash", count: 12, universe: 2, width: 12, upstage: 3, height: 7),
             Line(fixture: "fx-glp-jdc1", label: "Strobes", count: 6, universe: 3, width: 10, upstage: 8, height: 2)]
        case .studio:
            [Line(fixture: "fx-arri-skypanel-s60c", label: "Softs", count: 8, universe: 1, width: 10, upstage: 1, height: 5),
             Line(fixture: "fx-etc-source-four-led-s2-lustr", label: "Profiles", count: 10, universe: 2, width: 12, upstage: 0, height: 5),
             Line(fixture: "fx-robe-esprite", label: "Spots", count: 6, universe: 7, width: 10, upstage: 6, height: 5)]
        case .film:
            [Line(fixture: "fx-arri-skypanel-s60c", label: "Softs", count: 6, universe: 1, width: 8, upstage: 2, height: 4),
             Line(fixture: "fx-astera-titan-tube", label: "Tubes", count: 8, universe: 11, width: 6, upstage: 5, height: 2)]
        }
    }

    /// TV, studio and film sets all use the same universes.
    var bands: [RigBand] { self == .liveMusic ? [] : RigBand.tvAndFilm }

    func recipe(from library: FixtureLibrary) -> ShowRecipe {
        var recipe = ShowRecipe(name: title)
        recipe.bands = bands
        recipe.fillBands()
        for line in lines {
            guard let fixture = library.fixture(id: line.fixture) else { continue }
            var row = FixtureCatalogue.row(fixture, count: line.count, firstID: recipe.nextID, universe: line.universe)
            row.label = line.label
            row.width = line.width
            row.upstage = line.upstage
            row.height = line.height
            recipe.add(row)
        }
        recipe.adopt(RigPlan(recipe))
        return recipe
    }
}
