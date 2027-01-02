// App/DeskHold.swift
import Foundation

/// One Hold for 0%: which lights it took down and the level each had, from
/// the press until the desk has confirmed they're back (0.51.1). Before, only
/// one level was kept, it went to whatever was selected when the key was let
/// go, and it was forgotten before the line was confirmed: lights could stay
/// at 0% with nothing left that knew their level. Pure, so it's tested.
struct DeskHold: Equatable {
    /// The most keys putting the levels back may take (about 6 seconds of typing).
    static let maxRestoreKeys = 96
    /// How long lights that couldn't be put back are still worth putting back
    /// when the hold key is used on others.
    static let owedFor: TimeInterval = 120

    let fixtures: [Int]
    /// What each goes back to (0...1).
    private(set) var levels: [Int: Double]
    /// Goes up each time it's pressed again before the lights are back, so a
    /// return still waiting from the press before does nothing.
    private(set) var generation = 0
    private(set) var releasedAt: Date?
    /// Fading up, or the line that puts the levels back is on its way.
    private(set) var isReturning = false
    /// The press itself was refused, so the lights probably never went down.
    var downRefused = false

    init(fixtures: [Int], levels: [Int: Double]) {
        self.fixtures = fixtures
        self.levels = levels
    }

    /// Let go, and the lights didn't go back: the line was refused.
    var isOwed: Bool { releasedAt != nil && !isReturning }

    /// The level they all go back to, or nil when they differ.
    var uniform: Double? {
        guard let first = fixtures.first.flatMap({ levels[$0] }) else { return nil }
        return Set(levels.values.map(Self.percent)).count == 1 ? first : nil
    }

    func isSame(as selection: [Int]) -> Bool { Set(fixtures) == Set(selection) }

    func isWorthReturning(now: Date = Date()) -> Bool {
        releasedAt.map { now.timeIntervalSince($0) < Self.owedFor } ?? true
    }

    mutating func pressAgain() {
        generation += 1
        releasedAt = nil
        isReturning = false
        downRefused = false
    }

    mutating func letGo(now: Date = Date()) {
        releasedAt = releasedAt ?? now
        isReturning = true
    }

    mutating func returnFailed() { isReturning = false }

    /// A level set on some of the lights meanwhile is the one they go back to.
    mutating func set(_ level: Double, for changed: [Int]) {
        for fixture in changed where levels[fixture] != nil { levels[fixture] = level }
    }

    enum Problem: Error, Equatable {
        case unknownLevel
        /// So many different levels that putting them back would take too long.
        case tooManyLevels
    }

    /// The level each fixture goes back to. Readings within 1.5% of each
    /// other are one level; one that isn't known is taken to match the rest
    /// when the rest all agree, and is refused when they don't.
    static func levels(for fixtures: [Int], known: (Int) -> Double?) -> Result<[Int: Double], Problem> {
        let readings = fixtures.map(known)
        let found = readings.compactMap { $0 }
        guard let first = found.first, let low = found.min(), let high = found.max() else { return .failure(.unknownLevel) }
        if high - low <= 0.015 {
            return .success(Dictionary(fixtures.map { ($0, first) }, uniquingKeysWith: { first, _ in first }))
        }
        guard found.count == fixtures.count else { return .failure(.unknownLevel) }
        let levels = Dictionary(zip(fixtures, found), uniquingKeysWith: { first, _ in first })
        let keys = DeskHold(fixtures: fixtures, levels: levels).returnLines(selected: fixtures).reduce(0) { $0 + $1.keys.count }
        return keys <= maxRestoreKeys ? .success(levels) : .failure(.tooManyLevels)
    }

    /// A line that puts some of the lights back.
    struct Line: Equatable {
        /// The fixtures it selects by number; nil when it acts on the selection as it is.
        var selects: [Int]?
        var keys: [String]
    }

    /// What to type to put the lights back, with `selected` selected on the
    /// desk: just the level when that's these lights at one level, else each
    /// level with its fixtures named. The caller then puts `selected` back.
    func returnLines(selected: [Int]) -> [Line] {
        if isSame(as: selected), let uniform { return [Line(selects: nil, keys: DeskKeys.level(uniform * 100))] }
        let groups = Dictionary(grouping: fixtures.filter { levels[$0] != nil }, by: { Self.percent(levels[$0] ?? 0) })
        return groups.sorted { $0.key < $1.key }.map { percent, members in
            Line(selects: members, keys: DeskKeys.selecting(members).dropLast() + DeskKeys.level(Double(percent)))
        }
    }

    private static func percent(_ level: Double) -> Int { Int((min(max(level, 0), 1) * 100).rounded()) }
}

/// Levels on their way to the desk (0.51.1): pressed, but not confirmed yet.
/// The next key works from them, and one that's refused is simply taken out
/// again. Before, a level was remembered as if it had landed, so pressing a
/// refused +10 again went up by 20. Pure, so it's tested.
struct PendingLevels: Equatable {
    struct Change: Equatable {
        let id: Int
        let fixtures: [Int]
        let level: Double
    }

    private(set) var changes: [Change] = []
    private var nextID = 0

    mutating func add(_ level: Double, for fixtures: [Int]) -> Int {
        nextID += 1
        changes.append(Change(id: nextID, fixtures: fixtures, level: level))
        return nextID
    }

    /// Answered: gone from here either way. The caller keeps it if it landed.
    @discardableResult
    mutating func answered(_ id: Int) -> Change? {
        guard let index = changes.firstIndex(where: { $0.id == id }) else { return nil }
        return changes.remove(at: index)
    }

    /// The newest level on its way to this fixture.
    func level(of fixture: Int) -> Double? {
        changes.last { $0.fixtures.contains(fixture) }?.level
    }
}

/// Tells the desk's own selection changes from the deck's coming back late
/// (0.51.1). CITP answers a moment behind, so after "101 Enter", "102 Enter"
/// it says 101 and then 102, and the deck went back to 101 in between: a nudge
/// then used the wrong light's level. Pure, so it's tested.
struct SelectionEchoes: Equatable {
    static let window: TimeInterval = 3

    private struct Sent: Equatable {
        let id: Int
        let fixtures: Set<Int>
        var at: Date
        var landed = false
        /// Only on the way to putting something back: never the selection that counts.
        let passing: Bool
    }

    private var sent: [Sent] = []
    private var nextID = 0

    /// The deck is about to select these on the desk (none: a clear).
    mutating func expect(_ fixtures: [Int], passing: Bool = false, now: Date = Date()) -> Int {
        nextID += 1
        sent.append(Sent(id: nextID, fixtures: Set(fixtures), at: now, passing: passing))
        return nextID
    }

    mutating func landed(_ id: Int, now: Date = Date()) {
        guard let index = sent.firstIndex(where: { $0.id == id }) else { return }
        sent[index].landed = true
        sent[index].at = now
    }

    mutating func failed(_ id: Int) { sent.removeAll { $0.id == id } }

    /// Something the deck selects is still on its way.
    var isWaiting: Bool { sent.contains { !$0.landed } }

    /// Nothing newer has been selected from the deck.
    func isLatest(_ id: Int) -> Bool { sent.last { !$0.passing }?.id == id }

    /// The desk says it has `reported` selected, but that's an earlier one of
    /// the deck's own and a newer one is on its way.
    mutating func isStale(_ reported: [Int], now: Date = Date()) -> Bool {
        sent.removeAll { $0.landed && now.timeIntervalSince($0.at) > Self.window }
        let reported = Set(reported)
        let latest = sent.last { !$0.passing }
        if latest?.fixtures == reported { return false }
        return sent.contains { $0.id != latest?.id && $0.fixtures == reported }
    }
}
