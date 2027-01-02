// MA/Starter/ShowRecipeStore.swift
import Combine
import Foundation

/// The recipes, one per show, kept on this device.
@MainActor
final class ShowRecipeStore: ObservableObject {
    /// The one everything uses: the Showfile Starter and the Companion's Shows
    /// are two ways into the same list, so they mustn't each keep a copy.
    static let shared = ShowRecipeStore()

    @Published private(set) var recipes: [ShowRecipe] = []
    @Published var selectedID: UUID? { didSet { if selectedID != oldValue { save() } } }
    /// Why the last save or load didn't work.
    @Published private(set) var problem: String?

    private struct Saved: Codable {
        var recipes: [ShowRecipe]
        var selected: UUID?
    }

    private let file: URL

    init(file: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Showfile Starter", isDirectory: true).appendingPathComponent("recipes.json")) {
        self.file = file
        load()
    }

    /// The one being worked on. Setting it saves it.
    var selected: ShowRecipe? {
        get { recipes.first { $0.id == selectedID } }
        set {
            guard let newValue, let index = recipes.firstIndex(where: { $0.id == newValue.id }) else { return }
            guard recipes[index] != newValue else { return }
            recipes[index] = newValue
            save()
        }
    }

    func add(_ recipe: ShowRecipe) {
        var recipe = recipe
        recipe.name = freeName(recipe.name)
        recipes.append(recipe)
        selectedID = recipe.id
        save()
    }

    func duplicate(_ recipe: ShowRecipe) {
        add(recipe.copy(named: recipe.name))
    }

    func delete(_ recipe: ShowRecipe) {
        recipes.removeAll { $0.id == recipe.id }
        if selectedID == recipe.id { selectedID = recipes.last?.id }
        save()
    }

    /// "Tour", "Tour 2", "Tour 3".
    func freeName(_ name: String) -> String {
        let taken = Set(recipes.map { $0.name.lowercased() })
        guard taken.contains(name.lowercased()) else { return name }
        return (2...).lazy.map { "\(name) \($0)" }.first { !taken.contains($0.lowercased()) } ?? name
    }

    // MARK: On disk

    private func load() {
        guard let data = try? Data(contentsOf: file) else { return }
        do {
            let saved = try JSONDecoder().decode(Saved.self, from: data)
            recipes = saved.recipes
            selectedID = saved.recipes.contains { $0.id == saved.selected } ? saved.selected : saved.recipes.last?.id
        } catch {
            // Kept to one side, so saving over it doesn't lose the shows in it.
            let aside = file.deletingPathExtension().appendingPathExtension("unreadable.json")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: file, to: aside)
            problem = "The saved shows couldn't be read, so this starts empty."
        }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(Saved(recipes: recipes, selected: selectedID)).write(to: file, options: .atomic)
            problem = nil
        } catch {
            problem = "This show couldn't be saved on this device: \(error.localizedDescription)"
        }
    }
}
