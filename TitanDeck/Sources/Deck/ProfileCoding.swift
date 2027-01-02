// Deck/ProfileCoding.swift
import Foundation

/// What reading a layout turned up besides the layout.
final class ProfileReading {
    static let userInfoKey = CodingUserInfoKey(rawValue: "titandeck.profileReading")!

    /// The format the file says it's in (0 = from before there was a number).
    fileprivate(set) var version = 0
    /// Keys whose action this TitanDeck doesn't know. They're kept, without it.
    var keysWithoutAction = 0

    var isNewer: Bool { version > DeckProfile.currentVersion }
    /// Saving over the file would lose something that's in it.
    var losesSomething: Bool { isNewer || keysWithoutAction > 0 }

    /// For the person, or nil when there's nothing to say.
    var notice: String? {
        guard losesSomething else { return nil }
        let keys = switch keysWithoutAction {
        case 0: "Anything new in it was left out."
        case 1: "1 key does something this TitanDeck doesn't know. It's there, but does nothing."
        default: "\(keysWithoutAction) keys do something this TitanDeck doesn't know. They're there, but do nothing."
        }
        return "This layout is from a newer TitanDeck. \(keys) Update TitanDeck, then import it again."
    }
}

/// JSON in and out for profile export/import, with validation on the way in.
enum ProfileCoding {
    enum ImportError: LocalizedError {
        case unreadable
        case empty

        var errorDescription: String? {
            switch self {
            case .unreadable: return "That file isn't a TitanDeck profile."
            case .empty: return "That profile has no pages."
            }
        }
    }

    static func encode(_ profile: DeckProfile) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(profile)
    }

    /// A layout from JSON, with what couldn't be taken over from it.
    static func read(_ data: Data) throws -> (profile: DeckProfile, reading: ProfileReading) {
        struct Header: Decodable { let version: Int? }
        let reading = ProfileReading()
        reading.version = (try? JSONDecoder().decode(Header.self, from: data))?.version ?? 0
        let decoder = JSONDecoder()
        decoder.userInfo[ProfileReading.userInfoKey] = reading
        return (try decoder.decode(DeckProfile.self, from: data), reading)
    }

    /// Decodes and sanity-checks an imported profile. The result is marked as
    /// hand-made so it's never re-flowed for a different deck size.
    static func decode(_ data: Data) throws -> DeckProfile { try importing(data).profile }

    /// The same, with what to tell the person about it (nil = it all came over).
    static func importing(_ data: Data) throws -> (profile: DeckProfile, notice: String?) {
        guard let file = try? read(data) else { throw ImportError.unreadable }
        var profile = file.profile
        guard !profile.pages.isEmpty else { throw ImportError.empty }
        profile.keyCount = min(max(profile.keyCount, 1), 64)
        for page in profile.pages.indices {
            profile.pages[page].keys.removeAll { $0.index < 0 || $0.index >= profile.keyCount }
        }
        profile.isBuiltInDefault = false
        return (profile, file.reading.notice)
    }
}
