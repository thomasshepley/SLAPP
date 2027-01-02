// App/AppTabs.swift
import SwiftUI

extension AppState.Mode {
    var title: String {
        switch self {
        case .remote: "Remote"
        case .deck: "Deck"
        case .console: "Console"
        case .companion: "Companion"
        case .network: "Wi-Fi"
        case .slates: "Slates"
        case .fx: "FX"
        case .settings: "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .remote: "display"
        case .deck: "square.grid.3x3.fill"
        case .console: "slider.vertical.3"
        case .companion: "lightbulb.2"
        case .network: "wifi.router"
        case .slates: "film.stack"
        case .fx: "sparkles"
        case .settings: "gearshape"
        }
    }

    var tabLabel: some View { Label(title, systemImage: symbol) }

    /// The ones `HiddenTabs` can hide. Settings always shows, or there'd be
    /// no way back; Remote is off by default on iPhone and disconnects when
    /// it goes, so it keeps the switch it had (`remoteDesktopEnabled`).
    static let hideable = allCases.filter { $0 != .settings && $0 != .remote }
}

/// The tabs turned off in Settings > Tabs. Kept as the hidden ones, so a tab
/// that's new in an update shows. Saved as their names, comma-separated.
struct HiddenTabs: RawRepresentable, Equatable {
    private(set) var tabs: Set<AppState.Mode> = []

    init() {}

    init(rawValue: String) {
        tabs = Set(rawValue.split(separator: ",").compactMap { AppState.Mode(rawValue: String($0)) })
            .intersection(AppState.Mode.hideable)
    }

    var rawValue: String { tabs.map(\.rawValue).sorted().joined(separator: ",") }

    func contains(_ tab: AppState.Mode) -> Bool { tabs.contains(tab) }

    mutating func set(_ tab: AppState.Mode, hidden: Bool) {
        guard AppState.Mode.hideable.contains(tab) else { return }
        if hidden { tabs.insert(tab) } else { tabs.remove(tab) }
    }

    /// Where the app opens: the remote desktop, or the deck on a phone-sized
    /// screen, where it matters more. Without the Remote tab, the Companion.
    /// If that one's hidden, the next that isn't.
    func startingTab(remote: Bool, compact: Bool) -> AppState.Mode {
        if remote && !compact { return .remote }
        let first: [AppState.Mode] = remote ? [.deck, .remote] : [.companion, .deck]
        return (first + AppState.Mode.hideable).first { $0 == .remote ? remote : !contains($0) } ?? .settings
    }
}
