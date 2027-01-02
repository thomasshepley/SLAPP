// App/RootView.swift
import SwiftUI
import UIKit

/// Remote view full screen by default on iPad; Settings is one tab away, or
/// opened by a deck key with the openSettings action. On iPhone the Remote tab
/// is off until turned on in Settings, and the app opens on the Companion.
/// Any tab but Settings can be turned off (Settings > Tabs).
struct RootView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    // A device default, not a layout decision: iPhone Duo open is regular
    // width but is still a phone, where remote desktop is opt-in.
    @AppStorage(SettingsKeys.remoteDesktopEnabled)
    private var remoteDesktopEnabled = UIDevice.current.userInterfaceIdiom != .phone
    /// The ones turned off in Settings > Tabs.
    @AppStorage(SettingsKeys.hiddenTabs) private var hiddenTabs = HiddenTabs()
    /// The version whose What's New was last shown, so it pops up once per update.
    @AppStorage("whatsNew.lastShownVersion") private var lastShownVersion = ""
    @State private var whatsNewVersion: String?

    var body: some View {
        TabView(selection: $appState.mode) {
            if remoteDesktopEnabled {
                RemoteView(session: appState.rdp)
                    .tabItem { AppState.Mode.remote.tabLabel }
                    .tag(AppState.Mode.remote)
            }

            if shows(.deck) {
                OnScreenDeckView(deck: appState.deck)
                    .tabItem { AppState.Mode.deck.tabLabel }
                    .tag(AppState.Mode.deck)
            }

            if shows(.console) {
                ConsoleView(store: appState.console,
                            titanPatch: { [weak appState] in await appState?.titanPatchForStarter() ?? .noHost })
                    .tabItem { AppState.Mode.console.tabLabel }
                    .tag(AppState.Mode.console)
            }

            if shows(.companion) {
                CompanionView()
                    .tabItem { AppState.Mode.companion.tabLabel }
                    .tag(AppState.Mode.companion)
            }

            if shows(.network) {
                UniFiView(store: appState.unifi)
                    .tabItem { AppState.Mode.network.tabLabel }
                    .tag(AppState.Mode.network)
            }

            if shows(.slates) {
                SlateBookView(store: appState.slates)
                    .tabItem { AppState.Mode.slates.tabLabel }
                    .tag(AppState.Mode.slates)
            }

            if shows(.fx) {
                FXTabView()
                    .tabItem { AppState.Mode.fx.tabLabel }
                    .tag(AppState.Mode.fx)
            }

            SettingsView()
                .tabItem { AppState.Mode.settings.tabLabel }
                .tag(AppState.Mode.settings)
        }
        .onAppear(perform: pickStartingTab)
        // What's New waits until the loading screen is done with.
        .onChange(of: appState.showingStartup) { _, showing in if !showing { showWhatsNewAfterUpdate() } }
        .sheet(item: Binding(get: { whatsNewVersion.map(VersionID.init) }, set: { whatsNewVersion = $0?.id })) { version in
            WhatsNewView(onlyVersion: version.id)
        }
        .sheet(isPresented: $appState.showingFileDrop) {
            FileDropView(store: appState.fileDrop, hostStore: appState.host, host: appState.pcHost)
        }
        .onChange(of: remoteDesktopEnabled) { _, enabled in
            if !enabled {
                appState.rdp.disconnect()
                if appState.mode == .remote { appState.mode = .settings }
            }
        }
    }

    private func showWhatsNewAfterUpdate() {
        let current = Bundle.main.shortVersion
        guard current != lastShownVersion else { return }
        lastShownVersion = current
        if Changelog.bundled().entry(for: current) != nil {
            whatsNewVersion = current
        }
    }

    private struct VersionID: Identifiable {
        let id: String
    }

    private func pickStartingTab() {
        guard appState.mode == .remote else { return }
        appState.mode = hiddenTabs.startingTab(remote: remoteDesktopEnabled, compact: horizontalSizeClass == .compact)
    }

    private func shows(_ tab: AppState.Mode) -> Bool { !hiddenTabs.contains(tab) }
}

/// One-line deck status when a Stream Deck is attached: which one and the page showing.
struct DeckStatusLine: View {
    @ObservedObject var deck: DeckSessionController

    var body: some View {
        Group {
            if let device = deck.device {
                let page = deck.currentPage?.name ?? "-"
                Text("\(device.info.productName) - page \(deck.currentPageIndex + 1): \(page)")
            }
        }
        .font(.callout.monospaced())
        .foregroundStyle(.secondary)
    }
}
