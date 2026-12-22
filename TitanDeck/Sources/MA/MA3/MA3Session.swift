import Foundation

/// The conversation with TitanDeck's code on a grandMA3: starting it, putting
/// core.lua on, asking for things again when the Wi-Fi loses one, and noticing
/// when the console goes quiet. It never touches the network or the clock
/// itself (MA3Link does), so all of it is tested.
struct MA3Session {
    enum Outgoing: Equatable {
        /// To the console's OSC port.
        case osc(Data)
        /// To TitanDeck's own port on the console, `port` once it's known.
        case packet(Data, port: Int)
    }

    enum Outcome: Equatable {
        case answered(id: Int, Result<Data, ConsoleError>)
        case event(ConsoleEvent)
    }

    private enum Phase: Equatable { case off, starting, loading, ready }

    private struct Pending {
        var packet: Data
        var next: TimeInterval
        var tries = 0
        var gap: TimeInterval
        var expires: TimeInterval
    }

    let token: String
    private let loader: String
    private let core: String
    let coreVersion: String
    private let prefix: String?

    private var phase = Phase.off
    private(set) var port: Int?
    private var nextID = 1
    private var pending: [Int: Pending] = [:]
    private var assembler = MA3Wire.Assembler()
    private var startedAt: TimeInterval = 0
    private var nextBoot: TimeInterval = 0
    private var nextHello: TimeInterval = 0
    private var heardAt: TimeInterval = 0
    private var helloIDs: Set<Int> = []
    /// The upload in hand: parts still to be confirmed, then the run.
    private var uploadIDs: Set<Int> = []
    private var uploadRun: Data?
    private var runID: Int?
    private var watching = "st"
    private var toldFailed = false

    static let quiet: TimeInterval = 6

    init(token: String, loader: String, core: String, prefix: String?) {
        self.token = token
        self.loader = loader
        (coreVersion, self.core) = MA3Wire.stamped(core)
        self.prefix = prefix
    }

    var isReady: Bool { phase == .ready }

    mutating func start(now: TimeInterval) -> [Outcome] {
        phase = .starting
        port = nil
        startedAt = now
        nextBoot = now
        nextHello = now
        toldFailed = false
        forgetUpload()
        return [.event(.state(.connecting("Looking for the console...")))]
    }

    private mutating func forgetUpload() {
        for id in uploadIDs { pending[id] = nil }
        if let runID { pending[runID] = nil }
        uploadIDs = []
        uploadRun = nil
        runID = nil
        helloIDs = []
    }

    /// Asks the console for something. The answer comes from `receive` or, if
    /// it never comes, `tick`.
    mutating func ask(_ op: String, _ body: Data, now: TimeInterval, timeout: TimeInterval = 3) -> Int {
        let id = nextID
        nextID += 1
        pending[id] = Pending(packet: MA3Wire.packet(token: token, id: id, op: op, body: body),
                              next: now, gap: 0.12, expires: now + timeout)
        return id
    }

    mutating func watch(_ parts: String, now: TimeInterval) {
        watching = parts
        if phase == .ready { _ = ask("want", Data(parts.utf8), now: now) }
    }

    /// Everything that's due to be sent, and anything given up on.
    mutating func tick(now: TimeInterval) -> (send: [Outgoing], outcomes: [Outcome]) {
        guard phase != .off else { return ([], []) }
        var send: [Outgoing] = []
        var outcomes: [Outcome] = []

        if phase != .starting, now - heardAt > Self.quiet {
            outcomes += lost(now: now)
        }
        if phase == .starting {
            if now >= nextBoot {
                // Pieces first, the run a moment later in the same go; if one
                // was lost, the next go fills it in.
                for line in MA3Wire.bootCommands(loader: loader, token: token) {
                    send += MA3Wire.osc(line, prefix: prefix).map(Outgoing.osc)
                }
                nextBoot = now + 2
                nextHello = now + 0.15
            } else if now >= nextHello {
                let id = nextID
                nextID += 1
                helloIDs.insert(id)
                if helloIDs.count > 40, let old = helloIDs.min() { helloIDs.remove(old) }
                let hello = MA3Wire.packet(token: token, id: id, op: "hi")
                send += MA3Wire.ports.map { Outgoing.packet(hello, port: $0) }
                nextHello = now + 0.3
            }
            if !toldFailed, now - startedAt > 7 {
                toldFailed = true
                outcomes.append(.event(.state(.failed(Self.noAnswer))))
            }
        } else if now >= nextHello, let port {
            // Keeps the console from thinking we've gone (it lets go of
            // everything we hold after 12 seconds).
            let id = nextID
            nextID += 1
            helloIDs.insert(id)
            send.append(.packet(MA3Wire.packet(token: token, id: id, op: "hi"), port: port))
            nextHello = now + 2
        }

        for (id, var item) in pending.sorted(by: { $0.key < $1.key }) {
            if now >= item.expires, !uploadIDs.contains(id), id != runID {
                pending[id] = nil
                outcomes.append(.answered(id: id, .failure(ConsoleError("The console didn't answer."))))
                continue
            }
            guard now >= item.next, let port else { continue }
            send.append(.packet(item.packet, port: port))
            item.tries += 1
            item.next = now + item.gap
            item.gap = min(item.gap * 1.6, 1)
            pending[id] = item
        }
        return (send, outcomes)
    }

    static let noAnswer = "No answer from the console. Check its address, and that Menu > In & Out > OSC has Enable Input on and a line with port 8000 and both Receive and Receive Command set to Yes. On a computer running onPC, its firewall must let grandMA3 in."

    private mutating func lost(now: TimeInterval) -> [Outcome] {
        let waiting = pending.keys.filter { !uploadIDs.contains($0) && $0 != runID }.sorted()
        var outcomes = waiting.map { Outcome.answered(id: $0, .failure(ConsoleError("The console stopped answering."))) }
        pending = [:]
        outcomes += start(now: now)
        return outcomes
    }

    mutating func receive(_ data: Data, from fromPort: Int, now: TimeInterval) -> [Outcome] {
        guard phase != .off, let part = MA3Wire.part(data) else { return [] }
        heardAt = now
        guard let body = assembler.add(part) else { return [] }
        if part.id.hasPrefix("p") {
            guard phase == .ready, let event = MA3Wire.event(kind: part.kind, json: body) else { return [] }
            return [.event(event)]
        }
        guard let id = Int(part.id) else { return [] }
        if helloIDs.contains(id) { return hello(body, from: fromPort, now: now) }
        guard pending[id] != nil else { return [] }
        pending[id] = nil
        let text = String(decoding: body, as: UTF8.self)

        if uploadIDs.remove(id) != nil {
            if part.kind != "ok" { return failedUpload(text) }
            if uploadIDs.isEmpty, let run = uploadRun {
                uploadRun = nil
                runID = ask("run", run, now: now, timeout: 30)
            }
            return []
        }
        if id == runID {
            runID = nil
            guard part.kind == "ok" else { return failedUpload(text) }
            return ready(now: now)
        }
        return [.answered(id: id, part.kind == "ok" ? .success(body) : .failure(ConsoleError(text)))]
    }

    private mutating func hello(_ body: Data, from fromPort: Int, now: TimeInterval) -> [Outcome] {
        let words = String(decoding: body, as: UTF8.self).split(separator: " ")
        guard let version = words.first else { return [] }
        switch phase {
        case .starting:
            port = fromPort
            helloIDs = []
            nextHello = now + 2
            if version == coreVersion { return ready(now: now) }
            phase = .loading
            let steps = MA3Wire.upload(core)
            uploadRun = steps.last?.body
            for step in steps.dropLast() { uploadIDs.insert(ask(step.op, step.body, now: now, timeout: 30)) }
            return [.event(.state(.connecting("Getting the console ready...")))]
        case .ready where version == "0":
            // It was started afresh (a show was loaded): put core.lua back.
            // Another device's version is left alone, or an iPad and an
            // iPhone on different builds would swap it back and forth.
            return lost(now: now)
        default:
            return []
        }
    }

    private mutating func ready(now: TimeInterval) -> [Outcome] {
        phase = .ready
        toldFailed = false
        _ = ask("want", Data(watching.utf8), now: now)
        return [.event(.state(.connected))]
    }

    private mutating func failedUpload(_ why: String) -> [Outcome] {
        let part = pending.keys.filter { uploadIDs.contains($0) }
        for id in part { pending[id] = nil }
        forgetUpload()
        phase = .off
        return [.event(.state(.failed("The console didn't take TitanDeck's code: \(why)")))]
    }

    /// The last things to send before going: the console lets go of whatever
    /// this device was holding.
    mutating func stop() -> [Outgoing] {
        defer { phase = .off; pending = [:] }
        guard let port else { return [] }
        let bye = MA3Wire.packet(token: token, id: nextID, op: "bye")
        nextID += 1
        return [.packet(bye, port: port), .packet(bye, port: port)]
    }
}
