import Foundation

/// The Console tab's panels.
enum ConsolePanel: String, CaseIterable, Identifiable {
    /// The console's own screen, as it is.
    case screen
    case keys, encoders, playbacks, cues, pools

    var id: Self { self }

    var title: String {
        switch self {
        case .screen: "Screen"
        case .keys: "Keys"
        case .encoders: "Encoders"
        case .playbacks: "Playbacks"
        case .cues: "Cues"
        case .pools: "Pools"
        }
    }

    var symbol: String {
        switch self {
        case .screen: "display"
        case .keys: "keyboard"
        case .encoders: "dial.medium"
        case .playbacks: "slider.vertical.3"
        case .cues: "list.number"
        case .pools: "square.grid.3x2"
        }
    }

    /// What the console has to be asked for while it's showing.
    var parts: Set<ConsolePart> {
        switch self {
        case .screen, .keys, .pools: []
        case .encoders: [.encoders]
        case .playbacks: [.executors, .masters]
        case .cues: [.cues]
        }
    }
}

/// How the Console tab uses its space, by size and shape, never by device.
/// Pure, so it's tested.
enum ConsoleLayout {
    /// The gap down the middle in the two-sided layout, clear of the fold.
    static let foldGap = 40.0
    static let sideWidth = 340.0
    static let stripHeight = 210.0

    enum Arrangement: Equatable {
        /// One panel at a time (a phone, or iPhone Duo folded).
        case single
        /// Two sides with a gap down the middle (iPhone Duo open).
        case halves
        /// The screen with keys beside it and playbacks along the bottom (iPad).
        case desk
    }

    static func arrangement(width: Double, height: Double) -> Arrangement {
        if width >= 980, height >= 600 { return .desk }
        if width >= 640, height >= 420, width > height * 0.9 { return .halves }
        return .single
    }

    /// Panels each side offers.
    static func leading(_ arrangement: Arrangement) -> [ConsolePanel] {
        switch arrangement {
        case .single: ConsolePanel.allCases
        case .halves: [.screen, .playbacks, .cues]
        case .desk: [.screen]
        }
    }

    static func trailing(_ arrangement: Arrangement) -> [ConsolePanel] {
        switch arrangement {
        case .single: []
        case .halves: [.keys, .encoders, .pools]
        case .desk: [.keys, .encoders, .cues, .pools]
        }
    }
}

// MARK: - Hard keys

/// The command keys as a grid six across, the numbers where a console has
/// them. Pure, so it's tested.
enum ConsoleKeypad {
    static let columns = 6

    enum Cell: Equatable, Hashable {
        case key(ConsoleKey, span: Int)
        /// The MA key: held while touched, or tapped to stay down for one key.
        case ma

        var span: Int {
            if case let .key(_, span) = self { return span }
            return 1
        }
    }

    static func rows(_ kind: ConsoleKind) -> [[Cell]] {
        let effects: ConsoleKey = kind == .ma3 ? .phaser : .effect
        let keys: [[ConsoleKey]] = [
            [.highlight, .solo, .freeze, .preview, .blind, .menu],
            [.fixture, .group, .preset, .sequence, .cue, .page],
            [.channel, .macro, .view, .layout, effects, .executor],
            [.store, .update, .edit, .assign, kind == .ma3 ? .time : .label, .goTo],
            [.delete, .copy, .move, .select, .selFix, kind == .ma3 ? .stomp : .time],
            [.up, .down, .previous, .set, .next, .align],
            [.n7, .n8, .n9, .plus, .oops, .esc],
            [.n4, .n5, .n6, .thru, .full, .clear],
            [.n1, .n2, .n3, .minus, .slash],
            [.n0, .dot, .ifKey, .at],
        ]
        var rows = keys.map { $0.map { Cell.key($0, span: 1) } }
        rows[8].append(.ma)
        rows[9].append(.key(.please, span: 2))
        return rows
    }

    /// The rows in one block, or in two side by side (commands, then numbers)
    /// where it's wide but too short for one: a phone on its side.
    static func blocks(_ kind: ConsoleKind, width: Double, height: Double, spacing: Double) -> [[[Cell]]] {
        let rows = rows(kind)
        let needed = Double(rows.count) * 40 + Double(rows.count - 1) * spacing
        guard height < needed, width >= 560 else { return [rows] }
        // The numbers, with the stepping row over them to even the two up.
        return [Array(rows.prefix(5)), Array(rows.dropFirst(5))]
    }

    static func keyHeight(space: Double, rows: Int, spacing: Double) -> Double {
        let fit = (space - Double(rows - 1) * spacing) / Double(rows)
        return min(max(fit, 40), 64)
    }
}

// MARK: - Playbacks

/// The playback section as the console's own hardware has it: columns of
/// executors, so a finger learns where things are. Pure, so it's tested.
enum ConsoleWing {
    struct Row: Equatable {
        /// The row's first executor number less one: 200 for 201, 202...
        var base: Int
        var hasFader: Bool
    }

    /// Top to bottom.
    static func rows(_ kind: ConsoleKind) -> [Row] {
        switch kind {
        case .ma3: [Row(base: 400, hasFader: false), Row(base: 300, hasFader: false),
                    Row(base: 200, hasFader: true), Row(base: 100, hasFader: false)]
        case .ma2: [Row(base: 0, hasFader: true), Row(base: 100, hasFader: false)]
        }
    }

    static let lastColumn = 90

    /// How many columns fit: a console's own 5, 10 or 15 where they do.
    static func columns(width: Double) -> Int {
        let fit = Int((width + 8) / (64 + 8))
        if fit >= 15 { return 15 }
        if fit >= 10 { return 10 }
        return max(4, min(fit, 8)) >= 5 ? 5 : 4
    }

    /// The first column of the bank holding `column`.
    static func bankStart(_ column: Int, columns: Int) -> Int {
        max(0, (min(column, lastColumn) - 1) / columns) * columns + 1
    }

    static func next(_ start: Int, columns: Int, by step: Int) -> Int {
        let last = bankStart(lastColumn, columns: columns)
        return min(max(start + step * columns, 1), last)
    }

    /// The executor whose touch a column's cell is: itself, or a wider one to its left.
    static func item(_ number: Int, in items: [Int: ConsoleExecutors.Item]) -> ConsoleExecutors.Item? {
        if let item = items[number] { return item }
        for back in 1 ... 7 {
            if let item = items[number - back] { return (item.width ?? 1) > back ? item : nil }
        }
        return nil
    }
}

// MARK: - Encoders and faders

/// Turning a finger's travel into encoder clicks. Pure, so it's tested.
struct ConsoleDial {
    /// Points of travel for one click.
    static let pointsPerClick = 9.0

    private var used = 0.0

    /// Whole clicks since the last call, for a drag that has gone `travel` points in all.
    mutating func clicks(travel: Double) -> Int {
        let whole = ((travel - used) / Self.pointsPerClick).rounded(.towardZero)
        used += whole * Self.pointsPerClick
        return Int(whole)
    }
}

/// A fader that moves from where it is, never jumping to the finger.
enum ConsoleFader {
    static func level(from start: Double, travel: Double, height: Double) -> Double {
        guard height > 0 else { return start }
        let moved = start + travel / height * 100
        // The ends are easy to reach exactly.
        if moved > 99 { return 100 }
        if moved < 1 { return 0 }
        return (moved * 2).rounded() / 2
    }
}

/// What the console said about the last command, for the command line bar.
enum ConsoleFeedback {
    static func isError(_ last: String) -> Bool {
        let start = last.prefix(while: { $0 != ":" }).lowercased()
        return ["error", "illegal", "syntax", "unknown", "cannot", "not allowed", "invalid"].contains { start.contains($0) }
    }

    /// "OK: Fixture 1" reads as "Fixture 1".
    static func words(_ last: String) -> String {
        last.hasPrefix("OK: ") ? String(last.dropFirst(4)) : last
    }
}

extension ConsoleEncoders.Slot {
    /// Its value as the console's encoder shows it: percent, or degrees for
    /// an attribute read in real units. `-` when it isn't in the programmer.
    var text: String {
        guard attribute != nil else { return "" }
        guard let value else { return "-" }
        if readout == "Physical", let from, let to, from != to {
            let real = from + value / 100 * (to - from)
            let isAngle = attribute == "Pan" || attribute == "Tilt"
            return MA3Wire.decimal(real, abs(to - from) < 20 ? 2 : 1) + (isAngle ? "\u{B0}" : "")
        }
        return "\(Int(value.rounded()))%"
    }
}

// MARK: - Command lines

/// The command lines behind the app's own buttons, in each console's words.
/// Pure, so it's tested.
enum ConsoleCommands {
    enum Playback { case go, back, pause, off }

    static func playback(_ what: Playback, sequence: Int, on kind: ConsoleKind) -> String {
        let word: String
        switch (what, kind) {
        case (.go, .ma3): word = "Go+"
        case (.go, .ma2): word = "Go"
        case (.back, .ma3): word = "Go-"
        case (.back, .ma2): word = "GoBack"
        case (.pause, _): word = "Pause"
        case (.off, _): word = "Off"
        }
        return "\(word) Sequence \(sequence)"
    }

    /// The page before or after. grandMA2 doesn't say which it's on, so it's
    /// asked for the next one along.
    static func page(_ step: Int, from page: Int) -> String {
        page > 0 ? "Page \(max(1, page + step))" : "Page \(step < 0 ? "-" : "+")"
    }

    static func goTo(cue: String, sequence: Int, on kind: ConsoleKind) -> String {
        kind == .ma3 ? "Goto Sequence \(sequence) Cue \(cue)" : "Goto Cue \(cue) Sequence \(sequence)"
    }

    static func attributeDefault(_ attribute: String) -> String { "Attribute \"\(attribute)\" At Default" }
    static func attributeOff(_ attribute: String) -> String { "Off Attribute \"\(attribute)\"" }

    /// The pools offered, with the console's own names for them.
    struct Pool: Hashable, Identifiable {
        var title: String
        /// What `ConsoleLink.pool` is asked for, and what its items are called.
        var kind: String
        var id: String { kind }
    }

    static func pools(_ kind: ConsoleKind) -> [Pool] {
        let presets = ["Dimmer", "Position", "Gobo", "Colour", "Beam", "Focus", "Control", "Shapers", "Video"]
        var pools = [Pool(title: "Groups", kind: "Group")]
        pools += presets.enumerated().map { Pool(title: $1, kind: "Preset \($0 + 1)") }
        pools.append(Pool(title: "All presets", kind: kind == .ma3 ? "Preset 21" : "Preset 0"))
        pools += [Pool(title: "Sequences", kind: "Sequence"), Pool(title: "Macros", kind: "Macro"), Pool(title: "Views", kind: "View")]
        pools += [kind == .ma3 ? Pool(title: "MAtricks", kind: "MAtricks") : Pool(title: "Effects", kind: "Effect")]
        return pools
    }

    /// "Preset 4" and 5 is "Preset 4.5", "Group" and 5 is "Group 5".
    static func object(_ kind: String, _ number: Int) -> String {
        kind.hasPrefix("Preset ") ? "\(kind).\(number)" : "\(kind) \(number)"
    }

    /// What a tap on a pool does, as on the console: finish the command that's
    /// waiting ("Store", "Fixture 1 At"), or else use the thing tapped.
    static func tap(_ kind: String, _ number: Int, waiting line: String, on console: ConsoleKind) -> String {
        let object = object(kind, number)
        let line = line.trimmingCharacters(in: .whitespaces)
        if !line.isEmpty { return "\(line) \(object)" }
        if kind.hasPrefix("Preset ") { return "At \(object)" }
        switch kind {
        case "Macro": return console == .ma3 ? "Go+ \(object)" : object
        case "Sequence": return "Select \(object)"
        default: return object
        }
    }
}

/// Keeps presses in order without letting old ones through late: a Store and
/// the number after it arrive as pressed, but a Go that has been stuck behind
/// bad Wi-Fi for over a second is dropped, not fired by surprise.
enum ConsolePress {
    static let tooOld: TimeInterval = 1

    /// Whether a request may still go after waiting this long. Letting go of
    /// something always may.
    static func mayGo(_ request: ConsoleRequest, waited: TimeInterval) -> Bool {
        switch request {
        case .executor(_, _, _, down: false), .ma(false): true
        default: waited <= tooOld
        }
    }

    /// Requests in the same line wait for each other; the rest don't.
    static func queue(_ request: ConsoleRequest) -> String {
        switch request {
        case let .executor(page, number, _, _): "executor \(page).\(number)"
        case let .fader(page, number, _, _): "fader \(page).\(number)"
        case .turn: "turn"
        default: "keys"
        }
    }
}
