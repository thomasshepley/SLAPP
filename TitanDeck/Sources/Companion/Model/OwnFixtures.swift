// Companion/Model/OwnFixtures.swift
import Combine
import Foundation

/// Lights added on this device, from GDTF files. Kept apart from the app's
/// own, so an update never touches them; `CompanionLibrary.shared` is both.
@MainActor
final class OwnFixtures: ObservableObject {
    static let shared = OwnFixtures(file: file) { CompanionLibrary.use(own: $0) }

    @Published private(set) var fixtures: [Fixture]
    /// Why the last load or save didn't work.
    @Published private(set) var problem: String?

    private let file: URL
    private let changed: ([Fixture]) -> Void

    nonisolated static let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Companion", isDirectory: true).appendingPathComponent("own-fixtures.json")

    init(file: URL, changed: @escaping ([Fixture]) -> Void = { _ in }) {
        self.file = file
        self.changed = changed
        do {
            fixtures = try Self.read(file)
        } catch {
            fixtures = []
            // Kept to one side, so saving over it doesn't lose them.
            let aside = file.deletingPathExtension().appendingPathExtension("unreadable.json")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: file, to: aside)
            problem = "Your own fixtures couldn't be read, so this starts without them."
        }
    }

    /// Empty when there are none yet.
    nonisolated static func read(_ file: URL) throws -> [Fixture] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try JSONDecoder().decode([Fixture].self, from: Data(contentsOf: file))
    }

    /// Adds a light, or replaces the one with its id. What was typed in for
    /// the old one stays where the new one doesn't say.
    func add(_ fixture: Fixture) {
        if let index = fixtures.firstIndex(where: { $0.id == fixture.id }) {
            fixtures[index] = fixture.keeping(fixtures[index])
        } else {
            fixtures.append(fixture)
        }
        save()
    }

    /// Exactly as given, for one that's been edited.
    func update(_ fixture: Fixture) {
        guard let index = fixtures.firstIndex(where: { $0.id == fixture.id }), fixtures[index] != fixture else { return }
        fixtures[index] = fixture
        save()
    }

    func remove(id: String) {
        fixtures.removeAll { $0.id == id }
        save()
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(fixtures).write(to: file, options: .atomic)
            problem = nil
        } catch {
            problem = "Your fixtures couldn't be saved on this device: \(error.localizedDescription)"
        }
        changed(fixtures)
    }
}

extension Fixture {
    /// This one, with the gaps filled from an older copy of it.
    func keeping(_ old: Fixture) -> Fixture {
        var new = self
        new.category = old.category ?? category
        new.weightKg = weightKg ?? old.weightKg
        new.beam = beam ?? old.beam
        if powerW == nil, let watts = old.powerW { new.setPower(watts) }
        if photometry(for: nil)?.luxAt1m == nil, let light = old.photometry(for: nil) { new.photometry[Self.defaultPhotometryKey] = light }
        return new
    }

    mutating func setPower(_ watts: Double?) {
        for index in modes.indices { modes[index].powerW = watts }
    }
}
