import SwiftUI

// Stand-ins until the grandMA2 link and the Showfile Starter are merged in.

@MainActor
final class MA2Link: ConsoleLink {
    var onEvent: ((ConsoleEvent) -> Void)?
    init(host: String, user: String, password: String) {}
    func connect() { onEvent?(.state(.failed("grandMA2 isn't in this build."))) }
    func disconnect() {}
    func send(_ request: ConsoleRequest) async throws {}
    func pool(_ kind: String) async throws -> ConsolePool { throw ConsoleError("grandMA2 isn't in this build.") }
}

struct ShowStarterScreen: View {
    @ObservedObject var store: ConsoleStore
    var body: some View { Text("Showfile Starter") }
}
