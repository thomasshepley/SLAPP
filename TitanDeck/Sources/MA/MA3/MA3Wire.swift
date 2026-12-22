import Foundation

/// How TitanDeck and its code on a grandMA3 talk (Resources/MA3). Pure, so
/// it's tested.
///
/// First the loader goes over the console's own OSC input, in pieces, as
/// `Lua "..."` command lines. It opens a UDP port on the console, and from
/// then on both sides send `TD1 <token> <number> <what> <text>` one way and
/// `TD1 <number> <part> <parts> <what> <text>` the other.
enum MA3Wire {
    /// core.lua with its own fingerprint in it, so the app can tell whether
    /// the console has this very one.
    static func stamped(_ core: String) -> (version: String, lua: String) {
        var hash: UInt32 = 2_166_136_261
        for byte in core.utf8 { hash = (hash ^ UInt32(byte)) &* 16_777_619 }
        let version = "v" + String(hash, radix: 16)
        return (version, core.replacingOccurrences(of: "local VERSION = 1\n", with: "local VERSION = '\(version)'\n"))
    }

    /// The console tries this port and the seven after it.
    static let firstPort = 8800
    static let ports = 8800 ... 8807
    static let defaultOSCPort = 8000

    // MARK: Loader

    /// The loader without its comments, on one line.
    static func minified(_ lua: String) -> String {
        lua.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("--") }
            .joined(separator: " ")
    }

    /// The command lines that start TitanDeck's code on the console. Safe to
    /// send again: if it's running already, it only takes note of this device.
    static func bootCommands(loader: String, token: String) -> [String] {
        let pieces = chunks(Data(minified(loader).utf8), of: 800).map { String(decoding: $0, as: UTF8.self) }
        return pieces.enumerated().map { i, piece in
            "Lua \"TDB=TDB or {} TDB[\(i + 1)]=[==[\(piece)]==]\""
        } + ["Lua \"local t=TDB TDB=nil if t and #t==\(pieces.count) then load(table.concat(t))(\(firstPort),'\(token)') end\""]
    }

    /// The OSC messages for a command line. A console only takes messages with
    /// the prefix set in its OSC menu, so without one from the user both the
    /// usual one and none are tried.
    static func osc(_ command: String, prefix: String?) -> [Data] {
        let prefixes = prefix.map { [$0] } ?? ["gma3", ""]
        return prefixes.map { p in
            let p = p.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            return OSCMessage.encode(p.isEmpty ? "/cmd" : "/\(p)/cmd", command)
        }
    }

    // MARK: Requests

    static func packet(token: String, id: Int, op: String, body: Data = Data()) -> Data {
        Data("TD1 \(token) \(id) \(op) ".utf8) + body
    }

    /// Lua code in parts small enough for one packet each, then a run.
    static func upload(_ lua: String) -> [(op: String, body: Data)] {
        let parts = chunks(Data(lua.utf8), of: 1100)
        return parts.enumerated().map { i, part in ("put", Data("\(i + 1) \(parts.count) ".utf8) + part) }
            + [("run", Data("\(parts.count)".utf8))]
    }

    static func chunks(_ data: Data, of size: Int) -> [Data] {
        stride(from: 0, to: data.count, by: size).map { start in
            data.subdata(in: start ..< min(start + size, data.count))
        }
    }

    /// The operation for a request, as core.lua understands it.
    static func operation(_ request: ConsoleRequest) throws -> (op: String, body: String) {
        switch request {
        case let .command(line):
            // One line only: a stray return would end the command early.
            return ("cmd", line.replacingOccurrences(of: "\n", with: " "))
        case let .key(key):
            guard let code = key.ma3 else { throw ConsoleError("grandMA3 has no \(key.title) key.") }
            return ("key", code)
        case let .tap(pool, number):
            let object = ConsoleCommands.object(pool, number)
            return ("tap", object + "|" + ConsoleCommands.tap(pool, number, waiting: "", on: .ma3))
        case let .ma(down): return ("ma", down ? "1" : "0")
        case let .executor(page, number, _, down): return (down ? "press" : "unpress", "\(page).\(number)")
        case let .fader(page, number, function, level):
            let function = (function ?? "").filter { $0.isASCII && $0.isLetter }
            return ("fader", "\(page).\(number) \(function) \(decimal(level, 1))")
        case let .encoderBank(bank, page): return ("bank", "\(bank).\(page)")
        case let .turn(attribute, clicks, fine): return ("turn", "\(attribute) \(decimal(clicks, 2))\(fine ? " fine" : "")")
        case let .watch(parts): return ("want", parts.map(\.rawValue).sorted().joined(separator: " "))
        }
    }

    /// Always a full stop, whatever the iPad's region uses.
    static func decimal(_ value: Double, _ places: Int) -> String {
        String(format: "%.\(places)f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    // MARK: Replies

    struct Part: Equatable {
        /// "12" answers request 12; "p12" is news the console sent by itself.
        var id: String
        var index: Int
        var count: Int
        var kind: String
        var text: Data
    }

    static func part(_ data: Data) -> Part? {
        var fields: [String] = []
        var at = data.startIndex
        while fields.count < 5 {
            guard let space = data[at...].firstIndex(of: 0x20) else { return nil }
            fields.append(String(decoding: data[at ..< space], as: UTF8.self))
            at = data.index(after: space)
        }
        guard fields[0] == "TD1", let index = Int(fields[2]), let count = Int(fields[3]),
              count >= 1, count < 2000, (1 ... count).contains(index) else { return nil }
        return Part(id: fields[1], index: index, count: count, kind: fields[4], text: Data(data[at...]))
    }

    /// Puts long answers back together, whatever order the parts come in.
    struct Assembler {
        private var open: [String: [Int: Data]] = [:]
        private var order: [String] = []

        mutating func add(_ part: Part) -> Data? {
            if part.count == 1 { return part.text }
            if open[part.id] == nil {
                order.append(part.id)
                // Ones that lost a part on the way are dropped, oldest first.
                if order.count > 16 { open[order.removeFirst()] = nil }
            }
            open[part.id, default: [:]][part.index] = part.text
            guard let have = open[part.id], have.count == part.count else { return nil }
            open[part.id] = nil
            order.removeAll { $0 == part.id }
            return (1 ... part.count).reduce(into: Data()) { $0.append(have[$1] ?? Data()) }
        }
    }

    /// News from the console as an event.
    static func event(kind: String, json: Data) -> ConsoleEvent? {
        guard let part = ConsolePart(rawValue: kind) else { return nil }
        let decoder = JSONDecoder()
        func read<T: Decodable>(_ type: T.Type) -> T? { try? decoder.decode(type, from: json) }
        switch part {
        case .status: return read(ConsoleStatus.self).map(ConsoleEvent.status)
        case .encoders: return read(ConsoleEncoders.self).map(ConsoleEvent.encoders)
        case .executors: return read(ConsoleExecutors.self).map(ConsoleEvent.executors)
        case .cues: return read(ConsoleCues.self).map(ConsoleEvent.cues)
        case .masters: return read(ConsoleMasters.self).map(ConsoleEvent.masters)
        case .job: return read(ConsoleJob.self).map(ConsoleEvent.job)
        }
    }
}
