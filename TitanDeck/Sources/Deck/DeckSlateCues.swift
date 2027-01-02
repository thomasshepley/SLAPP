// Deck/DeckSlateCues.swift
import Foundation

/// The deck's saved slates (Test mode): a key per slate recorded as a Titan
/// cue, newest first. A press changes the stage, so it takes two: the first
/// lights the key and says what the second will do. Pure, so it's tested.
enum DeckSlateCues {
    /// A key that's been pressed once. It remembers what it said it would do,
    /// so a cue that starts or stops in between can't turn a recall into a release.
    struct Armed: Equatable {
        let id: String
        let release: Bool
        let at: Date
    }

    enum Press: Equatable {
        case arm(Armed)
        case go(SlateStore.CueAction)
        /// The same press again (a bounce or a double tap): nothing.
        case ignore
    }

    /// Too soon to be a second thought.
    static let soonest: TimeInterval = 0.4
    /// How long a key stays armed.
    static let window: TimeInterval = 4

    static func press(_ cue: HostSlateCue, armed: Armed?, now: Date) -> Press {
        if let armed, armed.id == cue.id {
            let waited = now.timeIntervalSince(armed.at)
            if waited < soonest { return .ignore }
            if waited <= window { return .go(armed.release ? .release(cue.id) : .recall(cue.id)) }
        }
        return .arm(Armed(id: cue.id, release: cue.isLive, at: now))
    }

    static let armedColour = "#C77700"
    private static let quietColour = "#3A3A3C"

    /// Only cues Titan still has: one that's gone or been recorded over has no key.
    static func page(_ cues: HostSlateCues?, armed: Armed?, keyCount: Int) -> DeckPage {
        let back = max(keyCount - 1, 0)
        let there = (cues?.cues ?? []).filter(\.isThere)
        var keys = there.prefix(back).enumerated().map { slot, cue in
            if let armed, armed.id == cue.id {
                return KeyDefinition(index: slot, label: "\(armed.release ? "RELEASE" : "RECALL")\n\(cue.slate)/\(cue.take)?",
                                     colorHex: armedColour, action: .deckChoice(.slateCue(cue.id)))
            }
            return KeyDefinition(index: slot, label: SlateText.cueKey(cue),
                                 colorHex: cue.isLive ? DeckProfile.goColor : DeckFlow.slateColour,
                                 action: .deckChoice(.slateCue(cue.id)))
        }
        if keys.isEmpty, back > 0 {
            let why = cues == nil ? "Loading..." : cues?.problem != nil ? "Titan isn't\nanswering" : "No slates\nsaved yet"
            keys = [KeyDefinition(index: 0, label: why, colorHex: quietColour)]
        }
        keys.append(KeyDefinition(index: back, label: "BACK", colorHex: DeckCues.backColour, sfSymbol: "arrow.uturn.backward",
                                  action: .deckChoice(.back)))
        return DeckPage(name: "Recall Slate", keys: keys)
    }
}
