import SwiftUI

/// The console's pools as tiles: tap a group to select it, a preset to use
/// it, or press Store first and a tap stores there.
struct ConsolePoolsPanel: View {
    @ObservedObject var store: ConsoleStore
    @AppStorage("console.pool") private var kind = "Group"
    @State private var pool: ConsolePool?
    @State private var problem: String?

    private struct Reload: Equatable {
        var kind: String
        var connected: Bool
        var last: String
    }

    var body: some View {
        let pools = ConsoleCommands.pools(store.kind)
        let shown = pools.first { $0.kind == kind } ?? pools[0]
        VStack(spacing: 10) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(pools) { choice in
                        let label = Text(choice.title).font(.caption.weight(.semibold))
                        if choice == shown {
                            Button { kind = choice.kind } label: { label }.buttonStyle(.glassProminent)
                        } else {
                            Button { kind = choice.kind } label: { label }.buttonStyle(.glass)
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
            if let problem {
                note(problem)
            } else if let pool, pool.items.isEmpty {
                note("Nothing in this pool yet.")
            } else {
                tiles(shown.kind)
            }
        }
        // Read again after each command, as it may have changed the pool.
        .task(id: Reload(kind: shown.kind, connected: store.state.isConnected, last: store.status.last)) {
            await load(shown.kind)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func tiles(_ kind: String) -> some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 8) {
                ForEach(pool?.items ?? []) { item in
                    Button { store.send(.tap(pool: kind, number: item.n)) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(item.n)")
                                .font(item.name.isEmpty ? .title3.weight(.semibold).monospacedDigit() : .caption2.monospacedDigit())
                                .foregroundStyle(item.name.isEmpty ? .primary : .secondary)
                            Text(item.name)
                                .font(.caption.weight(.semibold))
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, minHeight: 60, alignment: .topLeading)
                        .background((Color(consoleHex: item.colour) ?? Color(white: 0.35)).opacity(0.4), in: .rect(cornerRadius: 10))
                        .contentShape(.rect(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(ConsoleCommands.object(kind, item.n)), \(item.name)")
                }
            }
            if pool?.numbersOnly == true {
                Text("grandMA2 doesn't share what's in its pools, so these are just numbers.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if pool?.more == true {
                Text("Only the first 400 are shown.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .scrollIndicators(.hidden)
    }

    private func load(_ kind: String) async {
        guard store.state.isConnected else {
            problem = "Connect to the console to see its pools."
            return
        }
        // Several commands in a row are one reading.
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        do {
            let fresh = try await store.pool(kind)
            guard !Task.isCancelled else { return }
            pool = fresh
            problem = nil
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }
}
