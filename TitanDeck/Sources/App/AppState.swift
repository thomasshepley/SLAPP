// App/AppState.swift
import Combine
import SwiftUI
import UIKit

/// The one object that knows about all three layers. Deck, Titan and Remote
/// never talk to each other directly - everything is wired up here.
@MainActor
final class AppState: ObservableObject {
    enum Mode: Hashable {
        case remote
        case deck
        case console
        case companion
        case network
        case slates
        case fx
        case settings
    }

    @Published var mode: Mode = .remote
    /// The AirDrop-style "Send to PC" sheet (M16).
    @Published var showingFileDrop = false
    @Published var titanHost: String {
        didSet {
            let host = titanHost
            UserDefaults.standard.set(host, forKey: SettingsKeys.titanHost)
            Task { await titan.setHost(host) }
            deskLink.setHost(host)
            watch.shareHost(host)
        }
    }
    /// Titan calls through TitanDeck Host (4436) instead of straight to Titan
    /// (4430), so the Host's Titan log shows every one, with Titan's errors.
    @Published var titanViaHost: Bool {
        didSet {
            UserDefaults.standard.set(titanViaHost, forKey: SettingsKeys.titanViaHost)
            let port = titanPort
            Task { await titan.setPort(port) }
        }
    }
    var titanPort: Int { titanViaHost ? TitanEndpoints.viaHostPort : TitanEndpoints.defaultPort }
    /// Newest first, capped - shown on the Settings screen as a latency log.
    @Published private(set) var recentResults: [TitanResult] = []
    @Published private(set) var titanVersion: String?
    @Published private(set) var isCheckingConnection = false
    /// Stream Deck Kit only gets key events while we're in the foreground;
    /// coming back is noted in the connection log (no pop-up since 0.39.2).
    private var wasBackgrounded = false
    @Published var rdpSettings: RDPSettings {
        didSet { rdpSettings.save() }
    }
    /// Size of the remote view, so the RDP session can match it 1:1.
    var remoteViewSize: CGSize = .zero
    private var didAutoConnect = false

    let titan: TitanClient
    let deck: DeckSessionController
    let rdp: RDPSession
    let heartbeat: TitanHeartbeat
    let network: NetworkMonitor
    let localNetwork: LocalNetworkPermission
    /// Soak-test log of every drop-out and recovery (M7).
    let connectionLog: ConnectionLogStore
    /// Lights deck keys for playbacks that are live in Titan (M8).
    let playbackState: PlaybackStatePoller
    /// Apple Watch GO button, iPhone side (M10).
    let watch: WatchBridge
    /// Files queued for the PC (M16), through the Host or the shared folder.
    let fileDrop: FileDropStore
    /// A grandMA3 or grandMA2 (the Console tab).
    let console: ConsoleStore
    /// The show Wi-Fi from the UniFi console (M17).
    let unifi: UniFiStore
    /// The Slate Book, kept by TitanDeck Host from Titan's sACN.
    let slates: SlateStore
    private var slateWatch: Task<Void, Never>?
    /// TitanDeck Host on the PC: pairing, PC health, files both ways (M18).
    let host: HostStore
    /// The ways a keypad line gets to the desk: tested and chosen on the Host (0.21+).
    let deskRoutes: DeskRoutesStore
    /// What's typed on the deck keypad, shown under the remote desktop.
    let keypad: KeypadReadoutStore
    /// Titan's UI WebAPI: follows the desk's selection, and takes the deck's
    /// commands while it's up so they land in the desk's own programmer.
    let deskLink: DeskLink
    /// The selected fixture's live level from sACN, through the Host.
    let intensity: IntensityReader
    /// The FX tab's effects (videos and bitmaps for Prism).
    let fxLibrary: FXLibraryStore
    /// Which Titan fixtures, groups and playbacks the deck's FX page drives.
    @Published var fxSettings = DeckFX.Settings.load() {
        didSet { fxSettings.save() }
    }
    /// Sync with Prism's folder and numbering (FX tab > Prism Setup), and the Host's last answer.
    @Published var prismSync = PrismSync.Settings.load() {
        didSet { prismSync.save() }
    }
    @Published private(set) var lastPrismMedia: HostPrismMedia?
    @Published private(set) var syncingPrism = false
    @Published private(set) var prismSyncError: String? = nil {
        didSet { if let prismSyncError { fxLibrary.lastMessage = prismSyncError } }
    }
    private var fxSubscriptions = Set<AnyCancellable>()
    /// The Groups page's sets (Settings > Deck > Groups page) and the one in use.
    @Published var groupSettings = DeckGroups.Settings.load() {
        didSet {
            groupSettings.save()
            deck.groupSettings = groupSettings
        }
    }
    private var logSubscriptions = Set<AnyCancellable>()
    private let store: ProfileStore

    private static let maxResults = 25

    init() {
        let host = UserDefaults.standard.string(forKey: SettingsKeys.titanHost) ?? ""
        titanHost = host
        let viaHost = UserDefaults.standard.bool(forKey: SettingsKeys.titanViaHost)
        titanViaHost = viaHost
        rdpSettings = RDPSettings.load()
        rdp = RDPSession()
        heartbeat = TitanHeartbeat()
        network = NetworkMonitor()
        localNetwork = LocalNetworkPermission()
        connectionLog = ConnectionLogStore()
        playbackState = PlaybackStatePoller()
        watch = WatchBridge.shared
        fileDrop = FileDropStore()
        console = ConsoleStore()
        unifi = UniFiStore()
        let hostStore = HostStore()
        self.host = hostStore
        slates = SlateStore(client: { [weak hostStore] in hostStore?.client })
        deskRoutes = DeskRoutesStore(client: { [weak hostStore] in hostStore?.client })
        keypad = KeypadReadoutStore()
        fxLibrary = FXLibraryStore()
        let titan = TitanClient(host: host, port: viaHost ? TitanEndpoints.viaHostPort : TitanEndpoints.defaultPort)
        self.titan = titan
        let deskLink = DeskLink(api: titan)
        self.deskLink = deskLink
        intensity = IntensityReader(api: titan, host: { [weak hostStore] in hostStore?.client },
                                    deskLinked: { [weak deskLink] in deskLink?.isLinked ?? false })
        let store = ProfileStore()
        self.store = store
        deck = DeckSessionController(profile: DeckProfile.starting(from: store.load()))

        deck.onAction = { [weak self] action, keyIndex in
            self?.fire(action, fromKey: keyIndex)
        }
        deck.onOpenSettings = { [weak self] in
            self?.mode = .settings
        }
        deck.onProfileChanged = { [weak self] profile in
            self?.save(profile)
        }
        deck.onSlate = { [weak self] command, keyIndex in
            guard let self else { return }
            Task {
                let ok = await self.slates.perform(command)
                self.deck.report(success: ok, forKey: keyIndex)
                if !ok, let problem = self.slates.problem {
                    self.connectionLog.record(.key, .info, "Slate: \(problem)")
                }
            }
        }
        slates.onState = { [weak self] state in
            self?.deck.slateState = state
        }
    }

    /// Keeps the deck's Slate page showing the Host's slate and take while
    /// it's up (the Slates tab refreshes itself).
    private func watchSlates() {
        slateWatch?.cancel()
        slateWatch = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if case .slate? = self.deck.flowOverlay { await self.slates.refreshState() }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    func start() {
        if showingStartup { deck.startSplash() }
        startConnectionLog()
        watchSlates()
        UIApplication.shared.isIdleTimerDisabled = true
        deck.start()
        network.start()
        localNetwork.check()
        heartbeat.start(client: titan) { [weak self] in
            !(self?.titanHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }
        // Titan back (or first answering): the WebAPI is the desk's user again if asked.
        heartbeat.$health
            .map(\.isReachable)
            .removeDuplicates()
            .filter { $0 }
            .sink { [weak self] _ in Task { await self?.applySharedUser() } }
            .store(in: &fxSubscriptions)
        playbackState.onChange = { [weak self] active in
            self?.deck.setActivePlaybacks(active)
        }
        playbackState.onWorkspaceNames = { [weak self] names in
            self?.deck.setWorkspaceNames(names)
        }
        playbackState.onHandles = { [weak self] handles in
            guard let self else { return }
            let cues = Self.cueChoices(handles)
            self.deck.setAvailableCues(cues)
            self.syncFXRunning(cues)
        }
        deck.onNeedCues = { [weak self] in
            guard let self else { return }
            Task {
                if let handles = await self.titan.playbackHandles() {
                    self.deck.setAvailableCues(Self.cueChoices(handles))
                }
            }
        }
        deck.onNeedMasters = { [weak self] in
            Task { await self?.refreshMasters() }
        }
        deck.onFX = { [weak self] command, keyIndex in
            Task { await self?.runFX(command, keyIndex: keyIndex) }
        }
        deck.onNeedFXZones = { [weak self] in
            Task { await self?.refreshFXZones() }
        }
        deck.groupSettings = groupSettings
        deck.onNeedGroups = { [weak self] set in
            Task { await self?.refreshGroups(set: set) }
        }
        deck.onGroupSetChosen = { [weak self] set in
            self?.groupSettings.chosen = set
        }
        deck.onPickGroup = { [weak self] titanId, keyIndex in
            Task { await self?.selectGroup(titanId: titanId, keyIndex: keyIndex) }
        }
        fxLibrary.$index
            .map { $0.items.compactMap(\.deckItem) }
            .removeDuplicates()
            .sink { [weak self] items in self?.deck.fxItems = items }
            .store(in: &fxSubscriptions)
        // The Watch's cue list: the deck's GO keys, then Titan's named playbacks.
        deck.$profile.map(\.cueSlots).removeDuplicates()
            .combineLatest(deck.$availableCues.removeDuplicates())
            .map { DeckCues.watchCues(slots: $0, choices: $1) }
            .removeDuplicates()
            .sink { [weak self] cues in self?.watch.shareCues(cues) }
            .store(in: &fxSubscriptions)
        // The FX page is Test mode only for now.
        deck.fxEnabled = !UserDefaults.standard.bool(forKey: SettingsKeys.showMode)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .map { _ in !UserDefaults.standard.bool(forKey: SettingsKeys.showMode) }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] enabled in self?.deck.fxEnabled = enabled }
            .store(in: &fxSubscriptions)
        deck.flashFadeRules = flashFadeRules
        deck.heldColorHex = heldKeyColour
        deskLink.citpSelection = { [weak self] in
            guard let client = self?.host.client else { return nil }
            do {
                return .success(try await client.citpSelection())
            } catch {
                return .failure(error)
            }
        }
        deskLink.onSelection = { [weak self] fixtures in
            self?.deck.setDeskSelection(fixtures)
        }
        deskLink.onLinkChange = { [weak self] linked in
            guard let self else { return }
            self.deck.deskLinked = linked
            self.connectionLog.record(.app, .info, linked
                ? "Desk link up: following the desk's selection, deck commands go to the desk's programmer"
                : "Desk link down: deck commands go to Titan's WebAPI user (4430)")
        }
        deck.onColourShown = { [weak self] in
            Task { await self?.refreshCurrentKelvin() }
        }
        deck.onSelectionChanged = { [weak self] fixtures in
            guard let self else { return }
            // A new selection's CCT: what the deck set on these fixtures, else
            // unknown until Titan says (a lit colour palette) or one is applied.
            if Set(fixtures) != self.kelvinFixtures {
                let known = self.programmer.kelvin(for: fixtures)
                self.kelvinFixtures = known == nil ? [] : Set(fixtures)
                self.deck.setCurrentKelvin(known)
            }
            if !fixtures.isEmpty {
                Task { [weak self] in
                    // Once Titan has the selection, ask which colour palette it shows lit.
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    guard let self, self.deck.selectedFixtures == fixtures else { return }
                    await self.refreshCurrentKelvin()
                }
            }
            self.intensity.setFixtures(fixtures)
            self.showTypedLevel()
            // Typed on the desk: the deck's WebAPI user selects the same fixtures,
            // so the intensity, flash and colour keys act on them. (Following the
            // desk's selection does this itself.)
            if self.keypadTypesOnDesk, !self.deskLink.isLinked {
                let titan = self.titan
                Task { await titan.selectFixtures(userNumbers: fixtures) }
            }
        }
        intensity.onLevel = { [weak self] level in
            self?.deck.setLiveLevel(level)
        }
        deskLink.setHost(titanHost)
        playbackState.start(client: titan) { [weak self] in
            self?.heartbeat.health.isReachable ?? false
        }
        watch.start(titan: titan) { [weak self] command, result in
            guard let self else { return }
            self.recentResults.insert(result, at: 0)
            if self.recentResults.count > Self.maxResults {
                self.recentResults.removeLast(self.recentResults.count - Self.maxResults)
            }
            if !result.ok {
                self.connectionLog.record(.key, .info, "Watch \(command.action.summary) failed: \(result.error ?? "no reply")")
            }
        }
        watch.shareHost(titanHost)
    }

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .background:
            wasBackgrounded = true
            console.background()
            connectionLog.record(.app, .info, "Went to background")
            Log.deck("App went to background - Stream Deck keys are inactive until it returns")
        case .active:
            if wasBackgrounded {
                wasBackgrounded = false
                connectionLog.record(.app, .info, "Back in foreground")
            }
            console.foreground()
            UIApplication.shared.isIdleTimerDisabled = true
            localNetwork.check()
        default:
            break
        }
    }

    /// The loading screen (health checks, then Continue) is up; the deck
    /// shows the TitanDeck logo meanwhile.
    @Published private(set) var showingStartup = true

    func finishStartup() {
        showingStartup = false
        deck.endSplash()
    }

    // MARK: - Titan

    /// Fire an action at Titan. Pass the key index when it came from the deck
    /// so a failure can flash that key red.
    /// The keypad and Quick Keys type on the Titan PC (Settings > Desk), so
    /// they're on the desk's own command line and programmer. Off from 0.41
    /// to 0.44 (it glitched: keys went one at a time, unconfirmed); back in
    /// 0.45 at the user's ask, a whole line at a time and confirmed by
    /// TitanDeck Host 0.19. Groups and FX stay on the WebAPI.
    @Published var keypadOnDesk = UserDefaults.standard.object(forKey: SettingsKeys.keypadOnDesk) as? Bool ?? true {
        didSet { UserDefaults.standard.set(keypadOnDesk, forKey: SettingsKeys.keypadOnDesk) }
    }
    /// On, and there's a way to type: a paired TitanDeck Host, or the remote
    /// desktop connected. Otherwise the keypad goes through the WebAPI.
    var keypadTypesOnDesk: Bool { keypadOnDesk && (host.client != nil || rdp.state == .connected) }
    /// A typed selection has been seen arriving over CITP, so one that
    /// doesn't arrive is worth a red key (never before it's known to work).
    private var citpConfirmsTyping = false
    /// A key press waiting to be typed on the desk.
    private struct DeskPress {
        let action: TitanAction
        let keys: [String]
        let keypadLine: UUID?
        let keyIndex: Int?
        /// Done through Titan's WebAPI instead when it can't be typed (RIG's
        /// keys with no Host or remote desktop to type them).
        var webAPIIfNotTyped = false
        /// A whole keypad line (0.45): typed in a request of its own, and its
        /// result goes here rather than to the key.
        var answer: ((TitanResult) -> Void)?
    }
    /// Presses waiting for the desk, in the order pressed.
    private var deskPresses: [DeskPress] = []
    /// Typing what's waiting; nil when there's nothing to type.
    private var deskTyping: Task<Void, Never>?
    /// The level (0-1) a desk-typed hold-for-0% puts back when let go.
    private var flashRestore: Double?
    /// A faded flash being typed on the desk in steps, and the last level
    /// (0-1) it typed, so letting go mid-fade fades back up from there.
    private var flashRamp: Task<Void, Never>?
    private var rampLevel: Double?
    /// The level last typed on the desk for a selection, for quick nudges in a
    /// row (the sACN reading takes a moment to catch up) and for when there's
    /// no live reading at all.
    private var typedLevel: (level: Double, at: Date, fixtures: [Int])?
    /// Levels and CCTs the deck has set in its WebAPI programmer, per
    /// fixture (0.44.1), so they show again when a fixture is reselected.
    private var programmer = DeckProgrammer()

    /// The selected fixtures' level now: what was just typed, else the live
    /// reading (sACN, with the patch from Titan over CITP or a report), else
    /// whatever the deck last typed for this same selection.
    private var currentLevel: Double? {
        let typed: (level: Double, at: Date, fixtures: [Int])? =
            typedLevel.flatMap { Set($0.fixtures) == Set(deck.selectedFixtures) ? $0 : nil }
        if let typed, Date().timeIntervalSince(typed.at) < 2 { return typed.level }
        return deck.liveLevel ?? typed?.level ?? programmer.level(for: deck.selectedFixtures)
    }

    private func rememberTyped(_ level: Double, fixtures: [Int]? = nil) {
        typedLevel = (level, Date(), fixtures ?? deck.selectedFixtures)
        showTypedLevel()
    }

    /// The flash key shows the level last typed for this selection when
    /// there's no live reading.
    private func showTypedLevel() {
        deck.typedLevel = typedLevel.flatMap { Set($0.fixtures) == Set(deck.selectedFixtures) ? $0.level : nil }
            ?? programmer.level(for: deck.selectedFixtures)
    }

    func fire(_ action: TitanAction, fromKey keyIndex: Int? = nil) {
        let typing = keypad.readout.current?.text
        let keypadLine = keypad.press(action)
        intensity.deckWillSend(action)
        // A flash or fade moves the level on purpose: nothing to check it against.
        if case .dimmerFlash = action { intensity.cancelFollowCheck() }
        keypad.problem = nil
        // Decided once per press: typed on the desk, or through the WebAPI.
        let keypadTypesOnDesk = self.keypadTypesOnDesk
        if keypadTypesOnDesk {
            if runKeypadOnDesk(action, typing: typing, keypadLine: keypadLine, keyIndex: keyIndex) { return }
        } else if runKeypad(action, typing: typing, keypadLine: keypadLine, keyIndex: keyIndex) {
            return
        }
        if !keypadTypesOnDesk, case .dimmerFlash(let down, let seconds) = action, !deck.selectedFixtures.isEmpty,
           let levels = programmedFlashLevels(down: down) {
            levelThroughWebAPI(action, from: levels.from, to: levels.to, seconds: seconds,
                               keypadLine: keypadLine, keyIndex: keyIndex)
            return
        }
        let needsLevel = switch action {
        case .adjustIntensity, .dimmerFlash(down: true, seconds: _): true
        default: false
        }
        if keypadTypesOnDesk, needsLevel, !deck.selectedFixtures.isEmpty, currentLevel == nil {
            // The WebAPI's own programmer isn't the desk's: nudging or flashing
            // there did nothing you could see, or gave odd levels.
            finish(TitanResult(action: action, ok: false, statusCode: nil, milliseconds: 0,
                               error: "TitanDeck doesn't know the level yet, so it can't nudge it or put it back after Hold for 0%. Set it once from the keypad (\"@ 50\"): the level then shows, and TitanDeck Host learns where that fixture type's dimmer is. " + (intensity.whyNotLive ?? ""),
                               date: Date()),
                   keypadLine: keypadLine, keyIndex: keyIndex)
            return
        }
        if keypadTypesOnDesk, case .dimmerFlash(down: false, seconds: _) = action, flashRestore == nil,
           !deck.selectedFixtures.isEmpty {
            return   // the press was refused (level unknown): nothing to put back
        }
        if keypadTypesOnDesk, case .dimmerFlash(let down, let seconds?) = action, seconds > 0,
           !deck.selectedFixtures.isEmpty, let levels = flashFadeLevels(down: down) {
            rampOnDesk(action, from: levels.from, to: levels.to, seconds: seconds, keypadLine: keypadLine, keyIndex: keyIndex)
            return
        }
        if keypadTypesOnDesk, let keys = deskLevelKeys(for: action) {
            queueOnDesk(action, keys: keys, keypadLine: keypadLine, keyIndex: keyIndex)
            return
        }
        if keypadTypesOnDesk, deck.deskLinked, let keys = rigKeys(for: action) {
            // RIG on the desk's own selection: the fixture's number typed.
            queueOnDesk(action, keys: keys, keypadLine: keypadLine, keyIndex: keyIndex, webAPIIfNotTyped: true)
            return
        }
        // Linked to the desk, commands act on the desk's own programmer. Cue
        // times are the show's, so they're set through the WebAPI's own
        // editor, leaving the operator's editor as it is.
        var client = deskLink.commandClient ?? titan
        if case .setCueFade(let id, let fadeOut, let seconds) = action {
            client = titan
            // The Host does it when it can: a better way then only needs a Host update.
            if let hostClient = host.client {
                Task {
                    let byHost = await hostAction(action) {
                        try await hostClient.cueFade(titanId: id, fadeOut: fadeOut, seconds: seconds)
                    }
                    let result: TitanResult
                    if let byHost { result = byHost } else { result = await titan.perform(action) }
                    finish(result, keypadLine: keypadLine, keyIndex: keyIndex)
                }
                return
            }
        }
        // A nudge through the WebAPI: without a live reading, the level the
        // deck shows follows it (the level before plus the nudge).
        // The programmer then holds the level before plus the nudge (0.44.1:
        // remembered for the fixtures, so it shows when they're reselected).
        let nudgedFrom: Double? = {
            guard case .adjustIntensity = action else { return nil }
            return currentLevel
        }()
        let fixtures = deck.selectedFixtures
        if case .adjustIntensity(let percent) = action, let nudgedFrom {
            intensity.willSet(level: DeskKeys.nudged(nudgedFrom * 100, by: percent) / 100, fixtures: fixtures)
        }
        Task {
            let result = await client.perform(action)
            if result.ok, case .adjustIntensity(let percent) = action, let nudgedFrom {
                let level = DeskKeys.nudged(nudgedFrom * 100, by: percent) / 100
                programmer.setLevel(level, for: fixtures)
                if deck.liveLevel == nil { rememberTyped(level, fixtures: fixtures) }
                intensity.deckSet(level: level)
            }
            finish(result, keypadLine: keypadLine, keyIndex: keyIndex)
        }
    }

    // MARK: - Sharing the desk's user (0.42, experimental)

    /// The deck's WebAPI client as one of the show's users (Settings > Desk
    /// link > Share the desk's user): Titan keeps a programmer per user, so
    /// as the desk's user the deck's selection and levels may be the desk's.
    /// Not documented; the user is testing it. Titan forgets it when it
    /// restarts, so it's set again whenever Titan comes back.
    @Published var sharesDeskUser = UserDefaults.standard.bool(forKey: "titan.sharesDeskUser") {
        didSet {
            UserDefaults.standard.set(sharesDeskUser, forKey: "titan.sharesDeskUser")
            Task { await applySharedUser() }
        }
    }
    @Published var sharedUserId: Int? = UserDefaults.standard.object(forKey: "titan.sharedUserId") as? Int {
        didSet {
            UserDefaults.standard.set(sharedUserId, forKey: "titan.sharedUserId")
            if sharesDeskUser { Task { await applySharedUser() } }
        }
    }
    @Published private(set) var titanUsers: [TitanUsers.User] = []
    @Published private(set) var sharedUserStatus: String?
    /// The WebAPI's own user, to go back to when sharing's turned off.
    private var ownWebAPIUser: Int? = UserDefaults.standard.object(forKey: "titan.ownWebAPIUser") as? Int

    func loadTitanUsers() async {
        let (users, answer) = await titan.users()
        titanUsers = users
        let current = await titan.currentUser()
        if ownWebAPIUser == nil, !sharesDeskUser, let id = current.id {
            ownWebAPIUser = id
            UserDefaults.standard.set(id, forKey: "titan.ownWebAPIUser")
        }
        // Titan 19 lists no users to the WebAPI (no Users handles, and the
        // menu list fails inside Titan), so say plainly what it does say.
        let whoAmI = current.id.map { id in "user \(id)" + (current.name.map { " (\($0))" } ?? "") } ?? current.name ?? "unknown"
        sharedUserStatus = users.isEmpty
            ? "Titan doesn't list its users to the WebAPI. It says the deck's WebAPI is \(whoAmI)."
              + (answer.map { "\n\nWhat Titan said: " + String($0.prefix(160)) } ?? "")
            : "The deck's WebAPI is \(whoAmI)"
    }

    private func applySharedUser() async {
        guard sharesDeskUser || ownWebAPIUser != nil else { return }
        let before = await titan.currentUser()
        if ownWebAPIUser == nil, let id = before.id, id != sharedUserId {
            ownWebAPIUser = id
            UserDefaults.standard.set(id, forKey: "titan.ownWebAPIUser")
        }
        guard let target = sharesDeskUser ? sharedUserId : ownWebAPIUser else { return }
        guard before.id != target else {
            sharedUserStatus = "The deck's WebAPI is user \(before.name ?? "\(target)")"
            return
        }
        let result = await titan.setUser(target)
        let after = await titan.currentUser()
        sharedUserStatus = result.ok
            ? "The deck's WebAPI is now user \(after.name ?? "\(target)")" + (after.id == target ? "" : " (Titan says user \(after.id.map(String.init) ?? "?"))")
            : "Titan didn't change the WebAPI's user: " + (result.error ?? "no answer")
        connectionLog.record(.app, .info, sharedUserStatus ?? "")
    }

    // MARK: - Keypad typed on the desk (0.45)

    /// The deck's keypad typed on the Titan PC, a whole line at a time. The
    /// deck builds the line itself (numbers, @, THRU only change what it
    /// shows); Enter sends it in one go, so it's typed whole or not at all,
    /// and TitanDeck Host (0.19) answers when its window has typed it, or
    /// says why not. Before 0.41 every key went on its own, unconfirmed: a
    /// dropped digit left "@ 50 Enter" for whatever was selected. Exit with
    /// a line drops the line; without one it's the desk's Exit, and a bare
    /// Enter the desk's Enter. Clear with a line drops it; with fixtures
    /// selected it clears the desk's selection (CITP); with nothing selected,
    /// every programmer. False for anything that isn't a keypad key.
    private func runKeypadOnDesk(_ action: TitanAction, typing: String?, keypadLine: UUID?, keyIndex: Int?) -> Bool {
        let done = { (ok: Bool, error: String?, detail: String?) in
            self.finish(TitanResult(action: action, ok: ok, statusCode: nil, milliseconds: 0, error: error, date: Date(), detail: detail),
                        keypadLine: keypadLine, keyIndex: keyIndex)
        }
        switch action {
        case .keypadDigit, .keypadAt, .keypadThro:
            done(true, nil, nil)
            return true
        case .keypadExit:
            if typing != nil {
                done(true, nil, nil)
            } else {
                queueOnDesk(action, keys: ["exit"], keypadLine: keypadLine, keyIndex: keyIndex)
            }
            return true
        case .keypadEnter:
            guard let typing, !typing.isEmpty else {
                queueOnDesk(action, keys: ["enter"], keypadLine: keypadLine, keyIndex: keyIndex)
                return true
            }
            guard let keys = DeskKeys.line(typing), keys.count <= HostClient.maxDeskKeys else {
                done(false, "\"\(typing)\" is too long to type on the desk in one go, so none of it was typed", nil)
                return true
            }
            let fixtures = DeskKeys.typedFixtures(typing)
            let level = DeskKeys.typedLevel(typing)
            // The deck shows the new selection straight away (after this
            // call); if the line isn't typed, it goes back to this one.
            let before = deck.selectedFixtures
            // The Host watches these fixtures for the level arriving: that's
            // how it learns where their dimmer is.
            if let level { intensity.willSet(level: level / 100, fixtures: fixtures ?? before) }
            Task {
                let typed = await typeLine(action, keys: keys)
                guard typed.ok else {
                    if fixtures != nil { deck.restoreSelection(before) }
                    finish(typed, keypadLine: keypadLine, keyIndex: keyIndex)
                    return
                }
                if let level {
                    // "101 @ 50" is about 101; "@ 50" the selection as it was.
                    programmer.setLevel(level / 100, for: fixtures ?? before)
                    rememberTyped(level / 100, fixtures: fixtures ?? before)
                    intensity.deckSet(level: level / 100)
                }
                var result = typed
                if let fixtures, let problem = await deskDisagrees(with: fixtures) {
                    result = TitanResult(action: action, ok: false, statusCode: nil, milliseconds: typed.milliseconds,
                                         error: problem, date: typed.date)
                }
                finish(result, keypadLine: keypadLine, keyIndex: keyIndex)
            }
            return true
        case .keypadClear:
            // Like the desk: the first Clear empties what's typed (on the
            // deck), the next the selection, and only with nothing selected
            // the programmers (`DeckFlow.clearStep`).
            let step = DeckFlow.clearStep(typing: typing != nil, hasSelection: !deck.selectedFixtures.isEmpty)
            if step == .line {
                done(true, nil, nil)
                return true
            }
            let selectionOnly = step == .selection
            if !selectionOnly { forgetProgrammer() }
            Task {
                var problems: [String] = []
                // The desk's selection: over CITP when the Host hears the desk
                // (it can only clear), else every user's through the WebAPI.
                if case .linkedViaCitp = deskLink.state, let hostClient = host.client,
                   let byHost = await hostAction(action, { try await hostClient.clearSelection() }) {
                    if !byHost.ok { problems.append("the desk's selection: " + (byHost.error ?? "TitanDeck Host couldn't clear it")) }
                    _ = await titan.clearSelection()
                } else {
                    let selection = await titan.clearSelection(everyUser: true)
                    if !selection.ok { problems.append("selection: " + (selection.error ?? "Titan didn't take it")) }
                }
                if !selectionOnly {
                    // Every programmer: what was typed is in the desk's, the
                    // colour keys' in the deck's own. (Titan's Clear key is
                    // Alt+C, and the Host never types Alt.)
                    let cleared = await titan.clearProgrammer(everyUser: true)
                    if !cleared.ok { problems.append("programmer: " + (cleared.error ?? "Titan didn't take it")) }
                }
                done(problems.isEmpty, problems.isEmpty ? nil : problems.joined(separator: "; "),
                     selectionOnly ? "cleared the selection (CLEAR again clears the programmers)" : "cleared every programmer")
            }
            return true
        default:
            return false
        }
    }

    /// Types one whole line on the desk, after anything already waiting.
    private func typeLine(_ action: TitanAction, keys: [String]) async -> TitanResult {
        await withCheckedContinuation { continuation in
            deskPresses.append(DeskPress(action: action, keys: keys, keypadLine: nil, keyIndex: nil,
                                         answer: { continuation.resume(returning: $0) }))
            startDeskTyping()
        }
    }

    /// After a selection is typed, the desk's selection over CITP should be
    /// those fixtures. Nil when it is, or when that can't be told (no CITP
    /// link, or CITP has never yet shown a typed selection on this desk);
    /// else what the desk has instead.
    private func deskDisagrees(with fixtures: [Int]) async -> String? {
        guard case .linkedViaCitp = deskLink.state else { return nil }
        let wanted = Set(fixtures)
        for _ in 0 ..< 6 {
            if Set(deskLink.selection) == wanted {
                citpConfirmsTyping = true
                return nil
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        guard case .linkedViaCitp = deskLink.state else { return nil }
        let has = DeckFlow.compactSelection(deskLink.selection) ?? "nothing"
        let message = "Typed, but the desk shows \(has) selected, not \(DeckFlow.compactSelection(fixtures) ?? "them"). Is something else open on the desk (a menu, a text box)?"
        guard citpConfirmsTyping else {
            connectionLog.record(.key, .info, message + " (Not shown on the key: CITP hasn't confirmed a typed selection yet.)")
            return nil
        }
        return message
    }

    // MARK: - Keypad through the WebAPI (0.41)

    /// The deck's keypad done through Titan's WebAPI: the deck reads its own
    /// line, so nothing is typed anywhere. Numbers, @, THRU and Exit only
    /// build the line; Enter selects the fixtures named (clear, then select
    /// by number) and sets "@ level" (SetDimmerLevel); Clear clears the line,
    /// then the selection, then the programmer. On Titan 19 that's the WebAPI
    /// user's own (it outputs like any other), on 14-18 with the desk link
    /// the operator's. False for anything that isn't a keypad key.
    private func runKeypad(_ action: TitanAction, typing: String?, keypadLine: UUID?, keyIndex: Int?) -> Bool {
        let client = deskLink.commandClient ?? titan
        let done = { (ok: Bool, error: String?, detail: String?) in
            self.finish(TitanResult(action: action, ok: ok, statusCode: nil, milliseconds: 0, error: error, date: Date(), detail: detail),
                        keypadLine: keypadLine, keyIndex: keyIndex)
        }
        switch action {
        case .keypadDigit, .keypadAt, .keypadThro, .keypadExit:
            done(true, nil, nil)
            return true
        case .keypadEnter:
            guard let typing, !typing.isEmpty else {
                done(true, nil, nil)
                return true
            }
            let fixtures = DeskKeys.typedFixtures(typing)
            let level = DeskKeys.typedLevel(typing)
            // An "@" needs a level the deck can read (two digits): never just the selection.
            guard fixtures != nil || level != nil, level != nil || !typing.contains("@") else {
                done(false, "TitanDeck couldn't read \"\(typing)\": a fixture number (\"101\", \"1 THRU 10\"), then @ and a level in two digits (\"@ 05\", \"@ 50\", \"@ @\" for full)", nil)
                return true
            }
            if let level {
                rememberTyped(level / 100, fixtures: fixtures ?? deck.selectedFixtures)
                intensity.willSet(level: level / 100, fixtures: fixtures ?? deck.selectedFixtures)
            }
            Task {
                var problems: [String] = []
                if let fixtures, !(await client.selectFixtures(userNumbers: fixtures)) {
                    problems.append("Titan didn't select \(DeckFlow.compactSelection(fixtures) ?? "them")")
                }
                if let level {
                    let set = await client.perform(Self.dimmerLevel(level))
                    if set.ok {
                        programmer.setLevel(level / 100, for: fixtures ?? deck.selectedFixtures)
                        intensity.deckSet(level: level / 100)
                    } else {
                        problems.append("level \(Int(level))%: " + (set.error ?? "Titan didn't take it"))
                    }
                }
                done(problems.isEmpty, problems.isEmpty ? nil : problems.joined(separator: "; "), "\"\(typing)\" through the WebAPI")
            }
            return true
        case .keypadClear:
            // Like the desk: the first Clear empties what's typed, the next
            // the selection, and only with nothing selected the programmer
            // (`DeckFlow.clearStep`; 0.44.1-0.45.0 cleared both at once).
            let step = DeckFlow.clearStep(typing: typing != nil, hasSelection: !deck.selectedFixtures.isEmpty)
            if step == .line {
                done(true, nil, nil)
                return true
            }
            let selectionOnly = step == .selection
            if !selectionOnly { forgetProgrammer() }
            Task {
                var problems: [String] = []
                if !selectionOnly {
                    let cleared = await client.clearProgrammer()
                    if !cleared.ok { problems.append("programmer: " + (cleared.error ?? "Titan didn't take it")) }
                }
                let selection = await client.clearSelection()
                let left = await client.selectedFixtureIds() ?? []
                // Following the desk over CITP, the desk's selection goes too
                // (0.44.5, as before 0.41): else the desk keeps it, and
                // selecting the same fixtures there again isn't a change, so
                // it never came back to the deck. The Host tells Titan nothing
                // is selected; it can only clear, never select.
                if case .linkedViaCitp = deskLink.state, let hostClient = host.client,
                   let byHost = await hostAction(action, { try await hostClient.clearSelection() }), !byHost.ok {
                    problems.append("the desk's selection: " + (byHost.error ?? "TitanDeck Host couldn't clear it"))
                }
                if !selection.ok || !left.isEmpty {
                    problems.append("selection: " + (selection.error ?? "\(left.count) still selected"))
                }
                done(problems.isEmpty, problems.isEmpty ? nil : problems.joined(separator: "; "),
                     selectionOnly ? "cleared the selection (CLEAR again clears the programmer)" : "cleared the programmer")
            }
            return true
        default:
            return false
        }
    }

    /// Hold for 0% on a level the deck set itself (0.44.1): Titan's FlashOut
    /// doesn't move a level in the programmer, so it goes to 0 with
    /// SetDimmerLevel and back to that level the same way. Nil when the deck
    /// didn't set this selection's level (Titan's FlashOut / ClearFlash then,
    /// which put a cue's level back exactly), or there's nothing to put back.
    private func programmedFlashLevels(down: Bool) -> (from: Double, to: Double)? {
        if down {
            guard let level = programmer.level(for: deck.selectedFixtures) else { return nil }
            flashRestore = level
            return (rampLevel ?? level, 0)
        }
        guard let level = flashRestore else { return nil }
        flashRestore = nil
        return (rampLevel ?? 0, level)
    }

    /// The selection's level from one level to another through the WebAPI,
    /// in steps over `seconds` (SetDimmerLevel has no fade time), or at once.
    /// Letting go mid-fade stops it and goes back from where it got to. Only
    /// the first step reports on the key, so one press is one result.
    private func levelThroughWebAPI(_ action: TitanAction, from: Double, to: Double, seconds: Double?,
                                    keypadLine: UUID?, keyIndex: Int?) {
        flashRamp?.cancel()
        let client = deskLink.commandClient ?? titan
        let steps = (seconds ?? 0) > 0
            ? DeskKeys.rampSteps(from: from * 100, to: to * 100, seconds: seconds ?? 0)
            : [DeskKeys.RampStep(at: 0, percent: (to * 100).rounded())]
        rememberTyped(to)
        flashRamp = Task { [weak self] in
            let start = Date()
            for (index, step) in steps.enumerated() {
                let wait = step.at - Date().timeIntervalSince(start)
                if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
                guard !Task.isCancelled, let self else { return }
                self.rampLevel = step.percent / 100
                let result = await client.perform(Self.dimmerLevel(step.percent))
                if index == 0 {
                    self.finish(TitanResult(action: action, ok: result.ok, statusCode: result.statusCode,
                                            milliseconds: result.milliseconds, error: result.error, date: result.date,
                                            detail: "\(Int(step.percent))% through the WebAPI"),
                                keypadLine: keypadLine, keyIndex: keyIndex)
                }
            }
            guard !Task.isCancelled, let self else { return }
            self.rampLevel = nil
            self.flashRamp = nil
        }
        if steps.isEmpty {
            finish(TitanResult(action: action, ok: true, statusCode: nil, milliseconds: 0, error: nil, date: Date()),
                   keypadLine: keypadLine, keyIndex: keyIndex)
        }
    }

    /// CLEAR empties the programmer: what the deck set in it goes too.
    private func forgetProgrammer() {
        flashRamp?.cancel()
        flashRamp = nil
        rampLevel = nil
        flashRestore = nil
        programmer.clear()
        typedLevel = nil
        kelvinFixtures = []
        deck.setCurrentKelvin(nil)
        showTypedLevel()
    }

    /// The selection's intensity to a level in percent (no fade).
    private static func dimmerLevel(_ percent: Double) -> TitanAction {
        .raw(path: "Programmer/Editor/Fixtures/SetDimmerLevel?level=\(TitanEndpoints.format(number: min(max(percent, 0), 100)))")
    }

    /// Titan ids to fixture numbers, from Titan's fixture handles (read again
    /// when one isn't known).
    private var fixtureNumbers: [Int: Int] = [:]

    /// The WebAPI user's selection as fixture numbers (the deck shows them).
    private func selectionNumbers(_ client: TitanClient) async -> [Int] {
        guard let ids = await client.selectedFixtureIds(), !ids.isEmpty else { return [] }
        if ids.contains(where: { fixtureNumbers[$0] == nil }), let numbers = await titan.fixtureUserNumbers() {
            fixtureNumbers = numbers
        }
        return ids.compactMap { fixtureNumbers[$0] }
    }

    /// A group recalled onto the WebAPI user's cleared selection, by its
    /// number and its handle in turn until one selects something (a group
    /// made of groups may only answer to one). Its fixture numbers (empty
    /// if Titan's handles don't number them), or nil if nothing was selected.
    private func recallGroup(titanId: Int?, number: Int?, client: TitanClient) async -> [Int]? {
        var ways: [String] = []
        if let number { ways.append("Group/RecallGroupNumeric?userId=\(number)") }
        if let titanId {
            ways.append("Group/RecallGroup?handle_titanId=\(titanId)")
            ways.append("Group/RecallGroupById?groupId=\(titanId)")
        }
        for way in ways {
            _ = await client.selectFixtures(userNumbers: [])
            guard await client.perform(.raw(path: way)).ok else { continue }
            if let ids = await client.selectedFixtureIds(), !ids.isEmpty {
                Log.titan("Group recalled with \(way): \(ids.count) selected")
                return await selectionNumbers(client)
            }
        }
        return nil
    }

    /// Keys typed on the desk go in the order pressed.
    /// More keys than the Host takes at once (a long ALL) go in pieces; the
    /// last one reports on the key.
    private func queueOnDesk(_ action: TitanAction, keys: [String], keypadLine: UUID?, keyIndex: Int?,
                             webAPIIfNotTyped: Bool = false) {
        let size = HostClient.maxDeskKeys
        let pieces = stride(from: 0, to: max(keys.count, 1), by: size).map { Array(keys[$0 ..< min($0 + size, keys.count)]) }
        for (number, piece) in pieces.enumerated() {
            let last = number == pieces.count - 1
            deskPresses.append(DeskPress(action: action, keys: piece, keypadLine: last ? keypadLine : nil,
                                         keyIndex: last ? keyIndex : nil, webAPIIfNotTyped: webAPIIfNotTyped))
        }
        startDeskTyping()
    }

    private func startDeskTyping() {
        guard deskTyping == nil else { return }
        deskTyping = Task { [weak self] in
            await self?.typeWaitingPresses()
        }
    }

    /// Types every press that's waiting, in order. The keys pressed while one
    /// lot was on its way to the PC go together in the next request, so typing
    /// fast never builds a queue of round trips (a backlog showed on the desk
    /// seconds late). CLEAR goes in its place in the order: the keys after it
    /// wait for it, so it can't clear what they select.
    private func typeWaitingPresses() async {
        while !deskPresses.isEmpty {
            if deskPresses[0].action == .keypadClear {
                let press = deskPresses.removeFirst()
                finish(await typeOnDesk(press.action, keys: press.keys), keypadLine: press.keypadLine, keyIndex: press.keyIndex)
                continue
            }
            if let answer = deskPresses[0].answer {
                // A keypad line: on its own, so its result is its own.
                let press = deskPresses.removeFirst()
                answer(await typeOnDesk(press.action, keys: press.keys))
                continue
            }
            var batch: [DeskPress] = []
            var keys: [String] = []
            while let next = deskPresses.first, next.action != .keypadClear, next.answer == nil,
                  batch.isEmpty || keys.count + next.keys.count <= HostClient.maxDeskKeys {
                batch.append(deskPresses.removeFirst())
                keys += next.keys
            }
            let result = await typeOnDesk(batch[0].action, keys: DeskKeys.coalesced(keys))
            for press in batch {
                if !result.ok, press.webAPIIfNotTyped {
                    finish(await (deskLink.commandClient ?? titan).perform(press.action),
                           keypadLine: press.keypadLine, keyIndex: press.keyIndex)
                    continue
                }
                finish(TitanResult(action: press.action, ok: result.ok, statusCode: result.statusCode,
                                   milliseconds: result.milliseconds, error: result.error, date: result.date),
                       keypadLine: press.keypadLine, keyIndex: press.keyIndex)
            }
        }
        deskTyping = nil
    }

    /// Calls whose way of working is worth a line in Recent events when they
    /// work (which way Titan took a fade, how the desk's selection cleared).
    private static func explainsSuccess(_ action: TitanAction) -> Bool {
        switch action {
        case .setCueFade, .keypadClear: true
        default: false
        }
    }

    /// The fixtures the deck's current CCT is for.
    private var kelvinFixtures: Set<Int> = []

    /// The CCT Titan shows as active (its colour palette lit for the
    /// selection), when it says; else what the deck last applied stays.
    private func refreshCurrentKelvin() async {
        guard let palettes = await titan.handles(group: "Colours") else { return }
        let active = palettes.filter(\.active).compactMap { DeckFlow.kelvin(inLegend: $0.legend) }
        guard active.count == 1, let kelvin = active.first else { return }
        kelvinFixtures = Set(deck.selectedFixtures)
        deck.setCurrentKelvin(kelvin)
    }

    private func finish(_ result: TitanResult, keypadLine: UUID?, keyIndex: Int?) {
        if result.ok, case .colourTemperature(let kelvin) = result.action {
            kelvinFixtures = Set(deck.selectedFixtures)
            programmer.setKelvin(kelvin, for: deck.selectedFixtures)
            deck.setCurrentKelvin(kelvin)
        }
        if let keypadLine { keypad.markAnswered(keypadLine, ok: result.ok) }
        // What went wrong with a deck key, where it can be seen (0.45).
        if !result.ok, keyIndex != nil || keypadLine != nil {
            keypad.problem = result.error ?? "\(result.action.summary) didn't work"
        }
        // A level that didn't go out isn't one the live reading should follow.
        if !result.ok { intensity.cancelFollowCheck() }
        recentResults.insert(result, at: 0)
        if recentResults.count > Self.maxResults {
            recentResults.removeLast(recentResults.count - Self.maxResults)
        }
        if let keyIndex {
            deck.report(success: result.ok, forKey: keyIndex)
            if result.ok, let detail = result.detail, Self.explainsSuccess(result.action) {
                connectionLog.record(.key, .info, "Key \(keyIndex + 1) \(result.action.summary): \(detail)")
            }
            if !result.ok {
                connectionLog.record(.key, .info, "Key \(keyIndex + 1) \(result.action.summary) failed: \(result.error ?? "HTTP \(result.statusCode ?? 0)")")
            }
        }
    }

    /// RIG's FIX +1 / FIX -1 on the desk: the selection being stepped through
    /// (as it was when stepping started) and the fixture the desk is on.
    private var rigList: [Int] = []
    private var rigIndex: Int?

    /// FIX +1 / FIX -1 / ALL typed on the desk. Titan 19 ignores its Alt
    /// shortcuts for Next and Prev from the PC keyboard (0.35), so the next
    /// fixture of the selection is selected by its number ("12 Enter") and
    /// ALL types the whole selection back ("10 THRU 20 Enter"). Stepping
    /// carries on while the desk shows the list or one fixture of it; any
    /// other selection starts a new list. Nil when there's nothing to step.
    private func rigKeys(for action: TitanAction) -> [String]? {
        let rigActions: [TitanAction] = [.nextFixture, .previousFixture, .allFixtures]
        guard rigActions.contains(action) else { return nil }
        let selected = deck.selectedFixtures
        let stepping = rigIndex != nil && !rigList.isEmpty
            && (selected == rigList || (selected.count <= 1 && Set(selected).isSubset(of: rigList)))
        if !stepping {
            rigList = selected
            rigIndex = nil
        }
        guard !rigList.isEmpty else { return nil }
        switch action {
        case .nextFixture: rigIndex = rigIndex.map { ($0 + 1) % rigList.count } ?? 0
        case .previousFixture: rigIndex = rigIndex.map { ($0 + rigList.count - 1) % rigList.count } ?? rigList.count - 1
        default:
            rigIndex = nil
            return DeskKeys.selecting(rigList)
        }
        return DeskKeys.selecting([rigList[rigIndex ?? 0]])
    }

    /// Where a faded hold-for-0% goes from and to (0-1): down from the
    /// current level to 0, back up from wherever it got to the level it had.
    /// Nil when the level isn't known (the press is refused in `fire`).
    private func flashFadeLevels(down: Bool) -> (from: Double, to: Double)? {
        if down {
            guard let level = currentLevel else { return nil }
            flashRestore = level
            rememberTyped(0)
            return (rampLevel ?? level, 0)
        }
        guard let level = flashRestore else { return nil }
        flashRestore = nil
        rememberTyped(level)
        return (rampLevel ?? 0, level)
    }

    /// A faded flash on the desk: Titan's keyboard has no fade time, so the
    /// level is typed in steps over the fade ("@ 90 Enter", "@ 80 Enter"...).
    /// Letting go mid-fade stops it and fades back up from where it got to.
    /// Only the first step reports on the key, so one press is one result.
    private func rampOnDesk(_ action: TitanAction, from: Double, to: Double, seconds: Double,
                            keypadLine: UUID?, keyIndex: Int?) {
        flashRamp?.cancel()
        let steps = DeskKeys.rampSteps(from: from * 100, to: to * 100, seconds: seconds)
        guard !steps.isEmpty else {
            // Already there: nothing to type.
            rampLevel = nil
            finish(TitanResult(action: action, ok: true, statusCode: nil, milliseconds: 0, error: nil, date: Date()),
                   keypadLine: keypadLine, keyIndex: keyIndex)
            return
        }
        flashRamp = Task { [weak self] in
            let start = Date()
            for (index, step) in steps.enumerated() {
                let wait = step.at - Date().timeIntervalSince(start)
                if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
                guard !Task.isCancelled, let self else { return }
                self.rampLevel = step.percent / 100
                self.queueOnDesk(action, keys: DeskKeys.level(step.percent),
                                 keypadLine: index == 0 ? keypadLine : nil, keyIndex: index == 0 ? keyIndex : nil)
            }
            guard !Task.isCancelled, let self else { return }
            self.rampLevel = nil
            self.flashRamp = nil
        }
    }

    /// Intensity nudges and the hold-for-0% flash, typed on the desk as
    /// "@ level Enter" so they act on the desk's own programmer (where the
    /// typed selection is): the current level plus the nudge (+10% on 40% is
    /// 50%). Nil when the level isn't known yet: the flash then goes to the
    /// WebAPI as before; nudges are refused in `fire`. All the selected
    /// fixtures go to the same level.
    private func deskLevelKeys(for action: TitanAction) -> [String]? {
        guard !deck.selectedFixtures.isEmpty else { return nil }
        switch action {
        case .adjustIntensity(let percent):
            guard let level = currentLevel else { return nil }
            let target = DeskKeys.nudged(level * 100, by: percent)
            programmer.setLevel(target / 100, for: deck.selectedFixtures)
            rememberTyped(target / 100)
            // The live reading should be there in a moment; if it isn't, it
            // isn't followed for the next nudge (a failed key cancels this).
            intensity.willSet(level: target / 100, fixtures: deck.selectedFixtures)
            intensity.deckSet(level: target / 100)
            return DeskKeys.level(target)
        case .dimmerFlash(let down, _):
            if down {
                guard let level = currentLevel else { return nil }
                flashRestore = level
                rememberTyped(0)
                return DeskKeys.level(0)
            }
            guard let level = flashRestore else { return nil }
            flashRestore = nil
            rememberTyped(level)
            return DeskKeys.level(level * 100)
        default:
            return nil
        }
    }

    /// Types a keypad key on the Titan PC: through TitanDeck Host if it can,
    /// else through the remote desktop if it's connected, else as before
    /// (the WebAPI's own command line). Clear also clears the deck's own
    /// WebAPI programmer, where the intensity keys' changes are.
    private func typeOnDesk(_ action: TitanAction, keys: [String]) async -> TitanResult {
        let start = Date()
        if action == .keypadClear {
            if !keys.isEmpty { _ = await typeKeys(keys) }
            // Titan 14-18: the desk link is the operator's own selection.
            if let desk = deskLink.commandClient {
                _ = await titan.clearSelection()
                return await desk.clearSelection()
            }
            // Titan 19: the WebAPI is a separate user and CITP only listens.
            // The Host does it when it can (checked over CITP there), so a
            // better way only needs a Host update.
            if let hostClient = host.client,
               let byHost = await hostAction(action, { try await hostClient.clearSelection() }) {
                return byHost
            }
            // Else the selection is cleared for every user (never a
            // programmer), then CITP shows whether the desk's went too.
            let cleared = await titan.clearSelection(everyUser: true)
            guard cleared.ok, case .linkedViaCitp = deskLink.state else { return cleared }
            for _ in 0 ..< 10 where !deskLink.selection.isEmpty {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            guard deskLink.selection.isEmpty else {
                return TitanResult(action: action, ok: false, statusCode: cleared.statusCode,
                                   milliseconds: Int((Date().timeIntervalSince(start) * 1000).rounded()),
                                   error: "Titan took the Clear, but the desk still has \(deskLink.selection.count) selected (seen over CITP)",
                                   date: start)
            }
            return cleared
        }
        let (typed, why) = await typeKeys(keys)
        guard typed else {
            // Not quietly on the WebAPI's own command line: on Titan 19 that's a
            // separate user, so nothing showed on the desk and the keys just
            // seemed dead. Red, with the reason. (Settings > Desk link > Keypad types
            // on the desk off still sends the keypad to the WebAPI.)
            let reason = why ?? (host.client == nil
                ? "TitanDeck isn't paired with TitanDeck Host, and the remote desktop isn't connected"
                : "TitanDeck Host didn't answer, and the remote desktop isn't connected")
            Log.titan("Keypad not typed on the desk: \(reason)")
            return TitanResult(action: action, ok: false, statusCode: nil,
                               milliseconds: Int((Date().timeIntervalSince(start) * 1000).rounded()),
                               error: "Not typed on the desk: \(reason)", date: start)
        }
        return TitanResult(action: action, ok: true, statusCode: nil,
                          milliseconds: Int((Date().timeIntervalSince(start) * 1000).rounded()), error: nil, date: start)
    }

    /// A Titan action done by TitanDeck Host (0.14+), or nil when an older
    /// Host can't (or the Host can't be reached): the deck then does it itself.
    private func hostAction(_ action: TitanAction, _ run: () async throws -> HostTitanAction) async -> TitanResult? {
        let start = Date()
        do {
            let answer = try await run()
            Log.titan("Host: \(answer.message)\n" + answer.steps.joined(separator: "\n"))
            return TitanResult(action: action, ok: answer.ok, statusCode: 200,
                               milliseconds: Int((Date().timeIntervalSince(start) * 1000).rounded()),
                               error: answer.ok ? nil : answer.message, date: start, detail: answer.message)
        } catch {
            Log.titan("Host couldn't do \(action.summary) (\(error.localizedDescription)); the deck does it")
            return nil
        }
    }

    /// Types keys on the PC through the Host, else the remote desktop.
    private func typeKeys(_ keys: [String]) async -> (typed: Bool, why: String?) {
        if let client = host.client {
            do {
                let confirmed = try await client.typeOnDesk(keys)
                if !confirmed, !warnedUnconfirmedTyping {
                    // A Host before 0.19 answers when the keys are queued, not typed.
                    warnedUnconfirmedTyping = true
                    let warning = "TitanDeck Host on the PC is older than 0.19, so it can't confirm what it types. Update it (Host window > Update) for a keypad that says when a line didn't land."
                    connectionLog.record(.app, .info, warning)
                    keypad.problem = warning
                }
                return (true, nil)
            } catch {
                // Never typed again through the remote desktop: the Host may
                // have typed some of it, or refused for a reason (Titan not
                // in front) that the remote desktop would type straight past.
                return (false, error.localizedDescription)
            }
        }
        // No Host paired: the remote desktop's keyboard (not confirmed).
        guard rdp.state == .connected else { return (false, nil) }
        for name in keys {
            for stroke in DeskKeys.strokes(for: name) { rdp.send(stroke) }
        }
        return (true, nil)
    }
    /// Said once per launch.
    private var warnedUnconfirmedTyping = false

    func checkConnection() {
        isCheckingConnection = true
        Task {
            titanVersion = await titan.softwareVersion()
            isCheckingConnection = false
        }
    }

    // MARK: - Connection log

    /// Feeds the soak-test log from every link's published state.
    private func startConnectionLog() {
        guard logSubscriptions.isEmpty else { return }
        let log = connectionLog
        log.record(.app, .info, "TitanDeck started")

        heartbeat.$health
            .removeDuplicates()
            .sink { health in
                switch health {
                case .ok(let ms), .slow(let ms): log.record(.titan, .up, "Answering (\(ms) ms)")
                case .down: log.record(.titan, .down, "No reply")
                case .unknown: break
                }
            }
            .store(in: &logSubscriptions)

        rdp.$state
            .removeDuplicates()
            .sink { [weak self] state in
                let host = self?.rdp.host ?? ""
                switch state {
                case .connected: log.record(.rdp, .up, "Connected to \(host)")
                case .failed(let message): log.record(.rdp, .down, message)
                case .idle: log.record(.rdp, .info, "Disconnected")
                case .connecting: break
                }
            }
            .store(in: &logSubscriptions)

        network.$interface
            .removeDuplicates()
            .dropFirst()   // the starting value isn't news
            .sink { interface in
                if interface == .none {
                    log.record(.network, .down, interface.rawValue)
                } else {
                    log.record(.network, .up, interface.rawValue)
                }
            }
            .store(in: &logSubscriptions)

        deck.$device
            .map { $0?.info.productName }
            .removeDuplicates()
            .dropFirst()
            .sink { name in
                if let name {
                    log.record(.deck, .up, "\(name) attached")
                } else {
                    log.record(.deck, .down, "Detached")
                }
            }
            .store(in: &logSubscriptions)
    }

    // MARK: - Remote desktop

    /// Where the file drop looks for the PC: the remote desktop address, or
    /// the Titan address when that's blank.
    var pcHost: String { rdpSettings.effectiveHost(titanHost: titanHost) }

    /// Files shared to TitanDeck from another app ("Open in TitanDeck").
    func receiveSharedFile(_ url: URL) {
        fileDrop.add([url])
        showingFileDrop = true
    }

    var isRemoteConfigured: Bool {
        rdpSettings.isComplete(titanHost: titanHost)
    }

    var remotePassword: String {
        get { Keychain.password(for: rdpSettings.keychainAccount) ?? "" }
        set {
            Keychain.setPassword(newValue, for: rdpSettings.keychainAccount)
            objectWillChange.send()
        }
    }

    func connectRemote() {
        guard isRemoteConfigured else { return }
        rdp.connect(host: rdpSettings.effectiveHost(titanHost: titanHost),
                    port: rdpSettings.port,
                    username: rdpSettings.username.trimmingCharacters(in: .whitespacesAndNewlines),
                    domain: rdpSettings.domain.trimmingCharacters(in: .whitespacesAndNewlines),
                    password: remotePassword,
                    viewSize: remoteViewSize,
                    connectionType: rdpSettings.quality.visuals.connectionType,
                    multitouch: rdpSettings.multitouch,
                    desktopSize: rdpSettings.desktopSize)
    }

    /// Changes the picture quality: saves it, sets the PC half through
    /// TitanDeck Host (if paired), and reconnects a live session so both take
    /// effect. Returns a line for the screen.
    @discardableResult
    func applyRemoteQuality(_ quality: RDPQuality) async -> String {
        rdpSettings.quality = quality
        var notes: [String] = []
        if let client = host.client {
            do {
                let applied = try await client.setRdpQuality(quality.hostRequest)
                host.updatePCQuality(applied)
            } catch HostError.server(404, _) {
                notes.append("The PC's Host is too old for picture settings - update TitanDeck Host to 0.2.")
            } catch {
                notes.append("Couldn't set the PC: \(error.localizedDescription)")
            }
        } else {
            notes.append("Pair TitanDeck Host to change the PC's half too.")
        }
        if rdp.state == .connected || rdp.state == .connecting {
            rdp.disconnect()
            for _ in 0 ..< 50 where rdp.state == .connected || rdp.state == .connecting {
                try? await Task.sleep(for: .milliseconds(100))
            }
            connectRemote()
            notes.insert("Reconnecting with \(quality.preset?.title ?? "custom") settings.", at: 0)
        } else {
            notes.insert("Saved. Used from the next connection.", at: 0)
        }
        Log.titan("RDP quality: \(quality.summary)")
        return notes.joined(separator: " ")
    }

    /// Connects once at launch, if Settings -> "Connect when TitanDeck opens"
    /// is on (it's off by default).
    func autoConnectRemote() {
        guard !didAutoConnect, rdpSettings.connectOnLaunch, isRemoteConfigured, rdp.state == .idle else { return }
        didAutoConnect = true
        connectRemote()
    }

    func forgetRemoteCertificates() {
        CertificateTrustStore().forgetAll()
    }

    // MARK: - Profiles

    /// Fixture ranges whose deck flash fades (Settings > Deck > Flash fades).
    @Published var flashFadeRules: [FlashFadeRule] = DeckCues.decodeRules(
        UserDefaults.standard.data(forKey: DeckCues.fadeRulesKey)) {
        didSet {
            UserDefaults.standard.set(try? JSONEncoder().encode(flashFadeRules), forKey: DeckCues.fadeRulesKey)
            deck.flashFadeRules = flashFadeRules
        }
    }

    /// What a held deck key turns (Settings > Deck > Held key colour).
    @Published var heldKeyColour: String = UserDefaults.standard.string(forKey: AppState.heldColourKey)
        ?? DeckRenderer.defaultHeldHex {
        didSet {
            UserDefaults.standard.set(heldKeyColour, forKey: Self.heldColourKey)
            deck.heldColorHex = heldKeyColour
        }
    }
    static let heldColourKey = "deck.heldColour"

    /// Reads Titan's page 60 for the Masters page. A grand master isn't a
    /// playback, so the page is asked for on its own; if Titan has nothing
    /// there, every handle Titan has is looked through for page 60. What
    /// Titan sent goes in Recent events.
    private func refreshMasters() async {
        let page = DeckFlow.mastersTitanPage
        guard var handles = await titan.handles(group: "Playbacks", page: page) else {
            connectionLog.record(.app, .info, "Masters: Titan didn't answer for page \(page + 1)")
            if let all = await titan.playbackHandles() { deck.setAvailableCues(Self.cueChoices(all)) }
            return
        }
        var from = "handles/Playbacks/\(page)"
        if handles.isEmpty, let all = await titan.handles(group: "") {
            handles = TitanHandlesParser.onPage(page, of: all)
            from = "every handle"
        }
        connectionLog.record(.app, .info, TitanHandlesParser.pageNote(handles, page: page, from: from))
        var masters = Self.cueChoices(handles).map { var cue = $0; cue.page = page; return cue }
        deck.setPageMasters(masters)
        // Then each master's level from Titan, as the page shows straight away.
        var unread: [String] = []
        for index in masters.indices where masters[index].index < DeckFlow.masterFaders && masters[index].level == nil {
            let (level, answer) = await titan.masterLevel(titanId: masters[index].titanId)
            if let level { masters[index].level = level } else { unread.append("\(masters[index].titanId): \(answer)") }
        }
        if !unread.isEmpty {
            connectionLog.record(.app, .info, "Masters: couldn't read the level of " + unread.prefix(3).joined(separator: "; "))
        }
        deck.setPageMasters(masters)
    }

    // MARK: - Groups (Nothing Selected)

    /// Group numbers by handle Titan id, from the Groups pages read: the Host
    /// can recall a group by number too.
    private var groupNumbers: [Int: Int] = [:]

    /// A set's groups: the groups on its page of Titan's Groups window.
    private func refreshGroups(set: Int) async {
        let page = groupSettings.titanPage(set)
        for group in ["Groups", "Group"] {
            guard let handles = await titan.handles(group: group, page: page) else { continue }
            for handle in handles {
                if let id = handle.titanId, let number = handle.userNumber { groupNumbers[id] = number }
            }
            deck.setGroups(DeckGroups.groups(handles.map { (titanId: $0.titanId, legend: $0.legend, index: $0.index) }),
                           forSet: set)
            return
        }
        deck.setGroups([], forSet: set)
        connectionLog.record(.app, .info, "Groups: Titan didn't list Groups page \(page + 1)")
    }

    /// A group from the Groups page. Titan's WebAPI recalls it, which says
    /// which fixtures it has. On Titan 19 that's the WebAPI's own user, not
    /// the desk, so with the keypad typing on the desk (0.45.1) those
    /// fixtures are then typed there as one line ("1 THRU 10 AND 15 Enter"),
    /// confirmed by TitanDeck Host like any keypad line: the desk's own
    /// selection is the group. Titan's Group key is an Alt shortcut, which
    /// Titan 19 ignores from the PC keyboard.
    private func selectGroup(titanId: Int, keyIndex: Int) async {
        let action = TitanAction.deckChoice(.pickGroup(titanId: titanId))
        let fail = { (why: String) in
            self.deck.report(success: false, forKey: keyIndex)
            self.keypad.problem = why
            self.connectionLog.record(.key, .info, why)
        }
        // Titan 14-18's desk link is the operator's own selection already.
        let typed = keypadTypesOnDesk && deskLink.commandClient == nil
        let client = deskLink.commandClient ?? titan
        var fixtures = await recallGroup(titanId: titanId, number: groupNumbers[titanId], client: client)
        if typed, fixtures?.isEmpty != false, let hostClient = host.client,
           let answer = try? await hostClient.groupFixtures(titanId: titanId, number: groupNumbers[titanId]),
           answer.ok, !answer.fixtures.isEmpty {
            // Titan's handles didn't number them: the Host knows them from CITP.
            fixtures = answer.fixtures
        }
        guard let fixtures else {
            fail("Group not selected: Titan selected nothing for it through the WebAPI")
            return
        }
        guard typed else {
            // The deck's own idea of the selection too, so it shows and the
            // intensity keys know their level.
            deck.selectTyped(fixtures)
            connectionLog.record(.key, .info, "Group: \(fixtures.count) fixture\(fixtures.count == 1 ? "" : "s") selected (\(DeckFlow.compactSelection(fixtures) ?? "fixture numbers not known"))")
            return
        }
        let keys = DeskKeys.selecting(fixtures)
        guard !keys.isEmpty else {
            fail("Group not selected on the desk: Titan didn't give its fixtures' numbers, so there's nothing to type")
            return
        }
        // Shown straight away; if it isn't typed, back to what there was.
        let before = deck.selectedFixtures
        deck.selectTyped(fixtures)
        // A long group goes in pieces (the Host takes so many keys at once),
        // each confirmed; Enter is the last key of the last piece.
        let size = HostClient.maxDeskKeys
        let pieces = stride(from: 0, to: keys.count, by: size).map { Array(keys[$0 ..< min($0 + size, keys.count)]) }
        for (number, piece) in pieces.enumerated() {
            let result = await typeLine(action, keys: piece)
            guard !result.ok else { continue }
            // Part of it may be on the desk's command line: back it out.
            if number > 0 { _ = await typeLine(action, keys: ["exit"]) }
            deck.restoreSelection(before)
            fail("Group not selected on the desk: " + (result.error ?? "the keys weren't typed"))
            return
        }
        if let problem = await deskDisagrees(with: fixtures) {
            fail(problem)
            return
        }
        connectionLog.record(.key, .info, "Group: \(DeckFlow.compactSelection(fixtures) ?? "\(fixtures.count) fixtures") typed on the desk")
    }

    // MARK: - FX (Test mode)

    /// An FX page press, done by TitanDeck Host (0.16+) on Titan's WebAPI
    /// user; GO / STOP fire the pixel map's playback here. The key shows
    /// whether it worked and Recent events says what happened.
    private func runFX(_ command: DeckFX.Command, keyIndex: Int) async {
        let (ok, message) = await fxResult(command)
        deck.report(success: ok, forKey: keyIndex)
        connectionLog.record(.key, .info, "FX: " + message)
    }

    private func fxResult(_ command: DeckFX.Command) async -> (ok: Bool, message: String) {
        let settings = fxSettings
        switch command {
        case .go(let layer, let level):
            let result = await runFXFaders(layer: layer, go: true, level: level)
            if !result.anyTaken { deck.setFXRunning(false, layer: layer) }
            return (result.ok, result.message)
        case .stop(let layer):
            let result = await runFXFaders(layer: layer, go: false, level: 0)
            if !result.anyTaken { deck.setFXRunning(true, layer: layer) }
            return (result.ok, result.message)
        case .stopAll:
            var messages: [String] = []
            var ok = true
            for layer in DeckFX.layers where !settings.layer(layer).faders.isEmpty {
                let result = await runFXFaders(layer: layer, go: false, level: 0)
                ok = ok && result.ok
                messages.append(result.message)
            }
            return messages.isEmpty ? (false, "No FX faders set (FX tab > Prism Setup)") : (ok, messages.joined(separator: "; "))
        case .selectGroup(let layer):
            return await selectFXGroup(layer: layer, level: 1)
        case .groupLevel(let layer, let level):
            return await selectFXGroup(layer: layer, level: level)
        default:
            break
        }
        guard let client = host.client else { return (false, "FX clips and zones need TitanDeck Host 0.16 or later, paired in Settings") }
        func fixture(_ layer: Int) -> Int? {
            let number = settings.layer(layer).fixture
            return number > 0 ? number : nil
        }
        let unset = { (layer: Int, what: String) in (false, "Layer \(layer)'s \(what) isn't set (FX tab > Prism Setup)") }
        do {
            let answer: HostTitanAction
            switch command {
            case .setVideo(let layer, let item):
                guard let number = fixture(layer) else { return unset(layer, "Prism fixture") }
                let clip = try await client.fxLayer(HostFxLayerRequest(fixture: number, values: [
                    HostFxControlValue(control: settings.folder, value: Double(item.folder)),
                    HostFxControlValue(control: settings.file, value: Double(item.file)),
                ], release: false))
                Log.titan("Host FX: \(clip.message)\n" + clip.steps.joined(separator: "\n"))
                // Then the FX group on the desk at 100%, ready for its colour mode before RUN.
                guard settings.layer(layer).group > 0 else { return (clip.ok, clip.message) }
                let selected = await selectFXGroup(layer: layer, level: 1)
                return (clip.ok && selected.ok, clip.message + "; " + selected.message)
            case .setLevel(let layer, let control, let level):
                guard let number = fixture(layer) else { return unset(layer, "Prism fixture") }
                answer = try await client.fxLayer(HostFxLayerRequest(fixture: number, values: [
                    HostFxControlValue(control: settings.controlName(control), value: settings.value(level)),
                ], release: false))
            case .release(let layer):
                guard let number = fixture(layer) else { return unset(layer, "Prism fixture") }
                answer = try await client.fxLayer(HostFxLayerRequest(fixture: number, values: [], release: true))
            case .releaseAll:
                var messages: [String] = []
                var ok = true
                for layer in DeckFX.layers {
                    guard let number = fixture(layer) else { continue }
                    let one = try await client.fxLayer(HostFxLayerRequest(fixture: number, values: [], release: true))
                    ok = ok && one.ok
                    messages.append(one.message)
                }
                return messages.isEmpty ? unset(1, "Prism fixture") : (ok, messages.joined(separator: "; "))
            case .zone(let layer, let zone):
                let group = settings.layer(layer).group
                guard group > 0 else { return unset(layer, "pixel map group") }
                answer = try await client.fxGroup(HostFxGroupRequest(group: group, mode: "zone", fixtures: [], zoneTitanId: zone.titanId))
            case .go, .stop, .stopAll, .selectGroup, .groupLevel:
                return (false, "")
            }
            Log.titan("Host FX: \(answer.message)\n" + answer.steps.joined(separator: "\n"))
            return (answer.ok, answer.message)
        } catch {
            return (false, error.localizedDescription)
        }
    }

    /// When the deck last pressed RUN / STOP on each layer: Titan's
    /// playbacks are only believed over it after a moment.
    private var fxPressed: [Int: Date] = [:]

    /// RUN / STOP follow the faders, so a layer brought up or down on the
    /// desk shows as such on the deck.
    private func syncFXRunning(_ cues: [CueChoice]) {
        for layer in DeckFX.layers {
            if let pressed = fxPressed[layer], Date().timeIntervalSince(pressed) < 3 { continue }
            if let running = DeckFX.running(fxSettings.layer(layer), cues: cues) { deck.setFXRunning(running, layer: layer) }
        }
    }

    /// RUN or STOP a layer: its faders (Prism layer, pixel map, level) up,
    /// the level fader at `level` so the fixtures' intensity stays a fader;
    /// or all released. Each fader set in Prism Setup is tried.
    private func runFXFaders(layer: Int, go: Bool, level: Double) async -> (ok: Bool, anyTaken: Bool, message: String) {
        fxPressed[layer] = Date()
        let setting = fxSettings.layer(layer)
        guard !setting.faders.isEmpty else {
            return (false, false, "Layer \(layer) has no faders set (FX tab > Prism Setup: its Prism layer, pixel map and level faders)")
        }
        let client = deskLink.commandClient ?? titan
        var taken = 0
        var problems: [String] = []
        for fader in setting.faders {
            guard let spot = setting.spot(fader) else { continue }
            guard let id = await playbackHandle(page: spot.page, fader: spot.fader) else {
                problems.append("no playback on page \(spot.page) fader \(spot.fader) (\(fader.label))")
                continue
            }
            let action: TitanAction = switch (go, fader) {
            case (true, .level): Self.faderLevel(id, level, fire: true)
            case (true, _): .fireHandle(titanId: id)
            case (false, _): .releaseHandle(titanId: id)
            }
            let result = await client.perform(action)
            if result.ok { taken += 1 } else { problems.append("\(fader.label): \(result.error ?? "Titan didn't take it")") }
        }
        let what = "Layer \(layer) \(go ? "RUN" : "STOP")" + (go && setting.spot(.level) != nil ? " at \(DeckFlow.percentText(level))" : "")
        return (problems.isEmpty, taken > 0, problems.isEmpty ? what : what + ": " + problems.joined(separator: "; "))
    }

    /// A level fader fired at a level (0...1) for RUN.
    private static func faderLevel(_ titanId: Int, _ level: Double, fire: Bool = false) -> TitanAction {
        let value = TitanEndpoints.format(number: min(max(level, 0), 1))
        return fire
            ? .raw(path: "Playbacks/FirePlaybackAtLevel?handle_titanId=\(titanId)&level_level=\(value)&alwaysRefire=false")
            : .raw(path: "Playbacks/SetPlaybackLevel?srcHandle_titanId=\(titanId)&level_level=\(value)")
    }

    /// The layer's FX group selected on the desk (its fixture numbers typed,
    /// so it's in the user's own programmer) at a level: 100% for SELECT and
    /// after a clip, LEVEL's otherwise. Read afresh each time, as the user
    /// changes the group on the desk. The deck takes it as its selection, so
    /// Quick Keys act on it too.
    private func selectFXGroup(layer: Int, level: Double) async -> (ok: Bool, message: String) {
        let number = fxSettings.layer(layer).group
        guard number > 0 else { return (false, "Layer \(layer)'s FX group isn't set (FX tab > Prism Setup)") }
        let client = deskLink.commandClient ?? titan
        var titanId: Int?
        for name in ["Groups", "Group"] {
            guard let handles = await titan.handles(group: name), !handles.isEmpty else { continue }
            titanId = handles.first { $0.userNumber == number }?.titanId
            break
        }
        guard let fixtures = await recallGroup(titanId: titanId, number: number, client: client) else {
            return (false, "FX group \(number) not selected: Titan selected nothing for it")
        }
        let set = await client.perform(Self.dimmerLevel(level * 100))
        if set.ok { programmer.setLevel(level, for: fixtures) }
        deck.selectTyped(fixtures)
        rememberTyped(level, fixtures: fixtures)
        let what = fixtures.isEmpty ? "FX group \(number)" : "FX group \(number) (\(fixtures.count) fixtures)"
        return set.ok
            ? (true, "\(what) selected at \(DeckFlow.percentText(level))")
            : (false, "\(what) selected, but its level wasn't set: " + (set.error ?? "Titan didn't take it"))
    }

    /// The playback on a page and fader (both from 1) as Titan's handle.
    private func playbackHandle(page: Int, fader: Int) async -> Int? {
        func find() -> Int? {
            deck.availableCues.first { $0.page == page - 1 && $0.index == fader - 1 }?.titanId
        }
        if let id = find() { return id }
        if let handles = await titan.playbackHandles() { deck.setAvailableCues(Self.cueChoices(handles)) }
        return find()
    }

    /// The FXZone groups, for a layer's FIXTURES page.
    private func refreshFXZones() async {
        for group in ["Groups", "Group"] {
            guard let handles = await titan.handles(group: group), !handles.isEmpty else { continue }
            let zones = DeckFX.zones(handles.map { (titanId: $0.titanId, legend: $0.legend) })
            deck.setFXZones(zones)
            if zones.isEmpty {
                connectionLog.record(.app, .info, "FX: no groups named \(DeckFX.zonePrefix)... in Titan's \(group) (\(handles.count) groups)")
            }
            return
        }
        connectionLog.record(.app, .info, "FX: Titan didn't list its groups, so there are no FX zones")
    }

    /// The FX tab's check of a layer's Prism fixture: which control names Titan has.
    /// Sync with Prism: TitanDeck Host reads which clips Prism has in which
    /// bank, and the FX Library takes them in (your names, categories and
    /// notes stay; the Folder / File numbers follow Prism).
    func syncPrism() async {
        guard let client = host.client else {
            prismSyncError = "Pair TitanDeck Host 0.18 or later in Settings to sync with Prism."
            return
        }
        syncingPrism = true
        defer { syncingPrism = false }
        do {
            let media = try await client.prismMedia(folder: prismSync.folder)
            lastPrismMedia = media
            Log.titan("Prism media: \(media.message) (\(media.source))\n" + media.steps.joined(separator: "\n"))
            guard media.ok else {
                prismSyncError = media.message
                return
            }
            prismSyncError = nil
            let (items, report) = PrismSync.merge(media.banks, into: fxLibrary.index.items, settings: prismSync)
            fxLibrary.replaceAll(items, message: report.text)
        } catch {
            prismSyncError = "Couldn't sync with Prism (it needs TitanDeck Host 0.18): " + error.localizedDescription
        }
    }

    func probeFX(layer: Int) async -> Result<HostFxProbe, Error> {
        guard let client = host.client else { return .failure(HostError.unreachable("Pair TitanDeck Host 0.16 or later in Settings.")) }
        let fixture = fxSettings.layer(layer).fixture
        do {
            return .success(try await client.fxProbe(fixture: fixture, names: fxSettings.controlNames))
        } catch {
            return .failure(error)
        }
    }

    /// Titan's playback handles as the deck's Connect Cue choices.
    static func cueChoices(_ handles: [PlaybackHandleState]) -> [CueChoice] {
        handles.compactMap { handle in
            guard let id = handle.titanId else { return nil }
            return CueChoice(titanId: id, userNumber: handle.userNumber, page: handle.page ?? 0,
                             index: handle.index ?? 0, legend: handle.legend, isActive: handle.active,
                             level: handle.level)
        }
    }

    /// Saves an edited profile and pushes it to the deck.
    func updateProfile(_ profile: DeckProfile) {
        deck.replaceProfile(profile)
        save(profile)
    }

    func resetProfileToDefault() {
        let keyCount = deck.device?.capabilities.keyCount ?? 15
        let profile = DeckProfile.makeDefault(keyCount: keyCount, orientation: deck.profile.orientation)
        deck.replaceProfile(profile)
        save(profile)
    }

    /// Replaces the deck profile with an imported one.
    func importProfile(from url: URL) throws {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let profile = try ProfileCoding.decode(Data(contentsOf: url))
        updateProfile(profile)
    }

    /// Sends the deck's keys to TitanDeck Host for the cart's touchscreen. In
    /// words for the screen, how it went.
    func sendKeysToCart() async -> String {
        guard let client = host.client else { return "Pair with TitanDeck Host on the Titan PC first." }
        do {
            let keys = CartKeys(profile: deck.profile, groupSets: groupSettings,
                                flashFadeRules: flashFadeRules, heldColour: heldKeyColour)
            try await client.shareDeck(JSONEncoder().encode(keys))
            return "Sent. The cart picks them up in a few seconds. If it already has keys from a TitanDeck, tap Load new keys in its settings."
        } catch {
            return "Not sent. " + error.localizedDescription
        }
    }

    private func save(_ profile: DeckProfile) {
        do {
            try store.save(profile)
        } catch {
            Log.deck("Could not save profile: \(error)")
        }
    }
}
