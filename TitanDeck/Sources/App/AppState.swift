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
            self?.deskSelected(fixtures)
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
            self.stopFadeForNewSelection()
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
            self?.liveLevelRead(level)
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
            // A key-up won't reach a suspended app: let go of a held Hold for
            // 0% now, and stay awake until the lights are back.
            deck.releaseHeldFlash()
            finishTypingInBackground()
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

    /// Asks iOS for the few seconds it takes to type what's still waiting.
    private func finishTypingInBackground() {
        guard let typing = deskTyping else { return }
        var id = UIBackgroundTaskIdentifier.invalid
        let end = {
            guard id != .invalid else { return }
            UIApplication.shared.endBackgroundTask(id)
            id = .invalid
        }
        id = UIApplication.shared.beginBackgroundTask(withName: "Desk typing", expirationHandler: end)
        Task {
            await typing.value
            end()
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
    /// Something waiting for its turn at the desk: a key press to type, or
    /// (`job`) anything else that has to keep its place among them.
    private struct DeskPress {
        let action: TitanAction
        var keys: [String] = []
        var keypadLine: UUID?
        var keyIndex: Int?
        /// Done through Titan's WebAPI instead when it can't be typed (RIG's
        /// keys with no Host or remote desktop to type them).
        var webAPIIfNotTyped = false
        /// It names fixtures, so what comes after acts on them.
        var selects = false
        /// Only a level, for whatever is selected: dropped when the selection
        /// before it was refused.
        var levelOnly = false
        /// The fixtures a level is for: what the deck showed selected.
        var fixtures: [Int] = []
        /// Worked out from the level before it: dropped when that was refused.
        var relative = false
        /// A step of a faded Hold for 0%: dropped when the fade is stopped.
        var isFade = false
        /// The hold whose press this is.
        var hold: UUID?
        /// A whole keypad line (0.45): typed in a request of its own, and its
        /// result goes here rather than to the key.
        var answer: ((TitanResult) -> Void)?
        /// Told how it went, as well as the key.
        var answered: ((TitanResult) -> Void)?
        /// CLEAR, or putting lights back after Hold for 0%: run in its turn,
        /// so it can't overtake a line still being typed (0.51.1).
        var job: (() async -> Void)?
        /// A nudge of lights at different levels, while it's waiting.
        var spread: SpreadNudge?
    }
    /// +/- on lights at different levels: each goes to its own new level.
    /// Pressed again before it's typed, it's the same one with newer levels.
    private final class SpreadNudge {
        let fixtures: [Int]
        var levels: [Int: Double] = [:]
        var changes: [(fixture: Int, id: Int)] = []
        var presses: [(action: TitanAction, keyIndex: Int?)] = []
        init(fixtures: [Int]) { self.fixtures = fixtures }
    }
    /// Presses waiting for the desk, in the order pressed.
    private var deskPresses: [DeskPress] = []
    /// Typing what's waiting; nil when there's nothing to type.
    private var deskTyping: Task<Void, Never>?
    /// Holds for 0% typed on the desk whose lights aren't confirmed back yet,
    /// and the one whose key is down.
    private var holds: [UUID: DeskHold] = [:]
    private var activeHold: UUID?
    /// What was last said about lights that didn't come back.
    private var returnProblem: String?
    /// The hold being faded in steps, and which way.
    private var fading: (hold: UUID, up: Bool)?
    /// What a hold-for-0% through the WebAPI puts back when let go.
    private var flashRestore: (level: Double, fixtures: [Int])?
    /// A faded flash being sent in steps, and the last level (0-1) it sent,
    /// so letting go mid-fade fades back up from there.
    private var flashRamp: Task<Void, Never>?
    private var rampLevel: Double?
    /// Levels pressed on the deck that the desk hasn't confirmed yet.
    private var pendingLevels = PendingLevels()
    /// What the desk has selected, as last typed there or heard over CITP.
    /// The deck's own selection runs ahead of it while a line is on its way.
    private var selectedOnDesk: [Int] = []
    /// A line that selects may or may not have gone in, so levels name their
    /// fixtures until the desk's selection is known again.
    private var selectionUnsure = false
    private var echoes = SelectionEchoes()
    private var selectionRecheck: Task<Void, Never>?
    /// The desk's selection didn't clear, so a CLEAR pressed meanwhile for the
    /// programmers mustn't go ahead: it was meant for the selection.
    private var selectionClearFailed = false
    /// The level last set on each fixture, and whether the live reading has
    /// got there since. Until it has (or a few seconds on), the reading is
    /// behind, or isn't this level at all (a master below full).
    private var typedLevels: [Int: (level: Double, at: Date, seenLive: Bool)] = [:]
    /// Fixtures whose reading never got to the level they were set to: what
    /// was set counts, not the reading. (`IntensityReader` does this for the
    /// first one selected.)
    private var unfollowed: Set<Int> = []
    private var followCheck: Task<Void, Never>?
    /// A little after `IntensityReader.followDelay`, which drops a reading that never follows.
    private static let liveCatchesUp: TimeInterval = 3.5
    /// Levels and CCTs the deck has set in its WebAPI programmer, per
    /// fixture (0.44.1), so they show again when a fixture is reselected.
    private var programmer = DeckProgrammer()

    /// A fixture's level now: on its way to the desk, or held at 0% (then what
    /// it goes back to), else what was just set, else the live reading (sACN),
    /// else whatever the deck last set on it.
    /// - Parameter live: false for what the deck itself set, without the reading.
    private func level(of fixture: Int, live: Bool = true) -> Double? {
        if let level = pendingLevels.level(of: fixture) { return level }
        if let level = holds.values.lazy.filter({ !$0.isOwed }).compactMap({ $0.levels[fixture] }).first { return level }
        if live, let typed = typedLevels[fixture], !typed.seenLive, Date().timeIntervalSince(typed.at) < Self.liveCatchesUp {
            return typed.level
        }
        if live, let first = deck.liveLevel {
            if fixture == deck.selectedFixtures.first { return first }
            if !unfollowed.contains(fixture), let level = intensity.levels[fixture] { return level }
        }
        return typedLevels[fixture]?.level ?? programmer.level(for: [fixture])
    }

    /// The selected fixtures' level now, for a nudge: the first one's when
    /// live readings say they differ, nil when they differ without one.
    private var currentLevel: Double? {
        let levels = deck.selectedFixtures.map { level(of: $0) }
        guard let first = levels.first else { return nil }
        return levels.allSatisfy { $0 == first } || deck.liveLevel != nil ? first : nil
    }

    private func rememberTyped(_ level: Double, fixtures: [Int]? = nil) {
        for fixture in fixtures ?? deck.selectedFixtures { typedLevels[fixture] = (level, Date(), false) }
        showTypedLevel()
        // Once they've had time to follow: which readings can be used?
        followCheck?.cancel()
        followCheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.liveCatchesUp))
            guard !Task.isCancelled, let self else { return }
            for fixture in self.deck.selectedFixtures {
                guard let typed = self.typedLevels[fixture], let read = self.intensity.levels[fixture] else { continue }
                if typed.seenLive || IntensityLearning.follows(set: typed.level, read: read) {
                    self.unfollowed.remove(fixture)
                } else {
                    self.unfollowed.insert(fixture)
                }
            }
        }
    }

    /// A level is on its way to the desk: the next key works from it.
    private func expectLevel(_ level: Double, for fixtures: [Int]) -> Int {
        defer { showTypedLevel() }
        return pendingLevels.add(level, for: fixtures)
    }

    /// The desk took that level, or refused it (then it never was).
    private func levelAnswered(_ id: Int, ok: Bool) {
        guard let change = pendingLevels.answered(id) else { return }
        if ok {
            programmer.setLevel(change.level, for: change.fixtures)
            for hold in holds.keys { holds[hold]?.set(change.level, for: change.fixtures) }
            rememberTyped(change.level, fixtures: change.fixtures)
            if Set(change.fixtures) == Set(deck.selectedFixtures) { intensity.deckSet(level: change.level) }
        }
        showTypedLevel()
    }

    private func liveLevelRead(_ level: Double?) {
        for (index, fixture) in deck.selectedFixtures.enumerated() {
            guard let typed = typedLevels[fixture], !typed.seenLive, let read = index == 0 ? level : intensity.levels[fixture],
                  abs(typed.level - read) < 0.006 else { continue }
            typedLevels[fixture]?.seenLive = true
        }
        deck.setLiveLevel(level)
    }

    /// The flash key shows the level last set for this selection when
    /// there's no live reading.
    private func showTypedLevel() {
        if let activeHold, let hold = holds[activeHold], hold.isSame(as: deck.selectedFixtures) {
            deck.typedLevel = 0
            return
        }
        let levels = deck.selectedFixtures.map { level(of: $0, live: false) }
        deck.typedLevel = levels.first.flatMap { first in levels.allSatisfy { $0 == first } ? first : nil }
    }

    // MARK: - The desk's selection

    /// The desk's selection changed (desk link). One of the deck's own coming
    /// back after a newer one is on its way is left alone.
    private func deskSelected(_ fixtures: [Int]) {
        guard !echoes.isStale(fixtures) else {
            // In case it was the desk after all: look again once it's settled.
            selectionRecheck?.cancel()
            selectionRecheck = Task { [weak self] in
                try? await Task.sleep(for: .seconds(SelectionEchoes.window + 0.3))
                guard !Task.isCancelled, let self, self.deskLink.isLinked, !self.echoes.isWaiting,
                      Set(self.deskLink.selection) != Set(self.deck.selectedFixtures) else { return }
                self.followDesk(self.deskLink.selection)
            }
            return
        }
        followDesk(fixtures)
    }

    private func followDesk(_ fixtures: [Int]) {
        guard deck.deskLinked else { return }
        selectedOnDesk = fixtures
        selectionUnsure = false
        selectionClearFailed = false
        deck.setDeskSelection(fixtures)
    }

    /// Runs a line that selects fixtures, keeping track of what the desk has.
    private func selectionAnswered(_ echo: Int, _ fixtures: [Int], ok: Bool) {
        if ok {
            echoes.landed(echo)
            selectedOnDesk = fixtures
            selectionUnsure = false
            selectionClearFailed = false
        } else {
            echoes.failed(echo)
            // Back to what the desk has, unless something newer was picked.
            if Set(deck.selectedFixtures) == Set(fixtures) { deck.restoreSelection(selectedOnDesk) }
        }
    }

    func fire(_ action: TitanAction, fromKey keyIndex: Int? = nil) {
        let typing = keypad.readout.current?.text
        let keypadLine = keypad.press(action)
        intensity.deckWillSend(action)
        // A flash or fade moves the level on purpose: nothing to check it against.
        if case .dimmerFlash = action { intensity.cancelFollowCheck() }
        // Letting go of Hold for 0% isn't a new press: why it was refused stays up.
        var isRelease = false
        if case .dimmerFlash(down: false, seconds: _) = action { isRelease = true }
        if !isRelease { keypad.problem = nil }
        if case .dimmerFlash(down: false, let seconds) = action, let activeHold {
            letGo(of: activeHold, action, seconds: seconds, keyIndex: keyIndex)
            return
        }
        // Decided once per press: typed on the desk, or through the WebAPI.
        let keypadTypesOnDesk = self.keypadTypesOnDesk
        if keypadTypesOnDesk {
            if changesSelectionOrLevel(action, typing: typing) { finishFadeUp() }
            if runKeypadOnDesk(action, typing: typing, keypadLine: keypadLine, keyIndex: keyIndex) { return }
        } else if runKeypad(action, typing: typing, keypadLine: keypadLine, keyIndex: keyIndex) {
            return
        }
        if !keypadTypesOnDesk || (isRelease && flashRestore != nil), case .dimmerFlash(let down, let seconds) = action,
           let levels = programmedFlashLevels(down: down) {
            levelThroughWebAPI(action, from: levels.from, to: levels.to, seconds: seconds, fixtures: levels.fixtures,
                               keypadLine: keypadLine, keyIndex: keyIndex)
            return
        }
        if keypadTypesOnDesk, !deck.selectedFixtures.isEmpty {
            switch action {
            case .dimmerFlash(down: true, let seconds):
                hold(action, seconds: seconds, keyIndex: keyIndex)
                return
            case .dimmerFlash(down: false, seconds: _):
                return   // the press was refused (level unknown): nothing to put back
            case .adjustIntensity(let percent):
                nudgeOnDesk(action, by: percent, keyIndex: keyIndex)
                return
            default:
                break
            }
        }
        if keypadTypesOnDesk, deck.deskLinked, let keys = rigKeys(for: action) {
            // RIG on the desk's own selection: the fixture's number typed.
            enqueue(DeskPress(action: action, keys: keys, keypadLine: keypadLine, keyIndex: keyIndex,
                              webAPIIfNotTyped: true, selects: true))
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
                enqueue(DeskPress(action: action, keys: ["exit"], keypadLine: keypadLine, keyIndex: keyIndex))
            }
            return true
        case .keypadEnter:
            guard let typing, !typing.isEmpty else {
                enqueue(DeskPress(action: action, keys: ["enter"], keypadLine: keypadLine, keyIndex: keyIndex))
                return true
            }
            guard let keys = DeskKeys.line(typing), keys.count <= HostClient.maxDeskKeys else {
                done(false, "\"\(typing)\" is too long to type on the desk in one go, so none of it was typed", nil)
                return true
            }
            let fixtures = DeskKeys.typedFixtures(typing)
            let level = DeskKeys.typedLevel(typing)
            // The deck shows the new selection and level straight away, and
            // the next key works from them; a refused line takes them back.
            let target = fixtures ?? deck.selectedFixtures
            let before = selectedOnDesk
            let echo = fixtures.map { echoes.expect($0) }
            let change = level.map { expectLevel($0 / 100, for: target) }
            // The Host watches these fixtures for the level arriving: that's
            // how it learns where their dimmer is.
            if let level { intensity.willSet(level: level / 100, fixtures: target) }
            let namesFixtures = !typing.hasPrefix("@")
            enqueue(DeskPress(action: action, keys: keys, selects: namesFixtures, levelOnly: !namesFixtures, fixtures: target, answer: { typed in
                if let fixtures, let echo { self.selectionAnswered(echo, fixtures, ok: typed.ok) }
                if let change { self.levelAnswered(change, ok: typed.ok) }
                if typed.ok, level == nil, typing.contains("@") {
                    // "@ 5": 5% or 50% by Titan's setting, so not known any more.
                    self.programmer.forgetLevel(for: target)
                    for fixture in target { self.typedLevels[fixture] = nil }
                    self.showTypedLevel()
                }
                guard typed.ok, let fixtures, let echo else {
                    self.finish(typed, keypadLine: keypadLine, keyIndex: keyIndex)
                    return
                }
                Task {
                    var result = typed
                    if let problem = await self.deskDisagrees(with: fixtures, echo: echo, before: before) {
                        result = TitanResult(action: action, ok: false, statusCode: nil, milliseconds: typed.milliseconds,
                                             error: problem, date: typed.date)
                    }
                    self.finish(result, keypadLine: keypadLine, keyIndex: keyIndex)
                }
            }))
            return true
        case .keypadClear:
            // Like the desk: the first Clear empties what's typed (on the
            // deck), the next the selection, and only with nothing selected
            // the programmers (`DeckFlow.clearStep`). It waits its turn: one
            // pressed while a line was still being typed used to clear first,
            // and the line then selected its fixtures again (0.51.1).
            switch DeckFlow.clearStep(typing: typing != nil, hasSelection: !deck.selectedFixtures.isEmpty) {
            case .line:
                done(true, nil, nil)
            case .selection:
                let echo = echoes.expect([])
                enqueue(DeskPress(action: action, job: {
                    let problem = await self.clearDeskSelection(action)
                    self.selectionAnswered(echo, [], ok: problem == nil)
                    self.selectionClearFailed = problem != nil
                    done(problem == nil, problem, "cleared the selection (CLEAR again clears the programmers)")
                }))
            case .programmers:
                let held = Set(holds.keys)
                enqueue(DeskPress(action: action, job: {
                    guard !self.selectionClearFailed else {
                        self.selectionClearFailed = false
                        done(false, "The desk's selection didn't clear, so the levels were left alone. Press CLEAR again.", nil)
                        return
                    }
                    self.forgetProgrammer(holds: held)
                    var problems = [await self.clearDeskSelection(action)].compactMap { $0 }
                    // Every programmer: what was typed is in the desk's, the
                    // colour keys' in the deck's own. (Titan's Clear key is
                    // Alt+C, and the Host never types Alt.)
                    let cleared = await self.titan.clearProgrammer(everyUser: true)
                    if !cleared.ok { problems.append("programmer: " + (cleared.error ?? "Titan didn't take it")) }
                    done(problems.isEmpty, problems.isEmpty ? nil : problems.joined(separator: "; "), "cleared every programmer")
                }))
            }
            return true
        default:
            return false
        }
    }

    /// Clears the desk's selection: over CITP when the Host hears the desk
    /// (it can only clear), else every user's through the WebAPI. Nil when it
    /// went, else why not.
    private func clearDeskSelection(_ action: TitanAction) async -> String? {
        if case .linkedViaCitp = deskLink.state, let hostClient = host.client,
           let byHost = await hostAction(action, { try await hostClient.clearSelection() }) {
            _ = await titan.clearSelection()
            return byHost.ok ? nil : "the desk's selection: " + (byHost.error ?? "TitanDeck Host couldn't clear it")
        }
        let selection = await titan.clearSelection(everyUser: true)
        return selection.ok ? nil : "selection: " + (selection.error ?? "Titan didn't take it")
    }

    /// Types one whole line on the desk, after anything already waiting.
    private func typeLine(_ action: TitanAction, keys: [String], selects: Bool) async -> TitanResult {
        await withCheckedContinuation { continuation in
            enqueue(DeskPress(action: action, keys: keys, selects: selects, answer: { continuation.resume(returning: $0) }))
        }
    }

    /// After a selection is typed, the desk's selection over CITP should be
    /// those fixtures. Nil when it is, or when that can't be told (no CITP
    /// link, or CITP has never yet shown a typed selection on this desk);
    /// or something newer has been selected since; else what the desk has
    /// instead, which the deck then follows.
    /// - Parameter before: what the desk had selected before the line.
    private func deskDisagrees(with fixtures: [Int], echo: Int, before: [Int]) async -> String? {
        guard case .linkedViaCitp = deskLink.state else { return nil }
        let wanted = Set(fixtures)
        for _ in 0 ..< 6 {
            guard echoes.isLatest(echo) else { return nil }
            if Set(deskLink.selection) == wanted {
                citpConfirmsTyping = true
                return nil
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        guard case .linkedViaCitp = deskLink.state, echoes.isLatest(echo) else { return nil }
        // "1 THRU 10" with no fixture 5: the desk has the ones there are.
        let found = Set(deskLink.selection)
        if !found.isEmpty, found.isSubset(of: wanted), found != Set(before) { return nil }
        let has = DeckFlow.compactSelection(deskLink.selection) ?? "nothing"
        let message = "Typed, but the desk shows \(has) selected, not \(DeckFlow.compactSelection(fixtures) ?? "them"). Is something else open on the desk (a menu, a text box)?"
        guard citpConfirmsTyping else {
            connectionLog.record(.key, .info, message + " (Not shown on the key: CITP hasn't confirmed a typed selection yet.)")
            return nil
        }
        followDesk(deskLink.selection)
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
    private func programmedFlashLevels(down: Bool) -> (from: Double, to: Double, fixtures: [Int])? {
        if down {
            let fixtures = deck.selectedFixtures
            guard let level = programmer.level(for: fixtures) else { return nil }
            flashRestore = (level, fixtures)
            return (rampLevel ?? level, 0, fixtures)
        }
        guard let restore = flashRestore else { return nil }
        flashRestore = nil
        return (rampLevel ?? 0, restore.level, restore.fixtures)
    }

    /// The selection's level from one level to another through the WebAPI,
    /// in steps over `seconds` (SetDimmerLevel has no fade time), or at once.
    /// Letting go mid-fade stops it and goes back from where it got to. Only
    /// the first step reports on the key, so one press is one result.
    /// Something else selected since (`fixtures` are the ones to change):
    /// they're selected for it, with no fade, then what was selected is put back.
    private func levelThroughWebAPI(_ action: TitanAction, from: Double, to: Double, seconds: Double?, fixtures: [Int],
                                    keypadLine: UUID?, keyIndex: Int?) {
        flashRamp?.cancel()
        let client = deskLink.commandClient ?? titan
        let selected = deck.selectedFixtures
        guard Set(selected) == Set(fixtures) else {
            flashRamp = nil
            rampLevel = nil
            Task {
                var ok = await client.selectFixtures(userNumbers: fixtures)
                var result = TitanResult(action: action, ok: false, statusCode: nil, milliseconds: 0,
                                         error: "Titan didn't select the lights to put back", date: Date())
                if ok {
                    result = await client.perform(Self.dimmerLevel((to * 100).rounded()))
                    ok = result.ok
                }
                _ = await client.selectFixtures(userNumbers: selected)
                finish(TitanResult(action: action, ok: ok, statusCode: result.statusCode, milliseconds: result.milliseconds,
                                   error: result.error, date: result.date), keypadLine: keypadLine, keyIndex: keyIndex)
            }
            return
        }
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
    /// - Parameter held: the holds there were when CLEAR was pressed (nil:
    ///   all). A newer one keeps its levels.
    private func forgetProgrammer(holds held: Set<UUID>? = nil) {
        for id in held ?? Set(holds.keys) {
            if fading?.hold == id { stopFade() }
            if activeHold == id { activeHold = nil }
            holds[id] = nil
        }
        if held == nil {
            flashRamp?.cancel()
            flashRamp = nil
            rampLevel = nil
        }
        flashRestore = nil
        programmer.clear()
        typedLevels = [:]
        unfollowed = []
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

    /// Everything for the desk goes in the order pressed.
    private func enqueue(_ press: DeskPress) {
        deskPresses.append(press)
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
    /// seconds late). CLEAR and Hold for 0%'s return go in their place in the
    /// order: the keys after them wait, so CLEAR can't clear what they select.
    private func typeWaitingPresses() async {
        while !deskPresses.isEmpty {
            if let job = deskPresses[0].job {
                deskPresses.removeFirst()
                await job()
                continue
            }
            if let answer = deskPresses[0].answer {
                // A keypad line: on its own, so its result is its own.
                let press = deskPresses.removeFirst()
                let (result, nothingTyped) = await typeOnDesk(press.action, keys: named(press, press.keys),
                                                              selected: press.levelOnly ? press.fixtures : nil)
                if !result.ok, !nothingTyped, press.selects { selectionUnsure = true }
                answer(result)
                if !result.ok { dropWhatFollowed(selection: press.selects) }
                continue
            }
            var batch: [DeskPress] = []
            var keys: [String] = []
            while let next = deskPresses.first, next.job == nil, next.answer == nil,
                  !(next.levelOnly && batch.last?.levelOnly == true && batch.last?.fixtures != next.fixtures),
                  batch.isEmpty || keys.count + next.keys.count <= HostClient.maxDeskKeys {
                batch.append(deskPresses.removeFirst())
                keys += next.keys
            }
            let (result, nothingTyped) = await typeOnDesk(batch[0].action, keys: named(batch[0], DeskKeys.coalesced(keys)),
                                                          selected: batch[0].levelOnly ? batch[0].fixtures : nil)
            if batch.contains(where: \.selects) { selectionUnsure = !result.ok && !nothingTyped }
            for press in batch {
                if !result.ok, press.webAPIIfNotTyped {
                    finish(await (deskLink.commandClient ?? titan).perform(press.action),
                           keypadLine: press.keypadLine, keyIndex: press.keyIndex)
                    continue
                }
                let own = TitanResult(action: press.action, ok: result.ok, statusCode: result.statusCode,
                                      milliseconds: result.milliseconds, error: result.error, date: result.date)
                press.answered?(own)
                finish(own, keypadLine: press.keypadLine, keyIndex: press.keyIndex)
            }
            if !result.ok { dropWhatFollowed(selection: batch.contains(where: \.selects)) }
        }
        deskTyping = nil
    }

    /// A level's keys, with its fixtures named in front while the desk's
    /// selection isn't known.
    private func named(_ press: DeskPress, _ keys: [String]) -> [String] {
        guard selectionUnsure, press.levelOnly, !press.fixtures.isEmpty else { return keys }
        return DeskKeys.selecting(press.fixtures).dropLast() + keys
    }

    /// A line was refused, so the keys already waiting that counted on it
    /// don't go out (0.51.1): after a selection, every level up to the next
    /// line that names fixtures (they'd land on the selection before), and
    /// after a level, the nudges worked out from it.
    private func dropWhatFollowed(selection: Bool) {
        var index = 0
        while index < deskPresses.count, !deskPresses[index].selects {
            let press = deskPresses[index]
            guard press.relative || (selection && press.levelOnly) else {
                index += 1
                continue
            }
            deskPresses.remove(at: index)
            let result = TitanResult(action: press.action, ok: false, statusCode: nil, milliseconds: 0,
                                     error: "Not typed on the desk: the line before it didn't go in", date: Date())
            if let answer = press.answer { answer(result); continue }
            press.answered?(result)
            finish(result, keypadLine: press.keypadLine, keyIndex: press.keyIndex)
        }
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

    // MARK: - Hold for 0% on the desk

    /// Hold for 0% pressed: the selected lights to 0% on the desk's own
    /// programmer ("@ 0 0 Enter"), keeping what each was at. Pressed again
    /// before they were back, they still go back to where they started.
    private func hold(_ action: TitanAction, seconds: Double?, keyIndex: Int?) {
        let fixtures = deck.selectedFixtures
        let reached = fading.flatMap { holds[$0.hold]?.isSame(as: fixtures) == true ? rampLevel : nil }
        stopFade()
        // Others still down from before (a refused return): back first.
        for (id, old) in holds where !old.isSame(as: fixtures) {
            if old.isOwed, !old.isWorthReturning() {
                holds[id] = nil
            } else {
                putBack(id, .dimmerFlash(down: false, seconds: nil))
            }
        }
        let id: UUID
        if let same = holds.first(where: { $0.value.isSame(as: fixtures) }), !same.value.isOwed || (currentLevel ?? 0) < 0.01 || deck.liveLevel == nil {
            id = same.key
            holds[id]?.pressAgain()
        } else {
            for (id, old) in holds where old.isSame(as: fixtures) { holds[id] = nil }
            switch DeskHold.levels(for: fixtures, known: { level(of: $0) }) {
            case .success(let levels):
                id = UUID()
                holds[id] = DeskHold(fixtures: fixtures, levels: levels)
            case .failure(let problem):
                let why = switch problem {
                case .unknownLevel: levelNotKnown
                case .tooManyLevels: "These lights are at too many different levels to put back quickly after Hold for 0%, so they were left alone. Hold fewer at a time."
                }
                finish(TitanResult(action: action, ok: false, statusCode: nil, milliseconds: 0, error: why, date: Date()),
                       keypadLine: nil, keyIndex: keyIndex)
                return
            }
        }
        activeHold = id
        showTypedLevel()
        // Lights at different levels can't be faded with one typed level: straight to 0.
        if let seconds, seconds > 0, let uniform = holds[id]?.uniform {
            fade(id, action, from: reached ?? uniform, to: 0, seconds: seconds, keyIndex: keyIndex)
            return
        }
        enqueue(DeskPress(action: action, keys: DeskKeys.level(0), keyIndex: keyIndex, levelOnly: true, fixtures: fixtures, relative: true, hold: id,
                          answered: { result in if !result.ok { self.holds[id]?.downRefused = true } }))
    }

    /// Let go: each light back to what it was at, whatever is selected by now.
    private func letGo(of id: UUID, _ action: TitanAction, seconds: Double?, keyIndex: Int?) {
        activeHold = nil
        let reached = rampLevel
        stopFade()
        guard let hold = holds[id] else { return }
        if hold.generation == 0, let waiting = deskPresses.firstIndex(where: { $0.hold == id }) {
            // Let go before the press was typed: nothing went down.
            let press = deskPresses.remove(at: waiting)
            holds[id] = nil
            showTypedLevel()
            finish(TitanResult(action: press.action, ok: true, statusCode: nil, milliseconds: 0, error: nil, date: Date()),
                   keypadLine: nil, keyIndex: press.keyIndex)
            return
        }
        if let seconds, seconds > 0, let uniform = hold.uniform, hold.isSame(as: deck.selectedFixtures),
           hold.isSame(as: selectedOnDesk) {
            holds[id]?.letGo()
            fade(id, action, from: reached ?? 0, to: uniform, seconds: seconds, keyIndex: keyIndex)
            return
        }
        putBack(id, action, keyIndex: keyIndex)
    }

    /// Queues the lines that put a hold's lights back, then the selection
    /// there was. It's kept until the desk has confirmed them: refused, the
    /// next Hold for 0% on these lights (or soon after, on any) still knows,
    /// and when nothing of the line was typed it's sent again by itself a few
    /// times over about ten seconds.
    private func putBack(_ id: UUID, _ action: TitanAction, keyIndex: Int? = nil, attempt: Int = 0) {
        guard holds[id] != nil else { return }
        holds[id]?.letGo()
        showTypedLevel()
        let generation = holds[id]?.generation
        enqueue(DeskPress(action: action, job: {
            // Pressed again meanwhile, or CLEARed: nothing to put back now.
            guard let hold = self.holds[id], hold.generation == generation else { return }
            let selected = self.selectedOnDesk
            let typed = await self.typeLines(hold, action)
            var result = typed.result
            let movedSelection = typed.movedSelection
            self.lightsAnswered(id, hold, result)
            if !result.ok, self.holds[id] != nil {
                let again = typed.nothingTyped && attempt < Self.returnRetries.count
                result = TitanResult(action: action, ok: false, statusCode: nil, milliseconds: result.milliseconds,
                                     error: (again ? "The lights aren't back up yet, so TitanDeck is trying again. "
                                                   : "The lights aren't back up. Press Hold for 0% again and let go to bring them back. ")
                                         + (result.error ?? ""),
                                     date: result.date)
                if again { self.putBackAgain(id, action, generation: hold.generation, attempt: attempt) }
            } else if result.ok, attempt > 0, self.keypad.problem == self.returnProblem {
                self.keypad.problem = nil
            }
            if movedSelection, let problem = await self.reselect(selected, action), result.ok {
                result = TitanResult(action: action, ok: false, statusCode: nil, milliseconds: result.milliseconds,
                                     error: "The lights are back, but the selection isn't: " + problem, date: result.date)
            }
            self.finish(result, keypadLine: nil, keyIndex: keyIndex)
            if !result.ok {
                if keyIndex == nil { self.keypad.problem = result.error }
                self.returnProblem = result.error
            }
        }))
    }

    /// Seconds before each new try at putting lights back.
    private static let returnRetries: [Double] = [0.5, 1, 2, 3, 4]

    private func putBackAgain(_ id: UUID, _ action: TitanAction, generation: Int, attempt: Int) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.returnRetries[attempt]))
            // Not if it's been pressed again, CLEARed, or sent back already.
            guard let self, let hold = self.holds[id], hold.generation == generation, hold.isOwed else { return }
            self.putBack(id, action, attempt: attempt + 1)
        }
    }

    /// Types each light's own level, naming the fixtures where the selection
    /// isn't exactly them. Stops at the first line refused.
    private func typeLines(_ lights: DeskHold, _ action: TitanAction)
        async -> (result: TitanResult, nothingTyped: Bool, landed: Set<Int>, movedSelection: Bool) {
        var result = TitanResult(action: action, ok: true, statusCode: nil, milliseconds: 0, error: nil, date: Date())
        var landed: Set<Int> = []
        var moved = false
        for line in lights.returnLines(selected: selectionUnsure ? [] : selectedOnDesk) {
            let echo = line.selects.map { echoes.expect($0, passing: true) }
            let typed = await typeOnDesk(action, keys: line.keys, selected: line.selects == nil ? lights.fixtures : nil)
            result = typed.result
            if let echo { if result.ok { echoes.landed(echo) } else { echoes.failed(echo) } }
            guard result.ok else {
                if line.selects != nil, !typed.nothingTyped {
                    selectionUnsure = true
                    moved = true
                }
                return (result, typed.nothingTyped, landed, moved)
            }
            landed.formUnion(line.selects ?? lights.fixtures)
            if let selects = line.selects {
                moved = true
                selectedOnDesk = selects
                selectionUnsure = false
            }
        }
        return (result, false, landed, moved)
    }

    /// The lines that put a hold's lights back have been typed, or refused.
    private func lightsAnswered(_ id: UUID, _ hold: DeskHold, _ result: TitanResult) {
        defer { showTypedLevel() }
        guard result.ok else {
            // The press was refused too: they never went down.
            if hold.downRefused { holds[id] = nil } else { holds[id]?.returnFailed() }
            return
        }
        if holds[id]?.generation == hold.generation { holds[id] = nil }
        for (fixture, level) in hold.levels { programmer.setLevel(level, for: [fixture]) }
        if let uniform = hold.uniform {
            rememberTyped(uniform, fixtures: hold.fixtures)
            if hold.isSame(as: deck.selectedFixtures) { intensity.deckSet(level: uniform) }
        } else {
            for (fixture, level) in hold.levels { rememberTyped(level, fixtures: [fixture]) }
            if hold.isSame(as: deck.selectedFixtures), let first = deck.selectedFixtures.first.flatMap({ hold.levels[$0] }) {
                intensity.deckSet(level: first)
            }
        }
    }

    /// The desk's selection back as it was after putting lights back by
    /// number. Nil when it is, else why not.
    private func reselect(_ fixtures: [Int], _ action: TitanAction) async -> String? {
        let echo = echoes.expect(fixtures, passing: true)
        let problem: String?
        if fixtures.isEmpty {
            problem = await clearDeskSelection(.keypadClear)
        } else {
            let (typed, nothingTyped) = await typeOnDesk(action, keys: DeskKeys.selecting(fixtures))
            if !typed.ok, !nothingTyped { selectionUnsure = true }
            problem = typed.ok ? nil : typed.error ?? "the line wasn't typed"
        }
        if problem == nil {
            echoes.landed(echo)
            selectedOnDesk = fixtures
            selectionUnsure = false
        } else {
            echoes.failed(echo)
        }
        return problem
    }

    /// A faded hold on the desk: Titan's keyboard has no fade time, so the
    /// level is typed in steps over the fade ("@ 90 Enter", "@ 80 Enter"...).
    /// Letting go mid-fade stops it and fades back up from where it got to.
    /// Going up, the last step is the hold's own return, which is confirmed.
    /// Only the first step reports on the key, so one press is one result.
    private func fade(_ id: UUID, _ action: TitanAction, from: Double, to: Double, seconds: Double, keyIndex: Int?) {
        let up = to > 0
        var steps = DeskKeys.rampSteps(from: from * 100, to: to * 100, seconds: seconds)
        let last = up ? steps.popLast() : nil
        guard !steps.isEmpty || last != nil else {
            // Already there.
            if up { putBack(id, action, keyIndex: keyIndex); return }
            finish(TitanResult(action: action, ok: true, statusCode: nil, milliseconds: 0, error: nil, date: Date()),
                   keypadLine: nil, keyIndex: keyIndex)
            return
        }
        fading = (id, up)
        rampLevel = from
        flashRamp = Task { [weak self] in
            let start = Date()
            for (index, step) in steps.enumerated() {
                let wait = step.at - Date().timeIntervalSince(start)
                if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
                guard !Task.isCancelled, let self else { return }
                self.rampLevel = step.percent / 100
                self.enqueue(DeskPress(action: action, keys: DeskKeys.level(step.percent), keyIndex: index == 0 ? keyIndex : nil,
                                       levelOnly: true, fixtures: self.holds[id]?.fixtures ?? [], isFade: true,
                                       answered: { result in if !result.ok { self.keypad.problem = result.error } }))
            }
            if let last {
                let wait = last.at - Date().timeIntervalSince(start)
                if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            }
            guard !Task.isCancelled, let self else { return }
            self.rampLevel = nil
            self.flashRamp = nil
            self.fading = nil
            if up { self.putBack(id, action, keyIndex: steps.isEmpty ? keyIndex : nil) }
        }
    }

    /// Stops a fade where it's got to, with the steps still waiting.
    private func stopFade() {
        guard fading != nil else { return }
        flashRamp?.cancel()
        flashRamp = nil
        rampLevel = nil
        fading = nil
        deskPresses.removeAll { $0.isFade }
    }

    /// A fade back up jumps to its end: something else is about to act on the
    /// selection, and the steps left would have landed on that (0.51.1).
    private func finishFadeUp() {
        guard let fading, fading.up else { return }
        stopFade()
        putBack(fading.hold, .dimmerFlash(down: false, seconds: nil))
    }

    /// Another selection, from the deck or the desk: a fade up goes straight
    /// to its end (by number), a fade down stops, and letting go puts it right.
    private func stopFadeForNewSelection() {
        guard let fading, holds[fading.hold]?.isSame(as: deck.selectedFixtures) != true else { return }
        if fading.up { finishFadeUp() } else { stopFade() }
    }

    private func changesSelectionOrLevel(_ action: TitanAction, typing: String?) -> Bool {
        switch action {
        case .keypadEnter: typing?.isEmpty == false
        case .keypadClear: typing == nil
        case .adjustIntensity, .nextFixture, .previousFixture, .allFixtures: true
        default: false
        }
    }

    private var levelNotKnown: String {
        // The WebAPI's own programmer isn't the desk's: nudging or flashing
        // there did nothing you could see, or gave odd levels.
        "TitanDeck doesn't know the level yet, so it can't nudge it or put it back after Hold for 0%. Set it once from the keypad (\"@ 50\"): the level then shows, and TitanDeck Host learns where that fixture type's dimmer is. " + (intensity.whyNotLive ?? "")
    }

    /// An intensity key typed on the desk as "@ level Enter", so it acts on
    /// the desk's own programmer (where the typed selection is): the current
    /// level, or the one on its way, plus the nudge (+10% on 40% is 50%).
    /// Lights at different levels each move from their own.
    private func nudgeOnDesk(_ action: TitanAction, by percent: Double, keyIndex: Int?) {
        let fixtures = deck.selectedFixtures
        let lights: DeskHold
        switch DeskHold.levels(for: fixtures, known: { level(of: $0) }) {
        case .success(let levels):
            lights = DeskHold(fixtures: fixtures, levels: levels)
        case .failure(let problem):
            let why = switch problem {
            case .unknownLevel: levelNotKnown
            case .tooManyLevels: "These lights are at too many different levels to move each from its own, so they were left alone. Select fewer at a time."
            }
            finish(TitanResult(action: action, ok: false, statusCode: nil, milliseconds: 0, error: why, date: Date()),
                   keypadLine: nil, keyIndex: keyIndex)
            return
        }
        guard let level = lights.uniform else {
            nudgeEach(lights, action, by: percent, keyIndex: keyIndex)
            return
        }
        let target = DeskKeys.nudged(level * 100, by: percent)
        let change = expectLevel(target / 100, for: fixtures)
        intensity.willSet(level: target / 100, fixtures: fixtures)
        enqueue(DeskPress(action: action, keys: DeskKeys.level(target), keyIndex: keyIndex, levelOnly: true, fixtures: fixtures,
                          relative: true, answered: { self.levelAnswered(change, ok: $0.ok) }))
    }

    /// Each light from its own level: a line for each new level with its
    /// fixtures named, then the selection back. Pressed again while it's
    /// still waiting, only the newest levels are typed.
    private func nudgeEach(_ lights: DeskHold, _ action: TitanAction, by percent: Double, keyIndex: Int?) {
        let waiting = deskPresses.last?.spread.flatMap { lights.isSame(as: $0.fixtures) ? $0 : nil }
        let spread = waiting ?? SpreadNudge(fixtures: lights.fixtures)
        spread.presses.append((action, keyIndex))
        for (fixture, level) in lights.levels {
            let target = DeskKeys.nudged(level * 100, by: percent) / 100
            spread.levels[fixture] = target
            spread.changes.append((fixture, expectLevel(target, for: [fixture])))
        }
        guard waiting == nil else { return }
        let answer = { (result: TitanResult, landed: Set<Int>) in
            for change in spread.changes { self.levelAnswered(change.id, ok: landed.contains(change.fixture)) }
            for press in spread.presses {
                self.finish(TitanResult(action: press.action, ok: result.ok, statusCode: nil, milliseconds: result.milliseconds,
                                        error: result.error, date: result.date), keypadLine: nil, keyIndex: press.keyIndex)
            }
        }
        enqueue(DeskPress(action: action, relative: true, answer: { answer($0, []) }, job: {
            let target = DeskHold(fixtures: spread.fixtures, levels: spread.levels)
            let selected = self.selectionUnsure ? spread.fixtures : self.selectedOnDesk
            let typed = await self.typeLines(target, action)
            var result = typed.result
            if typed.movedSelection, let problem = await self.reselect(selected, action), result.ok {
                result = TitanResult(action: action, ok: false, statusCode: nil, milliseconds: result.milliseconds,
                                     error: "The levels changed, but the selection isn't back: " + problem, date: result.date)
            } else if !result.ok, !typed.landed.isEmpty {
                result = TitanResult(action: action, ok: false, statusCode: nil, milliseconds: result.milliseconds,
                                     error: "Only some of the lights changed (\(DeckFlow.compactSelection(typed.landed.sorted()) ?? "")). " + (result.error ?? ""),
                                     date: result.date)
            }
            answer(result, typed.landed)
            if typed.landed.count == target.levels.count, target.isSame(as: self.deck.selectedFixtures),
               let first = self.deck.selectedFixtures.first.flatMap({ target.levels[$0] }) {
                self.intensity.deckSet(level: first)
            }
            if !typed.result.ok { self.dropWhatFollowed(selection: false) }
        }, spread: spread))
    }

    /// Types keys on the Titan PC: through TitanDeck Host if it can, else
    /// through the remote desktop if it's connected. More than the Host takes
    /// at once (a long group, a long ALL) go in pieces one after the other,
    /// with nothing of the deck's in between; a piece refused part way is
    /// backed out with Exit. `nothingTyped`: refused before the first key, so
    /// it can be sent again as it is (Host 0.21.1 says).
    /// - Parameter selected: the fixtures a level on its own is for.
    private func typeOnDesk(_ action: TitanAction, keys: [String], selected: [Int]? = nil)
        async -> (result: TitanResult, nothingTyped: Bool) {
        let start = Date()
        let size = HostClient.maxDeskKeys
        var typed = true
        var why: String?
        var nothingTyped = false
        for first in stride(from: 0, to: keys.count, by: size) {
            (typed, why, nothingTyped) = await typeKeys(Array(keys[first ..< min(first + size, keys.count)]), selected: selected)
            guard !typed else { continue }
            if first > 0 {
                _ = await typeKeys(["exit"])
                nothingTyped = false
            }
            break
        }
        guard typed else {
            // Not quietly on the WebAPI's own command line: on Titan 19 that's a
            // separate user, so nothing showed on the desk and the keys just
            // seemed dead. Red, with the reason. (Settings > Desk link > Keypad types
            // on the desk off still sends the keypad to the WebAPI.)
            let reason = why ?? (host.client == nil
                ? "TitanDeck isn't paired with TitanDeck Host, and the remote desktop isn't connected"
                : "TitanDeck Host didn't answer, and the remote desktop isn't connected")
            Log.titan("Keypad not typed on the desk: \(reason)")
            return (TitanResult(action: action, ok: false, statusCode: nil,
                                milliseconds: Int((Date().timeIntervalSince(start) * 1000).rounded()),
                                error: "Not typed on the desk: \(reason)", date: start), nothingTyped)
        }
        return (TitanResult(action: action, ok: true, statusCode: nil,
                            milliseconds: Int((Date().timeIntervalSince(start) * 1000).rounded()), error: nil, date: start), false)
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
    private func typeKeys(_ keys: [String], selected: [Int]? = nil) async -> (typed: Bool, why: String?, nothingTyped: Bool) {
        if let client = host.client {
            do {
                let confirmed = try await client.typeOnDesk(keys, selected: selected)
                if !confirmed, !warnedUnconfirmedTyping {
                    // A Host before 0.19 answers when the keys are queued, not typed.
                    warnedUnconfirmedTyping = true
                    let warning = "TitanDeck Host on the PC is older than 0.19, so it can't confirm what it types. Update it (Host window > Update) for a keypad that says when a line didn't land."
                    connectionLog.record(.app, .info, warning)
                    keypad.problem = warning
                }
                return (true, nil, false)
            } catch HostError.notTyped(let why) {
                return (false, why, true)
            } catch {
                // Never typed again through the remote desktop: the Host may
                // have typed some of it, or refused for a reason (Titan not
                // in front) that the remote desktop would type straight past.
                return (false, error.localizedDescription, false)
            }
        }
        // No Host paired: the remote desktop's keyboard (not confirmed).
        guard rdp.state == .connected else { return (false, nil, true) }
        for name in keys {
            for stroke in DeskKeys.strokes(for: name) { rdp.send(stroke) }
        }
        return (true, nil, false)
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
        // Shown straight away; if it isn't typed, back to what there was. A
        // digit left on the keypad's line goes: "1", then a group, then "@ 50
        // Enter" set fixture 1 (0.51.1).
        _ = keypad.press(.keypadExit)
        let before = selectedOnDesk
        let echo = echoes.expect(fixtures)
        deck.selectTyped(fixtures)
        let result = await typeLine(action, keys: keys, selects: true)
        selectionAnswered(echo, fixtures, ok: result.ok)
        guard result.ok else {
            fail("Group not selected on the desk: " + (result.error ?? "the keys weren't typed"))
            return
        }
        if let problem = await deskDisagrees(with: fixtures, echo: echo, before: before) {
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
