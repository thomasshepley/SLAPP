// Deck/ProfileStore.swift
import Foundation

/// Saves the active profile as JSON in Application Support. iCloud Drive
/// export/import is M8.
struct ProfileStore {
    let directory: URL

    init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let support = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                         appropriateFor: nil, create: true))
                ?? FileManager.default.temporaryDirectory
            self.directory = support.appendingPathComponent("Profiles", isDirectory: true)
        }
    }

    var activeProfileURL: URL {
        directory.appendingPathComponent("active-profile.json")
    }

    /// A copy of a saved layout this TitanDeck couldn't read all of (an older
    /// app after a newer one), as the next save would write over it.
    var keptProfileURL: URL {
        directory.appendingPathComponent("active-profile-kept.json")
    }

    func load() -> DeckProfile? {
        guard let data = try? Data(contentsOf: activeProfileURL) else { return nil }
        do {
            let read = try ProfileCoding.read(data)
            if read.reading.losesSomething { keep(data) }
            return read.profile
        } catch {
            Log.deck("Could not read saved profile, using default: \(error)")
            keep(data)
            return nil
        }
    }

    private func keep(_ data: Data) {
        do {
            try data.write(to: keptProfileURL, options: .atomic)
        } catch {
            Log.deck("Could not keep a copy of the saved profile: \(error)")
        }
    }

    func save(_ profile: DeckProfile) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(profile).write(to: activeProfileURL, options: .atomic)
    }
}
