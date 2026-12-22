import SwiftUI

/// The selected sequence: where it is, what's next, and big transport keys.
struct ConsoleCuesPanel: View {
    @ObservedObject var store: ConsoleStore

    var body: some View {
        VStack(spacing: 10) {
            if let sequence = store.cues.sequence {
                HStack {
                    Text("Sequence \(sequence)").foregroundStyle(.secondary)
                    Text(store.cues.name ?? "").fontWeight(.semibold)
                    Spacer(minLength: 0)
                    if let count = store.cues.count {
                        Text("\(count) cues").foregroundStyle(.secondary)
                    }
                }
                .font(.subheadline.monospacedDigit())
                .lineLimit(1)
                list(sequence)
                transport(sequence)
            } else {
                Text(store.executors.why ?? (store.state.isConnected ? "Select a sequence on the console and its cues show here." : "Connect to the console to see its cues."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func list(_ sequence: Int) -> some View {
        ScrollView {
            VStack(spacing: 6) {
                ForEach(store.cues.items) { cue in
                    HStack(spacing: 12) {
                        Text(cue.number)
                            .font(.title3.weight(.semibold).monospacedDigit())
                            .frame(minWidth: 52, alignment: .trailing)
                        Text(cue.name).lineLimit(1)
                        Spacer(minLength: 0)
                        // Its own small button, so a scroll can't jump the show.
                        Button("Go to cue \(cue.number)", systemImage: "arrow.turn.down.right") {
                            store.run(ConsoleCommands.goTo(cue: cue.number, sequence: sequence, on: store.kind))
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.glass)
                        .controlSize(.small)
                        .opacity(cue.now == true ? 0 : 1)
                        .disabled(cue.now == true)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(cue.now == true ? Color.green.opacity(0.28) : Color(white: 0.11), in: .rect(cornerRadius: 10))
                    .accessibilityElement(children: .contain)
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func transport(_ sequence: Int) -> some View {
        HStack(spacing: 8) {
            button("Go-", .orange) { play(.back, sequence) }
            button("Pause", .gray) { play(.pause, sequence) }
            button("Off", .gray) { play(.off, sequence) }
            button("Go+", .green) { play(.go, sequence) }
                .layoutPriority(1)
        }
        .frame(height: 64)
    }

    private func button(_ title: String, _ tint: Color, action: @escaping () -> Void) -> some View {
        ConsolePushButton(tint: tint) {
            Text(title).font(.headline)
        } onChange: { if $0 { action() } }
    }

    private func play(_ what: ConsoleCommands.Playback, _ sequence: Int) {
        store.run(ConsoleCommands.playback(what, sequence: sequence, on: store.kind))
    }
}
