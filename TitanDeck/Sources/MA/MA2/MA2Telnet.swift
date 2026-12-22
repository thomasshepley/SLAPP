import Foundation

/// The console's command line over telnet (port 30000), for when the web
/// remote's off. It runs commands and keys, but there's nothing to see:
/// no executors, faders or encoders. Pure, so it's tested.
struct MA2Telnet {
    enum Output: Equatable {
        case send(Data)
        case event(ConsoleEvent)
        case ended(MA2Failure)
    }

    private enum Stage { case waiting, loggingIn, live, over }

    static let port: UInt16 = 30000
    static let loginLimit: TimeInterval = 6

    let user: String
    let password: String
    /// Why it's come to this, for the screen.
    let why: String

    private var stage = Stage.waiting
    private var started: TimeInterval
    private var raw = Data()
    private var text = ""
    private var typed = MA2CommandLine()
    private var status: ConsoleStatus
    private(set) var maDown = false

    init(user: String, password: String, insteadOf failure: MA2Failure, at now: TimeInterval) {
        self.user = user
        self.password = password
        // Telnet got there, so if the web remote didn't, it's most likely off.
        let reason = failure == .full ? failure : .remotesOff
        why = "Commands and keys only, over telnet. For the rest: \(reason.text)"
        started = now
        status = ConsoleStatus(user: user, last: why, page: MA2Readings.currentPage)
    }

    var isLive: Bool { stage == .live }

    // MARK: What came in

    mutating func received(_ data: Data, at now: TimeInterval) -> [Output] {
        guard stage != .over else { return [] }
        raw.append(data)
        var out: [Output] = []
        let answers = readRaw()
        if !answers.isEmpty { out.append(.send(answers)) }

        let lines = Self.lines(text)
        switch stage {
        case .waiting:
            // The banner says it's logged in as guest first, which isn't us.
            if lines.contains(where: { $0.localizedCaseInsensitiveContains("please login") }) { out += login(at: now) }
        case .loggingIn:
            if lines.contains(where: { $0.lowercased().hasPrefix("logged in as user '\(Self.safe(user).lowercased())'") }) {
                stage = .live
                text = ""
                out += [.event(.state(.connected)), .event(.status(status)),
                        .event(.executors(ConsoleExecutors(page: MA2Readings.currentPage, why: why))),
                        .event(.encoders(ConsoleEncoders(why: why)))]
            } else if lines.contains(where: { $0.localizedCaseInsensitiveContains("no login") || $0.hasPrefix("Error") }) {
                stage = .over
                out.append(.ended(.badLogin))
            }
        case .live:
            // The prompt means the answer's all here.
            guard lines.last?.hasSuffix(">") == true else { break }
            text = ""
            if let last = Self.answer(Array(lines.dropLast())), last != status.last {
                status.last = last
                out.append(.event(.status(status)))
            }
        case .over:
            break
        }
        return out
    }

    mutating func tick(at now: TimeInterval) -> [Output] {
        switch stage {
        case .live, .over: return []
        case .waiting where now - started > 2: return login(at: now)
        case .waiting: return []
        case .loggingIn:
            guard now - started > Self.loginLimit else { return [] }
            stage = .over
            return [.ended(.noAnswer)]
        }
    }

    private mutating func login(at now: TimeInterval) -> [Output] {
        stage = .loggingIn
        started = now
        text = ""
        // In quotes, or the console reads a name as keywords.
        return [line("Login \"\(Self.safe(user))\" \"\(Self.safe(password))\"")]
    }

    /// Takes the telnet talk (IAC) out of what came in, and says no to anything offered.
    private mutating func readRaw() -> Data {
        var answers = Data()
        var plain = Data()
        let bytes = [UInt8](raw)
        var i = 0
        scan: while i < bytes.count {
            guard bytes[i] == 255 else { plain.append(bytes[i]); i += 1; continue }
            guard i + 1 < bytes.count else { break }
            switch bytes[i + 1] {
            case 255:
                plain.append(255)
                i += 2
            case 251...254:
                guard i + 2 < bytes.count else { break scan }
                if bytes[i + 1] == 253 { answers.append(contentsOf: [255, 252, bytes[i + 2]]) }
                if bytes[i + 1] == 251 { answers.append(contentsOf: [255, 254, bytes[i + 2]]) }
                i += 3
            default:
                i += 2
            }
        }
        raw = Data(bytes[i...])
        text += String(decoding: plain, as: UTF8.self)
        // It could go on for ever without a prompt.
        if text.count > 100_000 { text = String(text.suffix(10_000)) }
        return answers
    }

    /// Without the colours and blank lines.
    static func lines(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\u{1B}\\[[0-9;]*[A-Za-z]", with: "", options: .regularExpression)
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// "OK: Clear", or "Illegal object: Store Cue x".
    static func answer(_ lines: [String]) -> String? {
        let start = "Executing : "
        guard let ran = lines.last(where: { $0.hasPrefix(start) })?.dropFirst(start.count),
              // That has the password in it.
              !ran.lowercased().hasPrefix("login") else { return nil }
        let isKey = ran.hasPrefix("LUA 'gma.canbus")
        if let error = lines.last(where: { $0.hasPrefix("Error #") }), let colon = error.firstIndex(of: ":") {
            return "\(error[error.index(after: colon)...].trimmingCharacters(in: .whitespaces)): \(isKey ? "that key" : ran)"
        }
        return isKey ? nil : "OK: \(ran)"
    }

    // MARK: What the app asks for

    mutating func request(_ request: ConsoleRequest) throws -> [Output] {
        guard isLive else { throw ConsoleError("Not connected to the console yet.") }
        switch request {
        case .command(let command):
            let command = command.trimmingCharacters(in: .whitespacesAndNewlines)
            return command.isEmpty ? [] : [line(command)]
        case .key(let key):
            return try press(key)
        case .tap(let pool, let number):
            let command = MA2Readings.tap(pool, number, waiting: typed.text)
            typed = MA2CommandLine()
            status.line = ""
            return [line(command), .event(.status(status))]
        case .ma(let down):
            guard down != maDown else { return [] }
            maDown = down
            status.ma = down
            var out = [line(MA2Request.hardKey(ConsoleKey.ma2MACode, down: down))]
            if down { out.append(line(MA2Request.hardKey(ConsoleKey.ma2MACode, down: true, held: true))) }
            return out + [.event(.status(status))]
        case .watch:
            return []
        case .executor, .fader, .encoderBank, .turn:
            throw ConsoleError(why)
        }
    }

    private mutating func press(_ key: ConsoleKey) throws -> [Output] {
        var out: [Output] = []
        switch key {
        case .please where !typed.isEmpty: out = [line(typed.text)]; typed = MA2CommandLine()
        case .please: return []
        case .esc: typed = MA2CommandLine()
        case .clear where typed.isEmpty: out = [line("Clear")]
        case .clear: typed = MA2CommandLine()
        case .oops where typed.isEmpty: out = [line("Oops")]
        case .oops: typed.removeLast()
        default:
            if let word = key.ma2Word {
                typed.type(word)
            } else if let code = key.ma2Code {
                return [true, false].map { line(MA2Request.hardKey(code, down: $0)) }
            } else {
                throw key.ma2Missing
            }
        }
        status.line = typed.text
        return out + [.event(.status(status))]
    }

    /// Lets go of the MA key. The last things to send.
    mutating func close() -> [Data] {
        defer { stage = .over; maDown = false }
        return isLive && maDown ? [Data((MA2Request.hardKey(ConsoleKey.ma2MACode, down: false) + "\r\n").utf8)] : []
    }

    /// One line only, whatever's in it.
    private func line(_ command: String) -> Output {
        .send(Data((command.components(separatedBy: .newlines).joined(separator: " ") + "\r\n").utf8))
    }

    private static func safe(_ text: String) -> String { text.replacingOccurrences(of: "\"", with: "") }
}
