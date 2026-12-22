// Host/DeskRoutesStore.swift
import Foundation

/// The ways a keypad line can get to the desk (Host 0.21+): testing each,
/// choosing one, and teaching Titan's Triggers window the keys. TitanDeck
/// Host does the work and keeps the answers; this is what Settings shows.
@MainActor
final class DeskRoutesStore: ObservableObject {
    @Published private(set) var routes: HostDeskRoutes?
    /// The way being tested now, by id.
    @Published private(set) var testing: String?
    /// Ways that couldn't be tried in the last test, and why, by id.
    @Published private(set) var notTried: [String: String] = [:]
    @Published private(set) var problem: String?
    /// The paired Host is older than this: it only types.
    @Published private(set) var needsNewerHost = false
    @Published private(set) var sending = false

    private let client: () -> HostClient?

    init(client: @escaping () -> HostClient?) {
        self.client = client
    }

    func refresh() async {
        await ask { try await $0.deskRoutes() }
    }

    /// Tries every way that's ready, one after the other: each selects a
    /// fixture on the desk and the Host watches for it. Chooses nothing.
    func findBestWay(fixture: Int?) async {
        guard testing == nil, let client = client(), let ways = routes?.routes else { return }
        notTried = [:]
        problem = nil
        defer { testing = nil }
        for way in ways where way.notReady == nil {
            testing = way.id
            do {
                routes = try await client.testDeskRoute(way.id, fixture: fixture)
            } catch is CancellationError {
                return
            } catch {
                notTried[way.id] = error.localizedDescription
            }
        }
    }

    func choose(_ id: String) async {
        await ask { try await $0.chooseDeskRoute(id) }
    }

    func setUniverse(_ universe: Int) async {
        await ask { try await $0.setTriggerUniverse(universe) }
    }

    /// One key's address, up and down once, for Titan to learn.
    func send(_ key: String) async {
        guard !sending else { return }
        sending = true
        defer { sending = false }
        await ask { try await $0.sendTrigger(key) }
    }

    func setTaught(_ key: String, _ taught: Bool) async {
        await ask { try await $0.setTriggerTaught(key, taught) }
    }

    private func ask(_ question: (HostClient) async throws -> HostDeskRoutes) async {
        guard let client = client() else {
            routes = nil
            problem = nil
            return
        }
        do {
            routes = try await question(client)
            needsNewerHost = false
            problem = nil
        } catch is CancellationError {
            return
        } catch HostError.server(404, _) {
            routes = nil
            needsNewerHost = true
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }
}
