import Foundation

/// How each key is pressed on a grandMA2. Most are keys of its web remote.
/// Some keywords have no web remote key, so they're typed. Blind, Freeze and
/// the like are only on the console itself, reached through its Lua by code.
extension ConsoleKey {
    /// The web remote's name for it (from MIDIMonster and gMA2PiControl).
    var ma2Name: String? {
        switch self {
        case .n0, .n1, .n2, .n3, .n4, .n5, .n6, .n7, .n8, .n9: String(rawValue.dropFirst())
        case .dot: "PUNKT"
        case .ifKey: "IF"
        case .please: "ENTER"
        case .highlight: "HIGH"
        case .sequence: "SEQU"
        case .executor: "EXEC"
        case .goTo: "GOTO"
        case .previous: "PREV"
        case .go: "GO_PLUS"
        case .goBack: "GO_MINUS"
        case .fixture, .group, .preset, .cue, .page, .macro, .store, .update, .edit, .assign, .label, .delete,
             .copy, .time, .select, .plus, .minus, .thru, .at, .full, .clear, .oops, .esc, .up, .down, .next, .set,
             .solo, .pause, .on, .off:
            rawValue.uppercased()
        default: nil
        }
    }

    /// What it types on the command line, nil if it does something else.
    var ma2Word: String? {
        switch self {
        case .n0, .n1, .n2, .n3, .n4, .n5, .n6, .n7, .n8, .n9, .dot, .plus, .minus, .slash: title
        case .ifKey: "If"
        case .selFix: "SelFix"
        case .time: "Fade"
        case .go: "Go"
        case .goBack: "GoBack"
        case .fixture, .channel, .group, .preset, .sequence, .cue, .executor, .page, .macro, .layout, .view, .timecode,
             .effect, .world, .store, .update, .edit, .assign, .label, .delete, .copy, .move, .clone, .goTo, .select,
             .stomp, .thru, .at, .full, .pause, .on, .off:
            title
        default: nil
        }
    }

    /// The console's own key code, for `gma.canbus.hardkey` (from Companion's
    /// grandMA2 module). Only for keys that don't type a word.
    var ma2Code: Int? {
        switch self {
        case .list: 32
        case .goBackFast: 47
        case .learn: 48
        case .goFast: 49
        case .blind: 60
        case .freeze: 61
        case .preview: 62
        case .align: 64
        case .highlight: 100
        case .solo: 101
        case .up: 107
        case .set: 108
        case .previous: 109
        case .next: 110
        case .down: 111
        case .help: 116
        default: nil
        }
    }

    static let ma2MACode = 68

    /// Keys that run by themselves instead of waiting for Please.
    var ma2Submits: Bool { self == .highlight || self == .solo || self == .set }

    var ma2Missing: ConsoleError { ConsoleError("grandMA2 has no \(title) key.") }
}
