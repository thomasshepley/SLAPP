import SwiftUI

/// The playback section, in columns like the console's own: buttons act on
/// touch and let go when the finger does, so Flash and Temp work.
struct ConsolePlaybacksPanel: View {
    @ObservedObject var store: ConsoleStore
    @State private var first = 1

    var body: some View {
        GeometryReader { proxy in
            let columns = ConsoleWing.columns(width: proxy.size.width)
            let start = ConsoleWing.bankStart(first, columns: columns)
            let items = Dictionary(store.executors.items.map { ($0.n, $0) }, uniquingKeysWith: { old, _ in old })
            VStack(spacing: 8) {
                header(start: start, columns: columns)
                if let why = store.executors.why {
                    Text(why).font(.callout).foregroundStyle(.secondary)
                        .frame(maxHeight: .infinity)
                } else {
                    wing(items: items, start: start, columns: columns, height: proxy.size.height - 44)
                }
            }
        }
    }

    private func header(start: Int, columns: Int) -> some View {
        HStack(spacing: 10) {
            step("chevron.left", "Page before") { store.run(ConsoleCommands.page(-1, from: store.executors.page)) }
            Text(store.executors.page > 0 ? "Page \(store.executors.page)" + (store.status.pageName.map { " - \($0)" } ?? "") : "Console's page")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .lineLimit(1)
            step("chevron.right", "Next page") { store.run(ConsoleCommands.page(1, from: store.executors.page)) }
            Spacer(minLength: 0)
            if let grand = store.masters.grand?.level, grand < 100 {
                Label("GM \(Int(grand))%", systemImage: "exclamationmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
            }
            step("arrow.left.to.line", "Executors before") { first = ConsoleWing.next(start, columns: columns, by: -1) }
            Text("\(start)-\(min(start + columns - 1, ConsoleWing.lastColumn))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            step("arrow.right.to.line", "Next executors") { first = ConsoleWing.next(start, columns: columns, by: 1) }
        }
        .frame(height: 36)
    }

    private func step(_ symbol: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button(name, systemImage: symbol, action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(.glass)
            .controlSize(.small)
    }

    private func wing(items: [Int: ConsoleExecutors.Item], start: Int, columns: Int, height: Double) -> some View {
        // The knob rows only where there's room and something on them.
        let rows = ConsoleWing.rows(store.kind).filter { row in
            if row.hasFader || row.base == 100 { return true }
            return height > 330 && items.keys.contains { $0 > row.base && $0 <= row.base + ConsoleWing.lastColumn }
        }
        return VStack(spacing: 6) {
            ForEach(rows, id: \.base) { row in
                HStack(spacing: 6) {
                    ForEach(start ..< start + columns, id: \.self) { column in
                        cell(row, column: column, items: items, tall: height > 300)
                    }
                }
                .frame(maxHeight: row.hasFader ? .infinity : 52)
            }
        }
    }

    @ViewBuilder
    private func cell(_ row: ConsoleWing.Row, column: Int, items: [Int: ConsoleExecutors.Item], tall: Bool) -> some View {
        let number = row.base + column
        if column > ConsoleWing.lastColumn {
            Color.clear
        } else if let item = ConsoleWing.item(number, in: items) {
            VStack(spacing: 4) {
                // grandMA2 faders have two more buttons above them.
                if tall, let more = item.more {
                    ForEach(more.indices.reversed(), id: \.self) { index in
                        ConsolePushButton(tint: .gray) {
                            Text(more[index]).font(.system(size: 9)).lineLimit(1).minimumScaleFactor(0.7).padding(2)
                        } onChange: { down in
                            store.send(.executor(page: store.executors.page, number: item.n, button: index + 1, down: down))
                        }
                        .frame(height: 30)
                        .disabled(more[index].isEmpty)
                        .accessibilityLabel("\(item.name), \(more[index])")
                    }
                }
                if row.hasFader {
                    ConsoleFaderView(item: item) { level in
                        store.send(.fader(page: store.executors.page, number: item.n, function: item.fader, level: level))
                    }
                }
                ConsoleExecutorButton(item: item, number: number) { down in
                    store.send(.executor(page: store.executors.page, number: item.n, down: down))
                }
                .frame(maxHeight: row.hasFader ? 52 : .infinity)
            }
        } else {
            RoundedRectangle(cornerRadius: 9)
                .fill(Color(white: 0.09))
                .overlay { Text("\(number)").font(.caption2.monospacedDigit()).foregroundStyle(.quaternary) }
                .accessibilityHidden(true)
        }
    }
}

private struct ConsoleExecutorButton: View {
    let item: ConsoleExecutors.Item
    let number: Int
    let onChange: (Bool) -> Void

    var body: some View {
        ConsolePushButton(tint: Color(consoleHex: item.colour) ?? (item.on == true ? .green : .gray), lit: false) {
            VStack(spacing: 1) {
                Text(item.name)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.7)
                Text(item.key ?? "\(number)")
                    .font(.system(size: 9).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(2)
        } onChange: { onChange($0) }
        .overlay(alignment: .topTrailing) {
            if item.on == true {
                Circle().fill(.green).frame(width: 7, height: 7).padding(4)
            }
        }
        .accessibilityLabel("\(item.name), \(item.key ?? "button") \(number)" + (item.on == true ? ", running" : ""))
    }
}

/// A fader that moves with the finger from where it is.
private struct ConsoleFaderView: View {
    let item: ConsoleExecutors.Item
    let onMove: (Double) -> Void
    @State private var start: Double?
    @State private var held: Double?
    @State private var settle: Task<Void, Never>?

    var body: some View {
        GeometryReader { proxy in
            let level = held ?? item.level ?? 0
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 9).fill(Color(white: 0.12))
                RoundedRectangle(cornerRadius: 9)
                    .fill((Color(consoleHex: item.colour) ?? .accentColor).opacity(start == nil ? 0.45 : 0.7))
                    .frame(height: max(0, proxy.size.height * level / 100))
                VStack {
                    Text("\(Int(level.rounded()))%")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                    Spacer(minLength: 0)
                    if let fader = item.fader {
                        Text(fader).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .padding(.vertical, 5)
            }
            .contentShape(.rect(cornerRadius: 9))
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { drag in
                    settle?.cancel()
                    let from = start ?? item.level ?? 0
                    start = from
                    let new = ConsoleFader.level(from: from, travel: -drag.translation.height, height: proxy.size.height)
                    guard new != held else { return }
                    held = new
                    onMove(new)
                }
                .onEnded { _ in
                    start = nil
                    // The console's own reading takes over once it's caught up.
                    settle = Task {
                        try? await Task.sleep(for: .milliseconds(600))
                        if !Task.isCancelled { held = nil }
                    }
                })
        }
        .accessibilityElement()
        .accessibilityLabel("\(item.name) \(item.fader ?? "fader")")
        .accessibilityValue("\(Int((item.level ?? 0).rounded())) percent")
        .accessibilityAdjustableAction { direction in
            let level = item.level ?? 0
            onMove(min(100, max(0, direction == .increment ? level + 5 : level - 5)))
        }
    }
}
