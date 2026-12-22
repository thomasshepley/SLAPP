import Foundation

/// One go at the web remote: what to send next, given what's come in and the
/// time. `MA2Link` does the talking. Pure, so it's tested.
///
/// A real console can lock up if it's asked for too much, so there's one
/// question at a time, faders and encoders are merged, and there's a limit on
/// how much goes out each second.
struct MA2Session {
    enum Output: Equatable {
        case send(String)
        case event(ConsoleEvent)
        case ended(MA2Failure)
    }

    private enum Stage { case opening, asking, loggingIn, live, over }

    /// Something to do in turn. Keys and presses never overtake each other.
    private enum Step {
        case key(ConsoleKey)
        case press(MA2Press, down: Bool)
        case ma(down: Bool)
        case command(String)
        /// Something in a pool.
        case tap(pool: String, number: Int)
    }

    private enum Question: Equatable {
        case lights
        case presets(full: Bool)
        case executors(block: Int)
    }

    /// Executors are asked for in blocks (a multiple of 5, as the console wants).
    private struct Block {
        let first: Int
        var due: TimeInterval = 0
        var heard = false
        var numbers: Range<Int> { first..<(first + MA2Session.blockSize) }
    }

    static let blockSize = 30
    static let keepAliveEvery: TimeInterval = 10
    /// The console has this long to let us in.
    static let loginLimit: TimeInterval = 6
    static let silenceLimit: TimeInterval = 6
    static let questionLimit: TimeInterval = 1.5
    /// The gap between fader moves, and between encoder turns.
    static let moveEvery: TimeInterval = 0.04
    /// The gap between questions.
    static let askEvery: TimeInterval = 0.08
    /// How long to wait for the command line to come back after a key.
    static let echoLimit: TimeInterval = 0.4

    let user: String
    let password: String

    private var stage = Stage.opening
    private var started: TimeInterval
    private var number = 0
    private var heard: TimeInterval
    private var saidAlive: TimeInterval = 0
    private var budget: Budget

    private(set) var watched: Set<ConsolePart>
    private var asked: (question: Question, at: TimeInterval)?
    private var lastAsked: TimeInterval = -1
    private var lightsDue: TimeInterval = 0
    private var presetsDue: TimeInterval = 0
    private var needsNames = true
    private var blocks = [1, 31, 61, 101, 131, 161].map { Block(first: $0) }

    private var steps: [Step] = []
    private var faders: [(press: MA2Press, level: Double)] = []
    private var turns: [(attribute: String, amount: Double)] = []
    private var movedFaders: TimeInterval = 0
    private var movedTurns: TimeInterval = 0

    /// Executors that are down, so they can be let go of. The next session
    /// gets the ones a lost one left down.
    private(set) var held: Set<MA2Press>
    /// What was really pressed for what the app asked, as a wide button moves it.
    private var pressed: [MA2Press: MA2Press] = [:]
    private(set) var maDown: Bool

    /// The web remote's own command line, as the console last told us.
    private var line = ""
    /// What's being typed here instead, once there's a word the web remote has no key for.
    private var typed: MA2CommandLine?
    /// Keys the line hasn't come back for, how long to wait, and what it should say.
    private var echoes = 0
    private var echoDue: TimeInterval?
    private var expected = MA2CommandLine()

    private var status: ConsoleStatus
    private var slots: [Int: MA2Slot] = [:]
    private var types: [MA2PresetType] = []
    private var sentStatus: ConsoleStatus?
    private var sentExecutors: ConsoleExecutors?
    private var sentCues: ConsoleCues?
    private var sentMasters: ConsoleMasters?
    private var sentEncoders: ConsoleEncoders?

    init(user: String, password: String, watching: Set<ConsolePart> = [], held: Set<MA2Press> = [], maDown: Bool = false,
         at now: TimeInterval) {
        self.user = user
        self.password = password
        watched = watching
        self.held = held
        self.maDown = maDown
        started = now
        heard = now
        budget = Budget(at: now)
        status = ConsoleStatus(user: user, page: MA2Readings.currentPage)
    }

    var isLive: Bool { stage == .live }

    // MARK: What came in

    mutating func received(_ text: String, at now: TimeInterval) -> [Output] {
        guard stage != .over, let reply = MA2Reply(text) else { return [] }
        heard = now
        if case .session(let number) = reply.kind, number < 0 {
            if stage == .live { return end(.expired) }
            return end(number == -2 ? .full : .remotesOff)
        }
        switch stage {
        case .opening:
            guard case .ready(let app) = reply.kind else { return [] }
            if let app, app != "gma2" { return end(.notMA2(app)) }
            stage = .asking
            return [.send(MA2Request.hello())]
        case .asking:
            guard case .session(let number) = reply.kind, number > 0 else { return [] }
            self.number = number
            stage = .loggingIn
            return [.send(MA2Request.login(user: user, password: password, session: number))]
        case .loggingIn:
            guard case .login(let worked) = reply.kind else { return [] }
            guard worked else { return [.send(MA2Request.close(session: number))] + end(.login(user)) }
            return begin(at: now)
        case .live:
            return digest(reply, at: now) + pump(at: now)
        case .over:
            return []
        }
    }

    private mutating func begin(at now: TimeInterval) -> [Output] {
        stage = .live
        saidAlive = now
        // Let go of whatever the last session left down.
        for press in held.sorted(by: { $0.number < $1.number }) { steps.append(.press(press, down: false)) }
        if maDown { steps.append(.ma(down: false)) }
        return [.event(.state(.connected))] + news() + pump(at: now)
    }

    private mutating func digest(_ reply: MA2Reply, at now: TimeInterval) -> [Output] {
        if let line = reply.line {
            self.line = MA2CommandLine.clean(line)
            echoes = max(echoes - 1, 0)
            if echoes == 0 { echoDue = nil }
        }
        if reply.denied { status.last = "The console says \(user) isn't allowed to do that." }

        switch reply.kind {
        case .session(let number):
            if number > 0 { self.number = number }
        case .lights(let lights):
            status.highlight = lights["high"].map { $0 != "0" }
            status.solo = lights["solo"].map { $0 != "0" }
            if asked?.question == .lights { asked = nil }
        case .presetTypes(let new):
            let full = asked?.question == .presets(full: true)
            guard full || asked?.question == .presets(full: false) else { break }
            asked = nil
            if full {
                types = new
                needsNames = false
            } else if let merged = MA2PresetType.merge(new, names: types) {
                types = merged
            } else {
                needsNames = true
                presetsDue = now
            }
        case .executors(_, _, let new):
            guard case .executors(let index)? = asked?.question,
                  new.allSatisfy({ blocks[index].numbers.contains($0.number) }) else { break }
            asked = nil
            fill(index, with: new, at: now)
        case .ready, .login, .other:
            break
        }
        return news()
    }

    private mutating func fill(_ index: Int, with new: [MA2Slot], at now: TimeInterval) {
        let numbers = blocks[index].numbers
        let before = numbers.compactMap { slots[$0] }.map { [$0.name, $0.kind, $0.object] }
        for number in numbers { slots[number] = nil }
        for slot in new { slots[slot.number] = slot }
        // Another page, by the look of it: read the lot again, empty ones too.
        if blocks[index].heard, before != new.map({ [$0.name, $0.kind, $0.object] }) {
            for other in blocks.indices { blocks[other].due = min(blocks[other].due, now) }
        }
        blocks[index].heard = true
        // Nothing there: no need to look often.
        blocks[index].due = now + (new.allSatisfy(\.isEmpty) ? 2 : 0.25)
    }

    /// What's changed since the app was last told, for the parts it's showing.
    private mutating func news() -> [Output] {
        var out: [Output] = []
        status.line = typed?.text ?? line
        status.ma = maDown
        if status != sentStatus {
            sentStatus = status
            out.append(.event(.status(status)))
        }
        if watched.contains(.executors), blocks.contains(where: \.heard) {
            let new = MA2Readings.executors(slots)
            if new != sentExecutors { sentExecutors = new; out.append(.event(.executors(new))) }
        }
        if watched.contains(.cues), blocks.allSatisfy(\.heard) {
            let new = MA2Readings.cues(slots.values.filter { $0.selected && !$0.isEmpty }.min { $0.number < $1.number })
            if new != sentCues { sentCues = new; out.append(.event(.cues(new))) }
        }
        if watched.contains(.masters), blocks.allSatisfy(\.heard) {
            let new = MA2Readings.masters(slots)
            if new != sentMasters { sentMasters = new; out.append(.event(.masters(new))) }
        }
        if watched.contains(.encoders), !needsNames {
            let new = MA2Readings.encoders(types)
            if new != sentEncoders { sentEncoders = new; out.append(.event(.encoders(new))) }
        }
        return out
    }

    // MARK: Time passing

    /// Call this often: it's when things are sent.
    mutating func tick(at now: TimeInterval) -> [Output] {
        switch stage {
        case .over:
            return []
        case .live:
            if now - heard > Self.silenceLimit { return end(.lost) }
            return pump(at: now)
        case .opening, .asking, .loggingIn:
            guard now - started > Self.loginLimit else { return [] }
            let failure: MA2Failure = stage == .opening ? .unreachable : .noAnswer
            return close().map(Output.send) + end(failure)
        }
    }

    private mutating func end(_ failure: MA2Failure) -> [Output] {
        stage = .over
        return [.ended(failure)]
    }

    /// Lets go of anything held and frees the session. The last things to send.
    mutating func close() -> [String] {
        defer { stage = .over }
        guard stage == .live || stage == .loggingIn else { return [] }
        var out: [String] = []
        for press in held.sorted(by: { $0.number < $1.number }) {
            out.append(MA2Request.press(press, down: false, line: "", session: number))
        }
        if maDown { out.append(MA2Request.command(MA2Request.hardKey(ConsoleKey.ma2MACode, down: false), session: number)) }
        held = []
        maDown = false
        out.append(MA2Request.close(session: number))
        return out
    }

    private mutating func pump(at now: TimeInterval) -> [Output] {
        var out: [Output] = []
        if now - saidAlive >= Self.keepAliveEvery {
            saidAlive = now
            out.append(.send(MA2Request.keepAlive(session: number)))
        }
        if let due = echoDue, now >= due {
            // No answer to that key, so go by what it should have typed.
            line = expected.text
            echoDue = nil
            echoes = 0
        }
        while let step = steps.first, !mustWait(step) {
            if changesNothing(step) { steps.removeFirst(); continue }
            guard budget.take(at: now) else { break }
            steps.removeFirst()
            // Faders first: this could be a change of page.
            out += moveFaders(faders.count)
            out += run(step, at: now).map(Output.send)
        }
        if now - movedFaders >= Self.moveEvery, !faders.isEmpty {
            movedFaders = now
            while !faders.isEmpty, budget.take(at: now) { out += moveFaders(1) }
        }
        if now - movedTurns >= Self.moveEvery, !turns.isEmpty {
            movedTurns = now
            while let turn = turns.first, budget.take(at: now) {
                turns.removeFirst()
                out.append(.send(MA2Request.turn(attribute: turn.attribute, by: turn.amount, session: number)))
            }
        }
        out += ask(at: now)
        return out + news()
    }

    private mutating func moveFaders(_ count: Int) -> [Output] {
        defer { faders.removeFirst(count) }
        return faders.prefix(count).map {
            .send(MA2Request.fader(number: $0.press.number, page: $0.press.page, level: $0.level, session: number))
        }
    }

    /// One question at a time, the most overdue first.
    private mutating func ask(at now: TimeInterval) -> [Output] {
        if let asked, now - asked.at < Self.questionLimit { return [] }
        guard now - lastAsked >= Self.askEvery else { return [] }
        asked = nil
        var waiting: [(question: Question, due: TimeInterval)] = [(.lights, lightsDue)]
        if watched.contains(.encoders) { waiting.append((.presets(full: needsNames), presetsDue)) }
        if !watched.isDisjoint(with: [.executors, .cues, .masters]) {
            waiting += blocks.indices.map { (Question.executors(block: $0), blocks[$0].due) }
        }
        guard let next = waiting.filter({ $0.due <= now }).min(by: { $0.due < $1.due }), budget.take(at: now) else { return [] }
        asked = (next.question, now)
        lastAsked = now
        switch next.question {
        case .lights:
            // Asked for now and then even when nothing's shown, to know the console's still there.
            lightsDue = now + (watched.contains(.status) ? 1 : 2)
            return [.send(MA2Request.lights(session: number))]
        case .presets(let full):
            presetsDue = now + 0.4
            return [.send(MA2Request.presetTypes(full: full, session: number))]
        case .executors(let block):
            blocks[block].due = now + 0.25
            return [.send(MA2Request.executors(first: blocks[block].first, count: Self.blockSize, page: nil, session: number))]
        }
    }

    // MARK: What the app asks for

    mutating func request(_ request: ConsoleRequest, at now: TimeInterval) throws -> [Output] {
        if case .watch(let parts) = request {
            watch(parts, at: now)
            return isLive ? pump(at: now) : []
        }
        guard isLive else { throw ConsoleError("Not connected to the console yet.") }
        switch request {
        case .command(let command):
            let command = command.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !command.isEmpty else { return [] }
            steps.append(.command(command))
        case .key(let key):
            guard key.ma2Name != nil || key.ma2Word != nil || key.ma2Code != nil else { throw key.ma2Missing }
            steps.append(.key(key))
        case .tap(let pool, let number):
            steps.append(.tap(pool: pool, number: number))
        case .ma(let down):
            steps.append(.ma(down: down))
        case .executor(let page, let number, let button, let down):
            var wanted = try press(page: page, number: number)
            wanted.button = button
            let press = down ? lead(wanted) : pressed[wanted] ?? wanted
            pressed[wanted] = down ? press : nil
            steps.append(.press(press, down: down))
        case .fader(let page, let number, _, let level):
            let press = try press(page: page, number: number)
            guard number <= 90 else { throw ConsoleError("Executor \(number) is a button, it has no fader.") }
            guard level.isFinite else { return [] }
            let level = min(max(level, 0), 100) / 100
            if let index = faders.firstIndex(where: { $0.press == press }) {
                faders[index].level = level
            } else {
                faders.append((press, level))
            }
        case .encoderBank(let bank, let page):
            guard let command = MA2Readings.bankCommand(types, bank: bank, page: page) else {
                throw ConsoleError("The console hasn't got that encoder page now.")
            }
            steps.append(.command(command))
            presetsDue = now + 0.1
        case .turn(let attribute, let clicks, let fine):
            guard clicks.isFinite, !attribute.isEmpty else { return [] }
            let amount = fine ? clicks / 10 : clicks
            if let index = turns.firstIndex(where: { $0.attribute == attribute }) {
                turns[index].amount += amount
            } else {
                turns.append((attribute, amount))
            }
        case .watch:
            break
        }
        return pump(at: now)
    }

    private mutating func watch(_ parts: Set<ConsolePart>, at now: TimeInterval) {
        let new = parts.subtracting(watched)
        watched = parts
        // Tell the app again what it's just started showing.
        if new.contains(.status) { sentStatus = nil; lightsDue = now }
        if new.contains(.encoders) { sentEncoders = nil; presetsDue = now }
        if new.contains(.executors) { sentExecutors = nil }
        if new.contains(.cues) { sentCues = nil }
        if new.contains(.masters) { sentMasters = nil }
        if !new.isDisjoint(with: [.executors, .cues, .masters]) {
            for index in blocks.indices { blocks[index].due = now }
        }
    }

    private func press(page: Int, number: Int) throws -> MA2Press {
        guard (1...90).contains(number) || (101...190).contains(number) else {
            throw ConsoleError("grandMA2 has no executor \(number). Faders are 1 to 90, buttons 101 to 190.")
        }
        return MA2Press(page: page > 0 ? page : nil, number: number)
    }

    /// A wide button is pressed by its first executor.
    private func lead(_ press: MA2Press) -> MA2Press {
        guard press.number > 100, slots[press.number] == nil, let wide = slots.values.first(where: {
            $0.number > 100 && ($0.number..<($0.number + $0.width)).contains(press.number)
        }) else { return press }
        return MA2Press(page: press.page, number: wide.number)
    }

    /// Down when it's already down, or up when it's up.
    private func changesNothing(_ step: Step) -> Bool {
        switch step {
        case .press(let press, let down): held.contains(press) == down
        case .ma(let down): maDown == down
        case .key, .command, .tap: false
        }
    }

    // MARK: Keys and the command line

    /// Store then a quick tap on an executor: the tap has to wait until the
    /// console's said "Store" is on the line, or it'd fire the executor.
    private func mustWait(_ step: Step) -> Bool {
        guard echoDue != nil else { return false }
        switch step {
        case .press(_, let down): return down
        case .tap: return true
        case .key(let key): return typed == nil && key.ma2Name == nil && key.ma2Word != nil
        case .command, .ma: return false
        }
    }

    private mutating func run(_ step: Step, at now: TimeInterval) -> [String] {
        switch step {
        case .command(let command):
            return letGo(before: command) + [MA2Request.command(command, session: number)]
        case .tap(let pool, let number):
            // Finishes what's typed here or on the web remote's own line.
            let waiting = typed?.text ?? line
            typed = nil
            let command = MA2Readings.tap(pool, number, waiting: waiting)
            return clearRemoteLine(at: now) + [MA2Request.command(command, session: self.number)]
        case .ma(let down):
            maDown = down
            // It takes the second call to stay down.
            let calls = down ? [MA2Request.hardKey(ConsoleKey.ma2MACode, down: true),
                                MA2Request.hardKey(ConsoleKey.ma2MACode, down: true, held: true)]
                : [MA2Request.hardKey(ConsoleKey.ma2MACode, down: false)]
            return calls.map { MA2Request.command($0, session: number) }
        case .press(let press, let down):
            guard down else {
                held.remove(press)
                return [MA2Request.press(press, down: false, line: "", session: number)]
            }
            held.insert(press)
            if let typed {
                self.typed = nil
                return clearRemoteLine(at: now) + [MA2Request.press(press, down: true, line: typed.text, session: number)]
            }
            let line = line
            if !line.isEmpty { expect("", at: now) }
            return [MA2Request.press(press, down: true, line: line, session: number)]
        case .key(let key):
            return run(key, at: now)
        }
    }

    /// A Flash that's down is let go of on "the console's page", so that has to
    /// go before the page changes, or it's stuck on.
    private mutating func letGo(before command: String) -> [String] {
        guard command.lowercased().contains("page") else { return [] }
        let down = held.filter { $0.page == nil }.sorted { ($0.number, $0.button) < ($1.number, $1.button) }
        held.subtract(down)
        return down.map { MA2Request.press($0, down: false, line: "", session: number) }
    }

    private mutating func run(_ key: ConsoleKey, at now: TimeInterval) -> [String] {
        if var typing = typed {
            switch key {
            case .please:
                typed = nil
                return clearRemoteLine(at: now) + letGo(before: typing.text) + [MA2Request.command(typing.text, session: number)]
            case .clear, .esc:
                typed = nil
                return clearRemoteLine(at: now)
            case .oops:
                typing.removeLast()
                typed = typing.isEmpty ? nil : typing
                return typing.isEmpty ? clearRemoteLine(at: now) : []
            default:
                if let word = key.ma2Word {
                    typing.type(word)
                    typed = typing
                    return []
                }
            }
        }
        if let name = key.ma2Name {
            var next = echoDue == nil ? MA2CommandLine(line) : expected
            switch key {
            case .please, .clear, .esc, .full: expect("", at: now)
            case .oops: next.removeLast(); expect(next.text, at: now)
            default: if let word = key.ma2Word { next.type(word); expect(next.text, at: now) }
            }
            return (key == .please ? letGo(before: next.text) : []) + tap(name, submits: key.ma2Submits)
        }
        if let word = key.ma2Word {
            var typing = MA2CommandLine(line)
            typing.type(word)
            typed = typing
            return []
        }
        guard let code = key.ma2Code else { return [] }
        return [true, false].map { MA2Request.command(MA2Request.hardKey(code, down: $0), session: number) }
    }

    private func tap(_ name: String, submits: Bool = false) -> [String] {
        [true, false].map { MA2Request.key(name, down: $0, submits: submits, session: number) }
    }

    /// The words the web remote's own line had are in ours now, so empty it.
    private mutating func clearRemoteLine(at now: TimeInterval) -> [String] {
        guard !line.isEmpty else { return [] }
        line = ""
        expect("", at: now)
        return tap("ESC")
    }

    private mutating func expect(_ line: String, at now: TimeInterval) {
        echoes += 1
        echoDue = now + Self.echoLimit
        expected = MA2CommandLine(line)
    }
}

extension MA2Session {
    /// 30 messages a second at most, with room for a short burst.
    struct Budget {
        static let rate = 30.0
        static let burst = 12.0
        private var left = burst
        private var last: TimeInterval

        init(at now: TimeInterval) { last = now }

        mutating func take(at now: TimeInterval) -> Bool {
            left = min(Self.burst, left + max(now - last, 0) * Self.rate)
            last = now
            guard left >= 1 else { return false }
            left -= 1
            return true
        }
    }
}
