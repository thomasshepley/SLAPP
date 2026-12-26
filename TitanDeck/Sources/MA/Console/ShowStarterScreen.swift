import SwiftUI

/// The Showfile Starter on the console the tab is connected to.
struct ShowStarterScreen: View {
    @ObservedObject var store: ConsoleStore
    /// Asks for Avolites Titan's patch, for the Titan sheet's Patch Check.
    var titanPatch: TitanPatchReader?
    @StateObject private var recipes = ShowRecipeStore()

    var body: some View {
        ShowStarterView(store: recipes, build: { try await store.build($0) }, job: store.job,
                        connected: store.state.isConnected && store.kind == .ma3,
                        stop: { await store.stopBuilding() }, run: { try await store.run($0) },
                        titanPatch: titanPatch)
            .onAppear { store.show([.job]) }
            .onDisappear { store.hide([.job]) }
    }
}
