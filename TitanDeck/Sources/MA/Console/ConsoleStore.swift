import Foundation

/// The grandMA console the app is on: where it is, what it says, and the way
/// to press things on it. grandMA3 and grandMA2 behind one face.
@MainActor
final class ConsoleStore: ObservableObject {
    struct Setup: Codable, Equatable {
        var host = ""
        /// The web remote's login (and grandMA2's).
        var user = ""
        /// grandMA3's OSC line.
        var oscPort = MA3Wire.defaultOSCPort
        /// Empty: the usual one or none.
        var oscPrefix = ""

        var isReady: Bool { !host.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    @Published var kind: ConsoleKind {
        didSet {
            guard kind != oldValue else { return }
            defaults.set(kind.rawValue, forKey: Self.kindKey)
            restart()
        }
    }
    @Published var setups: [String: Setup] {
        didSet {
            guard setups != oldValue else { return }
            if let data = try? JSONEncoder().encode(setups) { defaults.set(data, forKey: Self.setupsKey) }
        }
    }
    @Published private(set) var state: ConsoleLinkState = .off
    @Published private(set) var status = ConsoleStatus()
    @Published private(set) var encoders = ConsoleEncoders()
    @Published private(set) var executors = ConsoleExecutors()
    @Published private(set) var cues = ConsoleCues()
    @Published private(set) var masters = ConsoleMasters()
    @Published private(set) var job = ConsoleJob()
    /// The last thing that didn't work, for a few seconds.
    @Published private(set) var problem: String?
    /// Lines run from the app, newest first.
    @Published private(set) var recentLines: [String]

    private let defaults: UserDefaults
    private var link: ConsoleLink?
    /// Connected until told otherwise, across trips to the background.
    private var wanted = false
    private var watching: [ConsolePart: Int] = [:]
    private var queues: [String: Task<Void, Never>] = [:]
    private var clearProblem: Task<Void, Never>?

    private static let kindKey = "console.kind"
    private static let setupsKey = "console.setups"
    private static let linesKey = "console.recentLines"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        kind = ConsoleKind(rawValue: defaults.string(forKey: Self.kindKey) ?? "") ?? .ma3
        setups = (defaults.data(forKey: Self.setupsKey)).flatMap { try? JSONDecoder().decode([String: Setup].self, from: $0) } ?? [:]
        recentLines = defaults.stringArray(forKey: Self.linesKey) ?? []
    }

    var setup: Setup {
        get { setups[kind.rawValue] ?? Setup() }
        set { setups[kind.rawValue] = newValue }
    }

    private func account(_ kind: ConsoleKind) -> String { "console-\(kind.rawValue)" }

    var password: String {
        get { Keychain.password(for: account(kind)) ?? "" }
        set {
            Keychain.setPassword(newValue, for: account(kind))
            objectWillChange.send()
        }
    }

    // MARK: - Connecting

    /// Connects, unless it's told not to be connected or isn't set up.
    func connectIfSetUp() {
        guard link == nil, setup.isReady else { return }
        connect()
    }

    func connect() {
        guard setup.isReady else { return }
        drop()
        wanted = true
        let setup = setup
        let link: ConsoleLink
        switch kind {
        case .ma3:
            link = MA3Link(host: setup.host, oscPort: setup.oscPort, prefix: setup.oscPrefix.isEmpty ? nil : setup.oscPrefix)
        case .ma2:
            link = MA2Link(host: setup.host, user: setup.user, password: password)
        }
        self.link = link
        link.onEvent = { [weak self, weak link] event in
            guard let self, let link, self.link === link else { return }
            self.heard(event)
        }
        link.connect()
        shareWatching()
    }

    func disconnect() {
        wanted = false
        drop()
    }

    private func drop() {
        link?.onEvent = nil
        link?.disconnect()
        link = nil
        queues = [:]
        state = .off
        forget()
    }

    private func forget() {
        status = ConsoleStatus()
        encoders = ConsoleEncoders()
        executors = ConsoleExecutors()
        cues = ConsoleCues()
        masters = ConsoleMasters()
        job = ConsoleJob()
    }

    private func restart() {
        let again = wanted
        disconnect()
        if again { connect() }
    }

    /// iOS stops the network soon after the app leaves the screen, so the
    /// console is told, and lets go of anything held.
    func background() {
        guard link != nil else { return }
        drop()
    }

    func foreground() {
        if wanted, link == nil { connect() }
    }

    private func heard(_ event: ConsoleEvent) {
        switch event {
        case let .state(new):
            guard new != state else { return }
            state = new
            if !new.isConnected { forget() } else { shareWatching() }
        case let .status(new): if new != status { status = new }
        case let .encoders(new): if new != encoders { encoders = new }
        case let .executors(new): if new != executors { executors = new }
        case let .cues(new): if new != cues { cues = new }
        case let .masters(new): if new != masters { masters = new }
        case let .job(new): if new != job { job = new }
        }
    }

    // MARK: - What's on screen

    func show(_ parts: Set<ConsolePart>) {
        for part in parts { watching[part, default: 0] += 1 }
        shareWatching()
    }

    func hide(_ parts: Set<ConsolePart>) {
        for part in parts { watching[part] = max(0, (watching[part] ?? 0) - 1) }
        shareWatching()
    }

    private func shareWatching() {
        let parts = Set(watching.filter { $0.value > 0 }.keys).union([.status])
        guard let link else { return }
        Task { try? await link.send(.watch(parts)) }
    }

    // MARK: - Asking for things

    /// Sends it after whatever's before it in the same line (`ConsolePress`).
    func send(_ request: ConsoleRequest) {
        guard let link else {
            say("Not connected to the console.")
            return
        }
        // These look after themselves: the newest fader level replaces one
        // that's waiting.
        switch request {
        case .fader, .turn:
            Task { await perform(request, on: link) }
            return
        default: break
        }
        let queue = ConsolePress.queue(request)
        let before = queues[queue]
        let asked = Date()
        queues[queue] = Task { [weak self] in
            await before?.value
            guard let self, self.link === link else { return }
            guard ConsolePress.mayGo(request, waited: Date().timeIntervalSince(asked)) else {
                self.say("The console was too slow, so that wasn't sent late.")
                return
            }
            await self.perform(request, on: link)
        }
    }

    private func perform(_ request: ConsoleRequest, on link: ConsoleLink) async {
        do {
            try await link.send(request)
        } catch {
            if self.link === link { say(error.localizedDescription) }
        }
    }

    /// Runs a line and keeps it in the list of recent ones.
    func run(_ line: String, remember: Bool = false) {
        let line = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return }
        if remember {
            recentLines = Array(([line] + recentLines.filter { $0 != line }).prefix(12))
            defaults.set(recentLines, forKey: Self.linesKey)
        }
        send(.command(line))
    }

    func pool(_ kind: String) async throws -> ConsolePool {
        guard let link else { throw ConsoleError("Not connected to the console.") }
        return try await link.pool(kind)
    }

    /// The Showfile Starter's code, run on a grandMA3.
    func build(_ lua: String) async throws {
        guard let link = link as? MA3Link, state.isConnected else { throw ConsoleError("Connect to a grandMA3 first.") }
        _ = try await link.run(lua)
    }

    /// Lua run on a grandMA3, and what it answered (the Show Reader).
    func run(_ lua: String) async throws -> Data {
        guard let link = link as? MA3Link, state.isConnected else { throw ConsoleError("Connect to a grandMA3 first.") }
        return try await link.runData(lua)
    }

    func answer(_ question: String, with button: String) {
        guard let link = link as? MA3Link else { return }
        Task {
            do { try await link.answer(question, with: button) } catch { say(error.localizedDescription) }
        }
    }

    func stopBuilding() async {
        await (link as? MA3Link)?.stopJob()
    }

    private func say(_ text: String) {
        problem = text
        clearProblem?.cancel()
        clearProblem = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { self?.problem = nil }
        }
    }

    // MARK: - The console's own screen

    /// The web remote's page, logged in where the console takes that in the address.
    var screenURL: URL? {
        let host = setup.host.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty else { return nil }
        var parts = URLComponents()
        parts.scheme = "http"
        parts.host = host
        guard kind == .ma3 else { return parts.url }
        parts.port = 8080
        parts.path = "/"
        let user = setup.user.trimmingCharacters(in: .whitespaces)
        if !user.isEmpty {
            parts.queryItems = [URLQueryItem(name: "user", value: user), URLQueryItem(name: "password", value: password)]
        }
        return parts.url
    }
}
