// MA/Starter/ShowReader.swift
import Foundation

/// Reads what's in the show that's open on the console, so it can be looked
/// through here and shared. The reading is Resources/MA3/reader.lua, which
/// runs no command and changes nothing; this sends it, waits for it and
/// fetches what it found in pieces small enough for the link. Each reading
/// has a name of its own, so two devices on one console never get, stop or
/// forget each other's. Pure apart from the console it's handed, so it's
/// tested.
enum ShowReader {
    /// The two console files, from the app's bundle.
    struct Sources: Equatable {
        var reader: String
        var live: String

        static func bundled(in bundle: Bundle = .main) -> Sources? {
            func read(_ name: String) -> String? {
                bundle.url(forResource: name, withExtension: "lua").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            }
            guard let reader = read("reader"), let live = read("reader-live") else { return nil }
            return Sources(reader: reader, live: live)
        }
    }

    /// The job's name in `ConsoleJob`, the same as in reader-live.lua.
    static let jobName = "Show Reader"

    /// A name for one reading: letters and digits only, as it goes into Lua.
    static func newID() -> String {
        String(UUID().uuidString.filter { $0.isLetter || $0.isNumber }.prefix(12))
    }

    /// To send over the live link: starts the reading and answers at once.
    static func start(_ sources: Sources, id: String) -> String {
        sources.live.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0 == "@READER@" ? sources.reader : String($0) }
            .joined(separator: "\n")
            .replacingOccurrences(of: "@ID@", with: id)
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("--") }
            .joined(separator: "\n")
    }

    /// Asks how the reading is going: `busy 3 9 Reading the groups`,
    /// `failed <why>` or `ready <bytes>`.
    static func state(_ id: String) -> String {
        """
        local D = ...
        if D.shownFor and D.shownFor ~= '\(id)' then return 'failed Another TitanDeck started reading the show. Try again.' end
        if not D.shownFor then return 'failed The console has nothing read. Try again.' end
        D.shownAt = (D.so and D.so.gettime or os.time)()
        local j = D.job
        if j and j.name == 'Show Reader' and j.co then return 'busy ' .. tostring(j.done) .. ' ' .. tostring(j.of) .. ' ' .. tostring(j.text) end
        if D.shownFailed then return 'failed ' .. tostring(D.shownFailed) end
        if D.shown then return 'ready ' .. #D.shown end
        return 'failed The console has nothing read. Try again.'
        """
    }

    /// Bytes of what was read, counted from 0. Nothing if it's no longer this
    /// reading's.
    static func piece(_ id: String, from: Int, count: Int) -> String {
        "local D = ... if D.shownFor ~= '\(id)' then return '' end return (D.shown or ''):sub(\(from + 1), \(from + count))"
    }

    /// Ends this reading on the console: stops it if it's still going, and
    /// lets the console forget what it read. Another reading, a build or any
    /// other job is left alone.
    static func done(_ id: String) -> String {
        """
        local D = ...
        if D.shownFor ~= '\(id)' then return '' end
        local j = D.job
        if j and j.name == 'Show Reader' and j.co then j.stop = true end
        D.shown, D.shownFailed, D.shownFor = nil, nil, nil
        return ''
        """
    }

    /// Four packets a piece: few enough that one lost on the Wi-Fi is rare,
    /// and asked for again when it is.
    static let pieceSize = 4400
    /// How long a reading may take before the app gives up on it.
    static let patience: TimeInterval = 180

    enum Progress: Equatable {
        case reading(done: Int, of: Int, text: String)
        case fetching(have: Int, of: Int)
    }

    enum State: Equatable {
        case busy(done: Int, of: Int, text: String)
        case failed(String)
        case ready(bytes: Int)

        init(_ answer: String) {
            let words = answer.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
            let rest = words.count > 1 ? String(words[1]) : ""
            switch words.first.map(String.init) {
            case "busy":
                let parts = rest.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
                self = .busy(done: parts.first.flatMap { Int($0) } ?? 0, of: parts.count > 1 ? Int(parts[1]) ?? 0 : 0,
                             text: parts.count > 2 ? String(parts[2]) : "")
            case "ready":
                if let bytes = Int(rest), bytes > 0 { self = .ready(bytes: bytes) } else { self = .failed("The console read nothing. Try again.") }
            case "failed":
                self = .failed(rest.isEmpty ? "The console couldn't read the show." : rest)
            default:
                self = .failed("The console gave an answer TitanDeck doesn't know. Disconnect and connect again.")
            }
        }
    }

    struct Failure: LocalizedError, Equatable {
        var text: String
        init(_ text: String) { self.text = text }
        var errorDescription: String? { text }
    }

    /// Starts the reading, waits for it, and fetches what it found.
    /// `run` sends Lua to the console and gives back its answer, `pause` waits
    /// between looks, `now` is the time, and `progress` is told how far it is.
    /// However it ends (fetched, failed, given up on, or cancelled by Stop or
    /// by closing the screen), the console is told, so nothing is left
    /// reading or kept there. Where it can't be told (the link has gone),
    /// the reading ends itself once nobody has looked at it for a while:
    /// see reader-live.lua.
    /// On the main actor like the screen that asks, so it can be told directly.
    @MainActor
    static func read(_ sources: Sources,
                     id: String = newID(),
                     run: (String) async throws -> Data,
                     pause: (TimeInterval) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) },
                     now: () -> TimeInterval = { Date().timeIntervalSinceReferenceDate },
                     progress: (Progress) -> Void = { _ in }) async throws -> Data {
        do {
            // A reading that was just stopped takes a moment to end on the
            // console, which refuses another meanwhile: asked again, briefly.
            var tries = 0
            while true {
                do {
                    _ = try await run(start(sources, id: id))
                    break
                } catch {
                    tries += 1
                    guard tries < 4, error.localizedDescription == "\(jobName) is still running." else { throw error }
                    try await pause(0.4)
                    try Task.checkCancellation()
                }
            }
            let data = try await fetch(id, run: run, pause: pause, now: now, progress: progress)
            _ = try? await run(done(id))
            return data
        } catch {
            // Also when the start itself failed: its answer may have been
            // lost with the reading under way. Where the console refused
            // (something else is running there) this ends nothing, as the
            // reading never became this one's.
            _ = try? await run(done(id))
            throw error
        }
    }

    @MainActor
    private static func fetch(_ id: String,
                              run: (String) async throws -> Data,
                              pause: (TimeInterval) async throws -> Void,
                              now: () -> TimeInterval,
                              progress: (Progress) -> Void) async throws -> Data {
        let began = now()
        var bytes = 0
        while bytes == 0 {
            try Task.checkCancellation()
            let answer = try await run(state(id))
            switch State(String(decoding: answer, as: UTF8.self)) {
            case let .busy(done, of, text):
                progress(.reading(done: done, of: of, text: text))
                if now() - began > patience { throw Failure("The console is taking too long to read its show. Try again.") }
                try await pause(0.3)
            case let .failed(why):
                throw Failure(why)
            case let .ready(count):
                bytes = count
            }
        }
        var data = Data()
        data.reserveCapacity(bytes)
        while data.count < bytes {
            try Task.checkCancellation()
            progress(.fetching(have: data.count, of: bytes))
            let part = try await run(piece(id, from: data.count, count: min(pieceSize, bytes - data.count)))
            // Another reading started, or the console restarted the link.
            if part.isEmpty { throw Failure("The console lost what it had read. Try again.") }
            data.append(part)
        }
        guard data.count == bytes else { throw Failure("What came back from the console doesn't add up. Try again.") }
        try Task.checkCancellation()
        progress(.fetching(have: bytes, of: bytes))
        return data
    }
}

/// What the Show Reader found, ready to look through: a few sections, each a
/// line of how much there is and the list itself. Reads the console's answer
/// loosely, so a part the console left out or shaped oddly is only missing.
struct ConsoleShow: Equatable {
    struct Section: Identifiable, Equatable {
        var id: String { title }
        var title: String
        var symbol: String
        var summary: String
        var lines: [String]
    }

    /// The show's name on the console.
    var name: String
    /// "grandMA3 onPC 2.5.1.1"
    var console: String
    var sections: [Section]
    /// The console's answer as it came, to share.
    var json: Data

    init(json: Data) throws {
        // A name the console holds with a broken letter in it mustn't cost the
        // whole reading: the broken letter is replaced, here and in the file.
        let json = Data(String(decoding: json, as: UTF8.self).utf8)
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else {
            throw ShowReader.Failure("What came back from the console couldn't be read. Try again.")
        }
        self.json = json
        let about = Self.fields(root["console"])
        name = Self.text(about["show"]) ?? ""
        console = (["grandMA3"] + [Self.text(about["host"]), Self.text(about["version"])].compactMap { $0 }).joined(separator: " ")
        sections = [Self.patch(root), Self.universes(root), Self.outputs(root), Self.groups(root), Self.presets(root),
                    Self.sequences(root), Self.macros(root), Self.pages(root), Self.layouts(root), Self.rest(root)]
            .filter { !$0.lines.isEmpty }
    }

    /// For the file that's shared: "Studio show.json".
    var fileName: String {
        let safe = name.unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) || " -_".unicodeScalars.contains(scalar) ? Character(scalar) : "_"
        }
        let trimmed = String(safe).trimmingCharacters(in: .whitespaces)
        return (trimmed.isEmpty ? "Console" : trimmed) + " show.json"
    }

    /// The whole thing as plain text, to paste somewhere.
    var outline: String {
        var out = [name.isEmpty ? "A show on \(console)" : "\(name), on \(console)"]
        for section in sections {
            out.append("")
            out.append("\(section.title): \(section.summary)")
            out += section.lines.map { "- " + $0 }
        }
        return out.joined(separator: "\n") + "\n"
    }

    // MARK: Reading loosely

    private static func fields(_ any: Any?) -> [String: Any] { any as? [String: Any] ?? [:] }
    private static func rows(_ any: Any?) -> [[String: Any]] { (any as? [Any] ?? []).compactMap { $0 as? [String: Any] } }
    /// A pool: how many there are, and the ones that were listed.
    private static func pool(_ any: Any?) -> (count: Int, rows: [[String: Any]]) {
        let box = fields(any)
        let listed = rows(box["list"])
        return (max(number(box["count"]) ?? 0, listed.count), listed)
    }

    private static func text(_ any: Any?) -> String? {
        if let string = any as? String { return string.isEmpty ? nil : string }
        if let number = any as? NSNumber { return plain(number.doubleValue) }
        return nil
    }

    private static func number(_ any: Any?) -> Int? {
        if let string = any as? String { return Int(string.trimmingCharacters(in: .whitespaces)) }
        if let number = any as? NSNumber, number.doubleValue.isFinite { return Int(number.doubleValue.rounded()) }
        return nil
    }

    /// Yes or no, where the console said so; anything else isn't known.
    private static func flag(_ any: Any?) -> Bool? {
        if any is String { return nil }
        if let yes = any as? Bool { return yes }
        return (any as? NSNumber)?.boolValue
    }

    private static func plain(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(format: "%.1f", value)
    }

    private static func count(_ n: Int, _ one: String, _ many: String? = nil) -> String {
        "\(n) \(n == 1 ? one : many ?? one + "s")"
    }

    /// "12 Spot" then the name, or just whichever there is.
    private static func titled(_ row: [String: Any]) -> String {
        [text(row["no"]), text(row["name"])].compactMap { $0 }.joined(separator: " ")
    }

    /// The more there were than the console listed.
    private static func more(_ pool: (count: Int, rows: [[String: Any]])) -> [String] {
        pool.count > pool.rows.count ? ["and \(pool.count - pool.rows.count) more"] : []
    }

    // MARK: Sections

    private static func patch(_ root: [String: Any]) -> Section {
        let fixtures = rows(root["fixtures"])
        var lines: [String] = []
        var kinds = 0
        let types = pool(root["types"])
        for type in types.rows {
            let modes = rows(type["modes"])
            guard !modes.isEmpty else { continue }
            kinds += 1
            let title = [text(type["maker"]), text(type["name"])].compactMap { $0 }.joined(separator: " ")
            for mode in modes {
                let channels = number(mode["channels"]).map { ", \(count($0, "channel"))" } ?? ""
                lines.append("\(number(mode["used"]) ?? 0) x \(title): \(text(mode["name"]) ?? "?")\(channels)")
            }
        }
        if types.count > types.rows.count { lines.append("and \(count(types.count - types.rows.count, "more fixture type")) that weren't read") }
        for fixture in fixtures {
            let id = number(fixture["id"]).map { "\($0)" } ?? number(fixture["cid"]).map { "CID \($0)" } ?? "-"
            let place = text(fixture["patch"]).map { " at \($0)" } ?? ", not patched"
            let inside = (number(fixture["inside"]) ?? 0) > 0 ? " (part of the one above)" : ""
            lines.append("\(id) \(text(fixture["name"]) ?? "")\(place)\(inside)")
        }
        if let left = number(root["fixturesLeftOut"]), left > 0 { lines.append("and \(left) more") }
        let total = fixtures.count + (number(root["fixturesLeftOut"]) ?? 0)
        return Section(title: "Patch", symbol: "lightbulb.2.fill",
                       summary: "\(count(total, "fixture")) of \(count(kinds, "kind"))", lines: lines)
    }

    private static func universes(_ root: [String: Any]) -> Section {
        let all = rows(root["universes"])
        // Runs that share a name, the way a band of them does.
        var lines: [String] = []
        var run: (first: Int, last: Int, name: String, used: Int)?
        func close() {
            guard let done = run else { return }
            let range = done.first == done.last ? "\(done.first)" : "\(done.first)-\(done.last)"
            let name = done.name.isEmpty ? "" : " \(done.name)"
            let on = done.first == done.last ? "it" : "them"
            lines.append("\(range)\(name): \(done.used > 0 ? "\(count(done.used, "fixture")) on \(on)" : "nothing on \(on)")")
        }
        for universe in all {
            guard let n = number(universe["n"]) else { continue }
            let name = text(universe["name"]) ?? ""
            let used = number(universe["used"]) ?? 0
            if let open = run, open.last + 1 == n, open.name == name {
                run = (open.first, n, name, open.used + used)
            } else {
                close()
                run = (n, n, name, used)
            }
        }
        close()
        let named = all.filter { text($0["name"]) != nil }.count
        return Section(title: "Universes", symbol: "point.3.connected.trianglepath.dotted",
                       summary: "\(count(all.count, "universe")) named or in use" + (named > 0 ? ", \(named) with a name" : ""), lines: lines)
    }

    private static func outputs(_ root: [String: Any]) -> Section {
        let output = fields(root["output"])
        var lines: [String] = []
        var sockets = 0
        for station in rows(output["stations"]) {
            let list = rows(station["sockets"]).map { socket -> String in
                let mode = text(socket["mode"]) ?? ""
                let to = number(socket["universe"]).map { "universe \($0)" } ?? "nothing"
                return "\(text(socket["socket"]) ?? "?") \(to)" + (mode.isEmpty || mode == "Out" ? "" : " (\(mode))")
            }
            sockets += list.count
            let title = [text(station["name"]), text(station["type"])].compactMap { $0 }.joined(separator: ", ")
            lines.append("\(title.isEmpty ? "A station" : title): " + (list.isEmpty ? "no DMX sockets" : list.joined(separator: ", ")))
        }
        let all = rows(output["lines"])
        for kind in ["sACN", "Art-Net"] {
            let mine = all.filter { text($0["kind"]) == kind }
            guard !mine.isEmpty || output[kind == "sACN" ? "sacnOn" : "artnetOn"] != nil else { continue }
            let state = flag(output[kind == "sACN" ? "sacnOn" : "artnetOn"])
            lines.append("\(kind) output is \(state == true ? "on" : state == false ? "off" : "unknown"), \(count(mine.count, "line"))")
            for line in mine {
                let from = number(line["from"]) ?? 0
                let amount = max(number(line["amount"]) ?? 1, 1)
                let range = amount > 1 ? "universes \(from)-\(from + amount - 1)" : "universe \(from)"
                let on = flag(line["on"]).map { $0 ? "on" : "off" } ?? "?"
                lines.append("\(kind) \(range) to \(text(line["to"]) ?? "?"), \(text(line["mode"]) ?? "?"), \(on)")
            }
        }
        return Section(title: "Outputs", symbol: "cable.connector",
                       summary: "\(count(sockets, "DMX socket")), \(count(all.count, "network line"))", lines: lines)
    }

    private static func groups(_ root: [String: Any]) -> Section {
        let all = pool(root["groups"])
        var masters = 0
        let lines = all.rows.map { group -> String in
            let mode = text(group["mode"]) ?? "None"
            let isMaster = mode != "None"
            if isMaster { masters += 1 }
            let level = (group["master"] as? NSNumber).map { ", at \(plain($0.doubleValue))%" } ?? ""
            let lights = number(group["lights"]).map { ": \(count($0, "light"))" } ?? ""
            return titled(group) + lights + (isMaster ? ", \(mode) master\(level)" : "")
        }
        return Section(title: "Groups", symbol: "square.grid.2x2.fill",
                       summary: count(all.count, "group") + (masters == 1 ? ", 1 set up as a master" : masters > 1 ? ", \(masters) set up as masters" : ""),
                       lines: lines + more(all))
    }

    private static func presets(_ root: [String: Any]) -> Section {
        var lines: [String] = []
        var total = 0
        for kind in rows(root["presets"]) {
            let list = rows(kind["list"])
            let amount = max(number(kind["count"]) ?? 0, list.count)
            total += amount
            lines.append("\(text(kind["name"]) ?? "Pool \(number(kind["pool"]) ?? 0)") (\(amount)): "
                + list.map { text($0["name"]) ?? "\(number($0["no"]) ?? 0)" }.joined(separator: ", ")
                + (amount > list.count ? ", and \(amount - list.count) more" : ""))
        }
        return Section(title: "Presets", symbol: "swatchpalette.fill",
                       summary: "\(count(total, "preset")) in \(count(lines.count, "pool"))", lines: lines)
    }

    private static func sequences(_ root: [String: Any]) -> Section {
        let all = pool(root["sequences"])
        var cues = 0
        let lines = all.rows.map { sequence -> String in
            // The console's own two, before the first real cue. A long
            // sequence is only listed in part: the console says how many
            // there really are.
            let listed = rows(sequence["list"])
            let own = listed.filter { !["OffCue", "CueZero"].contains(text($0["name"]) ?? "") }
            let total = max(number(sequence["cues"]) ?? 0, listed.count) - (listed.count - own.count)
            cues += total
            let names = own.compactMap { text($0["name"]) }
            return titled(sequence) + ": " + count(total, "cue") + (names.isEmpty ? "" : " (\(names.prefix(12).joined(separator: ", "))\(total > min(names.count, 12) ? ", ..." : ""))")
        }
        return Section(title: "Sequences", symbol: "list.number",
                       summary: "\(count(all.count, "sequence")), \(count(cues, "cue"))", lines: lines + more(all))
    }

    private static func macros(_ root: [String: Any]) -> Section {
        let all = pool(root["macros"])
        let lines = all.rows.map { macro -> String in
            let listed = macro["lines"] as? [Any] ?? []
            let commands = listed.compactMap { $0 as? String }.filter { !$0.isEmpty }
            let left = max((number(macro["count"]) ?? 0) - listed.count, 0)
            return titled(macro) + (commands.isEmpty ? "" : ": " + commands.joined(separator: " ; "))
                + (left > 0 ? ", and \(count(left, "more line"))" : "")
        }
        return Section(title: "Macros", symbol: "command", summary: count(all.count, "macro"), lines: lines + more(all))
    }

    private static func pages(_ root: [String: Any]) -> Section {
        let all = pool(root["pages"])
        var lines: [String] = []
        var executors = 0
        var pages = 0
        for page in all.rows {
            let list = rows(page["executors"])
            guard !list.isEmpty else { continue }
            let amount = max(number(page["count"]) ?? 0, list.count)
            executors += amount
            pages += 1
            lines.append("Page \(titled(page)): \(count(amount, "executor"))")
            for executor in list {
                let what = [text(executor["kind"]), text(executor["holds"])].compactMap { $0 }.joined(separator: " ")
                let how = [text(executor["fader"]).map { "fader \($0)" }, text(executor["key"]).map { "key \($0)" }].compactMap { $0 }.joined(separator: ", ")
                lines.append("  \(number(executor["no"]) ?? 0) \(what.isEmpty ? "empty" : what)" + (how.isEmpty ? "" : " (\(how))"))
            }
            if amount > list.count { lines.append("  and \(amount - list.count) more") }
        }
        let unread = all.count - all.rows.count
        if unread > 0, !lines.isEmpty { lines.append("and \(count(unread, "more page")) that weren't read") }
        return Section(title: "Pages", symbol: "slider.horizontal.3",
                       summary: "\(count(executors, "executor")) on \(count(pages, "page"))", lines: lines)
    }

    private static func layouts(_ root: [String: Any]) -> Section {
        let all = pool(root["layouts"])
        let lines = all.rows.map { layout -> String in
            let elements = max(number(layout["count"]) ?? 0, rows(layout["elements"]).count)
            return titled(layout) + ": " + count(elements, "element")
        }
        return Section(title: "Layouts", symbol: "rectangle.3.group.fill", summary: count(all.count, "layout"), lines: lines + more(all))
    }

    private static func rest(_ root: [String: Any]) -> Section {
        let parts: [(String, String)] = [("matricks", "MAtricks"), ("worlds", "Worlds"), ("filters", "Filters"), ("timecodes", "Timecodes"),
                                         ("timers", "Timers"), ("plugins", "Plugins"), ("quickeys", "Quickeys"), ("appearances", "Appearances"),
                                         ("tags", "Tags"), ("scribbles", "Scribbles"), ("dataPools", "Data pools"), ("userProfiles", "User profiles")]
        var lines: [String] = []
        var kinds = 0
        for (key, title) in parts {
            let all = pool(root[key])
            guard all.count > 0 else { continue }
            kinds += 1
            let names = all.rows.compactMap { text($0["name"]) }
            var line = "\(title) (\(all.count)): " + names.prefix(40).joined(separator: ", ") + (all.count > min(names.count, 40) ? ", ..." : "")
            // Groups, presets, sequences and the like live in a data pool, and
            // only the one selected on the console is read.
            if key == "dataPools", all.count > 1 {
                line += ". Only \(text(root["pool"]) ?? "one") was read: the one selected on the console"
            }
            lines.append(line)
        }
        return Section(title: "The rest", symbol: "tray.full.fill", summary: "\(count(kinds, "other pool")) with something in", lines: lines)
    }
}
