import Foundation

/// The console's hard keys, the same set on grandMA3 and grandMA2 as far as
/// they go. Pure, so it's tested.
enum ConsoleKey: String, CaseIterable, Identifiable {
    // What to work on
    case fixture, channel, group, preset, sequence, cue, executor, page, macro, layout, view, timecode, phaser, effect, world
    // What to do with it
    case store, update, edit, assign, label, delete, copy, move, clone, goTo, time, select, selFix, align, stomp, help, list, menu
    // Numbers and the command line
    case n0, n1, n2, n3, n4, n5, n6, n7, n8, n9, dot, plus, minus, thru, ifKey, at, slash, full, please, clear, oops, esc
    // Stepping
    case up, down, previous, next, set
    // Modes
    case highlight, solo, freeze, preview, blind
    // Playback
    case go, goBack, pause, on, off, goFast, goBackFast, learn

    var id: Self { self }

    /// As printed on the key.
    var title: String {
        switch self {
        case .n0, .n1, .n2, .n3, .n4, .n5, .n6, .n7, .n8, .n9: String(rawValue.dropFirst())
        case .dot: "."
        case .plus: "+"
        case .minus: "-"
        case .ifKey: "If"
        case .slash: "/"
        case .goTo: "Goto"
        case .goFast: ">>>"
        case .goBackFast: "<<<"
        case .go: "Go+"
        case .goBack: "Go-"
        case .previous: "Prev"
        case .selFix: "SelFix"
        case .effect: "Effect"
        default: rawValue.prefix(1).uppercased() + rawValue.dropFirst()
        }
    }

    /// grandMA3's name for it (Enums.VirtualKeyCode), nil where it has no such key.
    var ma3: String? {
        switch self {
        case .n0, .n1, .n2, .n3, .n4, .n5, .n6, .n7, .n8, .n9: "NUM" + rawValue.dropFirst()
        case .ifKey: "IF"
        case .goTo: "GOTO"
        case .goFast: "GOFAST"
        case .goBackFast: "GOBACKFAST"
        case .goBack: "GOBACK"
        case .previous: "PREV"
        case .selFix: "SELFIX"
        case .label, .effect, .world: nil
        default: rawValue.uppercased()
        }
    }

    static func number(_ n: Int) -> ConsoleKey { ConsoleKey(rawValue: "n\(n)") ?? .n0 }
}
