// Support/SettingsKeys.swift
import Foundation

/// UserDefaults keys shared between the app and its App Intents (which can
/// run without the app's UI, so they read settings directly).
enum SettingsKeys {
    static let titanHost = "titanHost"
    /// Whether the Remote (desktop) tab is shown. Off by default on iPhone,
    /// where the app is mainly the Companion and Titan commands.
    static let remoteDesktopEnabled = "remoteDesktopEnabled"
    /// The tabs that don't show (`HiddenTabs`). Remote has its own switch, above.
    static let hiddenTabs = "app.hiddenTabs"
    /// The Watch fires on a hold, not a tap. Set on the iPhone, sent to the Watch.
    static let watchHoldToGo = "watch.holdToGo"
    /// Show mode (true) or Test mode: Show hides the test tools and turns
    /// the experimental ones off (Settings > Mode).
    static let showMode = "app.showMode"
    /// Titan calls go through TitanDeck Host (port 4436), so its Titan log shows them.
    static let titanViaHost = "titan.viaHost"
    /// The deck's keypad types on the Titan PC (through the Host or the
    /// remote desktop), so it's on the desk's own command line. On by default.
    static let keypadTypesOnDesk = "deck.keypadTypesOnDesk"
    /// The same switch since 0.45, when typing came back (a new key, so it's
    /// on whatever the old one was left at).
    static let keypadOnDesk = "deck.keypadOnDesk.v2"
}
