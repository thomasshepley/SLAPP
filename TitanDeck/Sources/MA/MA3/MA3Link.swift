import Foundation
import Network

/// The way to a grandMA3: sockets and a clock round `MA3Session`.
@MainActor
final class MA3Link: ConsoleLink {
    var onEvent: ((ConsoleEvent) -> Void)?

    private let host: NWEndpoint.Host
    private let oscPort: NWEndpoint.Port
    private var session: MA3Session
    private var osc: NWConnection?
    /// One per port tried; all but the one that answered are closed after.
    private var sockets: [Int: NWConnection] = [:]
    private var clock: Task<Void, Never>?
    private var waiting: [Int: CheckedContinuation<Data, Error>] = [:]
    /// The Lua being sent now, for the next to wait behind.
    private var lastRun: Task<Void, Never>?
    /// Continuous controls (faders, encoders): only the newest value waits.
    private var latest: [String: ConsoleRequest] = [:]
    private var busy: Set<String> = []

    init(host: String, oscPort: Int, prefix: String?) {
        self.host = NWEndpoint.Host(host.trimmingCharacters(in: .whitespaces))
        self.oscPort = NWEndpoint.Port(rawValue: UInt16(clamping: oscPort)) ?? 8000
        let letters = Array("abcdefghijkmnpqrstuvwxyz23456789")
        let token = String((0 ..< 12).map { _ in letters.randomElement() ?? "a" })
        session = MA3Session(token: token, loader: Self.lua("boot"), core: Self.lua("core"), prefix: prefix)
    }

    static func lua(_ name: String) -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: "lua") else { return "" }
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func connect() {
        guard clock == nil else { return }
        handle(session.start(now: Self.now))
        clock = Task { [weak self] in
            while !Task.isCancelled {
                self?.beat()
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
    }

    func disconnect() {
        clock?.cancel()
        clock = nil
        send(session.stop())
        // A moment for the goodbye to leave before the sockets close.
        let old = Array(sockets.values) + [osc].compactMap { $0 }
        sockets = [:]
        osc = nil
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            old.forEach { $0.cancel() }
        }
        let left = waiting
        waiting = [:]
        left.values.forEach { $0.resume(throwing: ConsoleError("Disconnected.")) }
        latest = [:]
        busy = []
        onEvent?(.state(.off))
    }

    private func beat() {
        let due = session.tick(now: Self.now)
        send(due.send)
        handle(due.outcomes)
    }

    // MARK: Requests

    func send(_ request: ConsoleRequest) async throws {
        if case let .watch(parts) = request {
            session.watch(parts.map(\.rawValue).sorted().joined(separator: " "), now: Self.now)
            beat()
            return
        }
        guard let key = Self.continuous(request) else {
            _ = try await ask(request)
            return
        }
        // One in flight per fader or encoder; what comes meanwhile is merged,
        // so a quick move can't queue up behind the Wi-Fi.
        latest[key] = Self.merged(latest[key], request)
        guard !busy.contains(key) else { return }
        busy.insert(key)
        defer { busy.remove(key) }
        while let next = latest.removeValue(forKey: key) {
            _ = try await ask(next)
        }
    }

    private static func continuous(_ request: ConsoleRequest) -> String? {
        switch request {
        case let .fader(page, number, _, _): "f\(page).\(number)"
        case let .turn(attribute, _, fine): "t\(attribute)\(fine)"
        default: nil
        }
    }

    /// The newest fader level replaces the last; encoder clicks add up.
    static func merged(_ old: ConsoleRequest?, _ new: ConsoleRequest) -> ConsoleRequest {
        if case let .turn(_, before, _) = old, case let .turn(attribute, clicks, fine) = new {
            return .turn(attribute: attribute, clicks: before + clicks, fine: fine)
        }
        return new
    }

    func pool(_ kind: String) async throws -> ConsolePool {
        let data = try await ask("pool", Data(kind.utf8))
        return try JSONDecoder().decode(ConsolePool.self, from: data)
    }

    /// Runs Lua on the console (the Showfile Starter) and returns what it answered.
    func run(_ lua: String) async throws -> String {
        String(decoding: try await runData(lua), as: UTF8.self)
    }

    /// The same, with the answer byte for byte: a long one fetched in pieces
    /// may be cut in the middle of a letter. One at a time: the console keeps
    /// one lot of parts for this device, so two sent at once would mix.
    func runData(_ lua: String) async throws -> Data {
        let earlier = lastRun
        let mine = Task { () -> Result<Data, Error> in
            await earlier?.value
            do { return .success(try await self.sendRun(lua)) } catch { return .failure(error) }
        }
        lastRun = Task { _ = await mine.value }
        return try await mine.value.get()
    }

    private func sendRun(_ lua: String) async throws -> Data {
        let steps = MA3Wire.upload(lua)
        for step in steps.dropLast() { _ = try await ask(step.op, step.body) }
        guard let last = steps.last else { return Data() }
        return try await ask(last.op, last.body, timeout: 15)
    }

    /// Presses one of the buttons of the question on the console's screen.
    func answer(_ question: String, with button: String) async throws {
        _ = try await ask("answer", Data("\(question)\n\(button)".utf8))
    }

    func stopJob() async {
        _ = try? await ask("stop", Data())
    }

    private func ask(_ request: ConsoleRequest) async throws -> Data {
        let operation = try MA3Wire.operation(request)
        // A Go that hasn't got there in a second mustn't arrive after all.
        var timeout: TimeInterval = 3
        if case .executor(_, _, _, down: true) = request { timeout = ConsolePress.tooOld }
        return try await ask(operation.op, Data(operation.body.utf8), timeout: timeout)
    }

    private func ask(_ op: String, _ body: Data, timeout: TimeInterval = 3) async throws -> Data {
        guard clock != nil, session.isReady else { throw ConsoleError("Not connected to the console.") }
        let id = session.ask(op, body, now: Self.now, timeout: timeout)
        return try await withCheckedThrowingContinuation { continuation in
            waiting[id] = continuation
            beat()
        }
    }

    private func handle(_ outcomes: [MA3Session.Outcome]) {
        for outcome in outcomes {
            switch outcome {
            case let .event(event):
                if case .state(.connected) = event, let port = session.port {
                    for (other, socket) in sockets where other != port {
                        socket.cancel()
                        sockets[other] = nil
                    }
                }
                onEvent?(event)
            case let .answered(id, result):
                waiting.removeValue(forKey: id)?.resume(with: result.mapError { $0 as Error })
            }
        }
    }

    // MARK: Sockets

    private func send(_ messages: [MA3Session.Outgoing]) {
        for message in messages {
            switch message {
            case let .osc(data): oscSocket().send(content: data, completion: .idempotent)
            case let .packet(data, port): socket(port).send(content: data, completion: .idempotent)
            }
        }
    }

    private func oscSocket() -> NWConnection {
        if let osc, usable(osc) { return osc }
        let connection = NWConnection(host: host, port: oscPort, using: .udp)
        connection.start(queue: .main)
        osc = connection
        return connection
    }

    private func socket(_ port: Int) -> NWConnection {
        if let existing = sockets[port], usable(existing) { return existing }
        let connection = NWConnection(host: host, port: NWEndpoint.Port(rawValue: UInt16(port)) ?? 8800, using: .udp)
        connection.start(queue: .main)
        sockets[port] = connection
        listen(connection, port: port)
        return connection
    }

    /// A port nobody listens on makes a UDP connection fail; a new one is
    /// made when it's next tried.
    private func usable(_ connection: NWConnection) -> Bool {
        switch connection.state {
        case .failed, .cancelled: false
        default: true
        }
    }

    private func listen(_ connection: NWConnection, port: Int) {
        connection.receiveMessage { [weak self] data, _, _, error in
            // The connections run on the main queue.
            MainActor.assumeIsolated {
                guard let self, self.sockets[port] === connection else { return }
                if let data, !data.isEmpty {
                    self.handle(self.session.receive(data, from: port, now: Self.now))
                }
                if error != nil {
                    connection.cancel()
                    self.sockets[port] = nil
                } else {
                    self.listen(connection, port: port)
                }
            }
        }
    }
}
