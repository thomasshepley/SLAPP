// Settings/TabsSection.swift
import SwiftUI
import UIKit

/// Settings > Tabs: which tabs show along the bar. Hiding one only hides
/// it: nothing in it is lost, and the deck's own pages work as before.
struct TabsSection: View {
    @AppStorage(SettingsKeys.hiddenTabs) private var hiddenTabs = HiddenTabs()
    @AppStorage(SettingsKeys.remoteDesktopEnabled)
    private var remoteDesktopEnabled = UIDevice.current.userInterfaceIdiom != .phone

    var body: some View {
        Section {
            Toggle(isOn: $remoteDesktopEnabled) { AppState.Mode.remote.tabLabel }
            ForEach(AppState.Mode.hideable) { tab in
                Toggle(isOn: Binding(get: { !hiddenTabs.contains(tab) },
                                     set: { hiddenTabs.set(tab, hidden: !$0) })) { tab.tabLabel }
            }
        } header: {
            Text("Show these tabs")
        } footer: {
            Text("Hiding a tab keeps everything in it for when it's back. Turning Remote off also disconnects the remote desktop. Settings always shows.")
        }
        if !hiddenTabs.tabs.isEmpty {
            Button("Show all of them") {
                hiddenTabs = HiddenTabs()
            }
        }
    }
}
