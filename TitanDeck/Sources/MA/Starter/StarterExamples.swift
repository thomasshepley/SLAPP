// MA/Starter/StarterExamples.swift
import Foundation

/// Rigs to start from, made of lights in the app's library.
enum StarterExample: String, CaseIterable, Identifiable {
    case liveMusic, studio, film

    var id: Self { self }

    var title: String {
        switch self {
        case .liveMusic: "Live music"
        case .studio: "TV studio"
        case .film: "Film set"
        }
    }

    var detail: String {
        switch self {
        case .liveMusic: "Spots, wash and strobes on copper"
        case .studio: "Soft panels, profiles and a few moving lights"
        case .film: "Sky panels on copper, tubes on wireless"
        }
    }

    var symbol: String {
        switch self {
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
        case .liveMusic:
            [Line(fixture: "fx-robe-megapointe", label: "Spots", count: 12, universe: 1, width: 12, upstage: 6, height: 7),
             Line(fixture: "fx-martin-mac-aura-xb", label: "Wash", count: 12, universe: 2, width: 12, upstage: 3, height: 7),
             Line(fixture: "fx-glp-jdc1", label: "Strobes", count: 6, universe: 3, width: 10, upstage: 8, height: 2)]
        case .studio:
            [Line(fixture: "fx-arri-skypanel-s60c", label: "Softs", count: 8, universe: 1, width: 10, upstage: 1, height: 5),
             Line(fixture: "fx-etc-source-four-led-s2-lustr", label: "Profiles", count: 10, universe: 2, width: 12, upstage: 0, height: 5),
             Line(fixture: "fx-robe-esprite", label: "Spots", count: 6, universe: 3, width: 10, upstage: 6, height: 5)]
        case .film:
            [Line(fixture: "fx-arri-skypanel-s60c", label: "Softs", count: 6, universe: 1, width: 8, upstage: 2, height: 4),
             Line(fixture: "fx-astera-titan-tube", label: "Tubes", count: 8, universe: 5, width: 6, upstage: 5, height: 2)]
        }
    }

    func recipe(from library: FixtureLibrary) -> ShowRecipe {
        var recipe = ShowRecipe(name: title)
        for line in lines {
            guard let fixture = library.fixture(id: line.fixture) else { continue }
            var row = FixtureCatalogue.row(fixture, count: line.count, firstID: recipe.nextID, universe: line.universe)
            row.label = line.label
            row.width = line.width
            row.upstage = line.upstage
            row.height = line.height
            recipe.add(row)
            if self == .film, line.universe == 5, let i = recipe.universes.firstIndex(where: { $0.number == 5 }) {
                recipe.universes[i].link = .wireless
                recipe.universes[i].box = "CRMX transmitter"
            }
        }
        recipe.adopt(RigPlan(recipe))
        return recipe
    }
}
