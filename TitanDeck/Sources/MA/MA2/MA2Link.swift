import Foundation
import Network

/// The way to a grandMA2 console or onPC, over its web remote. If that's off
/// but telnet's on, it falls back to commands and keys over telnet, and keeps
/// trying the web remote. What's said is worked out in `MA2Session` and
/// `MA2Telnet`; this only does the talking.
@MainActor
final class MA2Link: ConsoleLink {
    var onEvent: ((ConsoleEvent) -> Void)?

    private let host: String
    private let user: String
    private let password: String

    private var running: Task<Void, Never>?
    private var watched: Set<ConsolePart> = []

    private var session: MA2Session?
    private var socket: URLSessionWebSocketTask?
    private var webEnded: MA2Failure?
    /// Left down when the link was lost, to let go of once it's back.
    private var held: Set<MA2Press> = []
    private var maDown = false

    private var telnet: MA2Telnet?
    private var telnetSocket: MA2TelnetSocket?
    private var telnetEnded: MA2Failure?
    /// Something's changed, so don't sit out the wait.
    private var hurry = false

    private let urls: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        return URLSession(configuration: configuration)
    }()

    init(host: String, user: String, password: String) {
        self.host = host
        self.user = user
        self.password = password
    }

    deinit { urls.finishTasksAndInvalidate() }

    // MARK: ConsoleLink

    func connect() {
        guard running == nil else { return }
        onEvent?(.state(.connecting("Connecting to \(host)")))
        running = Task { await keepConnected() }
    }

    func disconnect() {
        guard running != nil else { return }
        running?.cancel()
        running = nil
        closeWeb()
        closeTelnet()
        held = []
        maDown = false
        onEvent?(.state(.off))
    }

    func send(_ request: ConsoleRequest) async throws {
        if case .watch(let parts) = request { watched = parts }
        if session?.isLive == true {
            perform(try session?.request(request, at: now) ?? [])
        } else if telnet?.isLive == true {
            perform(try telnet?.request(request) ?? [])
        } else if case .watch = request {
            // Kept for when it's connected.
        } else {
            throw ConsoleError("Not connected to the console.")
        }
    }

    func pool(_ kind: String) async throws -> ConsolePool {
        guard session?.isLive == true || telnet?.isLive == true else { throw ConsoleError("Not connected to the console.") }
        return MA2Readings.pool(kind)
    }

    // MARK: Staying connected

    private func keepConnected() async {
        var retry = MA2Retry()
        while !Task.isCancelled {
            let (failure, worked) = await runWeb()
            guard !Task.isCancelled else { return }

            if worked {
                retry.worked()
                onEvent?(.state(.connecting(failure.text)))
            } else if telnet?.isLive != true {
                if !failure.telnetMayWork {
                    onEvent?(.state(.failed(failure.text)))
                } else if await !startTelnet(insteadOf: failure) {
                    guard !Task.isCancelled else { return }
                    onEvent?(.state(.failed(failure.text)))
                }
            }
            guard !Task.isCancelled else { return }
            // Over telnet it's in no rush, but does look for the web remote now and then.
            await wait(telnet?.isLive == true ? 30 : retry.wait(after: failure))
        }
    }

    private func wait(_ seconds: TimeInterval) async {
        hurry = false
        let end = now + seconds
        while !Task.isCancelled, !hurry, now < end { try? await Task.sleep(for: .milliseconds(200)) }
    }

    /// Goes on for as long as the web remote does. Says if it ever got in.
    private func runWeb() async -> (MA2Failure, worked: Bool) {
        guard let url = MA2Address.web(host) else { return (.unreachable, false) }
        let socket = urls.webSocketTask(with: url)
        socket.maximumMessageSize = 8 << 20
        self.socket = socket
        webEnded = nil
        session = MA2Session(user: user, password: password, watching: watched, held: held, maDown: maDown, at: now)
        socket.resume()
        let reader = Task { await read(socket) }
        defer { reader.cancel() }

        var worked = false
        while !Task.isCancelled, webEnded == nil {
            perform(session?.tick(at: now) ?? [])
            if !worked, session?.isLive == true {
                worked = true
                // The web remote does all telnet does and more.
                closeTelnet()
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
        guard !Task.isCancelled else { return (.lost, worked) }
        if worked {
            held = session?.held ?? []
            maDown = session?.maDown ?? false
        }
        session = nil
        self.socket = nil
        Task {
            // Time for a last "close" to go, so the console frees the session.
            try? await Task.sleep(for: .milliseconds(300))
            socket.cancel(with: .goingAway, reason: nil)
        }
        return (webEnded ?? .lost, worked)
    }

    private func read(_ socket: URLSessionWebSocketTask) async {
        var heardAny = false
        do {
            while true {
                let message = try await socket.receive()
                // An old socket's last words aren't for the new session.
                guard socket === self.socket else { return }
                heardAny = true
                switch message {
                case .string(let text): perform(session?.received(text, at: now) ?? [])
                case .data(let data): perform(session?.received(String(decoding: data, as: UTF8.self), at: now) ?? [])
                @unknown default: break
                }
            }
        } catch {
            guard socket === self.socket, webEnded == nil else { return }
            webEnded = heardAny ? .lost : Self.failure(for: error)
        }
    }

    /// A web server that isn't an MA2's answers, but not with a WebSocket.
    private static func failure(for error: Error) -> MA2Failure {
        (error as? URLError)?.code == .badServerResponse ? .noAnswer : .unreachable
    }

    private func perform(_ outputs: [MA2Session.Output]) {
        for output in outputs {
            switch output {
            case .send(let text): socket?.send(.string(text)) { _ in }
            case .event(let event): onEvent?(event)
            case .ended(let failure): webEnded = webEnded ?? failure
            }
        }
    }

    private func closeWeb() {
        defer { session = nil; socket = nil }
        guard let socket else { return }
        let last = session?.close() ?? []
        guard !last.isEmpty else { return socket.cancel(with: .goingAway, reason: nil) }
        for (index, text) in last.enumerated() {
            // Hang up once the last one's gone.
            socket.send(.string(text)) { _ in
                if index == last.count - 1 { socket.cancel(with: .goingAway, reason: nil) }
            }
        }
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    // MARK: Telnet

    /// True once it's logged in.
    private func startTelnet(insteadOf failure: MA2Failure) async -> Bool {
        guard let host = MA2Address.split(host)?.host else { return false }
        closeTelnet()
        telnetEnded = nil
        telnet = MA2Telnet(user: user, password: password, insteadOf: failure, at: now)
        let socket = MA2TelnetSocket(host: host)
        socket.onData = { [weak self, weak socket] data in
            guard let self, let socket, socket === telnetSocket else { return }
            perform(telnet?.received(data, at: now) ?? [])
        }
        socket.onEnd = { [weak self, weak socket] in
            guard let self, let socket, socket === telnetSocket else { return }
            telnetLost(.lost)
        }
        telnetSocket = socket
        socket.start()

        while !Task.isCancelled, telnetEnded == nil, telnet?.isLive == false {
            perform(telnet?.tick(at: now) ?? [])
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard !Task.isCancelled else { return false }
        guard telnet?.isLive == true else {
            closeTelnet()
            return false
        }
        return true
    }

    private func telnetLost(_ failure: MA2Failure) {
        let wasLive = telnet?.isLive == true
        telnetEnded = failure
        closeTelnet()
        guard wasLive, session?.isLive != true else { return }
        onEvent?(.state(.connecting(failure.text)))
        hurry = true
    }

    private func perform(_ outputs: [MA2Telnet.Output]) {
        for output in outputs {
            switch output {
            case .send(let data): telnetSocket?.send(data)
            case .event(let event): onEvent?(event)
            case .ended(let failure): telnetLost(failure)
            }
        }
    }

    private func closeTelnet() {
        let last = telnet?.close() ?? []
        telnet = nil
        telnetSocket?.close(after: last)
        telnetSocket = nil
    }
}

/// A plain TCP connection to the console's telnet port.
@MainActor
private final class MA2TelnetSocket {
    var onData: ((Data) -> Void)?
    var onEnd: (() -> Void)?

    private let connection: NWConnection
    private var ended = false

    init(host: String) {
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 4
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 5
        tcp.keepaliveInterval = 2
        tcp.keepaliveCount = 3
        tcp.noDelay = true
        connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: MA2Telnet.port)!,
                                  using: NWParameters(tls: nil, tcp: tcp))
    }

    /// Everything comes back on the main queue, so on the main actor.
    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                // Waiting means refused or no way there. The next try starts afresh.
                case .failed, .waiting: self?.end()
                default: break
                }
            }
        }
        connection.start(queue: .main)
        receive()
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self, !self.ended else { return }
                if let data, !data.isEmpty { self.onData?(data) }
                if isComplete || error != nil { self.end() } else { self.receive() }
            }
        }
    }

    func send(_ data: Data) {
        connection.send(content: data, completion: .contentProcessed { _ in })
    }

    func close(after last: [Data]) {
        ended = true
        let connection = connection
        guard !last.isEmpty else { return connection.cancel() }
        connection.send(content: last.reduce(Data(), +), completion: .contentProcessed { _ in connection.cancel() })
    }

    private func end() {
        guard !ended else { return }
        ended = true
        connection.cancel()
        onEnd?()
    }
}
